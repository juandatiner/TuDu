// Pagos con MercadoPago (API de Orders) y el dinero retenido de cada servicio.
//
// Modelo actual: el cliente paga a la cuenta MercadoPago de tudu. La plata
// queda retenida ahí; cuando el servicio se libera (el cliente acepta o pasan
// 7 días) se crea un `payout` con el neto del aliado, que admin le transfiere.
// El split automático de marketplace no está confirmado en Orders: cuando lo
// esté, `liberar()` es el único lugar que cambia.
//
// Reglas:
// - Los montos se calculan SIEMPRE aquí (comision.js), nunca se confían al
//   cliente: él solo manda el token de la tarjeta.
// - Los datos de la tarjeta van del celular a MercadoPago directo; aquí solo
//   llegan tokens (un solo uso) y ids de tarjetas guardadas.
// - Cancelar dentro de la ventana de reembolso devuelve el 100 %.

const crypto = require('crypto');
const { totalConTarifa: tarifaBase } = require('./comision');
const { aplicarCupon, registrarUso } = require('./cupones');

// Total a cobrar con el descuento del cupón (si hay). La tarifa se calcula
// sobre el precio completo: el descuento lo absorbe la comisión de tudu.
const totalConTarifa = (bruto, descuento = 0) => {
  const t = tarifaBase(bruto);
  return { ...t, descuento, total: t.total - descuento };
};

const MP_API = 'https://api.mercadopago.com';
const VENTANA_REEMBOLSO_MIN = Number(process.env.CANCEL_WINDOW_MIN || 20);
const DIAS_LIBERACION_AUTOMATICA = 7;

const { direccionLista } = require('./direccion_servicio');

module.exports = function registrarPagos(app, { supabase, io, requireOwnRow }) {
  const TOKEN = process.env.MP_ACCESS_TOKEN;
  const PUBLIC_KEY = process.env.MP_PUBLIC_KEY;
  if (!TOKEN || !PUBLIC_KEY) {
    console.warn('⚠️  MP_ACCESS_TOKEN / MP_PUBLIC_KEY sin configurar: los pagos responderán 503');
  }

  async function mp(metodo, ruta, cuerpo, idempotencia) {
    const r = await fetch(MP_API + ruta, {
      method: metodo,
      headers: {
        Authorization: `Bearer ${TOKEN}`,
        'Content-Type': 'application/json',
        ...(metodo !== 'GET' ? { 'X-Idempotency-Key': idempotencia || crypto.randomUUID() } : {}),
      },
      body: cuerpo ? JSON.stringify(cuerpo) : undefined,
    });
    const datos = await r.json().catch(() => ({}));
    if (!r.ok) {
      const e = new Error(datos?.errors?.[0]?.message || datos?.message || `MercadoPago ${r.status}`);
      e.status = r.status; e.mp = datos;
      throw e;
    }
    return datos;
  }

  const sinPagos = (res) => res.status(503).json({ error: 'Pagos no configurados', code: 'PAYMENTS_OFF' });
  const avisarServicio = (fila) => {
    io.to(`user:${fila.user_email}`).emit('serviceUpdated', { id: fila.id, status: fila.status });
    if (fila.ally_email) io.to(`user:${fila.ally_email}`).emit('serviceUpdated', { id: fila.id, status: fila.status });
  };

  // ---------- Configuración pública para la app ----------
  app.get('/payments/config', (req, res) => {
    if (!PUBLIC_KEY) return sinPagos(res);
    res.json({ public_key: PUBLIC_KEY, cancel_window_min: VENTANA_REEMBOLSO_MIN });
  });

  // ---------- Resumen de pago (lo que ve el checkout) ----------
  app.get('/services-in-search/:id/checkout', requireOwnRow('services_in_search'), async (req, res) => {
    const { data: s } = await supabase.from('services_in_search')
      .select('id, title, status, price_gross').eq('id', req.params.id).single();
    if (!s || s.status !== 'PENDIENTE DE PAGO' || !s.price_gross) {
      return res.status(409).json({ error: 'Este servicio no está pendiente de pago', code: 'NOT_PAYABLE' });
    }
    const t = totalConTarifa(s.price_gross);
    res.json({
      title: s.title, service_price: t.bruto, service_fee: t.tarifa, total: t.total, coupons_enabled: true,
      address_virtual: !!s.address_virtual, service_address: s.service_address || null,
    });
  });

  // Comprobante (mockup "Estado exitoso" → comprobante). Solo lo que el
  // cliente pagó: nunca la comisión ni el neto del aliado.
  app.get('/services-in-search/:id/receipt', requireOwnRow('services_in_search'), async (req, res) => {
    const { data: s } = await supabase.from('services_in_search')
      .select('id, title, status, price_gross, service_fee, discount, paid_total, paid_at, refund_amount, ally_email, user_email').eq('id', req.params.id).single();
    if (!s || !s.paid_at) return res.status(404).json({ error: 'Este servicio no tiene un pago registrado', code: 'NO_PAYMENT' });
    const [{ data: pago }, { data: aliado }] = await Promise.all([
      supabase.from('payments').select('method, mp_order_id').eq('service_request_id', s.id)
        .order('created_at', { ascending: false }).limit(1).maybeSingle(),
      s.ally_email ? supabase.from('allies').select('nombre, apellido').eq('email', s.ally_email).maybeSingle() : { data: null },
    ]);
    res.json({
      receipt_number: `TD-${String(s.id).padStart(6, '0')}`,
      title: s.title,
      ally_name: aliado ? [aliado.nombre, aliado.apellido].filter(Boolean).join(' ') : null,
      status: s.status,
      paid_at: s.paid_at,
      service_price: s.price_gross,
      service_fee: s.service_fee,
      discount: s.discount || 0,
      total: s.paid_total,
      refund_amount: s.refund_amount,
      method: pago?.method || null,
      operation: pago?.mp_order_id || null,
      payer_email: s.user_email,
    });
  });

  // Marca el servicio pagado: pasa a EN PROCESO y la fecha de entrega se
  // cuenta desde el pago con los días de la propuesta aceptada.
  async function marcarPagado(servicioId, orden) {
    const { data: s } = await supabase.from('services_in_search').select('*').eq('id', servicioId).single();
    if (!s || s.status !== 'PENDIENTE DE PAGO') return s;
    const { data: conv } = await supabase.from('conversations').select('id').eq('service_request_id', servicioId).maybeSingle();
    let dias = null;
    if (conv) {
      const { data: p } = await supabase.from('proposals').select('days').eq('conversation_id', conv.id)
        .eq('status', 'accepted').order('responded_at', { ascending: false }).limit(1).maybeSingle();
      dias = p?.days;
    }
    const ahora = new Date();
    const t = totalConTarifa(s.price_gross, s.discount || 0);

    // Lo cobrado tiene que cubrir lo que se debe HOY. Sin esto, un recibo de
    // PSE/Efecty creado con un precio viejo (más bajo) y pagado después de
    // renegociar dejaría el servicio pagado al precio nuevo.
    const cobrado = Number(orden?.total_amount ?? orden?.transactions?.payments?.[0]?.amount);
    if (!Number.isFinite(cobrado) || Math.round(cobrado) < t.total) {
      console.error(`Pago del servicio ${servicioId}: MercadoPago cobró ${orden?.total_amount}, se debían ${t.total}. No se marca pagado.`);
      await supabase.from('payments').update({ mp_status: 'amount_mismatch', updated_at: ahora.toISOString() })
        .eq('mp_order_id', orden.id);
      return s;
    }

    const { data: act } = await supabase.from('services_in_search').update({
      status: 'EN PROCESO', paid_at: ahora.toISOString(), starts_at: ahora.toISOString(),
      due_at: dias ? new Date(ahora.getTime() + dias * 86400000).toISOString() : s.due_at,
      service_fee: t.tarifa, paid_total: t.total, mp_order_id: orden.id,
    }).eq('id', servicioId).eq('status', 'PENDIENTE DE PAGO').select('*').single();
    if (act) {
      await registrarUso(supabase, act);
      avisarServicio(act);
      if (conv) await supabase.from('messages').insert([{ conversation_id: conv.id, sender_role: 'system', kind: 'system', body: 'Pago recibido y protegido. El servicio ya puede empezar.' }]);
    }
    return act || s;
  }

  async function guardarEstadoOrden(orden) {
    const pago = orden.transactions?.payments?.[0];
    await supabase.from('payments').update({
      mp_status: orden.status, mp_status_detail: orden.status_detail || pago?.status_detail || null,
      updated_at: new Date().toISOString(),
    }).eq('mp_order_id', orden.id);
    if (orden.status === 'processed' && orden.external_reference) {
      await marcarPagado(Number(String(orden.external_reference).replace(/\D/g, '')), orden);
    }
  }

  // ---------- Pagar ----------
  // Tarjeta: { token, payment_method_id, payment_type, installments }.
  // El token sale del celular (MercadoPago directo), sea de una tarjeta nueva
  // o de una guardada (card_id + CVV).
  app.post('/services-in-search/:id/pay', requireOwnRow('services_in_search'), async (req, res) => {
    if (!TOKEN) return sinPagos(res);
    const { token, payment_method_id, payment_type, installments } = req.body;
    if (!token || !payment_method_id) return res.status(400).json({ error: 'Faltan datos de la tarjeta' });
    if (!['credit_card', 'debit_card'].includes(payment_type)) return res.status(400).json({ error: 'Medio de pago no soportado' });
    const cuotas = payment_type === 'credit_card' ? Math.min(36, Math.max(1, Number(installments) || 1)) : 1;

    const { data: s } = await supabase.from('services_in_search').select('*').eq('id', req.params.id).single();
    if (!s || s.status !== 'PENDIENTE DE PAGO' || !s.price_gross) {
      return res.status(409).json({ error: 'Este servicio no está pendiente de pago', code: 'NOT_PAYABLE' });
    }
    if (!direccionLista(s)) return res.status(422).json({ error: 'Elige dónde se hará el servicio.', code: 'ADDRESS_REQUIRED' });
    if (!await aliadoActivo(s)) return res.status(409).json({ error: 'Este aliado no está disponible. No se hizo ningún cobro.', code: 'ALLY_NOT_AVAILABLE' });
    const cup = await aplicarCupon(supabase, req, res, s); if (!cup) return;
    const t = totalConTarifa(s.price_gross, cup.descuento);
    const referencia = `srv_${s.id}`;

    let orden;
    try {
      orden = await mp('POST', '/v1/orders', {
        type: 'online',
        external_reference: referencia,
        total_amount: String(t.total),
        description: String(s.title || 'Servicio tudu').slice(0, 120),
        processing_mode: 'automatic',
        capture_mode: 'automatic',
        payer: { email: s.user_email },
        transactions: { payments: [{
          amount: String(t.total),
          payment_method: { id: payment_method_id, type: payment_type, token, installments: cuotas, statement_descriptor: 'TUDU' },
        }] },
      }, `pay-${s.id}-${token}`);
    } catch (e) {
      console.error('MercadoPago rechazó la orden:', e.message, JSON.stringify(e.mp || {}));
      return res.status(402).json({ error: 'El pago no se pudo procesar', code: 'PAYMENT_FAILED', detail: e.mp?.errors?.[0]?.code || null });
    }

    await supabase.from('payments').insert([{
      service_request_id: s.id, user_email: s.user_email, method: payment_method_id, amount: t.total,
      mp_order_id: orden.id, mp_status: orden.status, mp_status_detail: orden.status_detail || null,
    }]);
    await guardarEstadoOrden(orden);

    const detalle = orden.transactions?.payments?.[0]?.status_detail || orden.status_detail;
    const estado = orden.status === 'processed' ? 'approved'
      : ['processing', 'action_required'].includes(orden.status) ? 'pending' : 'rejected';
    res.json({ status: estado, detail: detalle, total: t.total, receipt: { order: orden.id, date: new Date().toISOString() } });
  });

  // ---------- PSE y efectivo ----------
  // PSE: el cliente elige banco y MercadoPago devuelve la URL del banco; el
  // pago se confirma después por webhook. Efecty: devuelve un comprobante con
  // referencia para pagar en efectivo (hasta 3 días). En ambos el servicio
  // sigue PENDIENTE DE PAGO hasta que el webhook diga `processed`.
  app.get('/payments/pse-banks', async (req, res) => {
    if (!TOKEN) return sinPagos(res);
    try {
      const metodos = await mp('GET', '/v1/payment_methods');
      const pse = (metodos || []).find(m => m.id === 'pse');
      res.json({ banks: (pse?.financial_institutions || []).map(b => ({ id: b.id, name: b.description })) });
    } catch (e) {
      res.status(502).json({ error: 'No se pudo traer la lista de bancos' });
    }
  });

  // Página a la que vuelve el banco después de PSE: solo pide volver a la app.
  app.get('/payments/return', (req, res) => {
    res.type('html').send('<!doctype html><meta name="viewport" content="width=device-width"><body style="font-family:sans-serif;text-align:center;padding:40px"><h2>Listo</h2><p>Vuelve a la app de tudu: te avisaremos cuando el banco confirme tu pago.</p></body>');
  });

  async function datosPagador(email) {
    const [{ data: u }, { data: tel }, { data: dir }] = await Promise.all([
      supabase.from('users').select('nombre, apellido').eq('email', email).single(),
      supabase.from('user_phones').select('phone_number').eq('user_email', email).maybeSingle(),
      supabase.from('user_addresses').select('type_via, number_principal, number_secondary, number_final, additional_info, cities(name)')
        .eq('user_email', email).order('created_at').limit(1).maybeSingle(),
    ]);
    const telefono = String(tel?.phone_number || '').replace(/\D/g, '');
    return {
      first_name: u?.nombre || undefined,
      last_name: u?.apellido || undefined,
      phone: telefono.length >= 7 ? { area_code: telefono.slice(0, 3), number: telefono.slice(3) } : undefined,
      address: {
        street_name: [dir?.type_via, dir?.number_principal].filter(Boolean).join(' ') || 'S/N',
        street_number: [dir?.number_secondary, dir?.number_final].filter(Boolean).join('-') || 'S/N',
        neighborhood: dir?.additional_info || 'S/N',
        city: dir?.cities?.name || 'Bogotá',
        zip_code: '000000',
      },
    };
  }

  /// Solo se cobra si el aliado sigue verificado (el admin pudo suspenderlo
  /// entre la aceptación de la propuesta y el pago).
  async function aliadoActivo(s) {
    if (!s.ally_email) return false;
    const { data: a } = await supabase.from('allies').select('kyc_status').ilike('email', s.ally_email).maybeSingle();
    return a?.kyc_status === 'approved';
  }

  async function servicioPorPagar(req, res) {
    const { data: s } = await supabase.from('services_in_search').select('*').eq('id', req.params.id).single();
    if (!s || s.status !== 'PENDIENTE DE PAGO' || !s.price_gross) {
      res.status(409).json({ error: 'Este servicio no está pendiente de pago', code: 'NOT_PAYABLE' });
      return null;
    }
    return s;
  }

  // Body: { method: 'pse' | 'efecty', bank_id?, entity_type?, id_type, id_number }
  app.post('/services-in-search/:id/pay-offline', requireOwnRow('services_in_search'), async (req, res) => {
    if (!TOKEN) return sinPagos(res);
    const { method, bank_id, entity_type, id_type, id_number } = req.body;
    if (!['pse', 'efecty'].includes(method)) return res.status(400).json({ error: 'Medio de pago no soportado' });
    if (!id_type || !id_number) return res.status(400).json({ error: 'Falta tu documento' });
    if (method === 'pse' && !bank_id) return res.status(400).json({ error: 'Elige tu banco' });

    const s = await servicioPorPagar(req, res); if (!s) return;
    if (!direccionLista(s)) return res.status(422).json({ error: 'Elige dónde se hará el servicio.', code: 'ADDRESS_REQUIRED' });
    if (!await aliadoActivo(s)) return res.status(409).json({ error: 'Este aliado no está disponible. No se hizo ningún cobro.', code: 'ALLY_NOT_AVAILABLE' });
    const cup = await aplicarCupon(supabase, req, res, s); if (!cup) return;
    const t = totalConTarifa(s.price_gross, cup.descuento);
    const extra = await datosPagador(s.user_email);
    const base = process.env.PUBLIC_BASE_URL || `${req.protocol}://${req.get('host')}`;
    const pse = method === 'pse';

    const cuerpo = {
      type: 'online',
      external_reference: `srv_${s.id}`,
      total_amount: String(t.total),
      description: String(s.title || 'Servicio tudu').slice(0, 120),
      processing_mode: 'automatic',
      payer: {
        email: s.user_email,
        identification: { type: id_type, number: String(id_number) },
        ...(pse ? { entity_type: entity_type === 'association' ? 'association' : 'individual', ...extra } : {}),
      },
      transactions: { payments: [{
        amount: String(t.total),
        expiration_time: pse ? 'PT20M' : 'P3D',
        payment_method: pse
          ? { id: 'pse', type: 'bank_transfer', financial_institution: String(bank_id) }
          : { id: 'efecty', type: 'ticket' },
      }] },
      ...(pse ? {
        // Clave literal con punto: así la pide la API de Orders (probado).
        additional_info: { 'payer.ip_address': (req.headers['x-forwarded-for'] || req.socket.remoteAddress || '').split(',')[0].replace('::ffff:', '') },
        config: { online: { callback_url: `${base}/payments/return` } },
      } : {}),
    };

    let orden;
    try {
      orden = await mp('POST', '/v1/orders', cuerpo, `${method}-${s.id}-${Date.now()}`);
    } catch (e) {
      console.error(`MercadoPago rechazó ${method}:`, e.message, JSON.stringify(e.mp || {}));
      return res.status(402).json({ error: 'No se pudo iniciar el pago', code: 'PAYMENT_FAILED', detail: e.mp?.errors?.[0]?.message || null });
    }
    // La creación es asíncrona: la orden nace en `processing` y la URL del
    // banco (PSE) o el comprobante (Efecty) aparecen segundos después.
    const listo = (o) => {
      const m = o.transactions?.payments?.[0]?.payment_method || {};
      return o.status === 'failed' || m.redirect_url || m.ticket_url || m.reference;
    };
    for (let i = 0; i < 10 && !listo(orden); i++) {
      await new Promise(r => setTimeout(r, 1000));
      try { orden = await mp('GET', `/v1/orders/${orden.id}`); } catch { break; }
    }
    await supabase.from('payments').insert([{
      service_request_id: s.id, user_email: s.user_email, method, amount: t.total,
      mp_order_id: orden.id, mp_status: orden.status, mp_status_detail: orden.status_detail || null,
    }]);
    if (orden.status === 'failed') {
      const det = orden.transactions?.payments?.[0]?.status_detail || orden.status_detail;
      console.error(`MercadoPago: ${method} falló (${det}) en la orden ${orden.id}`);
      return res.status(402).json({ error: 'El medio de pago no está disponible ahora. Intenta con otro.', code: 'PAYMENT_FAILED', detail: det });
    }
    const pm = orden.transactions?.payments?.[0]?.payment_method || {};
    res.json({
      status: 'pending',
      total: t.total,
      redirect_url: pm.redirect_url || null,          // PSE: abrir en el navegador
      ticket_url: pm.ticket_url || null,              // Efecty: comprobante
      reference: pm.reference || null,
      barcode: pm.barcode_content || null,
      expires_at: orden.transactions?.payments?.[0]?.date_of_expiration || null,
    });
  });

  // ---------- Webhook de MercadoPago (ruta pública) ----------
  // Si hay MP_WEBHOOK_SECRET se verifica la firma (x-signature: ts=..,v1=..).
  app.post('/mp/webhook', async (req, res) => {
    const id = req.query['data.id'] || req.body?.data?.id;
    const secreto = process.env.MP_WEBHOOK_SECRET;
    if (secreto) {
      const partes = Object.fromEntries(String(req.headers['x-signature'] || '').split(',').map(p => p.trim().split('=')));
      const manifiesto = `id:${String(id).toLowerCase()};request-id:${req.headers['x-request-id']};ts:${partes.ts};`;
      const esperado = crypto.createHmac('sha256', secreto).update(manifiesto).digest('hex');
      if (!partes.v1 || !crypto.timingSafeEqual(Buffer.from(esperado), Buffer.from(String(partes.v1).padEnd(esperado.length).slice(0, esperado.length)))) {
        return res.status(401).end();
      }
    }
    res.status(200).end(); // MercadoPago exige respuesta rápida
    if (!id || !TOKEN) return;
    try {
      const orden = await mp('GET', `/v1/orders/${id}`);
      await guardarEstadoOrden(orden);
    } catch (e) {
      console.error('Webhook MP:', e.message);
    }
  });

  // ---------- Reembolso ----------
  async function reembolsar(servicio) {
    if (!servicio.mp_order_id || !TOKEN) return 0;
    const orden = await mp('POST', `/v1/orders/${servicio.mp_order_id}/refund`, null, `refund-${servicio.id}`);
    await supabase.from('payments').update({
      refunded_amount: servicio.paid_total, mp_status: orden.status || 'refunded', updated_at: new Date().toISOString(),
    }).eq('mp_order_id', servicio.mp_order_id);
    return servicio.paid_total || 0;
  }

  // ---------- Cancelar (cliente) ----------
  // Antes de pagar: se cancela sin más. Pagado: reembolso del 100 % si está
  // dentro de la ventana o si el servicio va retrasado; fuera de eso no se
  // cancela solo: se abre una disputa para que admin decida.
  app.post('/services-in-search/:id/cancel', requireOwnRow('services_in_search'), async (req, res) => {
    const motivo = String(req.body.reason || '').trim().slice(0, 500) || null;
    const { data: s } = await supabase.from('services_in_search').select('*').eq('id', req.params.id).single();
    if (!s) return res.status(404).json({ error: 'No encontrado' });

    if (['EN ESPERA', 'PENDIENTE DE PAGO'].includes(s.status)) {
      const { data: act } = await supabase.from('services_in_search')
        .update({ status: 'CANCELADO', cancel_reason: motivo }).eq('id', s.id).eq('status', s.status).select('*').single();
      if (act) avisarServicio(act);
      io.to('aliados').emit('serviceRequestsChanged', { id: s.id });
      return res.json({ status: 'CANCELADO', refund: 0 });
    }
    if (s.status !== 'EN PROCESO') {
      return res.status(409).json({ error: 'Este servicio ya no se puede cancelar', code: 'NOT_CANCELLABLE' });
    }

    const minutos = (Date.now() - new Date(s.paid_at).getTime()) / 60000;
    const retrasado = s.due_at && new Date(s.due_at) < new Date();
    if (minutos > VENTANA_REEMBOLSO_MIN && !retrasado) {
      return res.status(409).json({
        error: 'Pasó el tiempo para cancelar con reembolso. Puedes abrir una disputa y soporte revisará tu caso.',
        code: 'REFUND_WINDOW_CLOSED',
      });
    }
    try {
      const devuelto = await reembolsar(s);
      const { data: act } = await supabase.from('services_in_search')
        .update({ status: 'CANCELADO', cancel_reason: motivo, refund_amount: devuelto }).eq('id', s.id).select('*').single();
      if (act) avisarServicio(act);
      res.json({ status: 'CANCELADO', refund: devuelto });
    } catch (e) {
      console.error('Reembolso MP:', e.message);
      res.status(502).json({ error: 'No se pudo hacer el reembolso. Intenta de nuevo o contacta a soporte.', code: 'REFUND_FAILED' });
    }
  });

  // ---------- Liberar pago (cliente acepta el trabajo) ----------
  async function liberar(s) {
    const { data: act } = await supabase.from('services_in_search')
      .update({ status: 'FINALIZADO', released_at: new Date().toISOString() })
      .eq('id', s.id).eq('status', 'TERMINADO').select('*').single();
    if (!act) return null;
    // Lo que tudu le debe al aliado. UNIQUE por servicio: nunca dos veces.
    // Servicios de antes del sistema de pagos (sin paid_at) no generan deuda.
    if (s.paid_at && s.price_net) await supabase.from('payouts').upsert([{ service_request_id: s.id, ally_email: s.ally_email, amount: s.price_net }],
      { onConflict: 'service_request_id', ignoreDuplicates: true });
    avisarServicio(act);
    return act;
  }

  app.post('/services-in-search/:id/release', requireOwnRow('services_in_search'), async (req, res) => {
    const { data: s } = await supabase.from('services_in_search').select('*').eq('id', req.params.id).single();
    if (!s || s.status !== 'TERMINADO') return res.status(409).json({ error: 'El aliado aún no ha entregado', code: 'NOT_DELIVERED' });
    const act = await liberar(s);
    if (!act) return res.status(409).json({ error: 'Ya fue liberado', code: 'ALREADY_RELEASED' });
    res.json({ status: 'FINALIZADO' });
  });

  // ---------- Disputa (cliente no acepta la entrega) ----------
  app.post('/services-in-search/:id/dispute', requireOwnRow('services_in_search'), async (req, res) => {
    const motivo = String(req.body.reason || '').trim();
    if (motivo.length < 10) return res.status(400).json({ error: 'Cuéntanos qué pasó (mínimo 10 caracteres)' });
    const { data: act } = await supabase.from('services_in_search')
      .update({ status: 'EN DISPUTA', dispute_reason: motivo.slice(0, 2000) })
      .eq('id', req.params.id).in('status', ['EN PROCESO', 'TERMINADO']).select('*').single();
    if (!act) return res.status(409).json({ error: 'Este servicio no admite disputa', code: 'NOT_DISPUTABLE' });
    avisarServicio(act);
    res.json({ status: 'EN DISPUTA' });
  });

  // ---------- Admin: disputas y pagos a aliados ----------
  app.get('/api/admin/disputes', async (req, res) => {
    const { data, error } = await supabase.from('services_in_search').select('*').eq('status', 'EN DISPUTA').order('created_at');
    if (error) return res.status(500).json({ error: 'Error obteniendo disputas' });
    res.json({ disputes: data || [] });
  });

  // decision: 'release' (paga al aliado) | 'refund' (devuelve al cliente)
  app.put('/api/admin/disputes/:id', async (req, res) => {
    const { decision } = req.body;
    const { data: s } = await supabase.from('services_in_search').select('*').eq('id', req.params.id).single();
    if (!s || s.status !== 'EN DISPUTA') return res.status(409).json({ error: 'No está en disputa' });
    try {
      if (decision === 'release') {
        await supabase.from('services_in_search').update({ status: 'TERMINADO' }).eq('id', s.id);
        await liberar({ ...s, status: 'TERMINADO' });
      } else if (decision === 'refund') {
        const devuelto = await reembolsar(s);
        const { data: act } = await supabase.from('services_in_search')
          .update({ status: 'CANCELADO', refund_amount: devuelto, cancel_reason: 'Disputa resuelta a favor del cliente' })
          .eq('id', s.id).select('*').single();
        if (act) avisarServicio(act);
      } else {
        return res.status(400).json({ error: 'Decisión no válida' });
      }
      res.json({ ok: true });
    } catch (e) {
      console.error('Disputa:', e.message);
      res.status(502).json({ error: 'No se pudo completar (MercadoPago)' });
    }
  });

  app.get('/api/admin/payouts', async (req, res) => {
    const { data, error } = await supabase.from('payouts').select('*').order('created_at', { ascending: false }).limit(300);
    if (error) return res.status(500).json({ error: 'Error obteniendo pagos a aliados' });
    res.json({ payouts: data || [] });
  });

  app.put('/api/admin/payouts/:id/paid', async (req, res) => {
    const { error } = await supabase.from('payouts').update({ status: 'paid', paid_at: new Date().toISOString() }).eq('id', req.params.id);
    if (error) return res.status(500).json({ error: 'Error actualizando' });
    res.json({ ok: true });
  });

  // ---------- Tarjetas guardadas (tokenizadas en MercadoPago) ----------
  async function clienteMp(email) {
    const { data: u } = await supabase.from('users').select('mp_customer_id').eq('email', email).single();
    if (u?.mp_customer_id) return u.mp_customer_id;
    const buscado = await mp('GET', `/v1/customers/search?email=${encodeURIComponent(email)}`);
    const id = buscado.results?.[0]?.id || (await mp('POST', '/v1/customers', { email })).id;
    await supabase.from('users').update({ mp_customer_id: id }).eq('email', email);
    return id;
  }

  const tarjetaPublica = (c) => ({
    id: c.id, last_four: c.last_four_digits, brand: c.payment_method?.id,
    type: c.payment_method?.payment_type_id, issuer: c.issuer?.name || null,
    expiration: `${String(c.expiration_month).padStart(2, '0')}/${String(c.expiration_year).slice(-2)}`,
  });

  app.get('/payments/cards', async (req, res) => {
    if (!TOKEN) return sinPagos(res);
    try {
      const cid = await clienteMp(String(req.auth.email).toLowerCase());
      const tarjetas = await mp('GET', `/v1/customers/${cid}/cards`);
      res.json({ cards: (tarjetas || []).map(tarjetaPublica) });
    } catch (e) {
      console.error('payments/cards:', e.status || '', e.mp?.message || e.message, e.mp?.cause?.[0]?.description || '');
      res.status(502).json({ error: 'No se pudieron traer tus tarjetas' });
    }
  });

  // Body: { token } creado en el celular con la public key.
  app.post('/payments/cards', async (req, res) => {
    if (!TOKEN) return sinPagos(res);
    if (!req.body.token) return res.status(400).json({ error: 'Falta el token de la tarjeta' });
    try {
      const cid = await clienteMp(String(req.auth.email).toLowerCase());
      const c = await mp('POST', `/v1/customers/${cid}/cards`, { token: req.body.token });
      res.status(201).json({ card: tarjetaPublica(c) });
    } catch (e) {
      res.status(422).json({ error: 'MercadoPago no aceptó la tarjeta', detail: e.mp?.cause?.[0]?.description || null });
    }
  });

  app.delete('/payments/cards/:cardId', async (req, res) => {
    if (!TOKEN) return sinPagos(res);
    try {
      const cid = await clienteMp(String(req.auth.email).toLowerCase());
      await mp('DELETE', `/v1/customers/${cid}/cards/${encodeURIComponent(req.params.cardId)}`);
      res.json({ ok: true });
    } catch (e) {
      res.status(502).json({ error: 'No se pudo borrar la tarjeta' });
    }
  });

  // ---------- Liberación automática a los 7 días ----------
  async function liberarVencidos() {
    const limite = new Date(Date.now() - DIAS_LIBERACION_AUTOMATICA * 86400000).toISOString();
    const { data } = await supabase.from('services_in_search').select('*')
      .eq('status', 'TERMINADO').lt('delivered_at', limite).limit(50);
    for (const s of data || []) await liberar(s);
  }
  setInterval(() => liberarVencidos().catch(e => console.error('Liberación automática:', e.message)), 60 * 60 * 1000);
};
