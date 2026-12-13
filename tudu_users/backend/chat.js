// Chat cliente <-> aliado con propuestas de precio.
//
// Vive en el users backend (3000) porque aquí está el Socket.io de negocio;
// la app de aliados llama estas rutas contra el 3000, igual que las fotos.
//
// Reglas que este archivo garantiza:
// - Nadie ve el correo del otro: las respuestas llevan nombre y avatar, no email.
// - Cada mensaje pasa por contacto.js; si trae datos de contacto no se entrega
//   y queda en contact_violations para el admin.
// - Los precios solo entran por propuesta: el cliente ve el bruto, el aliado
//   el neto (comision.js). La comisión no sale nunca en una respuesta.
// - Con una propuesta pendiente el chat queda en pausa (así lo pide el mockup).

const { detectarContacto } = require('./contacto');
const { brutoDesdeNeto, netoDesdeBruto } = require('./comision');
const { revisarImagen } = require('./imagen_contacto');
const crypto = require('crypto');

const MAX_MENSAJE = 1000;
const MIN_PRECIO = 10000;
const MAX_PRECIO = 100000000;

module.exports = function registrarChat(app, { supabase, io }) {
  const rolDe = (req) => (req.auth?.role === 'ally' ? 'ally' : 'user');
  const correoDe = (req) => String(req.auth?.email || '').toLowerCase();
  const columnaPropia = (rol) => (rol === 'ally' ? 'ally_email' : 'user_email');

  // Avisa a los dos lados. Cada uno recarga por la API, que ya filtra lo que
  // le toca ver; por el socket no viajan precios ni textos.
  function avisar(conv, evento, extra = {}) {
    const payload = { conversation_id: conv.id, ...extra };
    io.to(`user:${conv.user_email}`).emit(evento, payload);
    io.to(`user:${conv.ally_email}`).emit(evento, payload);
  }

  // Trae la conversación solo si quien pide participa en ella.
  async function conversacionPropia(req, res) {
    const rol = rolDe(req);
    const { data, error } = await supabase.from('conversations').select('*').eq('id', req.params.id).single();
    if (error || !data) { res.status(404).json({ error: 'Conversación no encontrada', code: 'NOT_FOUND' }); return null; }
    if (req.auth?.role !== 'admin' && data[columnaPropia(rol)] !== correoDe(req)) {
      res.status(403).json({ error: 'No es tu conversación', code: 'FORBIDDEN' }); return null;
    }
    return data;
  }

  // Cada lado ve solo su precio.
  function propuestaPara(p, rol) {
    if (!p) return null;
    return {
      id: p.id, from: p.created_by_role === rol ? 'me' : 'them',
      price: rol === 'ally' ? p.price_net : p.price_gross,
      days: p.days, scope: p.scope, status: p.status, created_at: p.created_at,
    };
  }

  async function registrarIntento(conv, req, body, reason) {
    await supabase.from('contact_violations').insert([{
      conversation_id: conv?.id || null, sender_email: correoDe(req), sender_role: rolDe(req), body, reason,
    }]);
  }

  const MOTIVOS = {
    numeros: 'No se pueden enviar números largos. Para precios usa el botón de propuesta.',
    correo: 'No se pueden compartir correos en el chat.',
    link: 'No se pueden compartir enlaces en el chat.',
    usuario_red: 'No se pueden compartir usuarios de redes sociales.',
    red_social: 'No se pueden compartir datos de contacto ni redes sociales.',
    direccion: 'La dirección se comparte de forma segura cuando el servicio esté pagado.',
    qr: 'No se pueden enviar códigos QR en el chat.',
    contenido_sexual: 'Esta foto no cumple las normas de TuDu y no se envió.',
    ilegible: 'No pudimos revisar la imagen. Prueba con otra.',
  };

  // ---------- Abrir conversación ----------
  // Cliente: desde el perfil del aliado -> { ally_id, service_id? }.
  // Aliado: desde una solicitud del tablón -> { service_request_id }.
  // (No se usa ally_email/user_email en el body: el middleware global los
  // rechaza si no son los propios, y además no deben viajar.)
  app.post('/chats', async (req, res) => {
    const rol = rolDe(req);
    const yo = correoDe(req);
    let fila;

    if (rol === 'user') {
      const { ally_id, service_id } = req.body;
      if (!ally_id) return res.status(400).json({ error: 'Falta el aliado' });
      const { data: aliado } = await supabase.from('allies').select('email, kyc_status').eq('id', ally_id).single();
      if (!aliado || aliado.kyc_status !== 'approved') return res.status(404).json({ error: 'Aliado no disponible' });
      if (aliado.email.toLowerCase() === yo) return res.status(400).json({ error: 'No puedes escribirte a ti mismo' });
      fila = { user_email: yo, ally_email: aliado.email.toLowerCase(), service_request_id: null, service_id: service_id || null };
    } else {
      const { service_request_id } = req.body;
      if (!service_request_id) return res.status(400).json({ error: 'Falta la solicitud' });
      const { data: aliado } = await supabase.from('allies').select('kyc_status').eq('email', yo).single();
      if (!aliado || aliado.kyc_status !== 'approved') {
        return res.status(403).json({ error: 'Cuenta en revisión', code: 'KYC_PENDING' });
      }
      const { data: sol } = await supabase.from('services_in_search').select('user_email, assigned, status').eq('id', service_request_id).single();
      if (!sol || sol.assigned !== 0 || sol.status !== 'EN ESPERA') {
        return res.status(409).json({ error: 'La solicitud ya no está disponible', code: 'NOT_AVAILABLE' });
      }
      fila = { user_email: sol.user_email.toLowerCase(), ally_email: yo, service_request_id, service_id: null };
    }

    let q = supabase.from('conversations').select('id')
      .eq('user_email', fila.user_email).eq('ally_email', fila.ally_email);
    q = fila.service_request_id ? q.eq('service_request_id', fila.service_request_id) : q.is('service_request_id', null);
    q = fila.service_id ? q.eq('service_id', fila.service_id) : q.is('service_id', null);
    const { data: existente } = await q.maybeSingle();
    if (existente) return res.json({ id: existente.id });

    const { data, error } = await supabase.from('conversations').insert([fila]).select('*').single();
    if (error) return res.status(500).json({ error: 'No se pudo abrir el chat' });
    avisar(data, 'chatsChanged');
    res.status(201).json({ id: data.id });
  });

  // ---------- Chat de un servicio ----------
  // Desde el detalle del servicio ("Contactar con el aliado"): la conversación
  // donde se aceptó la propuesta queda ligada a la solicitud.
  app.get('/services-in-search/:id/chat', async (req, res) => {
    const yo = correoDe(req);
    const { data: s } = await supabase.from('services_in_search').select('user_email, ally_email').eq('id', req.params.id).single();
    if (!s || (s.user_email?.toLowerCase() !== yo && s.ally_email?.toLowerCase() !== yo)) {
      return res.status(404).json({ error: 'No encontrado', code: 'NOT_FOUND' });
    }
    const { data: conv } = await supabase.from('conversations').select('id').eq('service_request_id', req.params.id)
      .order('created_at', { ascending: false }).limit(1).maybeSingle();
    if (!conv) return res.status(404).json({ error: 'Este servicio no tiene chat', code: 'NO_CHAT' });
    const otro = rolDe(req) === 'ally' ? s.user_email : s.ally_email;
    const tabla = rolDe(req) === 'ally' ? 'users' : 'allies';
    const { data: p } = await supabase.from(tabla).select('nombre, apellido, avatar_image').eq('email', otro).maybeSingle();
    res.json({ id: conv.id, name: [p?.nombre, p?.apellido].filter(Boolean).join(' ') || 'Aliado', avatar_url: p?.avatar_image || null });
  });

  // ---------- Lista de chats ----------
  app.get('/chats', async (req, res) => {
    const rol = rolDe(req);
    const { data: convs, error } = await supabase.from('conversations').select('*')
      .eq(columnaPropia(rol), correoDe(req)).order('last_message_at', { ascending: false }).limit(100);
    if (error) return res.status(500).json({ error: 'Error obteniendo chats' });
    if (!convs.length) return res.json({ chats: [] });

    const ids = convs.map(c => c.id);
    const otros = [...new Set(convs.map(c => (rol === 'ally' ? c.user_email : c.ally_email)))];
    const [ultimos, personas] = await Promise.all([
      supabase.from('messages').select('conversation_id, body, kind, sender_role, created_at')
        .in('conversation_id', ids).order('created_at', { ascending: false }).limit(500),
      rol === 'ally'
        ? supabase.from('users').select('email, nombre, apellido, avatar_image, avatar_color, avatar_icon').in('email', otros)
        : supabase.from('allies').select('email, nombre, apellido, nombre_comercial, avatar_image').in('email', otros),
    ]);
    const ultimoPor = {};
    for (const m of ultimos.data || []) if (!ultimoPor[m.conversation_id]) ultimoPor[m.conversation_id] = m;
    const personaPor = Object.fromEntries((personas.data || []).map(p => [p.email.toLowerCase(), p]));

    res.json({
      chats: convs.map(c => {
        const p = personaPor[rol === 'ally' ? c.user_email : c.ally_email] || {};
        const leido = rol === 'ally' ? c.ally_last_read_at : c.user_last_read_at;
        const u = ultimoPor[c.id];
        return {
          id: c.id,
          service_request_id: c.service_request_id,
          name: rol === 'ally' ? [p.nombre, p.apellido].filter(Boolean).join(' ') : (p.nombre_comercial || [p.nombre, p.apellido].filter(Boolean).join(' ')),
          avatar_image: p.avatar_image || null,
          avatar_color: p.avatar_color || null,
          avatar_icon: p.avatar_icon || null,
          last_message: u ? (u.kind === 'proposal' ? '💰 Propuesta' : u.kind === 'image' ? '📷 Foto' : u.body) : null,
          last_message_at: c.last_message_at,
          unread: !!(u && u.sender_role !== rol && (!leido || new Date(u.created_at) > new Date(leido))),
        };
      }),
    });
  });

  // ---------- Mensajes de un chat ----------
  app.get('/chats/:id/messages', async (req, res) => {
    const conv = await conversacionPropia(req, res); if (!conv) return;
    const rol = rolDe(req);
    let q = supabase.from('messages').select('*').eq('conversation_id', conv.id)
      .order('created_at', { ascending: false }).limit(50);
    if (req.query.before) q = q.lt('created_at', req.query.before);
    const [{ data: msgs, error }, { data: props }] = await Promise.all([
      q, supabase.from('proposals').select('*').eq('conversation_id', conv.id),
    ]);
    if (error) return res.status(500).json({ error: 'Error obteniendo mensajes' });
    const propPor = Object.fromEntries((props || []).map(p => [p.id, p]));
    const rutas = (msgs || []).filter(m => m.image_path).map(m => m.image_path);
    const urlPor = {};
    if (rutas.length) {
      const { data: firmadas } = await supabase.storage.from('chat').createSignedUrls(rutas, 3600);
      for (const f of firmadas || []) if (f.signedUrl) urlPor[f.path] = f.signedUrl;
    }

    await supabase.from('conversations').update({ [rol === 'ally' ? 'ally_last_read_at' : 'user_last_read_at']: new Date().toISOString() }).eq('id', conv.id);

    const pendiente = (props || []).find(p => p.status === 'pending');
    res.json({
      paused: !!pendiente,
      messages: (msgs || []).reverse().map(m => ({
        id: m.id, kind: m.kind, body: m.body, created_at: m.created_at,
        image_url: m.image_path ? urlPor[m.image_path] || null : null,
        from: m.sender_role === 'system' ? 'system' : (m.sender_role === rol ? 'me' : 'them'),
        proposal: m.proposal_id ? propuestaPara(propPor[m.proposal_id], rol) : null,
      })),
    });
  });

  // ---------- Enviar mensaje ----------
  app.post('/chats/:id/messages', async (req, res) => {
    const conv = await conversacionPropia(req, res); if (!conv) return;
    const rol = rolDe(req);
    const body = String(req.body.body || '').trim();
    if (!body) return res.status(400).json({ error: 'Mensaje vacío' });
    if (body.length > MAX_MENSAJE) return res.status(400).json({ error: 'Mensaje demasiado largo' });

    const { data: pendiente } = await supabase.from('proposals').select('id').eq('conversation_id', conv.id).eq('status', 'pending').maybeSingle();
    if (pendiente) return res.status(409).json({ error: 'Responde la propuesta para seguir conversando', code: 'CHAT_PAUSED' });

    const motivo = detectarContacto(body);
    if (motivo) {
      await registrarIntento(conv, req, body, motivo);
      return res.status(422).json({ error: MOTIVOS[motivo], code: 'CONTACT_BLOCKED', reason: motivo });
    }

    const { data, error } = await supabase.from('messages').insert([{ conversation_id: conv.id, sender_role: rol, kind: 'text', body }]).select('id, created_at').single();
    if (error) return res.status(500).json({ error: 'No se pudo enviar' });
    await supabase.from('conversations').update({ last_message_at: data.created_at }).eq('id', conv.id);
    avisar(conv, 'chatMessage', { id: data.id, from: rolDe(req) });
    res.status(201).json({ id: data.id, created_at: data.created_at });
  });

  // ---------- En línea ----------
  // La otra parte está en línea si tiene algún socket abierto en su sala.
  app.get('/chats/:id/presence', async (req, res) => {
    const conv = await conversacionPropia(req, res); if (!conv) return;
    const otro = rolDe(req) === 'ally' ? conv.user_email : conv.ally_email;
    const sockets = await io.in(`user:${otro}`).fetchSockets();
    res.json({ online: sockets.length > 0 });
  });

  // ---------- Enviar foto ----------
  // Body: { image: base64 (jpeg/png) }. Antes de guardarla se lee su texto y
  // sus QR: con datos de contacto no se envía y queda el intento registrado.
  app.post('/chats/:id/images', async (req, res) => {
    const conv = await conversacionPropia(req, res); if (!conv) return;
    const rol = rolDe(req);
    const b64 = String(req.body.image || '').replace(/^data:image\/\w+;base64,/, '');
    const buffer = Buffer.from(b64, 'base64');
    if (buffer.length < 100) return res.status(400).json({ error: 'Imagen vacía' });
    if (buffer.length > 5 * 1024 * 1024) return res.status(413).json({ error: 'La imagen supera 5 MB' });

    const { data: pendiente } = await supabase.from('proposals').select('id').eq('conversation_id', conv.id).eq('status', 'pending').maybeSingle();
    if (pendiente) return res.status(409).json({ error: 'Responde la propuesta para seguir conversando', code: 'CHAT_PAUSED' });

    let hallazgo;
    try {
      hallazgo = await revisarImagen(buffer);
    } catch (e) {
      // Si no se puede leer, no se arriesga: no se envía.
      console.error('Revisión de imagen:', e.message);
      return res.status(422).json({ error: 'No pudimos revisar la imagen. Prueba con otra.', code: 'IMAGE_UNREADABLE' });
    }
    if (hallazgo) {
      await registrarIntento(conv, req, `[imagen] ${hallazgo.texto}`, hallazgo.motivo);
      return res.status(422).json({ error: MOTIVOS[hallazgo.motivo] || 'La imagen tiene datos de contacto.', code: 'CONTACT_BLOCKED', reason: hallazgo.motivo });
    }

    const jpg = buffer[0] === 0xff && buffer[1] === 0xd8;
    const ruta = `${conv.id}/${crypto.randomUUID()}.${jpg ? 'jpg' : 'png'}`;
    const { error: errSubida } = await supabase.storage.from('chat').upload(ruta, buffer, { contentType: jpg ? 'image/jpeg' : 'image/png' });
    if (errSubida) return res.status(500).json({ error: 'No se pudo guardar la imagen' });

    const { data, error } = await supabase.from('messages').insert([{ conversation_id: conv.id, sender_role: rol, kind: 'image', image_path: ruta }]).select('id, created_at').single();
    if (error) return res.status(500).json({ error: 'No se pudo enviar' });
    await supabase.from('conversations').update({ last_message_at: data.created_at }).eq('id', conv.id);
    avisar(conv, 'chatMessage', { id: data.id, from: rolDe(req) });
    res.status(201).json({ id: data.id });
  });

  // ---------- Propuesta / contraoferta ----------
  // `price` es lo que ve quien propone: neto si es aliado, bruto si es cliente.
  /// El aliado tiene que seguir verificado para negociar: si el admin le
  /// rechazó o suspendió la cuenta después de abrir el chat, ya no puede
  /// proponer ni cerrar un trato (ni que el cliente le acepte uno).
  async function aliadoHabilitado(conv, res) {
    const { data: a } = await supabase.from('allies').select('kyc_status').ilike('email', conv.ally_email).maybeSingle();
    if (a?.kyc_status === 'approved') return true;
    res.status(403).json({ error: 'Este aliado no está disponible en este momento.', code: 'ALLY_NOT_AVAILABLE' });
    return false;
  }

  app.post('/chats/:id/proposals', async (req, res) => {
    const conv = await conversacionPropia(req, res); if (!conv) return;
    if (!await aliadoHabilitado(conv, res)) return;
    const rol = rolDe(req);
    const price = Math.round(Number(req.body.price));
    const days = Math.round(Number(req.body.days));
    const scope = String(req.body.scope || '').trim();
    if (!Number.isFinite(price) || price < MIN_PRECIO || price > MAX_PRECIO) return res.status(400).json({ error: 'Precio no válido' });
    if (!Number.isFinite(days) || days < 1 || days > 365) return res.status(400).json({ error: 'Plazo no válido' });
    if (scope.length < 10 || scope.length > 2000) return res.status(400).json({ error: 'Describe qué incluye (mínimo 10 caracteres)' });

    const motivo = detectarContacto(scope);
    if (motivo) {
      await registrarIntento(conv, req, scope, motivo);
      return res.status(422).json({ error: MOTIVOS[motivo], code: 'CONTACT_BLOCKED', reason: motivo });
    }

    if (conv.service_request_id) {
      const { data: sol } = await supabase.from('services_in_search').select('assigned, status').eq('id', conv.service_request_id).single();
      if (!sol || sol.assigned !== 0) return res.status(409).json({ error: 'La solicitud ya no está disponible', code: 'NOT_AVAILABLE' });
    }

    const { data: pendiente } = await supabase.from('proposals').select('id, created_by_role').eq('conversation_id', conv.id).eq('status', 'pending').maybeSingle();
    if (pendiente && pendiente.created_by_role === rol) {
      return res.status(409).json({ error: 'Ya enviaste una propuesta; espera la respuesta', code: 'PROPOSAL_PENDING' });
    }
    // Contraoferta: la pendiente de la otra parte queda reemplazada.
    if (pendiente) {
      await supabase.from('proposals').update({ status: 'countered', responded_at: new Date().toISOString() }).eq('id', pendiente.id);
    }

    const c = rol === 'ally' ? brutoDesdeNeto(price) : netoDesdeBruto(price);
    const { data: prop, error } = await supabase.from('proposals').insert([{
      conversation_id: conv.id, created_by_role: rol, price_gross: c.bruto, price_net: c.neto,
      commission: c.comision, commission_pct: c.pct, days, scope,
    }]).select('*').single();
    if (error) return res.status(500).json({ error: 'No se pudo enviar la propuesta' });

    const { data: msg } = await supabase.from('messages').insert([{ conversation_id: conv.id, sender_role: rol, kind: 'proposal', proposal_id: prop.id }]).select('created_at').single();
    await supabase.from('conversations').update({ last_message_at: msg?.created_at || new Date().toISOString() }).eq('id', conv.id);
    avisar(conv, 'chatMessage', { proposal_id: prop.id, from: rolDe(req) });
    res.status(201).json({ proposal: propuestaPara(prop, rol) });
  });

  // ---------- Aceptar o rechazar ----------
  app.post('/chats/:id/proposals/:pid/respond', async (req, res) => {
    const conv = await conversacionPropia(req, res); if (!conv) return;
    const rol = rolDe(req);
    const { action } = req.body;
    if (!['accept', 'reject'].includes(action)) return res.status(400).json({ error: 'Acción no válida' });
    if (action === 'accept' && !await aliadoHabilitado(conv, res)) return;

    const { data: prop } = await supabase.from('proposals').select('*').eq('id', req.params.pid).eq('conversation_id', conv.id).single();
    if (!prop || prop.status !== 'pending') return res.status(409).json({ error: 'La propuesta ya no está vigente', code: 'NOT_PENDING' });
    if (prop.created_by_role === rol) return res.status(403).json({ error: 'No puedes responder tu propia propuesta', code: 'FORBIDDEN' });

    // Primero se marca, condicionado a que siga pendiente: si llegan dos
    // respuestas a la vez, solo una gana.
    const nuevo = action === 'accept' ? 'accepted' : 'rejected';
    const { data: marcadas } = await supabase.from('proposals').update({ status: nuevo, responded_at: new Date().toISOString() })
      .eq('id', prop.id).eq('status', 'pending').select('id');
    if (!marcadas?.length) return res.status(409).json({ error: 'La propuesta ya no está vigente', code: 'NOT_PENDING' });

    let requestId = conv.service_request_id;
    if (action === 'accept') {
      const vence = new Date(Date.now() + prop.days * 86400000).toISOString();
      const acuerdo = {
        price_gross: prop.price_gross, price_net: prop.price_net, commission: prop.commission,
        commission_pct: prop.commission_pct, due_at: vence, status: 'PENDIENTE DE PAGO',
        assigned: 1, ally_email: conv.ally_email,
      };
      if (requestId) {
        // Solo si nadie más la tomó mientras negociaban.
        const { data: tomadas } = await supabase.from('services_in_search').update(acuerdo)
          .eq('id', requestId).eq('assigned', 0).select('id');
        if (!tomadas?.length) {
          await supabase.from('proposals').update({ status: 'rejected' }).eq('id', prop.id);
          return res.status(409).json({ error: 'Otro aliado ya tomó esta solicitud', code: 'ALREADY_TAKEN' });
        }
      } else {
        // Desde el catálogo no había solicitud: se crea ya acordada.
        const { data: serv } = conv.service_id
          ? await supabase.from('services').select('name').eq('id', conv.service_id).single()
          : { data: null };
        const { data: nueva, error } = await supabase.from('services_in_search').insert([{
          user_email: conv.user_email, title: serv?.name || 'Servicio acordado por chat', description: prop.scope, ...acuerdo,
        }]).select('id').single();
        if (error) return res.status(500).json({ error: 'No se pudo crear el servicio' });
        requestId = nueva.id;
        await supabase.from('conversations').update({ service_request_id: requestId }).eq('id', conv.id);
      }
      io.to('aliados').emit('serviceRequestsChanged', { id: requestId });
    }

    await supabase.from('messages').insert([{
      conversation_id: conv.id, sender_role: 'system', kind: 'system',
      body: action === 'accept' ? 'Propuesta aceptada. Falta el pago para empezar.' : 'Propuesta rechazada.',
    }]);
    await supabase.from('conversations').update({ last_message_at: new Date().toISOString() }).eq('id', conv.id);
    avisar(conv, 'chatMessage', { proposal_id: prop.id, status: nuevo, from: rolDe(req) });
    res.json({ status: nuevo, service_request_id: requestId });
  });

  // ---------- Admin: intentos de compartir contacto ----------
  app.get('/api/admin/contact-violations', async (req, res) => {
    const { data, error } = await supabase.from('contact_violations').select('*')
      .order('created_at', { ascending: false }).limit(200);
    if (error) return res.status(500).json({ error: 'Error obteniendo registros' });
    res.json({ violations: data || [] });
  });

  app.put('/api/admin/contact-violations/:id/reviewed', async (req, res) => {
    const { error } = await supabase.from('contact_violations').update({ reviewed: true }).eq('id', req.params.id);
    if (error) return res.status(500).json({ error: 'Error actualizando' });
    res.json({ ok: true });
  });
};
