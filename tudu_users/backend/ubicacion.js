// Zona de trabajo del aliado. Es un dato operativo (no texto público del
// perfil), así que se guarda directo, sin revisión del admin. El barrio pasa
// por el filtro de contacto: no puede ser una dirección.

const { detectarContacto } = require('./contacto');

module.exports = function registrarUbicacion(app, { supabase }) {
  app.get('/ally-location', async (req, res) => {
    if (req.auth?.role !== 'ally') return res.status(403).json({ error: 'Solo aliados' });
    const { data } = await supabase.from('allies').select('department_id, city_id, neighborhood')
      .eq('email', String(req.auth.email).toLowerCase()).maybeSingle();
    res.json(data || {});
  });

  app.put('/ally-location', async (req, res) => {
    if (req.auth?.role !== 'ally') return res.status(403).json({ error: 'Solo aliados' });
    const city_id = Number(req.body.city_id);
    if (!city_id) return res.status(400).json({ error: 'Elige tu ciudad' });
    const { data: ciudad } = await supabase.from('cities').select('id, department_id').eq('id', city_id).maybeSingle();
    if (!ciudad) return res.status(400).json({ error: 'Ciudad no válida' });
    const barrio = String(req.body.neighborhood || '').trim().slice(0, 60) || null;
    if (barrio && (detectarContacto(barrio) || /\d/.test(barrio))) {
      return res.status(422).json({ error: 'Escribe solo el nombre del barrio o localidad, sin dirección', code: 'CONTACT_BLOCKED' });
    }
    const { error } = await supabase.from('allies')
      .update({ department_id: ciudad.department_id, city_id, neighborhood: barrio })
      .eq('email', String(req.auth.email).toLowerCase());
    if (error) return res.status(500).json({ error: 'No se pudo guardar' });
    res.json({ ok: true });
  });

  // Ciudad por defecto del cliente para filtrar: la de su primera dirección.
  app.get('/my-city', async (req, res) => {
    const { data } = await supabase.from('user_addresses').select('city_id, cities(name)')
      .eq('user_email', String(req.auth.email).toLowerCase()).order('created_at').limit(1).maybeSingle();
    res.json({ city_id: data?.city_id || null, city_name: data?.cities?.name || null });
  });
};
