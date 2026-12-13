// Calificaciones de clientes a aliados. Solo quien pagó y liberó un servicio
// puede calificarlo, una vez. El comentario pasa por el filtro de contacto:
// una reseña pública no puede llevar el teléfono del aliado.

const { detectarContacto } = require('./contacto');

module.exports = function registrarResenas(app, { supabase, requireOwnRow }) {
  // Nombre corto del autor: "Ana G.". Nunca el correo.
  const autor = (u) => [u?.nombre, u?.apellido ? `${u.apellido[0]}.` : null].filter(Boolean).join(' ') || 'Cliente';

  app.post('/services-in-search/:id/review', requireOwnRow('services_in_search'), async (req, res) => {
    const stars = Math.round(Number(req.body.stars));
    if (!(stars >= 1 && stars <= 5)) return res.status(400).json({ error: 'Califica de 1 a 5 estrellas' });
    const comment = String(req.body.comment || '').trim().slice(0, 1000) || null;
    if (comment && detectarContacto(comment)) {
      return res.status(422).json({ error: 'La reseña no puede llevar datos de contacto', code: 'CONTACT_BLOCKED' });
    }
    const { data: s } = await supabase.from('services_in_search').select('id, status, user_email, ally_email').eq('id', req.params.id).single();
    if (!s || s.status !== 'FINALIZADO' || !s.ally_email) {
      return res.status(409).json({ error: 'Solo se califica un servicio finalizado', code: 'NOT_FINISHED' });
    }
    const bool = (v) => (v === true || v === false ? v : null);
    const { error } = await supabase.from('reviews').insert([{
      service_request_id: s.id, user_email: s.user_email, ally_email: s.ally_email, stars, comment,
      on_time: bool(req.body.on_time), professional: bool(req.body.professional), met_expectations: bool(req.body.met_expectations),
    }]);
    if (error?.code === '23505') return res.status(409).json({ error: 'Ya calificaste este servicio', code: 'ALREADY_REVIEWED' });
    if (error) return res.status(500).json({ error: 'No se pudo guardar la calificación' });
    res.status(201).json({ ok: true });
  });

  // Ids de los servicios del cliente que ya calificó (para ocultar el botón).
  app.get('/my-reviews', async (req, res) => {
    const { data } = await supabase.from('reviews').select('service_request_id').eq('user_email', String(req.auth.email).toLowerCase());
    res.json({ reviewed: (data || []).map(r => r.service_request_id) });
  });

  // Público: reseñas de un aliado. order = recent | best | worst.
  app.get('/allies/:allyId/reviews', async (req, res) => {
    const { data: aliado } = await supabase.from('allies').select('email').eq('id', req.params.allyId).single();
    if (!aliado) return res.status(404).json({ error: 'Aliado no encontrado' });
    let q = supabase.from('reviews').select('stars, comment, created_at, user_email').eq('ally_email', aliado.email);
    q = req.query.order === 'best' ? q.order('stars', { ascending: false }).order('created_at', { ascending: false })
      : req.query.order === 'worst' ? q.order('stars', { ascending: true }).order('created_at', { ascending: false })
      : q.order('created_at', { ascending: false });
    const { data, error } = await q.limit(50);
    if (error) return res.status(500).json({ error: 'Error obteniendo reseñas' });
    const correos = [...new Set((data || []).map(r => r.user_email))];
    const { data: usuarios } = correos.length
      ? await supabase.from('users').select('email, nombre, apellido').in('email', correos)
      : { data: [] };
    const por = Object.fromEntries((usuarios || []).map(u => [u.email, u]));
    const { data: todas } = await supabase.from('reviews').select('stars').eq('ally_email', aliado.email);
    const n = (todas || []).length;
    res.json({
      average: n ? Math.round((todas.reduce((a, r) => a + r.stars, 0) / n) * 10) / 10 : null,
      count: n,
      reviews: (data || []).map(r => ({ stars: r.stars, comment: r.comment, created_at: r.created_at, author: autor(por[r.user_email]) })),
    });
  });

  // Aliado: su calificación, reseñas recientes y lo que tudu le pagó o le
  // debe (solo netos: nunca lo que pagó el cliente).
  app.get('/ally-summary', async (req, res) => {
    if (req.auth?.role !== 'ally') return res.status(403).json({ error: 'Solo aliados' });
    const email = String(req.auth.email).toLowerCase();
    const [{ data: rs }, { data: pagos }] = await Promise.all([
      supabase.from('reviews').select('stars, comment, created_at, user_email').eq('ally_email', email).order('created_at', { ascending: false }),
      supabase.from('payouts').select('amount, status, paid_at, created_at, service_request_id').eq('ally_email', email).order('created_at', { ascending: false }),
    ]);
    const lista = rs || [];
    const correos = [...new Set(lista.slice(0, 20).map(r => r.user_email))];
    const { data: usuarios } = correos.length ? await supabase.from('users').select('email, nombre, apellido').in('email', correos) : { data: [] };
    const por = Object.fromEntries((usuarios || []).map(u => [u.email, u]));
    const suma = (st) => (pagos || []).filter(p => p.status === st).reduce((a, p) => a + Number(p.amount || 0), 0);
    res.json({
      rating: lista.length ? Math.round((lista.reduce((a, r) => a + r.stars, 0) / lista.length) * 10) / 10 : null,
      reviews_count: lista.length,
      reviews: lista.slice(0, 20).map(r => ({ stars: r.stars, comment: r.comment, created_at: r.created_at, author: autor(por[r.user_email]) })),
      earnings: {
        pending: suma('pending'),
        paid: suma('paid'),
        // Generado este mes (pagado o por pagar), para la tarjeta de inicio.
        month: (pagos || []).filter((p) => {
          const f = new Date(p.created_at), hoy = new Date();
          return f.getFullYear() === hoy.getFullYear() && f.getMonth() === hoy.getMonth();
        }).reduce((a, p) => a + Number(p.amount || 0), 0),
      },
      payouts: (pagos || []).slice(0, 30),
    });
  });
};
