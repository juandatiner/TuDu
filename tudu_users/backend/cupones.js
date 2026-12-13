// Cupones de descuento. Reglas:
// - Un cupón se usa una sola vez por cliente.
// - El descuento sale de la comisión de tudu: nunca supera la comisión del
//   servicio, así el aliado recibe siempre su neto completo.
// - Se valida en el servidor en cada pago; el cliente solo manda el código.
// - El uso se cuenta cuando el pago queda aprobado (marcarPagado).

const { netoDesdeBruto } = require('./comision');

async function calcularCupon(supabase, codigo, s) {
  const code = String(codigo || '').trim().toUpperCase();
  if (!code) return { cupon: null, descuento: 0 };
  const falla = (msg, codeErr) => { const e = new Error(msg); e.code = codeErr; throw e; };
  const { data: c } = await supabase.from('coupons').select('*').eq('code', code).maybeSingle();
  if (!c || !c.active) falla('Este cupón no existe', 'COUPON_INVALID');
  if (c.expires_at && new Date(c.expires_at) < new Date()) falla('Este cupón ya venció', 'COUPON_EXPIRED');
  if (c.max_uses && c.uses >= c.max_uses) falla('Este cupón ya se agotó', 'COUPON_EXHAUSTED');
  if (s.price_gross < c.min_amount) falla(`Este cupón aplica para servicios desde $${c.min_amount.toLocaleString('es-CO')}`, 'COUPON_MIN');
  const { data: usado } = await supabase.from('coupon_redemptions').select('id')
    .eq('coupon_id', c.id).eq('user_email', s.user_email).maybeSingle();
  if (usado) falla('Ya usaste este cupón', 'COUPON_USED');
  if (c.first_service_only) {
    const { count } = await supabase.from('services_in_search').select('id', { count: 'exact', head: true })
      .eq('user_email', s.user_email).not('paid_at', 'is', null);
    if (count > 0) falla('Este cupón es solo para tu primer servicio', 'COUPON_FIRST_ONLY');
  }
  let descuento = c.kind === 'percent' ? Math.round(s.price_gross * c.value / 100) : c.value;
  if (c.max_discount) descuento = Math.min(descuento, c.max_discount);
  const comision = s.price_net ? s.price_gross - s.price_net : netoDesdeBruto(s.price_gross).comision;
  descuento = Math.max(0, Math.min(descuento, comision));
  descuento = Math.floor(descuento / 100) * 100;
  return { cupon: c, descuento };
}

// Deja el cupón elegido en el servicio antes de crear la orden de pago.
async function aplicarCupon(supabase, req, res, s) {
  try {
    const { cupon, descuento } = await calcularCupon(supabase, req.body.coupon_code, s);
    await supabase.from('services_in_search').update({ coupon_id: cupon?.id || null, discount: descuento }).eq('id', s.id);
    return { cupon, descuento };
  } catch (e) {
    if (!e.code?.startsWith('COUPON_')) throw e;
    res.status(422).json({ error: e.message, code: e.code });
    return null;
  }
}

async function registrarUso(supabase, s) {
  if (!s.coupon_id || !s.discount) return;
  const { error } = await supabase.from('coupon_redemptions').insert([{
    coupon_id: s.coupon_id, user_email: s.user_email, service_request_id: s.id, discount: s.discount,
  }]);
  if (error) return; // ya registrado (reintento del webhook)
  const { data: c } = await supabase.from('coupons').select('uses').eq('id', s.coupon_id).single();
  if (c) await supabase.from('coupons').update({ uses: c.uses + 1 }).eq('id', s.coupon_id);
}

module.exports = function registrarCupones(app, { supabase, requireOwnRow }) {
  // El cliente prueba un código en el checkout.
  app.get('/services-in-search/:id/coupon', requireOwnRow('services_in_search'), async (req, res) => {
    const { data: s } = await supabase.from('services_in_search').select('*').eq('id', req.params.id).single();
    if (!s || s.status !== 'PENDIENTE DE PAGO' || !s.price_gross) return res.status(409).json({ error: 'Este servicio no está pendiente de pago', code: 'NOT_PAYABLE' });
    try {
      const { cupon, descuento } = await calcularCupon(supabase, req.query.code, s);
      if (!cupon) return res.status(400).json({ error: 'Escribe un cupón' });
      res.json({ code: cupon.code, discount: descuento });
    } catch (e) {
      if (!e.code?.startsWith('COUPON_')) throw e;
      res.status(422).json({ error: e.message, code: e.code });
    }
  });

  // ---------- Admin ----------
  const soloAdmin = (req, res) => {
    if (req.auth?.role === 'admin') return true;
    res.status(403).json({ error: 'Solo admin', code: 'FORBIDDEN' }); return false;
  };
  app.get('/api/admin/coupons', async (req, res) => {
    if (!soloAdmin(req, res)) return;
    const { data, error } = await supabase.from('coupons').select('*').order('created_at', { ascending: false });
    if (error) return res.status(500).json({ error: error.message });
    res.json(data);
  });
  app.post('/api/admin/coupons', async (req, res) => {
    if (!soloAdmin(req, res)) return;
    const b = req.body || {};
    const code = String(b.code || '').trim().toUpperCase();
    if (!/^[A-Z0-9_-]{3,20}$/.test(code)) return res.status(422).json({ error: 'El código debe tener de 3 a 20 letras o números' });
    if (!['percent', 'fixed'].includes(b.kind)) return res.status(422).json({ error: 'Tipo inválido' });
    const value = Math.round(Number(b.value));
    if (!(value > 0) || (b.kind === 'percent' && value > 100)) return res.status(422).json({ error: 'Valor inválido' });
    const entero = (v) => (v === null || v === undefined || v === '' ? null : Math.max(0, Math.round(Number(v))) || null);
    const { data, error } = await supabase.from('coupons').insert([{
      code, kind: b.kind, value,
      max_discount: entero(b.max_discount), min_amount: entero(b.min_amount) || 0, max_uses: entero(b.max_uses),
      first_service_only: !!b.first_service_only,
      expires_at: b.expires_at || null,
    }]).select('*').single();
    if (error) return res.status(error.code === '23505' ? 409 : 500).json({ error: error.code === '23505' ? 'Ese código ya existe' : error.message });
    res.status(201).json(data);
  });
  app.put('/api/admin/coupons/:id', async (req, res) => {
    if (!soloAdmin(req, res)) return;
    const { data, error } = await supabase.from('coupons').update({ active: !!req.body.active })
      .eq('id', req.params.id).select('*').single();
    if (error) return res.status(404).json({ error: 'No existe' });
    res.json(data);
  });
};

module.exports.aplicarCupon = aplicarCupon;
module.exports.registrarUso = registrarUso;
module.exports.calcularCupon = calcularCupon;
