// Entrega del trabajo: el aliado asignado manda nota + fotos y el servicio
// pasa de EN PROCESO a TERMINADO. El cliente las ve en el detalle antes de
// liberar el pago. Vive en este backend (no en el de aliados) porque aquí
// están el OCR de imágenes y el Socket.io de negocio.

const crypto = require('crypto');
const { detectarContacto } = require('./contacto');
const { revisarImagen } = require('./imagen_contacto');

const MAX_FOTOS = 6;

module.exports = function registrarEntregas(app, { supabase, io }) {
  app.post('/deliveries/:id', async (req, res) => {
    const email = String(req.auth?.email || '').toLowerCase();
    const nota = String(req.body.note || '').trim().slice(0, 1000) || null;
    const fotos = Array.isArray(req.body.images) ? req.body.images.slice(0, MAX_FOTOS) : [];
    if (nota && detectarContacto(nota)) {
      return res.status(422).json({ error: 'La nota no puede llevar datos de contacto', code: 'CONTACT_BLOCKED' });
    }
    const { data: s } = await supabase.from('services_in_search').select('id, status, user_email, ally_email').eq('id', req.params.id).single();
    if (!s || s.ally_email !== email || s.status !== 'EN PROCESO') {
      return res.status(404).json({ error: 'No es un trabajo tuyo o aún no está pagado', code: 'NOT_YOURS' });
    }

    const buffers = fotos.map(b => Buffer.from(String(b).replace(/^data:image\/\w+;base64,/, ''), 'base64'));
    if (buffers.some(b => b.length < 100 || b.length > 5 * 1024 * 1024)) {
      return res.status(400).json({ error: 'Cada foto debe pesar menos de 5 MB' });
    }
    for (const b of buffers) {
      let h;
      try { h = await revisarImagen(b); } catch { h = { motivo: 'ilegible' }; }
      if (h?.motivo === 'contenido_sexual') {
        return res.status(422).json({ error: 'Una foto no cumple las normas de TuDu. Quítala para entregar.', code: 'PHOTO_REJECTED' });
      }
      if (h) return res.status(422).json({ error: 'Una foto tiene datos de contacto o no se pudo revisar', code: 'CONTACT_BLOCKED' });
    }

    const rutas = [];
    for (const b of buffers) {
      const jpg = b[0] === 0xff && b[1] === 0xd8;
      const ruta = `${s.id}/${crypto.randomUUID()}.${jpg ? 'jpg' : 'png'}`;
      const { error } = await supabase.storage.from('entregas').upload(ruta, b, { contentType: jpg ? 'image/jpeg' : 'image/png' });
      if (error) return res.status(500).json({ error: 'No se pudieron guardar las fotos' });
      rutas.push(ruta);
    }

    const { data: hecho, error } = await supabase.from('services_in_search')
      .update({ status: 'TERMINADO', delivered_at: new Date().toISOString(), delivery_note: nota, delivery_files: rutas })
      .eq('id', s.id).eq('status', 'EN PROCESO').select('id');
    if (error || !hecho?.length) return res.status(409).json({ error: 'El servicio cambió de estado' });
    io.to(`user:${s.user_email}`).emit('serviceUpdated', { id: s.id, status: 'TERMINADO' });
    res.json({ ok: true });
  });

  // Cliente dueño, aliado asignado o admin.
  app.get('/deliveries/:id', async (req, res) => {
    const email = String(req.auth?.email || '').toLowerCase();
    const { data: s } = await supabase.from('services_in_search')
      .select('user_email, ally_email, delivery_note, delivery_files, delivered_at').eq('id', req.params.id).single();
    if (!s || (req.auth?.role !== 'admin' && s.user_email !== email && s.ally_email !== email)) {
      return res.status(404).json({ error: 'No encontrado' });
    }
    let urls = [];
    if (s.delivery_files?.length) {
      const { data } = await supabase.storage.from('entregas').createSignedUrls(s.delivery_files, 3600);
      urls = (data || []).map(f => f.signedUrl).filter(Boolean);
    }
    res.json({ note: s.delivery_note, images: urls, delivered_at: s.delivered_at });
  });
};
