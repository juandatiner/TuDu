// Directorio del admin: usuarios y aliados con búsqueda y un resumen por
// cuenta (servicios, pagos, reseñas, intentos de contacto bloqueados).

module.exports = function registrarDirectorio(app, { supabase }) {
  const soloAdmin = (req, res) => {
    if (req.auth?.role === 'admin') return true;
    res.status(403).json({ error: 'Solo admin' });
    return false;
  };
  const filtro = (q) => String(q || '').replace(/[%,()]/g, '').trim();

  app.get('/api/admin/directory', async (req, res) => {
    if (!soloAdmin(req, res)) return;
    const tipo = req.query.type === 'allies' ? 'allies' : 'users';
    const q = filtro(req.query.q);
    let consulta = supabase.from(tipo)
      .select(tipo === 'allies' ? 'id, email, nombre, apellido, avatar_image, kyc_status, created_at' : 'id, email, nombre, apellido, avatar_image, created_at')
      .order('created_at', { ascending: false }).limit(100);
    if (q) consulta = consulta.or(`email.ilike.%${q}%,nombre.ilike.%${q}%,apellido.ilike.%${q}%`);
    const { data, error } = await consulta;
    if (error) return res.status(500).json({ error: 'Error obteniendo cuentas' });
    res.json({ accounts: data || [] });
  });

  app.get('/api/admin/directory/:email', async (req, res) => {
    if (!soloAdmin(req, res)) return;
    const email = String(req.params.email).toLowerCase();
    const aliado = req.query.type === 'allies';
    const col = aliado ? 'ally_email' : 'user_email';
    const [{ data: servicios }, { data: resenas }, { data: intentos }, { data: pagos }] = await Promise.all([
      supabase.from('services_in_search').select('id, title, status, price_gross, price_net, created_at').eq(col, email).order('created_at', { ascending: false }).limit(50),
      supabase.from('reviews').select('stars').eq(aliado ? 'ally_email' : 'user_email', email),
      supabase.from('contact_violations').select('id').eq('sender_email', email),
      aliado ? supabase.from('payouts').select('amount, status').eq('ally_email', email) : { data: [] },
    ]);
    const porEstado = {};
    for (const s of servicios || []) porEstado[s.status] = (porEstado[s.status] || 0) + 1;
    const r = resenas || [];
    res.json({
      services: servicios || [],
      by_status: porEstado,
      rating: r.length ? Math.round((r.reduce((a, x) => a + x.stars, 0) / r.length) * 10) / 10 : null,
      reviews_count: r.length,
      contact_attempts: (intentos || []).length,
      payouts_pending: (pagos || []).filter(p => p.status === 'pending').reduce((a, p) => a + Number(p.amount), 0),
      payouts_paid: (pagos || []).filter(p => p.status === 'paid').reduce((a, p) => a + Number(p.amount), 0),
    });
  });
};
