// Soporte: cada cliente o aliado tiene un hilo con el equipo de tudu; el
// admin responde desde su panel. Aquí sí se pueden compartir datos (es tudu),
// así que no pasa por el filtro de contacto.

module.exports = function registrarSoporte(app, { supabase, io }) {
  const rolDe = (req) => (req.auth?.role === 'ally' ? 'ally' : 'user');
  const texto = (v) => String(v || '').trim().slice(0, 2000);

  app.get('/support/messages', async (req, res) => {
    const email = String(req.auth.email).toLowerCase();
    const { data, error } = await supabase.from('support_messages')
      .select('id, from_admin, body, created_at').eq('owner_email', email).order('created_at').limit(300);
    if (error) return res.status(500).json({ error: 'Error obteniendo mensajes' });
    res.json({ messages: data || [] });
  });

  app.post('/support/messages', async (req, res) => {
    const body = texto(req.body.body);
    if (!body) return res.status(400).json({ error: 'Escribe un mensaje' });
    const email = String(req.auth.email).toLowerCase();
    const { error } = await supabase.from('support_messages').insert([{ owner_email: email, owner_role: rolDe(req), body }]);
    if (error) return res.status(500).json({ error: 'No se pudo enviar' });
    io.to('admins').emit('supportChanged', {});
    res.status(201).json({ ok: true });
  });

  // Admin: hilos con el último mensaje y cuántos sin leer.
  app.get('/api/admin/support', async (req, res) => {
    if (req.auth?.role !== 'admin') return res.status(403).json({ error: 'Solo admin' });
    const { data, error } = await supabase.from('support_messages')
      .select('owner_email, owner_role, from_admin, body, read_by_admin, created_at').order('created_at', { ascending: false }).limit(2000);
    if (error) return res.status(500).json({ error: 'Error obteniendo soporte' });
    const hilos = new Map();
    for (const m of data || []) {
      const h = hilos.get(m.owner_email) || { email: m.owner_email, role: m.owner_role, last_message: m.body, last_at: m.created_at, unread: 0 };
      if (!m.from_admin && !m.read_by_admin) h.unread++;
      hilos.set(m.owner_email, h);
    }
    res.json({ threads: [...hilos.values()] });
  });

  app.get('/api/admin/support/:email', async (req, res) => {
    if (req.auth?.role !== 'admin') return res.status(403).json({ error: 'Solo admin' });
    const email = String(req.params.email).toLowerCase();
    const { data } = await supabase.from('support_messages').select('id, from_admin, body, created_at').eq('owner_email', email).order('created_at');
    await supabase.from('support_messages').update({ read_by_admin: true }).eq('owner_email', email).eq('read_by_admin', false);
    res.json({ messages: data || [] });
  });

  app.post('/api/admin/support/:email', async (req, res) => {
    if (req.auth?.role !== 'admin') return res.status(403).json({ error: 'Solo admin' });
    const body = texto(req.body.body);
    if (!body) return res.status(400).json({ error: 'Escribe un mensaje' });
    const email = String(req.params.email).toLowerCase();
    const { data: previo } = await supabase.from('support_messages').select('owner_role').eq('owner_email', email).limit(1).maybeSingle();
    if (!previo) return res.status(404).json({ error: 'Sin hilo de soporte' });
    const { error } = await supabase.from('support_messages')
      .insert([{ owner_email: email, owner_role: previo.owner_role, from_admin: true, body, read_by_admin: true }]);
    if (error) return res.status(500).json({ error: 'No se pudo enviar' });
    io.to(`user:${email}`).emit('supportMessage', {});
    res.status(201).json({ ok: true });
  });
};
