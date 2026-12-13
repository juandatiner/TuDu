// Dirección donde se presta el servicio (ver migración 20261212210000).
//
// Reglas:
// * El cliente la fija antes de pagar, con una de SUS direcciones guardadas o
//   marcando que el servicio es virtual. Se guarda una copia del texto.
// * Pagar exige haberla fijado (pagos.js llama a `direccionLista`).
// * El aliado asignado la ve solo con el servicio pagado y en curso. Antes del
//   pago no (evita que se lleve la dirección y cierre el trato por fuera) y
//   cuando el servicio termina tampoco.

const VISIBLE_PARA_ALIADO = ['EN PROCESO', 'TERMINADO', 'EN DISPUTA'];

function textoDireccion(a) {
  const via = [a.type_via, a.number_principal].filter(Boolean).join(' ');
  const numero = [a.number_secondary, a.number_final].filter(Boolean).join(' - ');
  const linea = numero ? `${via} # ${numero}` : via;
  return [linea, a.cities?.name, a.departments?.name].filter(Boolean).join(', ');
}

/// True si el servicio ya tiene dónde prestarse (dirección o virtual).
function direccionLista(s) {
  return !!(s && (s.address_virtual || s.service_address));
}

module.exports = function registrarDireccionServicio(app, { supabase, requireOwnRow }) {
  // Body: { address_id } o { virtual: true }
  app.put('/services-in-search/:id/address', requireOwnRow('services_in_search'), async (req, res) => {
    const email = String(req.auth?.email || '').toLowerCase();
    const { data: s } = await supabase.from('services_in_search')
      .select('id, user_email, status').eq('id', req.params.id).maybeSingle();
    if (!s || s.user_email.toLowerCase() !== email) return res.status(404).json({ error: 'Servicio no encontrado' });
    // Solo antes de pagar: después, cambiar la dirección sería cambiar el trato.
    if (s.status !== 'PENDIENTE DE PAGO') {
      return res.status(409).json({ error: 'La dirección solo se puede elegir antes de pagar.', code: 'ADDRESS_LOCKED' });
    }

    if (req.body?.virtual === true) {
      await supabase.from('services_in_search').update({
        address_virtual: true, service_address: null, service_address_note: null, service_city_id: null,
        address_set_at: new Date().toISOString(),
      }).eq('id', s.id).eq('status', 'PENDIENTE DE PAGO');
      return res.json({ virtual: true });
    }

    const id = Number(req.body?.address_id);
    if (!Number.isInteger(id)) return res.status(400).json({ error: 'Elige una dirección' });
    // La dirección tiene que ser del mismo cliente: nadie puede mandar al
    // aliado a la dirección de otra persona.
    const { data: dir } = await supabase.from('user_addresses')
      .select('*, departments ( name ), cities ( name )').eq('id', id).ilike('user_email', email).maybeSingle();
    if (!dir) return res.status(404).json({ error: 'Dirección no encontrada' });

    const texto = textoDireccion(dir);
    await supabase.from('services_in_search').update({
      address_virtual: false,
      service_address: texto,
      service_address_note: dir.additional_info || null,
      service_city_id: dir.city_id || null,
      address_set_at: new Date().toISOString(),
    }).eq('id', s.id).eq('status', 'PENDIENTE DE PAGO');
    res.json({ virtual: false, address: texto, note: dir.additional_info || null });
  });

  app.get('/services-in-search/:id/address', async (req, res) => {
    const email = String(req.auth?.email || '').toLowerCase();
    const rol = req.auth?.role;
    const { data: s } = await supabase.from('services_in_search')
      .select('id, user_email, ally_email, status, address_virtual, service_address, service_address_note')
      .eq('id', req.params.id).maybeSingle();
    if (!s) return res.status(404).json({ error: 'Servicio no encontrado' });

    const esCliente = s.user_email?.toLowerCase() === email;
    const esAliado = rol === 'ally' && s.ally_email?.toLowerCase() === email;
    if (!esCliente && !esAliado && rol !== 'admin') return res.status(404).json({ error: 'Servicio no encontrado' });
    if (esAliado && !VISIBLE_PARA_ALIADO.includes(s.status)) {
      return res.status(403).json({ error: 'La dirección se comparte cuando el servicio está pagado.', code: 'ADDRESS_HIDDEN' });
    }
    res.json({ virtual: s.address_virtual, address: s.service_address, note: s.service_address_note });
  });
};

module.exports.direccionLista = direccionLista;
