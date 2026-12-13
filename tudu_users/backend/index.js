const express = require('express');
const cors = require('cors');
const path = require('path');
require('dotenv').config();
require('./prod_check')(['MP_ACCESS_TOKEN', 'MP_PUBLIC_KEY', 'MP_WEBHOOK_SECRET', 'PUBLIC_BASE_URL', 'TWILIO_ACCOUNT_SID', 'TWILIO_AUTH_TOKEN', 'TWILIO_FROM']);
const http = require('http');
const { Server } = require('socket.io');
const { createClient } = require('@supabase/supabase-js');
const compression = require('compression'); // Compresión Zlib para B64
const { corsOptions, corsSocket, avisarConfiguracion } = require('./cors_config');
const { subirImagen, urlFirmada } = require('./storage');
const { correoDeFacebook } = require('./facebook_auth');
const { revisarImagen } = require('./imagen_contacto');
const { detectarContacto } = require('./contacto');
const { precargar: precargarModeracion } = require('./moderacion_imagen');

const app = express();
const PORT = process.env.PORT || 3000;
precargarModeracion();
const server = http.createServer(app);

app.use(compression()); // Comprime los inmensos JSON con Base64 hasta un 80% antes de enviarlos por red
app.use(cors(corsOptions));
app.use(express.json({ limit: '50mb' }));
app.use(express.urlencoded({ limit: '50mb', extended: true }));
app.use('/uploads', express.static(path.join(__dirname, 'uploads')));

const { signSession, requireAuth, createRefreshHandler, authenticateSocket } = require('./auth');
const { limiteEnvioOtp, limiteVerificacionOtp } = require('./rate_limit');
const { smsConfigurado, emitirCodigo, comprobarCodigo } = require('./sms_otp');

// Código maestro de desarrollo. Solo sirve con DEV_MODE=true.
const OTP_DEV = process.env.DEV_OTP || '123456';

// Rutas que se pueden llamar SIN token, porque son justo las que sirven para
// obtenerlo o son catálogos públicos sin datos personales.
const RUTAS_PUBLICAS = [
  '/send-otp',
  '/verify-otp',
  '/check-user',
  '/departments',
  '/cities',
  '/countries',
  '/services',
  '/search-services',
  '/categories',
  '/category-offers',
  '/device-session/check',
  '/auth/refresh',
  '/payments/config',
  '/mp/webhook',
  '/payments/return',
  '/auth/social'
];

function esRutaPublica(path) {
  return RUTAS_PUBLICAS.some(r => path === r || path.startsWith(r + '/'));
}

// Campos por los que un endpoint identifica al dueño de los datos.
const CAMPOS_DUENO = ['email', 'user_email', 'userEmail', 'ally_email'];

// 1. Todo lo que no sea ruta pública exige token válido.
app.use((req, res, next) => {
  if (esRutaPublica(req.path)) return next();
  return requireAuth(req, res, next);
});

// 2. Con token en mano, nadie puede operar sobre el correo de otro.
//    El rol `admin` sí puede: el panel gestiona cuentas ajenas por definición.
app.use((req, res, next) => {
  if (esRutaPublica(req.path) || !req.auth) return next();
  if (req.auth.role === 'admin') return next();

  const propio = String(req.auth.email).toLowerCase();

  const fuentes = { ...req.query, ...req.body };
  for (const campo of CAMPOS_DUENO) {
    const valor = fuentes[campo];
    if (valor && String(valor).toLowerCase() !== propio) {
      return res.status(403).json({ error: 'No puedes operar sobre otra cuenta', code: 'FORBIDDEN' });
    }
  }

  // Los emails que viajan en la URL (`/users/profile/:email`, `/users/:email`,
  // `/users/cards/:userEmail`) no están en req.params todavía: este middleware
  // corre antes de que Express resuelva la ruta. Se leen del path directamente.
  for (const segmento of decodeURIComponent(req.path).split('/')) {
    if (segmento.includes('@') && segmento.toLowerCase() !== propio) {
      return res.status(403).json({ error: 'No puedes operar sobre otra cuenta', code: 'FORBIDDEN' });
    }
  }

  next();
});

/// Comprueba que la FILA sobre la que se opera pertenezca a quien pide.
///
/// Los middlewares de arriba solo miran el correo cuando viaja en el cuerpo, la
/// query o la URL. Los endpoints que operan por `:id` (tarjetas, direcciones,
/// historial…) no lo llevan: sin esto, cualquiera con un token válido podía
/// borrar la tarjeta de otro probando números de id.
function requireOwnRow(tabla, columnaDueno = 'user_email') {
  return async (req, res, next) => {
    if (req.auth && req.auth.role === 'admin') return next();

    const { data, error } = await supabase
      .from(tabla)
      .select(columnaDueno)
      .eq('id', req.params.id)
      .single();

    if (error || !data) {
      return res.status(404).json({ error: 'No encontrado', code: 'NOT_FOUND' });
    }

    if (String(data[columnaDueno]).toLowerCase() !== String(req.auth.email).toLowerCase()) {
      return res.status(403).json({ error: 'No puedes operar sobre otra cuenta', code: 'FORBIDDEN' });
    }

    next();
  };
}

// 3. El área de administración exige rol admin, no basta con estar logueado.
app.use('/api/admin', (req, res, next) => {
  if (req.auth && req.auth.role === 'admin') return next();
  return res.status(403).json({ error: 'Se requiere rol de administrador', code: 'NOT_ADMIN' });
});

const io = new Server(server, { cors: corsSocket });

// Inicializar Supabase
const supabaseUrl = process.env.SUPABASE_URL;
const supabaseKey = process.env.SUPABASE_SERVICE_ROLE_KEY;

if (!supabaseUrl || !supabaseKey) {
  console.error("❌ Faltan credenciales de Supabase en .env");
  process.exit(1);
}

const SIN_SESION = { auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false } };
const supabase = createClient(supabaseUrl, supabaseKey, SIN_SESION);

// Cliente aparte, nuevo en cada uso, para el login (OTP / Google). Si el login
// se hace con el cliente compartido, este guarda la sesión del usuario y desde
// ahí TODAS las consultas del servidor salen con los permisos de ese usuario
// ("permission denied for table users") hasta reiniciar el proceso.
const authSupabase = () => createClient(supabaseUrl, supabaseKey, SIN_SESION).auth;

// El socket ya no acepta a cualquiera: exige el mismo JWT que la API REST.
io.use(authenticateSocket);

/// Sala privada de un dispositivo concreto. Permite avisarle solo a él que su
/// sesión fue cerrada, sin molestar a los demás equipos de la misma cuenta.
function salaDispositivo(email, deviceId) {
  return `device:${String(email).toLowerCase()}:${deviceId}`;
}

// Socket.io connection handler
io.on('connection', (socket) => {
  const auth = socket.handshake.auth || {};
  const email = socket.data.auth.email;
  const deviceId = socket.data.auth.device_id || auth.device_id;
  let deviceName = 'Cliente Web o Emulador';

  try {
    if (auth.device && auth.device !== '{}') {
      const devInfo = JSON.parse(auth.device);
      deviceName = devInfo.model || devInfo.name || devInfo.platform || deviceName;
    }
  } catch(e) {}

  // Sala por cuenta (avisos generales) y sala por dispositivo (cierre de sesión).
  socket.join(`user:${String(email).toLowerCase()}`);
  if (deviceId) socket.join(salaDispositivo(email, deviceId));
  // Los aliados también se conectan acá (fotos de perfil). En su sala reciben
  // el aviso de que el tablón de solicitudes cambió.
  if (socket.data.auth.role === 'ally') socket.join('aliados');
  if (socket.data.auth.role === 'admin') socket.join('admins');

  console.log(`📱 Conexión en vivo -> Usuario: [${email}] | Equipo: [${deviceName}] | Rol: ${socket.data.auth.role}`);

  socket.on('disconnect', () => {
    console.log(`🔌 Desconectado -> Usuario: [${email}] | Equipo: [${deviceName}]`);
  });
});

// ==========================================
// 1. AUTENTICACIÓN Y REGISTRO
// ==========================================
//
// Los aliados se gestionan ENTERAMENTE en el backend de allies (puerto 3002).
// Aquí vivían copias de /check-ally y /register-ally con lógica más simple y
// desactualizada, que no comprobaban el KYC ni el perfil de servicio: usarlas
// dejaba aliados en un estado que el otro backend no reconocía.

app.post('/send-otp', limiteEnvioOtp, async (req, res) => {
  const { email } = req.body;
  if (!email) return res.status(400).json({ error: 'Email es requerido' });

  // MODO DESARROLLO: no se manda ningún correo y se entra con el OTP maestro.
  // Se activa solo con DEV_MODE=true en el .env, que NUNCA debe estar puesto
  // en el servidor de producción.
  if (process.env.DEV_MODE === 'true') {
    console.log(`🔓 DEV_MODE: OTP omitido para ${email} — usar el código ${OTP_DEV}`);
    return res.json({ message: 'OTP simulado en modo desarrollo', dev_mode: true });
  }

  // Auth Nativo de Supabase (Envía el correo OTP automáticamente sin Mailgun)
  const { error } = await authSupabase().signInWithOtp({ email });
  
  if (error) {
    console.error('Error Supabase Auth:', error.message);
    return res.status(500).json({ error: 'Error enviando OTP mediante Supabase Auth' });
  }

  res.json({ message: 'OTP enviado exitosamente por Supabase' });
});

app.post('/verify-otp', limiteVerificacionOtp, async (req, res) => {
  const { email, otp, device_id } = req.body;
  if (!email || !otp) return res.status(400).json({ error: 'Email y OTP requeridos' });

  // MODO DESARROLLO: el OTP maestro entra con cualquier correo.
  // Protegido por DEV_MODE — con la variable apagada este atajo no existe.
  if (process.env.DEV_MODE === 'true' && otp === OTP_DEV) {
    return res.json({
      message: 'OTP verificado en modo desarrollo',
      ...signSession({ email, role: 'user', device_id }),
      dev_mode: true
    });
  }

  // Auth Nativo de Supabase
  const { data, error } = await authSupabase().verifyOtp({ 
    email, 
    token: otp, 
    type: 'email' 
  });

  if (error) {
    console.error('Error Verificando OTP:', error.message);
    return res.status(400).json({ error: 'OTP expirado o inválido' });
  }

  // A partir de acá la identidad está probada: se emite el token que el cliente
  // mandará en `Authorization: Bearer` en todas las peticiones siguientes.
  res.json({
    message: 'OTP verificado exitosamente mediante Supabase',
    ...signSession({ email, role: 'user', device_id })
  });
});

/// Login con Google: el celular obtiene un id_token de Google y Supabase Auth
/// lo valida (proveedor Google activo en Supabase, con los client IDs de la
/// app). Con el correo verificado se emite la misma sesión que con OTP.
app.post('/auth/social', limiteVerificacionOtp, async (req, res) => {
  const { provider, id_token, device_id } = req.body;
  let email;
  if (provider === 'google') {
    if (!id_token) return res.status(400).json({ error: 'Proveedor o token inválido' });
    const { data, error } = await authSupabase().signInWithIdToken({ provider, token: id_token });
    email = data?.user?.email?.toLowerCase();
    if (error || !email) {
      console.error('Login social:', error?.message);
      return res.status(401).json({ error: 'No se pudo verificar tu cuenta de Google', code: 'SOCIAL_FAILED' });
    }
  } else if (provider === 'facebook') {
    try {
      email = await correoDeFacebook(req.body);
    } catch (e) {
      return res.status(e.status || 401).json({ error: e.message, code: e.code || 'SOCIAL_FAILED' });
    }
  } else {
    return res.status(400).json({ error: 'Proveedor o token inválido' });
  }
  // Si ya tenía cuenta con ese correo (por código al correo), Google entra a
  // esa misma cuenta: no se crea otra ni se vuelven a pedir los datos.
  const { data: existente } = await supabase.from('users').select('id, nombre').ilike('email', email).maybeSingle();
  res.json({
    email,
    user_exists: !!existente,
    linked: !!existente,
    ...signSession({ email, role: 'user', device_id }),
  });
});

/// Canjea el refresh token por un acceso nuevo.
///
/// No basta con que el refresh sea válido: la sesión de ese dispositivo tiene
/// que seguir activa en `device_sessions`. Así, cerrar sesión desde otro equipo
/// corta de verdad al intruso en cuanto vence su token de acceso.
app.post('/auth/refresh', createRefreshHandler(async ({ email, device_id }) => {
  if (!device_id) return false;

  const { data } = await supabase
    .from('device_sessions')
    .select('is_active, last_activity')
    .eq('user_email', email)
    .eq('device_id', device_id)
    .single();

  if (!data || data.is_active !== 1) return false;
  return data.last_activity >= fechaLimiteSesion();
}));

app.post('/check-user', async (req, res) => {
  const { email } = req.body;
  if (!email) return res.status(400).json({ error: 'Email es requerido' });

  const { data, error } = await supabase.from('users').select('id, nombre, apellido')
    .ilike('email', String(email).trim()).maybeSingle();
  if (error) { console.error('check-user:', error.message); return res.status(500).json({ error: 'Error verificando usuario' }); }

  if (data) res.json({ exists: true, user: data });
  else res.json({ exists: false });
});


/// Años cumplidos a día de hoy. La app ya lo comprueba, pero el que decide es
/// el servidor: un cliente modificado puede mandar cualquier fecha.
function esMayorDeEdad(fecha) {
  const nacimiento = new Date(fecha);
  if (isNaN(nacimiento.getTime())) return false;

  const hoy = new Date();
  let edad = hoy.getFullYear() - nacimiento.getFullYear();
  const mes = hoy.getMonth() - nacimiento.getMonth();
  if (mes < 0 || (mes === 0 && hoy.getDate() < nacimiento.getDate())) edad -= 1;

  return edad >= 18;
}

app.post('/register-user', async (req, res) => {
  const { email, nombre, apellido, fecha_nacimiento } = req.body;
  if (!email || !nombre || !apellido) return res.status(400).json({ error: 'Faltan campos' });
  if (!fecha_nacimiento) return res.status(400).json({ error: 'Falta la fecha de nacimiento' });

  if (!esMayorDeEdad(fecha_nacimiento)) {
    return res.status(400).json({
      error: 'Debes ser mayor de 18 años para usar la aplicación',
      code: 'MENOR_DE_EDAD'
    });
  }

  const { data, error } = await supabase
    .from('users')
    .insert([{ email: String(email).trim().toLowerCase(), nombre, apellido, fecha_nacimiento }])
    .select('id')
    .single();
  if (error?.code === '23505') {
    return res.status(409).json({ error: 'Ya tienes una cuenta con este correo. Entramos con ella.', code: 'USER_EXISTS' });
  }
  if (error) return res.status(500).json({ error: 'No pudimos crear tu cuenta. Intenta de nuevo.' });

  res.json({ message: 'Usuario registrado', id: data.id });
});

// ==========================================
//  VERIFICACIÓN DE IDENTIDAD DEL CLIENTE (KYC)
// ==========================================
//
// Mismo trámite que el del aliado y contra el mismo bucket privado: el cliente
// también recibe a un desconocido en su casa, así que también dice quién es.
// En la fila queda la ruta del archivo, nunca el base64 — un `select *` no
// puede devolver la cédula de nadie.

app.post('/user-kyc', async (req, res) => {
  const { email, cedula_frente, cedula_reverso, selfie } = req.body;
  if (!email) return res.status(400).json({ error: 'Email requerido' });

  const [frente, reverso, foto] = await Promise.all([
    subirImagen(supabase, { bucket: 'kyc', dueno: email, etiqueta: 'cedula-frente', valor: cedula_frente }),
    subirImagen(supabase, { bucket: 'kyc', dueno: email, etiqueta: 'cedula-reverso', valor: cedula_reverso }),
    subirImagen(supabase, { bucket: 'kyc', dueno: email, etiqueta: 'selfie', valor: selfie })
  ]);

  const { error } = await supabase.from('users').update({
    kyc_cedula_frente: frente || null,
    kyc_cedula_reverso: reverso || null,
    kyc_selfie: foto || null,
    kyc_status: 'submitted',
    kyc_submitted_at: new Date().toISOString()
  }).eq('email', email);

  if (error) {
    console.error('Error guardando KYC de usuario:', error.message);
    return res.status(500).json({ error: 'Error guardando la verificación' });
  }

  io.to('admins').emit('newUserKyc', { email });

  console.log(`🪪 KYC de cliente enviado: ${email}`);
  res.json({ message: 'Documentos enviados para revisión' });
});

/// En qué va la verificación del cliente. La app la consulta al arrancar para
/// decidir si lo deja pasar, lo deja esperando o le pide corregir.
app.get('/user-kyc/status', async (req, res) => {
  const email = req.query.email;
  if (!email) return res.status(400).json({ error: 'Email requerido' });

  const { data, error } = await supabase
    .from('users')
    .select('kyc_status, kyc_submitted_at, kyc_reviewed_at, kyc_reviewer_note')
    .eq('email', email)
    .maybeSingle();

  if (error) {
    console.error('Error consultando KYC:', error.message);
    return res.status(500).json({ error: 'Error consultando la verificación' });
  }

  res.json({ data: data || { kyc_status: 'pending' } });
});

// ── Cola del panel de administración ──────────────────────────────────────
//
// Rutas separadas de las del aliado (`/api/admin/kyc` en el backend 3002)
// porque cada backend es dueño de su tabla; el panel usa la misma pantalla
// apuntando a una u otra.

const ESTADOS_KYC_USUARIO = ['approved', 'rejected'];

app.get('/api/admin/user-kyc', async (req, res) => {
  const estado = req.query.estado || 'submitted';

  let consulta = supabase
    .from('users')
    .select('id, email, nombre, apellido, fecha_nacimiento, kyc_status, kyc_submitted_at, kyc_reviewed_at, kyc_reviewer_note, created_at')
    .order('kyc_submitted_at', { ascending: true, nullsFirst: false });

  if (estado !== 'todos') consulta = consulta.eq('kyc_status', estado);

  const { data, error } = await consulta;
  if (error) {
    console.error('Error listando KYC de usuarios:', error.message);
    return res.status(500).json({ error: 'Error obteniendo solicitudes de verificación' });
  }

  res.json({ success: true, data: data || [] });
});

/// Detalle con los tres documentos. El bucket es privado: lo guardado es una
/// ruta y acá se cambia por una URL firmada que caduca en una hora.
app.get('/api/admin/user-kyc/:email', async (req, res) => {
  const { email } = req.params;

  const { data: usuario, error } = await supabase
    .from('users')
    .select('*')
    .eq('email', email)
    .single();

  if (error || !usuario) return res.status(404).json({ error: 'Usuario no encontrado' });

  const [frente, reverso, selfie] = await Promise.all([
    urlFirmada(supabase, 'kyc', usuario.kyc_cedula_frente),
    urlFirmada(supabase, 'kyc', usuario.kyc_cedula_reverso),
    urlFirmada(supabase, 'kyc', usuario.kyc_selfie)
  ]);

  res.json({
    success: true,
    data: {
      id: usuario.id,
      email: usuario.email,
      nombre: usuario.nombre,
      apellido: usuario.apellido,
      fecha_nacimiento: usuario.fecha_nacimiento,
      phone: usuario.phone,
      kyc_status: usuario.kyc_status,
      kyc_submitted_at: usuario.kyc_submitted_at,
      kyc_reviewed_at: usuario.kyc_reviewed_at,
      kyc_reviewer_note: usuario.kyc_reviewer_note,
      created_at: usuario.created_at,
      cedula_frente: frente,
      cedula_reverso: reverso,
      selfie: selfie
    }
  });
});

/// Aprueba o rechaza. Al rechazar el motivo es obligatorio: el cliente tiene
/// que saber qué corregir antes de volver a mandar las fotos.
app.put('/api/admin/user-kyc/:email', async (req, res) => {
  const { email } = req.params;
  const { status, note } = req.body;

  if (!ESTADOS_KYC_USUARIO.includes(status)) {
    return res.status(400).json({ error: "El estado debe ser 'approved' o 'rejected'" });
  }

  if (status === 'rejected' && (!note || !note.trim())) {
    return res.status(400).json({ error: 'Al rechazar hay que indicar el motivo' });
  }

  const { data: usuario } = await supabase
    .from('users')
    .select('email, kyc_status')
    .eq('email', email)
    .maybeSingle();

  if (!usuario) return res.status(404).json({ error: 'Usuario no encontrado' });

  if (usuario.kyc_status !== 'submitted') {
    return res.status(409).json({
      error: `Este usuario no está pendiente de revisión (estado actual: ${usuario.kyc_status})`,
      code: 'NO_PENDIENTE'
    });
  }

  const { error } = await supabase
    .from('users')
    .update({
      kyc_status: status,
      kyc_reviewed_at: new Date().toISOString(),
      kyc_reviewer_note: note ? note.trim() : null
    })
    .eq('email', email);

  if (error) {
    console.error('Error revisando KYC de usuario:', error.message);
    return res.status(500).json({ error: 'Error guardando la revisión' });
  }

  // La pantalla de espera del cliente reacciona sola.
  io.to(`user:${String(email).toLowerCase()}`).to('admins').emit('userKycUpdated', {
    email,
    status,
    note: note ? note.trim() : null
  });

  console.log(`🪪 KYC de cliente ${email}: ${status}`);
  res.json({ success: true, status });
});

// ==========================================
// 2. PERFIL DE USUARIO Y FOTOS
// ==========================================

app.get('/users/profile/:email', async (req, res) => {
  const { email } = req.params;
  if (!email) return res.status(400).json({ error: 'Email requerido' });

  const selectFields = req.query.lite === 'true'
    ? 'nombre, apellido, avatar_color, avatar_icon, phone, genero, fecha_nacimiento, dark_mode, language'
    : '*';

  const [userRes, phoneRes] = await Promise.all([
    supabase.from('users').select(selectFields).eq('email', email).single(),
    supabase.from('user_phones').select('*').eq('user_email', email).single()
  ]);
  
  const user = userRes.data;
  if (userRes.error || !user) return res.status(404).json({ error: 'Usuario no encontrado' });
  const phone = phoneRes.data;

  res.json({
    nombre: user.nombre,
    apellido: user.apellido,
    avatar_color: user.avatar_color,
    avatar_icon: user.avatar_icon,
    avatar_image: user.avatar_image,
    phone: user.phone,
    genero: user.genero,
    fecha_nacimiento: user.fecha_nacimiento,
    dark_mode: user.dark_mode === 1,
    language: user.language,
    country_code: phone ? phone.country_code : null,
    country_name: phone ? phone.country_name : null,
    phone_number: phone ? phone.phone_number : null
  });
});

app.put('/users/profile/avatar', async (req, res) => {
  const { email, avatar_color, avatar_icon, avatar_image } = req.body;
  if (!email) return res.status(400).json({ error: 'Email requerido' });

  let updateData = {};
  if (avatar_image === null) {
    if (avatar_color) updateData.avatar_color = avatar_color;
    if (avatar_icon) updateData.avatar_icon = avatar_icon;
    updateData.avatar_image = null;
  } else if (avatar_image !== undefined) {
    // Una foto nueva NO se publica por aquí: pasa por el filtro de contenido y
    // por la aprobación del admin (/api/user/photo-change-request). Por esta
    // ruta solo se acepta volver a la foto que ya está aprobada; el admin sí
    // puede poner una directamente.
    if (req.auth?.role !== 'admin') {
      const { data: actual } = await supabase.from('users').select('avatar_image').eq('email', email).maybeSingle();
      if (!actual || actual.avatar_image !== avatar_image) {
        return res.status(403).json({ error: 'Las fotos nuevas las revisa el equipo antes de publicarse.', code: 'PHOTO_NEEDS_REVIEW' });
      }
      updateData.avatar_color = '#78BF32';
      updateData.avatar_icon = 'person';
    } else {
      updateData.avatar_image = await subirImagen(supabase, {
        bucket: 'avatars',
        dueno: email,
        etiqueta: 'perfil',
        valor: avatar_image
      });
      updateData.avatar_color = '#78BF32';
      updateData.avatar_icon = 'person';
    }
  }

  if (Object.keys(updateData).length === 0) return res.status(400).json({ error: 'Sin datos' });

  const { error } = await supabase.from('users').update(updateData).eq('email', email);
  if (error) return res.status(500).json({ error: 'Error actualizando avatar' });

  res.json({ message: 'Avatar actualizado' });
});

// ==========================================
//  VERIFICACIÓN DE TELÉFONO
// ==========================================
//
// Mismo principio que el correo: el número no se guarda hasta que la persona
// demuestra que lo controla.
//
// El SMS sale por Twilio (ver `sms_otp.js`). Si no hay credenciales y estamos
// en DEV_MODE, se omite el envío y vale el código maestro; sin credenciales y
// sin DEV_MODE no se puede verificar nada y se dice, no se finge el envío.

/// Envía el código al teléfono.
app.post('/users/phone/send-otp', limiteEnvioOtp, async (req, res) => {
  const { email, phone } = req.body;
  if (!email || !phone) return res.status(400).json({ error: 'Faltan email y teléfono' });

  if (smsConfigurado()) {
    try {
      await emitirCodigo(email, phone);
      return res.json({ message: 'Código enviado por SMS' });
    } catch (e) {
      console.error('Error enviando SMS:', e.message);
      return res.status(502).json({
        error: 'No se pudo enviar el SMS, intenta de nuevo',
        code: 'SMS_FALLO_ENVIO'
      });
    }
  }

  if (process.env.DEV_MODE === 'true') {
    console.log(`🔓 DEV_MODE: SMS omitido para ${phone} — usar el código ${OTP_DEV}`);
    return res.json({ message: 'Código simulado en modo desarrollo', dev_mode: true });
  }

  console.warn(`⚠️  Verificación de teléfono solicitada para ${phone} sin proveedor de SMS configurado.`);
  return res.status(501).json({
    error: 'El envío de SMS todavía no está disponible',
    code: 'SMS_NO_CONFIGURADO'
  });
});

/// Comprueba el código y guarda el teléfono ya verificado.
app.post('/users/phone/verify-otp', limiteVerificacionOtp, async (req, res) => {
  const { email, otp, country_code, country_name, phone_number } = req.body;

  if (!email || !otp) return res.status(400).json({ error: 'Faltan email y código' });
  if (!country_code || !phone_number) {
    return res.status(400).json({ error: 'Faltan los datos del teléfono' });
  }

  const telefonoCompleto = `${country_code}${phone_number}`;

  if (smsConfigurado()) {
    const resultado = comprobarCodigo(email, telefonoCompleto, otp);
    if (!resultado.ok) {
      return res.status(400).json({ error: resultado.error, code: resultado.code });
    }
  } else if (!(process.env.DEV_MODE === 'true' && otp === OTP_DEV)) {
    return res.status(400).json({ error: 'Código incorrecto', code: 'OTP_INVALIDO' });
  }

  const [phoneRes, userRes] = await Promise.all([
    supabase.from('user_phones').upsert(
      { user_email: email, country_code, country_name: country_name || null, phone_number },
      { onConflict: 'user_email' }
    ),
    supabase.from('users').update({ phone: telefonoCompleto }).eq('email', email)
  ]);

  if (phoneRes.error || userRes.error) {
    console.error('Error guardando teléfono verificado:', (phoneRes.error || userRes.error).message);
    return res.status(500).json({ error: 'Error guardando el teléfono' });
  }

  res.json({ success: true, phone: telefonoCompleto });
});

app.put('/users/profile/data', async (req, res) => {
  const { email, nombre, apellido, phone, country_code, country_name, phone_number, genero, fecha_nacimiento } = req.body;
  if (!email) return res.status(400).json({ error: 'Email requerido' });

  let userUpdates = {};
  if (nombre) userUpdates.nombre = nombre;
  if (apellido) userUpdates.apellido = apellido;
  if (phone) userUpdates.phone = phone;
  if (genero) userUpdates.genero = genero;
  if (fecha_nacimiento) userUpdates.fecha_nacimiento = fecha_nacimiento;

  if (Object.keys(userUpdates).length > 0) {
    await supabase.from('users').update(userUpdates).eq('email', email);
  }

  if (country_code && phone_number) {
    // Upsert nativo de Supabase — 1 sola query, usa la constraint UNIQUE de user_email
    await supabase.from('user_phones').upsert(
      { user_email: email, country_code, country_name, phone_number },
      { onConflict: 'user_email' }
    );
  }
  res.json({ message: 'Datos actualizados' });
});

// ==========================================
// 3. LIMPIEZA DE FOTOS (PETICIÓN ESPECIAL)
// ==========================================

// Limpia automáticamente las viejas request_photos marcadas como notificadas para no ocupar espacio base64
async function cleanupOldPhotoRequests() {
  const { data, error } = await supabase
    .from('photo_change_requests')
    .delete()
    .eq('user_notified', true)
    .select('id');
  
  if (!error && data && data.length > 0) {
    console.log(`🧹 LIMPIEZA: Se borraron ${data.length} historiales inútiles de cambios de foto.`);
  }
}
/// Los trabajos periódicos de verdad viven en la base (pg_cron), no acá:
/// ver `supabase/cron.sql`. Un `setInterval` muere con el proceso y se duplica
/// si hay más de una instancia del backend.
///
/// Este respaldo en proceso solo se activa con MANTENIMIENTO_EN_PROCESO=true,
/// pensado para desarrollo local, donde no hay cron corriendo.
const MANTENIMIENTO_EN_PROCESO = process.env.MANTENIMIENTO_EN_PROCESO === 'true';

function programarMantenimiento(nombre, tarea) {
  if (!MANTENIMIENTO_EN_PROCESO) return;
  tarea();
  setInterval(tarea, 1000 * 60 * 60);
  console.log(`⏱  Mantenimiento en proceso activo: ${nombre} (cada hora). En producción esto lo hace pg_cron.`);
}

programarMantenimiento('limpieza de fotos', cleanupOldPhotoRequests);

// Una sesión sin actividad durante este tiempo se considera muerta y pide OTP otra vez.
// Solo caduca la sesión: NO se borra nada del usuario ni de sus servicios publicados.
const SESSION_MAX_IDLE_DAYS = 180;

function fechaLimiteSesion() {
  return new Date(Date.now() - SESSION_MAX_IDLE_DAYS * 24 * 60 * 60 * 1000).toISOString();
}

// Cierra las sesiones que llevan más de SESSION_MAX_IDLE_DAYS sin usarse.
async function expirarSesionesInactivas() {
  const { data, error } = await supabase
    .from('device_sessions')
    .update({ is_active: 0 })
    .eq('is_active', 1)
    .lt('last_activity', fechaLimiteSesion())
    .select('id');

  if (!error && data && data.length > 0) {
    console.log(`🧹 SESIONES: ${data.length} sesiones caducadas por ${SESSION_MAX_IDLE_DAYS} días sin actividad.`);
  }
}
programarMantenimiento('caducidad de sesiones', expirarSesionesInactivas);

// Endpoint para obtener si hay notificaciones pendientes (y limpiar tras notificar)
app.get('/api/user/photo-change-request/unnotified', async (req, res) => {
  const { user_email } = req.query;
  const { data, error } = await supabase
    .from('photo_change_requests')
    .select('*')
    .eq('user_email', user_email)
    .neq('status', 'pending')
    .eq('user_notified', false)
    .limit(1)
    .maybeSingle();

  // Antes se ignoraba `error` y siempre se respondía `success: true`, así que un
  // fallo de la base se veía igual que "no hay nada pendiente".
  if (error) {
    console.error('Error consultando solicitudes sin notificar:', error.message);
    return res.status(500).json({ success: false, error: 'Error consultando solicitudes' });
  }

  res.json({ success: true, data: data || null });
});

app.put('/api/user/photo-change-request/mark-notified/:id', requireOwnRow('photo_change_requests'), async (req, res) => {
  const { id } = req.params;
  await supabase.from('photo_change_requests').update({ user_notified: true }).eq('id', id);
  
  // Limpiar inmediatamente después de notificar para mantener ligera la DB
  cleanupOldPhotoRequests();
  
  res.json({ success: true, message: 'Notificado' });
});


/// Revisa una foto (base64) antes de guardarla: contenido sexual, datos de
/// contacto o QR. Devuelve el mensaje para el usuario si se rechaza, o null.
async function motivoRechazoFoto(base64) {
  const buffer = Buffer.from(String(base64 || '').replace(/^data:image\/\w+;base64,/, ''), 'base64');
  if (buffer.length < 100) return 'La imagen está vacía.';
  if (buffer.length > 8 * 1024 * 1024) return 'La imagen supera 8 MB.';
  let h;
  try { h = await revisarImagen(buffer); } catch { h = { motivo: 'ilegible' }; }
  if (!h) return null;
  if (h.motivo === 'contenido_sexual') return 'Esta foto no cumple las normas de TuDu. Elige otra.';
  if (h.motivo === 'ilegible') return 'No pudimos revisar la imagen. Prueba con otra.';
  return 'La foto no puede tener números, correos, redes sociales ni códigos QR.';
}

app.post('/api/user/photo-change-request', async (req, res) => {
  const { user_email, new_avatar_image } = req.body;
  if (!user_email || !new_avatar_image) return res.status(400).json({ error: 'Faltan datos' });

  const rechazo = await motivoRechazoFoto(new_avatar_image);
  if (rechazo) return res.status(422).json({ error: rechazo, code: 'PHOTO_REJECTED' });

  // Borrar previas pendientes
  await supabase.from('photo_change_requests').delete().eq('user_email', user_email).eq('status', 'pending');

  const imagen = await subirImagen(supabase, {
    bucket: 'avatars',
    dueno: user_email,
    etiqueta: 'solicitud',
    valor: new_avatar_image
  });

  const { data, error } = await supabase.from('photo_change_requests')
    .insert([{ user_email, new_avatar_image: imagen, status: 'pending' }]).select().single();

  if (error) return res.status(500).json({ error: 'Error creando solicitud' });

  // Notificar al admin via socket
  io.to('admins').emit('newPhotoChangeRequest', data);
  res.json({ success: true, data });
});

// ==========================================
//  SOLICITUDES DE FOTO — VERSIÓN COMPARTIDA (clientes y aliados)
// ==========================================
//
// La foto de un aliado la ve el usuario igual que la de un cliente, así que
// pasa por la misma revisión y la misma cola del admin. La tabla dejó de tener
// FK contra `users` y ahora lleva `owner_role` para saber en qué tabla vive el
// correo (ver `supabase/migrations/20260812150100_photo_requests_allies.sql`).
//
// La app de aliados llama a estas rutas contra el puerto 3000 a propósito: es
// el único backend con el Socket.io que le avisa al admin en vivo.

const ROLES_FOTO = ['user', 'ally'];

function tablaDe(rol) {
  return rol === 'ally' ? 'allies' : 'users';
}

app.post('/api/photo-change-request', async (req, res) => {
  const { email, new_avatar_image, owner_role } = req.body;
  const rol = owner_role || 'user';

  if (!email || !new_avatar_image) return res.status(400).json({ error: 'Faltan datos' });
  if (!ROLES_FOTO.includes(rol)) return res.status(400).json({ error: 'Rol inválido' });

  // La FK ya no protege esto: se comprueba a mano que el dueño exista.
  const { data: dueno } = await supabase
    .from(tablaDe(rol)).select('email').eq('email', email).single();
  if (!dueno) return res.status(404).json({ error: 'Cuenta no encontrada' });

  const rechazo = await motivoRechazoFoto(new_avatar_image);
  if (rechazo) return res.status(422).json({ error: rechazo, code: 'PHOTO_REJECTED' });

  await supabase.from('photo_change_requests')
    .delete().eq('user_email', email).eq('owner_role', rol).eq('status', 'pending');

  const imagen = await subirImagen(supabase, {
    bucket: 'avatars',
    dueno: email,
    etiqueta: 'solicitud',
    valor: new_avatar_image
  });

  const { data, error } = await supabase.from('photo_change_requests')
    .insert([{ user_email: email, owner_role: rol, new_avatar_image: imagen, status: 'pending' }])
    .select().single();

  if (error) {
    console.error('Error creando solicitud de foto:', error.message);
    return res.status(500).json({ error: 'Error creando solicitud' });
  }

  io.to('admins').emit('newPhotoChangeRequest', data);
  res.json({ success: true, data });
});

app.get('/api/photo-change-request/pending', async (req, res) => {
  const { email, owner_role } = req.query;
  const rol = owner_role || 'user';
  if (!email) return res.status(400).json({ error: 'Email requerido' });

  const { data } = await supabase.from('photo_change_requests')
    .select('id, status, rejection_reason, new_avatar_image, created_at')
    .eq('user_email', email)
    .eq('owner_role', rol)
    .eq('status', 'pending')
    .limit(1)
    .maybeSingle();

  res.json({ success: true, data: data || null });
});

app.get('/api/photo-change-request/unnotified', async (req, res) => {
  const { email, owner_role } = req.query;
  const rol = owner_role || 'user';
  if (!email) return res.status(400).json({ error: 'Email requerido' });

  const { data, error } = await supabase.from('photo_change_requests')
    .select('*')
    .eq('user_email', email)
    .eq('owner_role', rol)
    .neq('status', 'pending')
    .eq('user_notified', false)
    .limit(1)
    .maybeSingle();

  if (error) return res.status(500).json({ success: false, error: 'Error consultando solicitudes' });
  res.json({ success: true, data: data || null });
});

app.put('/api/photo-change-request/mark-notified/:id', async (req, res) => {
  await supabase.from('photo_change_requests')
    .update({ user_notified: true }).eq('id', req.params.id);
  cleanupOldPhotoRequests();
  res.json({ success: true });
});

// ==========================================
// 4. DIRECCIONES Y UBICACIONES
// ==========================================

app.get('/departments', async (req, res) => {
  const { data, error } = await supabase.from('departments').select('id, name').order('name');
  res.json({ departments: data || [] });
});

app.get('/cities', async (req, res) => {
  const { department_id } = req.query;
  if (!department_id) return res.status(400).json({ error: 'ID departamento requerido' });

  const { data, error } = await supabase.from('cities').select('id, name').eq('department_id', department_id).order('name');
  res.json({ cities: data || [] });
});

// Ciudad del catálogo a partir de lo que devuelve el GPS del celular
// (nombre de ciudad y departamento). Compara sin tildes ni mayúsculas.
const sinTildes = (t) => String(t || '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase()
  .replace(/^(departamento|distrito capital|municipio) (de |del )?/, '').replace(/,?\s*d\.?\s*c\.?$/, '').trim();
app.get('/cities/resolve', async (req, res) => {
  const nombre = sinTildes(req.query.name);
  const depto = sinTildes(req.query.department);
  if (!nombre) return res.status(400).json({ error: 'Falta la ciudad' });
  const { data: deptos } = await supabase.from('departments').select('id, name');
  const candidatos = (deptos || []).filter(d => !depto || sinTildes(d.name) === depto || sinTildes(d.name).includes(depto) || depto.includes(sinTildes(d.name)));
  const ids = (candidatos.length ? candidatos : deptos || []).map(d => d.id);
  const { data: ciudades } = await supabase.from('cities').select('id, name, department_id').in('department_id', ids);
  const c = (ciudades || []).find(x => sinTildes(x.name) === nombre)
    || (ciudades || []).find(x => sinTildes(x.name).startsWith(nombre) || nombre.startsWith(sinTildes(x.name)));
  if (!c) return res.status(404).json({ error: 'Ciudad no encontrada', code: 'CITY_NOT_FOUND' });
  res.json({ city_id: c.id, city_name: c.name, department_id: c.department_id });
});

app.get('/countries', async (req, res) => {
  const { data } = await supabase.from('countries').select('*').order('name');
  res.json(data || []);
});

// Los datos personales necesitan el ISO a partir del código de marcación para
// pintar la bandera. La ruta se llamaba desde Flutter pero no existía: la
// pantalla caía siempre al 'CO' por defecto.
app.get('/countries/by-dial/:dial', async (req, res) => {
  // Llega tanto '57' como '+57'; en la tabla siempre está con '+'.
  const dial = req.params.dial.startsWith('+') ? req.params.dial : `+${req.params.dial}`;

  const { data, error } = await supabase
    .from('countries')
    .select('id, iso_code, name, dial_code')
    .eq('dial_code', dial)
    .order('name')
    .limit(1)
    .single();

  if (error && error.code !== 'PGRST116') {
    return res.status(500).json({ error: 'Error consultando países' });
  }
  if (!data) return res.status(404).json({ error: 'País no encontrado' });

  res.json(data);
});

app.get('/user-addresses', async (req, res) => {
  const { user_email } = req.query;
  
  // En Supabase podemos hacer JOIN muy fácil usando sintaxis anidada:
  const { data, error } = await supabase
    .from('user_addresses')
    .select(`*, departments ( name ), cities ( name )`)
    .eq('user_email', user_email)
    .order('created_at', { ascending: true });

  if (error) return res.status(500).json({ error: 'Error obteniendo direcciones' });

  // Formatear igual que expected backend anterior
  const addresses = data.map(addr => ({
    ...addr,
    department_name: addr.departments?.name,
    city_name: addr.cities?.name
  }));
  
  res.json({ addresses });
});


// ==========================================
// 5. DIRECCIONES CRUD COMPLETO
// ==========================================

const hasNumber = (str) => /\d/.test(str || '');

app.post('/user-addresses', async (req, res) => {
  const { user_email, address_name, department_id, city_id, type_via, number_principal, number_secondary, number_final, additional_info, address_icon } = req.body;
  if (!user_email || !address_name || !department_id || !city_id || !type_via || !number_principal) {
    return res.status(400).json({ error: 'Faltan campos requeridos' });
  }
  if (!hasNumber(number_principal)) return res.status(400).json({ error: 'Número principal inválido' });

  // Validar si existe una dirección con el mismo nombre
  const { data: existingName } = await supabase.from('user_addresses').select('id').eq('user_email', user_email).eq('address_name', address_name).single();
  if (existingName) return res.status(400).json({ error: 'Ya existe una direccion con este nombre' });

  const { data, error } = await supabase.from('user_addresses').insert([{
    user_email, address_name, department_id, city_id, type_via, number_principal, number_secondary, number_final, additional_info, address_icon
  }]).select().single();
  
  if (error) return res.status(500).json({ error: 'Error agregando dirección' });
  res.json({ message: 'Direccion agregada exitosamente', id: data.id });
});

app.put('/user-addresses/:id', requireOwnRow('user_addresses'), async (req, res) => {
  const { id } = req.params;
  const { address_name, department_id, city_id, type_via, number_principal, number_secondary, number_final, additional_info, address_icon } = req.body;
  
  if (!hasNumber(number_principal)) return res.status(400).json({ error: 'Número principal inválido' });

  // Validar propiedad y duplicidad
  const { data: address } = await supabase.from('user_addresses').select('user_email').eq('id', id).single();
  if (!address) return res.status(404).json({ error: 'Dirección no encontrada' });

  const { data: exist } = await supabase.from('user_addresses').select('id').eq('user_email', address.user_email).eq('address_name', address_name).neq('id', id).single();
  if (exist) return res.status(400).json({ error: 'Ya existe una direccion con este nombre' });

  await supabase.from('user_addresses').update({
    address_name, department_id, city_id, type_via, number_principal, number_secondary, number_final, additional_info, address_icon
  }).eq('id', id);

  res.json({ message: 'Direccion actualizada exitosamente' });
});

app.delete('/user-addresses/:id', requireOwnRow('user_addresses'), async (req, res) => {
  const { error } = await supabase.from('user_addresses').delete().eq('id', req.params.id);
  if (error) return res.status(500).json({ error: 'Error al eliminar' });
  res.json({ message: 'Direccion eliminada exitosamente' });
});

// ==========================================
// 6. TARJETAS DE USUARIO
// ==========================================

app.get('/users/cards/:userEmail', async (req, res) => {
  const { data, error } = await supabase.from('user_cards').select('*').eq('user_email', req.params.userEmail).order('is_default', { ascending: false }).order('created_at', { ascending: false });
  if (error) return res.status(500).json({ error: 'Error obteniendo tarjetas' });
  res.json(data || []);
});

// El número completo de una tarjeta ya no pasa por este servidor (PCI): las
// tarjetas se tokenizan en MercadoPago desde el celular y se guardan con
// POST /payments/cards (pagos.js). Esta ruta solo queda para avisarle a una
// app vieja.
app.post('/users/cards', (req, res) => {
  res.status(410).json({ error: 'Actualiza la app para agregar tarjetas', code: 'USE_PAYMENTS_CARDS' });
});

app.delete('/users/cards/:id', requireOwnRow('user_cards'), async (req, res) => {
  const { error } = await supabase.from('user_cards').delete().eq('id', req.params.id);
  if (error) return res.status(500).json({ error: 'Error eliminando tarjeta' });
  res.json({ message: 'Tarjeta eliminada exitosamente' });
});

app.put('/users/cards/:id/default', requireOwnRow('user_cards'), async (req, res) => {
  const { user_email } = req.body;
  if (!user_email) return res.status(400).json({ error: 'Email requerido' });

  await supabase.from('user_cards').update({ is_default: 0 }).eq('user_email', user_email);
  await supabase.from('user_cards').update({ is_default: 1 }).eq('id', req.params.id);
  res.json({ message: 'Tarjeta establecida como predeterminada' });
});

// ==========================================
// 7. SERVICIOS Y BÚSQUEDAS (PUBLICACIÓN)
// ==========================================

// Solo servicios ya aprobados por el admin — un servicio `pending`/`rejected`
// no es algo que un usuario pueda contratar todavía.
app.get('/services', async (req, res) => {
  const { data, error } = await supabase
    .from('services')
    .select('id, name, description, category_id')
    .eq('review_status', 'approved')
    .order('created_at', { ascending: false });
  res.json({ services: data || [] });
});

// Categorías con al menos un servicio aprobado: una categoría vacía no tiene
// nada que contratar, así que no debe aparecer en la búsqueda del usuario
// aunque sí sea visible para los aliados al elegir dónde publicar un servicio.
app.get('/categories', async (req, res) => {
  const { data: servicios, error: errorServicios } = await supabase
    .from('services')
    .select('category_id')
    .eq('review_status', 'approved')
    .not('category_id', 'is', null);

  if (errorServicios) return res.status(500).json({ error: 'Error obteniendo categorías' });

  const idsConServicio = [...new Set((servicios || []).map(s => s.category_id))];
  if (idsConServicio.length === 0) return res.json({ categories: [] });

  const { data, error } = await supabase
    .from('categories')
    .select('id, name')
    .eq('review_status', 'approved')
    .in('id', idsConServicio)
    .order('name');

  if (error) return res.status(500).json({ error: 'Error obteniendo categorías' });
  res.json({ categories: data || [] });
});

// Ofertas de aliados dentro de una categoría: un item por (aliado, servicio)
// — "dentro de Aseo de hogar: lavar baños de Juan, limpiar cocina de Pablo".
// Ofertas de aliados aprobados por categoría (`category_id`) o por un servicio
// concreto (`service_id`, la pantalla de un servicio del catálogo). Es ruta
// pública como el catálogo, así que no expone el correo del aliado: solo su
// perfil comercial y sus fotos de trabajos.
app.get('/category-offers', async (req, res) => {
  const { category_id, service_id } = req.query;
  if (!category_id && !service_id) {
    return res.status(400).json({ error: 'category_id o service_id requerido' });
  }

  let consultaServicios = supabase
    .from('services')
    .select('id, name, description, modality')
    .eq('review_status', 'approved');
  consultaServicios = service_id
    ? consultaServicios.eq('id', service_id)
    : consultaServicios.eq('category_id', category_id);
  const { data: servicios, error: errorServicios } = await consultaServicios;

  if (errorServicios) return res.status(500).json({ error: 'Error obteniendo servicios' });

  const serviceIds = (servicios || []).map(s => s.id);
  if (serviceIds.length === 0) return res.json({ offers: [] });

  const [{ data: perfiles, error: errorPerfiles }, { data: fotos }] = await Promise.all([
    supabase.from('ally_service_profiles').select('*').in('service_id', serviceIds),
    supabase.from('ally_portfolio_items').select('service_id, ally_email, image_path').in('service_id', serviceIds)
  ]);

  if (errorPerfiles) return res.status(500).json({ error: 'Error obteniendo aliados' });
  if (!perfiles || perfiles.length === 0) return res.json({ offers: [] });

  const emails = [...new Set(perfiles.map(p => p.ally_email))];
  const { data: aliados, error: errorAliados } = await supabase
    .from('allies')
    .select('id, email, nombre, apellido, avatar_image, nombre_comercial, frase_presentacion, resumen, city_id, neighborhood, cities(name)')
    .eq('kyc_status', 'approved')
    .in('email', emails);

  if (errorAliados) return res.status(500).json({ error: 'Error obteniendo aliados' });

  // Calificación por aliado (mockup: estrellas y cantidad de reseñas).
  const { data: resenas } = await supabase.from('reviews').select('ally_email, stars').in('ally_email', emails);
  const notas = (resenas || []).reduce((acc, r) => {
    const n = (acc[r.ally_email] ||= { suma: 0, n: 0 });
    n.suma += r.stars; n.n++;
    return acc;
  }, {});

  const servicioPorId = Object.fromEntries((servicios || []).map(s => [s.id, s]));
  const aliadoPorEmail = Object.fromEntries((aliados || []).map(a => [a.email, a]));
  // Clave compuesta: el mismo servicio del catálogo puede tener varios aliados
  // ofreciéndolo, cada uno con sus propias fotos — agrupar solo por service_id
  // mezclaba las pruebas de un aliado con las de otro.
  const fotosPorServicioYAliado = (fotos || []).reduce((acc, f) => {
    const clave = `${f.service_id}::${f.ally_email}`;
    (acc[clave] ||= []).push(f.image_path);
    return acc;
  }, {});

  // Filtro por ciudad (opcional): solo aliados que trabajan en esa ciudad.
  // Presencial: solo aliados de la ciudad del cliente (un aliado sin zona no
  // aparece; su app le pide completarla). Virtual: de cualquier ciudad.
  // Mixta: los de la ciudad y, además, los demás (atienden a distancia).
  const ciudad = Number(req.query.city_id) || null;
  const atiende = (p) => {
    if (!ciudad) return true;
    const modalidad = servicioPorId[p.service_id]?.modality || 'presencial';
    return modalidad !== 'presencial' || aliadoPorEmail[p.ally_email].city_id === ciudad;
  };
  const offers = perfiles.filter(p => aliadoPorEmail[p.ally_email])
    .filter(atiende).map(p => {
    const servicio = servicioPorId[p.service_id];
    const aliado = aliadoPorEmail[p.ally_email];
    return {
      profile_id: p.id,
      service_id: p.service_id,
      service_name: servicio?.name || null,
      service_description: servicio?.description || null,
      modality: servicio?.modality || 'presencial',
      ally_id: aliado?.id || null,
      ally_nombre: aliado?.nombre || null,
      ally_apellido: aliado?.apellido || null,
      ally_avatar: aliado?.avatar_image || null,
      // El registro actual guarda el perfil comercial una sola vez en `allies`;
      // las filas viejas lo tenían por servicio. Se toma el del servicio si
      // existe y si no el del aliado (antes salía vacío para todo aliado nuevo).
      nombre_comercial: p.nombre_comercial || aliado?.nombre_comercial || null,
      frase_presentacion: p.frase_presentacion || aliado?.frase_presentacion || null,
      resumen: p.resumen || aliado?.resumen || null,
      photos: fotosPorServicioYAliado[`${p.service_id}::${p.ally_email}`] || [],
      rating: notas[p.ally_email] ? Math.round((notas[p.ally_email].suma / notas[p.ally_email].n) * 10) / 10 : null,
      reviews_count: notas[p.ally_email]?.n || 0,
      ally_city: aliado?.cities?.name || null,
      ally_neighborhood: aliado?.neighborhood || null
    };
  }).filter(o => o.service_name); // por si algún servicio quedó en otro estado luego de la propuesta

  res.json({ offers });
});

app.post('/publish-service', async (req, res) => {
  const { user_email, time_unit, worker_info } = req.body;
  const title = String(req.body.title || '').trim();
  const description = String(req.body.description || '').trim();
  const cantidad = Math.round(Number(req.body.time_quantity));

  if (title.length < 4 || title.length > 80) return res.status(400).json({ error: 'El título debe tener entre 4 y 80 caracteres.' });
  if (description.length < 10 || description.length > 1500) {
    return res.status(400).json({ error: 'Describe lo que necesitas (entre 10 y 1500 caracteres).' });
  }
  if (req.body.time_quantity != null && (!Number.isFinite(cantidad) || cantidad < 1 || cantidad > 365)) {
    return res.status(400).json({ error: 'El tiempo estimado no es válido.' });
  }

  // Presupuesto: entero, redondeado a la centena, dentro de un rango real.
  const numericBudget = parseFloat(String(req.body.budget ?? '').replace(/,/g, '').replace(/\./g, ''));
  const roundedBudget = Math.round(numericBudget / 100) * 100;
  if (!Number.isFinite(roundedBudget) || roundedBudget < 10000 || roundedBudget > 100000000) {
    return res.status(400).json({ error: 'El presupuesto debe estar entre $10.000 y $100.000.000.', code: 'BUDGET_INVALID' });
  }
  const formattedBudget = roundedBudget.toString().replace(/\B(?=(\d{3})+(?!\d))/g, ',');

  // Lo publicado lo ven todos los aliados: sin teléfonos, correos, redes ni
  // direcciones. Es el mismo filtro del chat.
  for (const texto of [title, description, String(worker_info || '')]) {
    const motivo = texto && detectarContacto(texto);
    if (motivo) {
      return res.status(422).json({
        error: 'La solicitud no puede tener teléfonos, correos, redes sociales ni direcciones. El aliado los recibe de forma segura cuando pagas.',
        code: 'CONTACT_BLOCKED', reason: motivo,
      });
    }
  }

  // Anti-spam: un cliente no necesita más de 5 solicitudes abiertas a la vez.
  const { count } = await supabase.from('services_in_search').select('id', { count: 'exact', head: true })
    .ilike('user_email', user_email).eq('status', 'EN ESPERA');
  if ((count || 0) >= 5) {
    return res.status(429).json({ error: 'Ya tienes 5 solicitudes abiertas. Cierra alguna antes de publicar otra.', code: 'TOO_MANY_OPEN' });
  }

  // Ciudad donde está el cliente (la de la app), para que el aliado sepa
  // dónde es. Solo si existe en el catálogo.
  let ciudad = null;
  const cityId = Number(req.body.city_id);
  if (Number.isInteger(cityId)) {
    const { data: c } = await supabase.from('cities').select('id').eq('id', cityId).maybeSingle();
    ciudad = c?.id || null;
  }

  const { data, error } = await supabase.from('services_in_search').insert([{
    user_email, title, description,
    time_quantity: req.body.time_quantity != null ? cantidad : null,
    time_unit, budget: formattedBudget, worker_info, status: 'EN ESPERA', service_city_id: ciudad,
  }]).select('id').single();

  if (error) return res.status(500).json({ error: 'Error publicando' });
  // Solo el id: el aliado recarga su tablón por la API, que ya filtra.
  io.to('aliados').emit('serviceRequestsChanged', { id: data.id });
  res.json({ message: 'Servicio publicado', id: data.id });
});

app.get('/services-in-search', async (req, res) => {
  const { user_email } = req.query;
  let query = supabase.from('services_in_search').select('*').order('created_at', { ascending: false });
  // Con user_email es "Mis Servicios": el dueño ve TODOS los suyos, también los
  // que un aliado ya tomó (pestaña Contratados). Antes se filtraba assigned=0
  // siempre y el servicio desaparecía de la app en cuanto un aliado lo tomaba.
  // Sin user_email es el tablón: solo los que siguen libres.
  query = user_email ? query.eq('user_email', user_email) : query.eq('assigned', 0);

  const { data, error } = await query;
  if (error) return res.status(500).json({ error: 'Error obteniendo' });
  // En el tablón no va el correo de quien publicó: cualquier cuenta lo veía.
  const filas = user_email ? data : (data || []).map(({ user_email: _, ...resto }) => resto);
  res.json({ services_in_search: filas || [] });
});

// Aquí había un PUT /services-in-search/:id/assign que dejaba a cualquier
// usuario marcar como asignada una solicitud ajena (y sacarla del tablón).
// Nadie lo llamaba: tomar solicitudes es del backend de aliados, que valida
// KYC y que siga libre.

app.delete('/services-in-search/:id', requireOwnRow('services_in_search'), async (req, res) => {
  const { user_email } = req.query;
  if (!user_email) return res.status(400).json({ error: 'Email requerido' });

  const { error } = await supabase.from('services_in_search').delete().eq('id', req.params.id).eq('user_email', user_email);
  if (error) return res.status(500).json({ error: 'Error borrando' });
  io.to('aliados').emit('serviceRequestsChanged', { id: Number(req.params.id) });
  res.json({ message: 'Eliminado exitosamente' });
});

app.put('/services-in-search/:id/status', requireOwnRow('services_in_search'), async (req, res) => {
  const { status } = req.body;
  // El cliente solo puede cancelar su solicitud o darla por finalizada. Antes
  // aceptaba cualquier texto: podía marcarla TERMINADO sin aliado, o volverla
  // EN ESPERA estando asignada. El admin no tiene ese límite.
  // Con dinero de por medio, cancelar, liberar y disputar van por sus rutas
  // de pagos.js (reembolso, payout, admin). Aquí el cliente solo puede
  // cancelar una solicitud que nadie ha tomado. El admin no tiene ese límite.
  if (req.auth?.role !== 'admin' && status !== 'CANCELADO') {
    return res.status(400).json({ error: 'Estado no permitido' });
  }
  let q = supabase.from('services_in_search').update({ status }).eq('id', req.params.id);
  if (req.auth?.role !== 'admin') q = q.eq('status', 'EN ESPERA');
  const { error } = await q;
  if (error) return res.status(500).json({ error: 'Error actualizando estado' });
  res.json({ message: 'Estado actualizado' });
});


// Chat cliente <-> aliado y propuestas (ver chat.js).
require('./chat')(app, { supabase, io });
// Pagos, cancelación, liberación y disputas (ver pagos.js).
require('./pagos')(app, { supabase, io, requireOwnRow });
require('./direccion_servicio')(app, { supabase, requireOwnRow });
require('./cupones')(app, { supabase, requireOwnRow });
require('./resenas')(app, { supabase, requireOwnRow });
require('./entregas')(app, { supabase, io });
require('./soporte')(app, { supabase, io });
require('./directorio')(app, { supabase });
require('./ubicacion')(app, { supabase });

// ==========================================
// 8. BÚSQUEDAS RECIENTES
// ==========================================

app.post('/search-history', async (req, res) => {
  const { user_email, search_query } = req.body;
  if (!user_email || !search_query) return res.status(400).json({ error: 'Faltan campos' });

  // Delete first to maintain unique search history without conflict
  await supabase.from('search_history').delete().eq('user_email', user_email).eq('query', search_query);
  
  const { data, error } = await supabase.from('search_history').insert([{ user_email, query: search_query }]).select('id').single();
  if (error) return res.status(500).json({ error: 'Error guardando búsqueda' });
  
  res.json({ message: 'Busqueda guardada exitosamente', id: data.id });
});

app.get('/search-history', async (req, res) => {
  const { user_email } = req.query;
  const { data, error } = await supabase.from('search_history').select('*').eq('user_email', user_email).order('created_at', { ascending: false }).limit(10);
  if (error) return res.status(500).json({ error: 'Error obteniendo' });

  // Map back property name purely for client compatibility
  res.json({ search_history: (data || []).map(r => ({ ...r, search_query: r.query })) });
});

app.delete('/search-history/:id', requireOwnRow('search_history'), async (req, res) => {
  const { error } = await supabase.from('search_history').delete().eq('id', req.params.id);
  if (error) return res.status(500).json({ error: 'Error eliminando' });
  res.json({ message: 'Eliminado exitosamente' });
});

app.get('/search-services', async (req, res) => {
  const { query } = req.query;
  if (!query) return res.status(400).json({ error: 'Consulta requerida' });

  // Insensible case search — solo aprobados, mismo motivo que GET /services.
  const { data, error } = await supabase
    .from('services')
    .select('id, name')
    .eq('review_status', 'approved')
    .ilike('name', `%${query}%`);
  res.json({ services: data || [] });
});

// ==========================================
// 9. ADMIN Y MAS RUTAS DE FOTOS
// ==========================================

app.get('/api/admin/photo-change-requests', async (req, res) => {
  // Ya no se puede anidar `users(...)`: la FK se quitó para que la tabla sirva
  // también a los aliados. El nombre se resuelve después, contra la tabla que
  // diga `owner_role`.
  const { data, error } = await supabase
    .from('photo_change_requests')
    .select('*')
    .order('created_at', { ascending: false });

  if (error) return res.status(500).json({ error: 'Error interno' });

  const filas = data || [];
  const correosPorRol = { user: [], ally: [] };
  for (const f of filas) (correosPorRol[f.owner_role === 'ally' ? 'ally' : 'user']).push(f.user_email);

  const [clientes, aliados] = await Promise.all([
    correosPorRol.user.length
      ? supabase.from('users').select('email, nombre, apellido, avatar_image').in('email', correosPorRol.user)
      : Promise.resolve({ data: [] }),
    correosPorRol.ally.length
      ? supabase.from('allies').select('email, nombre, apellido, avatar_image').in('email', correosPorRol.ally)
      : Promise.resolve({ data: [] })
  ]);

  const porCorreo = {
    user: Object.fromEntries((clientes.data || []).map(u => [u.email, u])),
    ally: Object.fromEntries((aliados.data || []).map(a => [a.email, a]))
  };

  // Se mantiene la estructura plana que ya esperaba el frontend del admin.
  const requests = filas.map(row => {
    const rol = row.owner_role === 'ally' ? 'ally' : 'user';
    const dueno = porCorreo[rol][row.user_email];

    return {
      id: row.id,
      user_email: row.user_email,
      owner_role: rol,
      new_avatar_image: row.new_avatar_image,
      status: row.status,
      read: row.read_at !== null,
      created_at: row.created_at,
      nombre: dueno?.nombre,
      apellido: dueno?.apellido,
      avatar_image: dueno?.avatar_image,
      read_at: row.read_at,
      rejection_reason: row.rejection_reason,
      user_notified: row.user_notified
    };
  });
  res.json({ success: true, data: requests });
});

app.put('/api/admin/photo-change-requests/:id', async (req, res) => {
  const { id } = req.params;
  const { status, rejection_reason } = req.body;
  
  if (!['approved', 'rejected'].includes(status)) return res.status(400).json({ error: 'Acción inválida' });

  const { data: request, error: fetchErr } = await supabase.from('photo_change_requests').select('*').eq('id', id).single();
  if (fetchErr || !request) return res.status(404).json({ error: 'No encontrado' });

  // Actualizar tabla requests
  await supabase.from('photo_change_requests').update({ status, rejection_reason: rejection_reason || null, updated_at: new Date().toISOString() }).eq('id', id);

  // La foto aprobada se escribe en la tabla del dueño: `users` o `allies`.
  const rolSolicitud = request.owner_role === 'ally' ? 'ally' : 'user';

  if (status === 'approved') {
    await supabase.from(tablaDe(rolSolicitud))
      .update({ avatar_image: request.new_avatar_image, avatar_color: '#78BF32', avatar_icon: 'person' })
      .eq('email', request.user_email);
    io.to(`user:${String(request.user_email).toLowerCase()}`).to('admins').emit('photoRequestUpdated', {
      id: parseInt(id),
      user_email: request.user_email,
      owner_role: rolSolicitud,
      status: 'approved',
      new_avatar_image: request.new_avatar_image // Crítico para Flutter Provider
    });
  } else {
    io.to(`user:${String(request.user_email).toLowerCase()}`).to('admins').emit('photoRequestUpdated', { id: parseInt(id), user_email: request.user_email, owner_role: rolSolicitud, status: 'rejected', rejection_reason });
  }
  
  res.json({ success: true, message: `Solicitud ${status}` });
});

app.put('/api/admin/photo-change-requests/:id/read', async (req, res) => {
  await supabase.from('photo_change_requests').update({ read_at: new Date().toISOString() }).eq('id', req.params.id).eq('status', 'pending').is('read_at', null);
  res.json({ success: true });
});

app.get('/api/user/photo-change-request/pending', async (req, res) => {
  const { user_email } = req.query;
  const { data } = await supabase.from('photo_change_requests')
    .select('id, status, rejection_reason, created_at')
    .eq('user_email', user_email)
    .eq('status', 'pending')
    .limit(1)
    .single();
    
  res.json({ success: true, data: data || null });
});

/// Borra la cuenta y todo lo que cuelga de ella.
///
/// El borrado vive en una función de Postgres (`supabase/borrar_cuenta.sql`)
/// para que corra dentro de UNA transacción. Antes eran siete borrados sueltos
/// desde acá: si uno fallaba a mitad, los anteriores ya estaban hechos y
/// quedaban filas huérfanas apuntando a un usuario inexistente.
app.delete('/users/:email', async (req, res) => {
  const { email } = req.params;

  const { data, error } = await supabase.rpc('tudu_borrar_cuenta', { p_email: email });

  if (error) {
    console.error('Error eliminando cuenta:', error.message);
    return res.status(500).json({ success: false, error: 'No pudimos eliminar tu cuenta. Intenta de nuevo.' });
  }

  if (data && data.success === false) {
    const estado = data.code === 'ACTIVE_SERVICES' ? 409 : 404;
    return res.status(estado).json({ ...data, error: data.message });
  }

  // Fotos de perfil y documentos de identidad: la carpeta del titular en cada
  // bucket. Si algo falla no se revierte la cuenta, solo queda en el log.
  // Si el mismo correo es también aliado, sus archivos (misma carpeta) se quedan.
  const { data: esAliado } = await supabase.from('allies').select('id').ilike('email', email).maybeSingle();
  const carpeta = String(email).toLowerCase().replace(/[^a-z0-9]/g, '_');
  for (const bucket of esAliado ? [] : ['avatars', 'kyc']) {
    try {
      const { data: archivos } = await supabase.storage.from(bucket).list(carpeta, { limit: 1000 });
      if (archivos?.length) {
        await supabase.storage.from(bucket).remove(archivos.map((a) => `${carpeta}/${a.name}`));
      }
    } catch (e) {
      console.error(`Eliminar cuenta: no se borraron archivos de ${bucket}:`, e.message);
    }
  }

  res.json(data || { success: true, message: 'Cuenta eliminada' });
});

// ==========================================
// 10. SESIONES DE DISPOSITIVO
// ==========================================

app.post('/device-session/check', async (req, res) => {
  const { email, device_id, device_info } = req.body;
  if (!email || !device_id) return res.status(400).json({ error: 'Faltan campos' });

  const { data: user } = await supabase.from('users').select('id').eq('email', email).single();
  if (!user) return res.status(404).json({ error: 'Usuario no encontrado' });

  const { data: session } = await supabase.from('device_sessions').select('*').eq('user_email', email).eq('device_id', device_id).single();
  if (session) {
    // Caducada por inactividad: se cierra en el momento, sin esperar al job horario.
    if (session.is_active === 1 && session.last_activity < fechaLimiteSesion()) {
      await supabase.from('device_sessions').update({ is_active: 0 }).eq('id', session.id);
      return res.json({ requires_verification: true, session_active: false, expired: true });
    }

    if (session.is_active === 1) {
      await supabase.from('device_sessions').update({ last_activity: new Date().toISOString() }).eq('id', session.id);
      return res.json({ requires_verification: false, session_active: true });
    }

    return res.json({ requires_verification: true, session_active: false });
  }

  // Dispositivo desconocido: siempre OTP. Cubre el primer ingreso y también
  // el caso de desinstalar/reinstalar la app, que borra el device_id local y
  // por lo tanto debe tratarse como un dispositivo nuevo.
  const { count } = await supabase.from('device_sessions')
    .select('id', { count: 'exact', head: true })
    .eq('user_email', email)
    .eq('is_active', 1);

  return res.json({ requires_verification: true, session_active: false, has_other_sessions: count > 0 });
});

app.post('/device-session/register', async (req, res) => {
  const { email, device_id, device_info } = req.body;
  
  // 1. Cierra automáticamente cualquier otra sesión vieja de este correo
  const { data: desplazadas } = await supabase.from('device_sessions')
    .update({ is_active: 0 })
    .eq('user_email', email)
    .neq('device_id', device_id)
    .eq('is_active', 1)
    .select('device_id');

  // 2. Upsert del dispositivo que acaba de acceder — 1 sola query
  await supabase.from('device_sessions').upsert(
    { user_email: email, device_id, device_info, is_active: 1, last_activity: new Date().toISOString() },
    { onConflict: 'user_email,device_id' }
  );

  // 3. Avisar en el acto a los equipos desplazados, en vez de que ellos
  //    pregunten cada 30 segundos. El aviso llega solo a su sala.
  for (const s of desplazadas || []) {
    io.to(salaDispositivo(email, s.device_id)).emit('sessionClosed', {
      reason: 'other_device',
      device_id: s.device_id
    });
  }

  res.json({ success: true, closed_sessions: (desplazadas || []).length });
});

app.get('/device-session/status', async (req, res) => {
  const { email, device_id } = req.query;
  const { data: session } = await supabase.from('device_sessions').select('id, is_active, last_activity').eq('user_email', email).eq('device_id', device_id).single();

  if (session && session.is_active === 1 && session.last_activity < fechaLimiteSesion()) {
    // Caducó por inactividad: no es un cierre remoto, es tiempo cumplido.
    await supabase.from('device_sessions').update({ is_active: 0 }).eq('id', session.id);
    return res.json({ is_active: false, closed_remotely: false, expired: true });
  }

  if (session && session.is_active === 1) {
    return res.json({ is_active: true, closed_remotely: false });
  }

  // Solo es un cierre remoto si OTRO dispositivo tiene la sesión activa ahora mismo.
  // Sin fila, o sin ningún otro activo, es simplemente "no hay sesión": el cliente
  // debe volver al login sin acusar de que entraron desde otro lado.
  const { count } = await supabase.from('device_sessions')
    .select('id', { count: 'exact', head: true })
    .eq('user_email', email)
    .eq('is_active', 1)
    .neq('device_id', device_id);

  res.json({ is_active: false, closed_remotely: count > 0 });
});

app.post('/device-session/logout', async (req, res) => {
  const { email, device_id } = req.body;
  await supabase.from('device_sessions').update({ is_active: 0 }).eq('user_email', email).eq('device_id', device_id);
  res.json({ success: true });
});

app.get('/device-session/list', async (req, res) => {
  const { email, current_device_id } = req.query;
  const { data } = await supabase.from('device_sessions').select('*').eq('user_email', email).order('last_activity', { ascending: false });
  
  const sessions = (data || []).map(row => ({
    id: row.id, device_id: row.device_id, device_info: row.device_info, last_activity: row.last_activity, is_active: row.is_active, is_current: row.device_id === current_device_id
  }));
  res.json({ sessions });
});

app.post('/device-session/close-others', async (req, res) => {
  const { email, keep_device_id } = req.body;
  const { data: cerradas } = await supabase.from('device_sessions')
    .update({ is_active: 0 })
    .eq('user_email', email)
    .neq('device_id', keep_device_id)
    .eq('is_active', 1)
    .select('device_id');

  for (const s of cerradas || []) {
    io.to(salaDispositivo(email, s.device_id)).emit('sessionClosed', {
      reason: 'closed_by_user',
      device_id: s.device_id
    });
  }

  res.json({ success: true, closed_count: (cerradas || []).length });
});


// Arrancar server permanentemente
server.listen(PORT, '0.0.0.0', () => {
  console.log(`Backend Users corriendo en puerto ${PORT} usando SUPABASE 🚀`);
  avisarConfiguracion('users');
});
