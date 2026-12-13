const express = require('express');
const cors = require('cors');
const compression = require('compression'); // Acelera cargas de Base64 reduciendo 80%
const { corsOptions, corsSocket, avisarConfiguracion } = require('./cors_config');
const { subirImagen, borrarImagen, urlFirmada } = require('./storage');
const { revisarImagen } = require('./imagen_contacto');
require('./moderacion_imagen').precargar();
require('dotenv').config();
require('./prod_check')([]);
const { netoDesdeBruto } = require('./comision');
const { createClient } = require('@supabase/supabase-js');

const http = require('http');
const { Server } = require('socket.io');

const app = express();
app.use(compression());
const PORT = process.env.PORT || 3002;
const server = http.createServer(app);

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

/// Sala privada de un dispositivo, para avisarle solo a él que perdió la sesión.
function salaDispositivo(email, deviceId) {
  return `device:${String(email).toLowerCase()}:${deviceId}`;
}

// Socket.io connection handler para monitoreo de Aliados
io.on('connection', (socket) => {
  const auth = socket.handshake.auth || {};

  const email = socket.data.auth.email;

  // El panel de administración entra con un token de rol `admin`: no es un
  // aliado, no tiene dispositivo registrado y lo único que necesita es la sala
  // desde la que se avisa de lo que hay por revisar.
  if (socket.data.auth.role === 'admin') {
    socket.join('admins');
    console.log(`🛡️  Panel de administración conectado: [${email}]`);
    socket.on('disconnect', () => {
      console.log(`🔌 Panel de administración desconectado: [${email}]`);
    });
    return;
  }

  const deviceId = socket.data.auth.device_id || auth.device_id;
  socket.join(`ally:${String(email).toLowerCase()}`);
  if (deviceId) socket.join(salaDispositivo(email, deviceId));

  let deviceName = 'Cliente Web o Emulador';

  try {
    if (auth.device && typeof auth.device === 'string' && auth.device !== '{}') {
      const devInfo = JSON.parse(auth.device);
      deviceName = devInfo.model || devInfo.name || devInfo.platform || deviceName;
    } else if (auth.device && typeof auth.device === 'object') {
      deviceName = auth.device.model || auth.device.name || auth.device.platform || deviceName;
    }
  } catch(e) {
    console.error('Error parseando device info:', e);
  }

  console.log(`📱 Conexión en vivo -> Aliado: [${email}] | Equipo: [${deviceName}]`);

  socket.on('disconnect', () => {
    console.log(`🔌 Desconectado -> Aliado: [${email}] | Equipo: [${deviceName}]`);
  });
});

// Middleware
app.use(cors(corsOptions));
// 50mb como en los otros dos backends: por acá entran fotos en base64 (KYC,
// pruebas del portafolio). Con el límite por defecto de body-parser (100kb)
// cualquier foto real de la galería hacía fallar el POST con
// `PayloadTooLargeError`; solo pasaban las de prueba del simulador, que son
// diminutas.
app.use(express.json({ limit: '50mb' }));
app.use(express.urlencoded({ limit: '50mb', extended: true }));

const { signSession, requireAuth, createRefreshHandler, authenticateSocket } = require('./auth');
const { limiteEnvioOtp, limiteVerificacionOtp } = require('./rate_limit');
const { smsConfigurado, emitirCodigo, comprobarCodigo } = require('./sms_otp');

// El socket exige el mismo JWT que la API REST.
io.use(authenticateSocket);

// Código maestro de desarrollo. Solo sirve con DEV_MODE=true.
const OTP_DEV = process.env.DEV_OTP || '123456';

// Rutas sin token: las que sirven para obtenerlo y los catálogos públicos.
const RUTAS_PUBLICAS = [
  '/send-otp',
  '/verify-otp',
  '/check-ally',
  '/services',
  '/categories',
  '/countries',
  '/ally-device-session/check',
  '/auth/refresh'
];

function esRutaPublica(path) {
  return RUTAS_PUBLICAS.some(r => path === r || path.startsWith(r + '/'));
}

const CAMPOS_DUENO = ['email', 'ally_email', 'user_email'];

// 1. Todo lo demás exige token válido.
app.use((req, res, next) => {
  if (esRutaPublica(req.path)) return next();
  return requireAuth(req, res, next);
});

// 2. Nadie opera sobre la cuenta de otro.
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

  for (const segmento of decodeURIComponent(req.path).split('/')) {
    if (segmento.includes('@') && segmento.toLowerCase() !== propio) {
      return res.status(403).json({ error: 'No puedes operar sobre otra cuenta', code: 'FORBIDDEN' });
    }
  }

  next();
});

// 3. El área de administración exige rol admin, no basta con estar logueado.
//    El JWT se firma con el mismo secreto en los tres backends, así que el token
//    que emite el panel al iniciar sesión vale también aquí.
app.use('/api/admin', (req, res, next) => {
  if (req.auth && req.auth.role === 'admin') return next();
  return res.status(403).json({ error: 'Se requiere rol de administrador', code: 'NOT_ADMIN' });
});

// Una sesión sin actividad durante este tiempo caduca y vuelve a pedir OTP.
const SESSION_MAX_IDLE_DAYS = 180;

// Un registro de aliado a medias (sin cédula enviada) se descarta pasado este tiempo.
// La ventana existe para que quien cierre la app a mitad del registro y vuelva
// al rato siga donde iba, en vez de tener que escribir todo de nuevo.
const REGISTRO_INCOMPLETO_MAX_DIAS = 7;

function fechaLimiteSesion() {
  return new Date(Date.now() - SESSION_MAX_IDLE_DAYS * 24 * 60 * 60 * 1000).toISOString();
}

function fechaLimiteRegistroIncompleto() {
  return new Date(Date.now() - REGISTRO_INCOMPLETO_MAX_DIAS * 24 * 60 * 60 * 1000).toISOString();
}

/// Palabras de un texto. El mínimo de la frase y del resumen se cuenta en
/// palabras, no en caracteres: 15 caracteres es una palabra larga, 15 palabras
/// es una experiencia contada.
function contarPalabras(texto) {
  return String(texto || '').trim().split(/\s+/).filter(Boolean).length;
}

// ¿El texto trae datos de contacto? El perfil del aliado es público: un
// teléfono o una dirección ahí sacan la conversación (y el pago) fuera de la
// app. La app ya lo bloquea al escribir, pero la validación real va acá, que es
// lo que un cliente modificado no puede saltarse.
function tieneDatosDeContacto(texto) {
  const t = String(texto || '').toLowerCase();

  if (/[\w.\-]+@[\w\-]+\.\w+/.test(t)) return true;          // correo
  if (/(https?:\/\/|www\.)/.test(t)) return true;            // enlace
  if (/\d{7,}/.test(t.replace(/[\s\-.()+]/g, ''))) return true; // teléfono

  // Dirección: "cra 15 #45-30", "calle 80", "mz 4 lote 2"...
  if (/\b(calle|cll|carrera|cra|kra|krr|avenida|av|autopista|diagonal|diag|transversal|trans|tv|manzana|mz|lote|apto|apartamento|barrio|conjunto)\b\.?\s*\d/.test(t)) return true;
  if (/#\s*\d/.test(t)) return true;

  return false;
}

// Cierra sesiones de aliado sin actividad reciente.
async function expirarSesionesInactivas() {
  const { data, error } = await supabase
    .from('ally_device_sessions')
    .update({ is_active: 0 })
    .eq('is_active', 1)
    .lt('last_activity', fechaLimiteSesion())
    .select('id');

  if (!error && data && data.length > 0) {
    console.log(`🧹 SESIONES: ${data.length} sesiones de aliado caducadas por ${SESSION_MAX_IDLE_DAYS} días sin actividad.`);
  }
}

// Borra registros de aliado abandonados: viejos y sin cédula enviada nunca.
// Los que están en 'submitted' o 'approved' no se tocan jamás: esa persona ya
// se identificó ante la empresa y solo está esperando respuesta.
async function limpiarRegistrosAbandonados() {
  const { data: abandonados, error } = await supabase
    .from('allies')
    .select('email')
    .not('kyc_status', 'in', '("submitted","approved")')
    .lt('created_at', fechaLimiteRegistroIncompleto());

  if (error || !abandonados || abandonados.length === 0) return;

  const emails = abandonados.map(a => a.email);
  await supabase.from('ally_service_profiles').delete().in('ally_email', emails);
  await supabase.from('allies').delete().in('email', emails);
  console.log(`🧹 REGISTROS: ${emails.length} registros de aliado abandonados (>${REGISTRO_INCOMPLETO_MAX_DIAS} días sin cédula) eliminados.`);
}

/// El mantenimiento real corre en la base con pg_cron (ver `supabase/cron.sql`).
/// Este respaldo en proceso solo se activa con MANTENIMIENTO_EN_PROCESO=true,
/// pensado para desarrollo local: un setInterval muere con el proceso y se
/// duplica si hay varias instancias del backend.
const MANTENIMIENTO_EN_PROCESO = process.env.MANTENIMIENTO_EN_PROCESO === 'true';

function programarMantenimiento(nombre, tarea) {
  if (!MANTENIMIENTO_EN_PROCESO) return;
  tarea();
  setInterval(tarea, 1000 * 60 * 60);
  console.log(`⏱  Mantenimiento en proceso activo: ${nombre} (cada hora). En producción esto lo hace pg_cron.`);
}

programarMantenimiento('caducidad de sesiones', expirarSesionesInactivas);
programarMantenimiento('registros abandonados', limpiarRegistrosAbandonados);

// Almacenamiento temporal de OTPs
const otpStore = new Map();

// Generar OTP de 6 dígitos
function generateOTP() {
  return Math.floor(100000 + Math.random() * 900000).toString();
}

// ==========================================
// 1. AUTENTICACIÓN
// ==========================================

app.post('/send-otp', limiteEnvioOtp, async (req, res) => {
  const { email } = req.body;
  if (!email) return res.status(400).json({ error: 'Email es requerido' });

  // MODO DESARROLLO: no se envía correo y se entra con el OTP maestro.
  // Solo con DEV_MODE=true, que nunca debe estar puesto en producción.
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

  // MODO DESARROLLO: OTP maestro con cualquier correo, solo si DEV_MODE=true.
  // Antes este atajo estaba SIEMPRE activo y sin condición de entorno: cualquiera
  // entraba a cualquier cuenta escribiendo 123456.
  if (process.env.DEV_MODE === 'true' && otp === OTP_DEV) {
    return res.json({
      message: 'OTP verificado en modo desarrollo',
      ...signSession({ email, role: 'ally', device_id }),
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

  // Identidad probada: se emite el token para el resto de peticiones.
  res.json({
    message: 'OTP verificado exitosamente mediante Supabase',
    ...signSession({ email, role: 'ally', device_id })
  });
});

/// Canjea el refresh token por un acceso nuevo, comprobando contra la base que
/// la sesión de ese dispositivo siga viva. Eso es lo que hace revocable el acceso.
app.post('/auth/refresh', createRefreshHandler(async ({ email, device_id }) => {
  if (!device_id) return false;

  const { data } = await supabase
    .from('ally_device_sessions')
    .select('is_active, last_activity')
    .eq('ally_email', email)
    .eq('device_id', device_id)
    .single();

  if (!data || data.is_active !== 1) return false;
  return data.last_activity >= fechaLimiteSesion();
}));

// ==========================================
// 2. ALIADOS
// ==========================================

app.post('/check-ally', async (req, res) => {
  const { email, on_login } = req.body;
  if (!email) return res.status(400).json({ error: 'Email requerido' });

  const { data: ally, error } = await supabase
    .from('allies')
    .select(`
      id, nombre, apellido, fecha_nacimiento, kyc_status, kyc_reviewer_note, created_at,
      avatar_image, nombre_comercial, frase_presentacion, resumen
    `)
    .eq('email', email)
    .single();
  if (error && error.code !== 'PGRST116') return res.status(500).json({ error: 'Error verificando' });

  if (!ally) {
    return res.json({ exists: false, partial: 'personal', kyc_status: null });
  }

  const kyc = ally.kyc_status || 'pending';
  const identificado = kyc === 'submitted' || kyc === 'approved';

  // Registro abandonado: entró alguna vez, dejó datos a medias y NUNCA llegó a
  // enviar la cédula. Se descarta y arranca limpio desde el formulario, pero
  // solo si además ya pasó la ventana de gracia: quien escribió su nombre,
  // cerró la app y volvió al rato continúa donde iba, sin repetir nada.
  //
  // Se hace únicamente en el login (`on_login`), no en los refrescos de estado,
  // para que un chequeo a mitad del onboarding no borre lo recién guardado.
  const registroVencido = ally.created_at < fechaLimiteRegistroIncompleto();

  if (on_login === true && !identificado && registroVencido) {
    await supabase.from('ally_service_profiles').delete().eq('ally_email', email);
    await supabase.from('allies').delete().eq('email', email);
    console.log(`🧹 Registro incompleto descartado al iniciar sesión: ${email} (kyc_status=${kyc})`);
    return res.json({ exists: false, partial: 'personal', kyc_status: null, reset: true });
  }

  // 1. Sin datos personales mínimos (nombre + apellido) → hay que pedirlos.
  //    `fecha_nacimiento` no entra en esta condición a propósito: si ya nos dio
  //    el nombre, no se lo volvemos a pedir dentro del mismo onboarding.
  if (!ally.nombre || !ally.apellido) {
    return res.json({ exists: false, partial: 'personal', kyc_status: kyc });
  }

  // 2. Ya tiene datos personales. Si todavía no subió cédula, ese es el paso.
  //    Si viene de un rechazo, viaja el motivo: sin él el aliado ve el mismo
  //    formulario otra vez sin saber qué corregir y vuelve a mandar lo mismo.
  if (!identificado) {
    return res.json({
      exists: false,
      partial: 'kyc',
      kyc_status: kyc,
      kyc_reviewer_note: kyc === 'rejected' ? ally.kyc_reviewer_note : null,
      ally
    });
  }

  // 3. Documentos enviados. Antes del primer servicio se pide una sola vez el
  //    perfil comercial: cómo se presenta y su experiencia. Describe al aliado,
  //    no al servicio, así que no tiene sentido volver a pedirlo por cada uno.
  const perfilCompleto = ally.nombre_comercial && ally.frase_presentacion && ally.resumen;
  if (!perfilCompleto) {
    return res.json({ exists: false, partial: 'profile', kyc_status: kyc, ally });
  }

  // 4. Falta el perfil del primer servicio.
  //    La tabla guarda `ally_email`, no `ally_id` — consultar por `ally_id` nunca encontraba nada.
  const { data: services } = await supabase
    .from('ally_service_profiles')
    .select('id')
    .eq('ally_email', email)
    .limit(1);

  const tieneServicio = services && services.length > 0;

  if (!tieneServicio) {
    // Se deja seguir el onboarding sin esperar la aprobación del admin:
    // bloquear acá dejaría al aliado atrapado a mitad del registro.
    return res.json({ exists: false, partial: 'service', kyc_status: kyc, ally });
  }

  // 4. Onboarding completo. Solo entra al home si el admin ya aprobó el KYC;
  //    si no, pantalla de "tu cuenta está siendo verificada" — nunca el formulario otra vez.
  if (kyc !== 'approved') {
    return res.json({ exists: false, partial: 'kyc_pending', kyc_status: kyc, ally });
  }

  return res.json({ exists: true, ally, kyc_status: kyc });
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

app.post('/register-ally', async (req, res) => {
  const { email, nombre, apellido, fecha_nacimiento } = req.body;
  if (!email || !nombre || !apellido) return res.status(400).json({ error: 'Faltan campos' });
  if (!fecha_nacimiento) return res.status(400).json({ error: 'Falta la fecha de nacimiento' });

  if (!esMayorDeEdad(fecha_nacimiento)) {
    return res.status(400).json({
      error: 'Debes ser mayor de 18 años para ser aliado',
      code: 'MENOR_DE_EDAD'
    });
  }

  console.log(`📝 Registrando/Actualizando aliado: ${email}`);

  // Usamos upsert para que si ya existe en la tabla 'allies' (por el OTP previo), 
  // simplemente actualicemos sus datos personales.
  // OJO: la tabla `allies` no tiene columna `updated_at`. Escribirla hace que
  // Supabase responda "Could not find the 'updated_at' column" y el registro falle entero.
  const { data, error } = await supabase.from('allies').upsert([{
    email,
    nombre,
    apellido,
    fecha_nacimiento: fecha_nacimiento || null
  }], {
    onConflict: 'email',
    ignoreDuplicates: false 
  }).select('id').single();

  if (error) {
    console.error('❌ Error Supabase al registrar aliado:', error);
    return res.status(400).json({ 
      error: `Error guardando datos: ${error.message || 'Error desconocido'}` 
    });
  }

  res.json({ message: 'Aliado registrado correctamente', id: data.id });
});

// Subir documentos KYC
app.post('/ally-kyc', async (req, res) => {
  const { email, cedula_frente, cedula_reverso, selfie } = req.body;
  if (!email) return res.status(400).json({ error: 'Email requerido' });

  // Los documentos de identidad van al bucket PRIVADO `kyc`: en la fila queda
  // solo la ruta, y para verlos hay que pedir una URL firmada al backend.
  // Guardarlos en base64 dentro de la tabla los exponía en cualquier `select *`.
  const [frente, reverso, foto] = await Promise.all([
    subirImagen(supabase, { bucket: 'kyc', dueno: email, etiqueta: 'cedula-frente', valor: cedula_frente }),
    subirImagen(supabase, { bucket: 'kyc', dueno: email, etiqueta: 'cedula-reverso', valor: cedula_reverso }),
    subirImagen(supabase, { bucket: 'kyc', dueno: email, etiqueta: 'selfie', valor: selfie })
  ]);

  const { error } = await supabase.from('allies').update({
    kyc_cedula_frente: frente || null,
    kyc_cedula_reverso: reverso || null,
    kyc_selfie: foto || null,
    kyc_status: 'submitted',
    kyc_submitted_at: new Date().toISOString()
  }).eq('email', email);

  if (error) return res.status(500).json({ error: 'Error guardando KYC' });
  res.json({ message: 'Documentos KYC enviados para revisión' });
});

/// Perfil comercial del aliado: cómo se presenta al usuario. Se pide una sola
/// vez, entre el KYC y el primer servicio.
///
/// La foto NO se guarda acá: pasa por la misma revisión del admin que la de un
/// cliente (`POST /api/photo-change-request` en el backend de users, puerto
/// 3000). `avatar_image` solo se llena cuando el admin aprueba.
app.post('/ally-profile', async (req, res) => {
  const { email, nombre_comercial, frase_presentacion, resumen } = req.body;

  if (!email) return res.status(400).json({ error: 'Email requerido' });
  if (!nombre_comercial || nombre_comercial.trim().length < 3) {
    return res.status(400).json({ error: 'El nombre comercial debe tener al menos 3 caracteres' });
  }
  if (!frase_presentacion || contarPalabras(frase_presentacion) < 3) {
    return res.status(400).json({ error: 'La frase de presentación debe tener al menos 3 palabras' });
  }
  if (!resumen || contarPalabras(resumen) < 15) {
    return res.status(400).json({ error: 'El resumen debe tener al menos 15 palabras' });
  }

  const conContacto = [nombre_comercial, frase_presentacion, resumen]
    .some(tieneDatosDeContacto);

  if (conContacto) {
    return res.status(400).json({
      error: 'El perfil no puede incluir teléfonos, direcciones, correos ni enlaces',
      code: 'DATOS_DE_CONTACTO'
    });
  }

  const cambios = {
    nombre_comercial: nombre_comercial.trim(),
    frase_presentacion: frase_presentacion.trim(),
    resumen: resumen.trim()
  };

  // ¿Es el perfil inicial o una edición? El inicial se escribe directo: el
  // aliado todavía está en revisión de KYC, no aparece en búsquedas y su texto
  // se mira junto con la cuenta. Una edición posterior, en cambio, cambiaría en
  // caliente lo que ya leen los usuarios, así que va a la cola del admin.
  const { data: actual } = await supabase
    .from('allies')
    .select('nombre_comercial, frase_presentacion, resumen')
    .eq('email', email)
    .maybeSingle();

  const yaTienePerfil = !!(actual && actual.nombre_comercial);

  if (yaTienePerfil) {
    const sinCambios =
      actual.nombre_comercial === cambios.nombre_comercial &&
      actual.frase_presentacion === cambios.frase_presentacion &&
      actual.resumen === cambios.resumen;

    if (sinCambios) {
      return res.json({ message: 'Sin cambios', status: 'unchanged' });
    }

    const { data: pendiente } = await supabase
      .from('ally_profile_change_requests')
      .select('id')
      .eq('ally_email', email)
      .eq('status', 'pending')
      .maybeSingle();

    if (pendiente) {
      return res.status(409).json({
        error: 'Ya tienes un cambio de perfil en revisión. Espera la respuesta.',
        code: 'CAMBIO_EN_REVISION'
      });
    }

    // El nombre comercial es único: se comprueba también acá para no dejar al
    // admin aprobando algo que el índice va a rechazar.
    const { data: tomadoPorOtro } = await supabase
      .from('allies')
      .select('email')
      .ilike('nombre_comercial', cambios.nombre_comercial)
      .neq('email', email)
      .maybeSingle();

    if (tomadoPorOtro) {
      return res.status(409).json({
        error: 'Ese nombre comercial ya está en uso. Elige otro.',
        code: 'NOMBRE_COMERCIAL_EN_USO'
      });
    }

    const { data: solicitud, error: errorSolicitud } = await supabase
      .from('ally_profile_change_requests')
      .insert([{ ally_email: email, ...cambios }])
      .select('id, created_at')
      .single();

    if (errorSolicitud) {
      console.error('Error creando solicitud de perfil:', errorSolicitud.message);
      return res.status(500).json({ error: 'Error enviando el cambio a revisión' });
    }

    // Solo al panel: es una cola de revisión, no le importa a ningún aliado.
    io.to('admins').emit('newAllyProfileChangeRequest', {
      id: solicitud.id,
      ally_email: email
    });

    console.log(`📝 Cambio de perfil a revisión: ${email}`);
    return res.json({
      message: 'Tu cambio quedó en revisión',
      status: 'pending_review',
      request_id: solicitud.id
    });
  }

  // El nombre comercial identifica al aliado frente al usuario, así que no se
  // repite (índice único sobre `lower(trim(...))`). Se comprueba antes para
  // responder algo claro; el índice queda igual como red de seguridad ante dos
  // registros simultáneos, y ese caso se traduce abajo.
  const { data: tomado } = await supabase
    .from('allies')
    .select('email')
    .ilike('nombre_comercial', cambios.nombre_comercial)
    .neq('email', email)
    .maybeSingle();

  if (tomado) {
    return res.status(409).json({
      error: 'Ese nombre comercial ya está en uso. Elige otro.',
      code: 'NOMBRE_COMERCIAL_EN_USO'
    });
  }

  const { data, error } = await supabase
    .from('allies')
    .update(cambios)
    .eq('email', email)
    .select('email, nombre_comercial, frase_presentacion, resumen, avatar_image')
    .single();

  if (error || !data) {
    console.error('Error guardando perfil del aliado:', error?.message);

    // Carrera: otro aliado registró el mismo nombre entre la comprobación de
    // arriba y este update. Es corregible por el aliado, así que va como 409.
    if (error?.code === '23505') {
      return res.status(409).json({
        error: 'Ese nombre comercial ya está en uso. Elige otro.',
        code: 'NOMBRE_COMERCIAL_EN_USO'
      });
    }

    return res.status(500).json({ error: 'Error guardando el perfil' });
  }

  console.log(`👤 Perfil comercial guardado: ${email}`);
  res.json({ message: 'Perfil guardado', data });
});

/// País por prefijo de marcación, para volver a pintar la bandera del selector
/// de teléfono. Mismo endpoint que el backend de users, contra la misma tabla:
/// el catálogo es de solo lectura, así que va como ruta pública.
app.get('/countries/by-dial/:dial', async (req, res) => {
  const prefijo = String(req.params.dial || '').replace(/^\+/, '');

  const { data, error } = await supabase
    .from('countries')
    .select('iso_code, name, dial_code')
    .or(`dial_code.eq.+${prefijo},dial_code.eq.${prefijo}`)
    .limit(1)
    .maybeSingle();

  if (error) {
    console.error('Error buscando país por prefijo:', error.message);
    return res.status(500).json({ error: 'Error consultando el país' });
  }

  if (!data) return res.status(404).json({ error: 'País no encontrado' });

  res.json(data);
});

// ==========================================
//  VERIFICACIÓN DEL TELÉFONO POR SMS
// ==========================================
//
// Mismo flujo que en la app de usuarios: el número no cuenta como verificado
// hasta que el aliado demuestra que lo controla. Con Twilio configurado llega
// un SMS real; sin credenciales y con DEV_MODE=true no se manda nada y vale el
// código maestro (`DEV_OTP`, 123456 por defecto). Sin ninguna de las dos cosas
// responde 501 en vez de fingir que funcionó.

app.post('/allies/phone/send-otp', limiteEnvioOtp, async (req, res) => {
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
app.post('/allies/phone/verify-otp', limiteVerificacionOtp, async (req, res) => {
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

  const { error } = await supabase
    .from('allies')
    .update({
      phone: telefonoCompleto,
      country_code,
      country_name: country_name || null,
      phone_number,
      phone_verified_at: new Date().toISOString()
    })
    .eq('email', email);

  if (error) {
    console.error('Error guardando teléfono verificado:', error.message);
    return res.status(500).json({ error: 'Error guardando el teléfono' });
  }

  console.log(`📱 Teléfono verificado: ${email}`);
  res.json({ success: true, phone: telefonoCompleto });
});

/// Datos de contacto del aliado: teléfono y género.
///
/// Van aparte del perfil comercial a propósito. El perfil es público y por eso
/// pasa por revisión; esto no lo ve ningún usuario, así que se guarda directo.
/// Nombre, apellidos y fecha de nacimiento no entran acá: los fija el KYC.
app.put('/ally-contact', async (req, res) => {
  const { email, phone, country_code, country_name, phone_number, genero } = req.body;

  if (!email) return res.status(400).json({ error: 'Email requerido' });

  const numero = String(phone_number || '').trim();
  if (numero && numero.replace(/\D/g, '').length < 6) {
    return res.status(400).json({ error: 'El número de teléfono es muy corto' });
  }

  const { data, error } = await supabase
    .from('allies')
    .update({
      phone: phone ? String(phone).trim() : null,
      country_code: country_code || null,
      country_name: country_name || null,
      phone_number: numero || null,
      genero: genero || null
    })
    .eq('email', email)
    .select('email, phone, country_code, country_name, phone_number, genero')
    .single();

  if (error || !data) {
    console.error('Error guardando contacto del aliado:', error?.message);
    return res.status(500).json({ error: 'Error guardando tus datos' });
  }

  console.log(`📇 Contacto actualizado: ${email}`);
  res.json({ message: 'Datos guardados', data });
});

/// Estado del cambio de perfil de un aliado.
///
/// Devuelve la solicitud en revisión, si la hay, y si no, la última resuelta
/// que el aliado todavía no vio — así la app puede decir "te lo aprobaron" o
/// "te lo rechazaron por esto" la próxima vez que entre.
app.get('/ally-profile-request', async (req, res) => {
  const email = req.query.email;
  if (!email) return res.status(400).json({ error: 'Email requerido' });

  const { data: pendiente, error } = await supabase
    .from('ally_profile_change_requests')
    .select('*')
    .eq('ally_email', email)
    .eq('status', 'pending')
    .maybeSingle();

  if (error) {
    console.error('Error leyendo solicitud de perfil:', error.message);
    return res.status(500).json({ error: 'Error consultando el estado' });
  }

  if (pendiente) return res.json({ request: pendiente });

  const { data: resuelta } = await supabase
    .from('ally_profile_change_requests')
    .select('*')
    .eq('ally_email', email)
    .eq('ally_notified', false)
    .in('status', ['approved', 'rejected'])
    .order('reviewed_at', { ascending: false })
    .limit(1)
    .maybeSingle();

  res.json({ request: resuelta || null });
});

/// El aliado ya vio el resultado: no se le repite el aviso.
app.put('/ally-profile-request/:id/notified', async (req, res) => {
  const { error } = await supabase
    .from('ally_profile_change_requests')
    .update({ ally_notified: true })
    .eq('id', req.params.id);

  if (error) {
    console.error('Error marcando solicitud como vista:', error.message);
    return res.status(500).json({ error: 'Error actualizando la solicitud' });
  }

  res.json({ success: true });
});

// Guardar perfil del primer servicio del aliado
// El portafolio es por (aliado, servicio): aunque el servicio del catálogo ya
// exista (lo haya propuesto otro aliado), cada aliado prueba con sus propias
// fotos que él hace ese trabajo. Sin esto, un aliado podía ofrecer un servicio
// ajeno sin mostrar nunca evidencia propia.

// Fotos del portafolio y de los servicios propuestos: las ven los clientes, así
// que antes de guardar nada pasan el mismo filtro que el chat (contenido
// sexual, datos de contacto, QR). Las que ya son URL (fotos guardadas antes)
// no se vuelven a revisar.
async function revisarFotosPortafolio(req, res, next) {
  const lista = Array.isArray(req.body?.images) ? req.body.images : [];
  for (const img of lista) {
    const valor = String(img || '');
    if (/^https?:\/\//.test(valor)) continue;
    const buffer = Buffer.from(valor.replace(/^data:image\/\w+;base64,/, ''), 'base64');
    if (buffer.length < 100) return res.status(400).json({ error: 'Una foto está vacía.' });
    if (buffer.length > 8 * 1024 * 1024) return res.status(413).json({ error: 'Cada foto debe pesar menos de 8 MB.' });
    let h;
    try { h = await revisarImagen(buffer); } catch { h = { motivo: 'ilegible' }; }
    if (h?.motivo === 'contenido_sexual') {
      return res.status(422).json({ error: 'Una foto no cumple las normas de TuDu. Quítala y vuelve a intentar.', code: 'PHOTO_REJECTED' });
    }
    if (h?.motivo === 'ilegible') {
      return res.status(422).json({ error: 'No pudimos revisar una de las fotos. Prueba con otra.', code: 'PHOTO_REJECTED' });
    }
    if (h) {
      return res.status(422).json({ error: 'Las fotos no pueden tener números, correos, redes sociales ni códigos QR.', code: 'CONTACT_BLOCKED' });
    }
  }
  next();
}

app.post('/ally-service-profile', revisarFotosPortafolio, async (req, res) => {
  const { email, service_id, nombre_comercial, frase_presentacion, resumen, images } = req.body;
  if (!email || !service_id) return res.status(400).json({ error: 'Faltan campos' });

  const lista = Array.isArray(images) ? images : [];
  if (lista.length > 5) return res.status(400).json({ error: 'Máximo 5 fotos' });

  if (lista.length === 0) {
    // Puede que ya tenga fotos de cuando propuso este mismo servicio nuevo
    // (POST /services, mismo ally_email + service_id) — no se le vuelve a pedir.
    const { count } = await supabase
      .from('ally_portfolio_items')
      .select('id', { count: 'exact', head: true })
      .eq('service_id', service_id)
      .eq('ally_email', email);
    if (!count) return res.status(400).json({ error: 'Sube al menos una foto de un trabajo real que hayas hecho' });
  }

  // El perfil comercial se llenó una vez en el paso previo al primer servicio.
  // Se copia acá para que `/category-offers` (backend de users) siga leyendo de
  // `ally_service_profiles` como siempre. El body puede traerlos igual: así el
  // endpoint sirve tal cual para clientes viejos.
  const { data: perfilAliado } = await supabase
    .from('allies')
    .select('nombre_comercial, frase_presentacion, resumen')
    .eq('email', email)
    .single();

  const { error } = await supabase.from('ally_service_profiles').insert([{
    ally_email: email,
    service_id,
    nombre_comercial: nombre_comercial || perfilAliado?.nombre_comercial || null,
    frase_presentacion: frase_presentacion || perfilAliado?.frase_presentacion || null,
    resumen: resumen || perfilAliado?.resumen || null,
    created_at: new Date().toISOString()
  }]);

  if (error) return res.status(500).json({ error: 'Error guardando perfil de servicio' });

  const subidas = await Promise.all(
    lista.map((img, i) => subirImagen(supabase, {
      bucket: 'portfolio',
      dueno: email,
      etiqueta: `trabajo-${i}`,
      valor: img
    }))
  );

  const filas = subidas
    .filter(url => url)
    .map(url => ({ service_id, ally_email: email, image_path: url }));

  if (filas.length > 0) {
    const { error: errorFotos } = await supabase.from('ally_portfolio_items').insert(filas);
    if (errorFotos) console.error('Error guardando pruebas del perfil:', errorFotos.message);
  }

  res.json({ message: 'Perfil de servicio creado exitosamente' });
});

// Los servicios propios del aliado — para la pestaña "Mis servicios".
app.get('/ally-service-profiles', async (req, res) => {
  const { ally_email } = req.query;
  if (!ally_email) return res.status(400).json({ error: 'Email requerido' });

  const { data: perfiles, error } = await supabase
    .from('ally_service_profiles')
    .select('*')
    .eq('ally_email', ally_email)
    .order('created_at', { ascending: false });

  if (error) return res.status(500).json({ error: 'Error obteniendo servicios' });
  if (!perfiles || perfiles.length === 0) return res.json({ profiles: [] });

  // `admin_note` y el estado de la categoría viajan a propósito: sin ellos el
  // aliado ve "Rechazado" sin saber por qué, ni se entera de que lo que sigue
  // pendiente es la categoría que propuso y no su servicio.
  const serviceIds = [...new Set(perfiles.map(p => p.service_id))];
  const { data: servicios } = await supabase
    .from('services')
    .select(`
      id, name, description, review_status, admin_note, rejected_fields, reviewed_at, category_id,
      category:categories ( id, name, review_status, admin_note )
    `)
    .in('id', serviceIds);

  const servicioPorId = Object.fromEntries((servicios || []).map(s => [s.id, s]));
  const resultado = perfiles.map(p => ({ ...p, service: servicioPorId[p.service_id] || null }));

  res.json({ profiles: resultado });
});



// ==========================================
//  REVISIÓN DE KYC (PANEL DE ADMINISTRACIÓN)
// ==========================================
//
// Hasta ahora los aliados subían la cédula y quedaban en `submitted` para
// siempre: no existía forma de aprobarlos salvo editar la fila a mano.

/// Estados que el administrador puede asignar al revisar.
const ESTADOS_KYC_REVISION = ['approved', 'rejected'];

/// Lista de aliados para revisar.
/// `?estado=submitted` (por defecto) trae los pendientes; `?estado=todos`, todos.
///
/// No devuelve las imágenes: son megas por aliado y en el listado no se ven.
/// Para eso está el detalle.
app.get('/api/admin/kyc', async (req, res) => {
  const estado = req.query.estado || 'submitted';

  let consulta = supabase
    .from('allies')
    .select('id, email, nombre, apellido, fecha_nacimiento, kyc_status, kyc_submitted_at, kyc_reviewed_at, kyc_reviewer_note, created_at')
    .order('kyc_submitted_at', { ascending: true, nullsFirst: false });

  if (estado !== 'todos') consulta = consulta.eq('kyc_status', estado);

  const { data, error } = await consulta;
  if (error) {
    console.error('Error listando KYC:', error.message);
    return res.status(500).json({ error: 'Error obteniendo solicitudes de verificación' });
  }

  res.json({ success: true, data: data || [] });
});

/// Detalle de un aliado con sus tres documentos listos para mostrar.
///
/// El bucket `kyc` es privado: lo que se guarda en la fila es una ruta, y aquí
/// se cambia por una URL firmada que caduca en una hora. Las filas antiguas
/// guardan base64 y se devuelven tal cual, así el panel funciona con las dos.
app.get('/api/admin/kyc/:email', async (req, res) => {
  const { email } = req.params;

  const { data: ally, error } = await supabase
    .from('allies')
    .select('*')
    .eq('email', email)
    .single();

  if (error || !ally) return res.status(404).json({ error: 'Aliado no encontrado' });

  const [frente, reverso, selfie] = await Promise.all([
    urlFirmada(supabase, 'kyc', ally.kyc_cedula_frente),
    urlFirmada(supabase, 'kyc', ally.kyc_cedula_reverso),
    urlFirmada(supabase, 'kyc', ally.kyc_selfie)
  ]);

  res.json({
    success: true,
    data: {
      id: ally.id,
      email: ally.email,
      nombre: ally.nombre,
      apellido: ally.apellido,
      fecha_nacimiento: ally.fecha_nacimiento,
      phone: ally.phone,
      kyc_status: ally.kyc_status,
      kyc_submitted_at: ally.kyc_submitted_at,
      kyc_reviewed_at: ally.kyc_reviewed_at,
      kyc_reviewer_note: ally.kyc_reviewer_note,
      created_at: ally.created_at,
      cedula_frente: frente,
      cedula_reverso: reverso,
      selfie: selfie
    }
  });
});

/// Aprueba o rechaza la verificación.
///
/// Al rechazar es obligatorio el motivo: el aliado tiene que saber qué corregir,
/// y `check-ally` lo devuelve a la pantalla de subir cédula.
app.put('/api/admin/kyc/:email', async (req, res) => {
  const { email } = req.params;
  const { status, note } = req.body;

  if (!ESTADOS_KYC_REVISION.includes(status)) {
    return res.status(400).json({ error: "El estado debe ser 'approved' o 'rejected'" });
  }

  if (status === 'rejected' && (!note || !note.trim())) {
    return res.status(400).json({ error: 'Al rechazar hay que indicar el motivo' });
  }

  const { data: ally } = await supabase
    .from('allies')
    .select('email, kyc_status')
    .eq('email', email)
    .single();

  if (!ally) return res.status(404).json({ error: 'Aliado no encontrado' });

  if (ally.kyc_status !== 'submitted') {
    return res.status(409).json({
      error: `Este aliado no está pendiente de revisión (estado actual: ${ally.kyc_status})`,
      code: 'NO_PENDIENTE'
    });
  }

  const { error } = await supabase
    .from('allies')
    .update({
      kyc_status: status,
      kyc_reviewed_at: new Date().toISOString(),
      kyc_reviewer_note: note ? note.trim() : null
    })
    .eq('email', email);

  if (error) {
    console.error('Error revisando KYC:', error.message);
    return res.status(500).json({ error: 'Error guardando la revisión' });
  }

  // Avisar al aliado en el momento: su pantalla de espera reacciona sin que
  // tenga que pulsar "Actualizar estado".
  io.to(`ally:${String(email).toLowerCase()}`).emit('kycUpdated', {
    email,
    status,
    note: note ? note.trim() : null
  });

  console.log(`🪪 KYC de ${email}: ${status}${note ? ' — ' + note.trim() : ''}`);
  res.json({ success: true, status });
});

// ==========================================
//  REVISIÓN DE CAMBIOS DE PERFIL (PANEL DE ADMINISTRACIÓN)
// ==========================================
//
// El perfil comercial de un aliado ya aprobado no cambia solo: cada edición
// entra acá con el texto propuesto al lado del que está publicado, para que el
// admin compare las dos versiones antes de dejarlo pasar.

/// Cola de cambios de perfil. `?estado=pending` (por defecto) o `todos`.
app.get('/api/admin/profile-changes', async (req, res) => {
  const estado = req.query.estado || 'pending';

  let consulta = supabase
    .from('ally_profile_change_requests')
    .select('*')
    .order('created_at', { ascending: true });

  if (estado !== 'todos') consulta = consulta.eq('status', estado);

  const { data: solicitudes, error } = await consulta;

  if (error) {
    console.error('Error listando cambios de perfil:', error.message);
    return res.status(500).json({ error: 'Error consultando los cambios' });
  }

  if (!solicitudes || solicitudes.length === 0) return res.json({ data: [] });

  // Los valores publicados van en la misma respuesta: el admin necesita ver
  // qué dice hoy el perfil para juzgar el cambio, no solo el texto nuevo.
  const correos = [...new Set(solicitudes.map((s) => s.ally_email))];

  const { data: aliados } = await supabase
    .from('allies')
    .select('email, nombre, apellido, avatar_image, nombre_comercial, frase_presentacion, resumen')
    .in('email', correos);

  const porCorreo = Object.fromEntries((aliados || []).map((a) => [a.email, a]));

  const resultado = solicitudes.map((s) => {
    const ally = porCorreo[s.ally_email] || {};
    return {
      ...s,
      ally_nombre: [ally.nombre, ally.apellido].filter(Boolean).join(' '),
      ally_avatar: ally.avatar_image || null,
      actual: {
        nombre_comercial: ally.nombre_comercial || null,
        frase_presentacion: ally.frase_presentacion || null,
        resumen: ally.resumen || null
      }
    };
  });

  res.json({ data: resultado });
});

/// Aprobar o rechazar un cambio de perfil. Al aprobar se copia a `allies`, que
/// es el único momento en que el texto publicado cambia. Al rechazar, el motivo
/// es obligatorio: el aliado tiene que saber qué corregir.
app.put('/api/admin/profile-changes/:id', async (req, res) => {
  const { status, rejection_reason } = req.body;

  if (!['approved', 'rejected'].includes(status)) {
    return res.status(400).json({ error: "El estado debe ser 'approved' o 'rejected'" });
  }

  if (status === 'rejected' && (!rejection_reason || !rejection_reason.trim())) {
    return res.status(400).json({ error: 'Al rechazar hay que indicar el motivo' });
  }

  const { data: solicitud } = await supabase
    .from('ally_profile_change_requests')
    .select('*')
    .eq('id', req.params.id)
    .maybeSingle();

  if (!solicitud) return res.status(404).json({ error: 'Solicitud no encontrada' });

  if (solicitud.status !== 'pending') {
    return res.status(409).json({
      error: `Esta solicitud ya fue revisada (estado: ${solicitud.status})`,
      code: 'NO_PENDIENTE'
    });
  }

  if (status === 'approved') {
    const { error: errorPerfil } = await supabase
      .from('allies')
      .update({
        nombre_comercial: solicitud.nombre_comercial,
        frase_presentacion: solicitud.frase_presentacion,
        resumen: solicitud.resumen
      })
      .eq('email', solicitud.ally_email);

    // El nombre comercial pudo quedar tomado entre el envío y la aprobación.
    if (errorPerfil?.code === '23505') {
      return res.status(409).json({
        error: 'Ese nombre comercial ya lo tiene otro aliado. Hay que rechazar el cambio.',
        code: 'NOMBRE_COMERCIAL_EN_USO'
      });
    }

    if (errorPerfil) {
      console.error('Error aplicando cambio de perfil:', errorPerfil.message);
      return res.status(500).json({ error: 'Error aplicando el cambio' });
    }
  }

  const { error } = await supabase
    .from('ally_profile_change_requests')
    .update({
      status,
      rejection_reason: status === 'rejected' ? rejection_reason.trim() : null,
      reviewed_by: req.auth?.email || 'admin',
      reviewed_at: new Date().toISOString()
    })
    .eq('id', solicitud.id);

  if (error) {
    console.error('Error guardando revisión de perfil:', error.message);
    return res.status(500).json({ error: 'Error guardando la revisión' });
  }

  // El aliado se entera sin recargar, igual que con el KYC.
  io.to(`ally:${String(solicitud.ally_email).toLowerCase()}`).emit('allyProfileUpdated', {
    id: solicitud.id,
    status,
    rejection_reason: status === 'rejected' ? rejection_reason.trim() : null
  });

  // Y el resto de paneles abiertos, para que la cola no muestre una solicitud
  // que otro admin ya resolvió.
  io.to('admins').emit('allyProfileReviewed', {
    id: solicitud.id,
    ally_email: solicitud.ally_email,
    status
  });

  console.log(`📝 Cambio de perfil de ${solicitud.ally_email}: ${status}`);
  res.json({ success: true, status });
});

// ==========================================
//  REVISIÓN DE CATEGORÍAS Y SERVICIOS (PANEL DE ADMINISTRACIÓN)
// ==========================================
//
// Mismo patrón que la revisión de KYC de arriba: la fila real vive en
// `services`/`categories` con `review_status`, no en una tabla de sugerencias
// aparte. Cada servicio que un aliado propone —el primero obligatorio del
// onboarding y cualquiera después— pasa por acá antes de ser visible.

const ESTADOS_REVISION = ['approved', 'rejected'];

/// Lista de servicios para revisar, con la categoría y el aliado que lo propuso.
/// `?estado=pending` (por defecto) trae los pendientes; `?estado=todos`, todos.
app.get('/api/admin/services', async (req, res) => {
  const estado = req.query.estado || 'pending';

  let consulta = supabase
    .from('services')
    .select(`
      id, name, description, review_status, admin_note, rejected_fields,
      created_at, reviewed_at, created_by_ally_email,
      category:categories ( id, name, review_status ),
      allies ( nombre, apellido, email )
    `)
    .order('created_at', { ascending: true });

  if (estado !== 'todos') consulta = consulta.eq('review_status', estado);

  const { data, error } = await consulta;
  if (error) {
    console.error('Error listando servicios para revisión:', error.message);
    return res.status(500).json({ error: 'Error obteniendo servicios propuestos' });
  }

  // Pruebas de cada servicio, en una sola consulta aparte (más simple que anidar
  // el join con `services` arriba).
  const ids = (data || []).map(s => s.id);
  let fotosPorServicio = {};
  if (ids.length > 0) {
    const { data: fotos } = await supabase
      .from('ally_portfolio_items')
      .select('id, service_id, image_path, caption')
      .in('service_id', ids);

    fotosPorServicio = (fotos || []).reduce((acc, f) => {
      (acc[f.service_id] ||= []).push({ id: f.id, image_path: f.image_path, caption: f.caption });
      return acc;
    }, {});
  }

  // Primer servicio vs. servicio nuevo de un aliado que ya trabaja.
  //
  // No es lo mismo para el admin: el primero bloquea a alguien que todavía no
  // puede recibir un solo trabajo — su cuenta depende de esa revisión —,
  // mientras que el segundo lo propone alguien que ya está operando. Por eso el
  // panel los separa en dos colas.
  //
  // El criterio es tener ya algún servicio aprobado, no la cantidad de filas:
  // un aliado puede haber propuesto tres y seguir sin poder trabajar.
  const correos = [...new Set((data || []).map(s => s.created_by_ally_email).filter(Boolean))];
  let conServicioAprobado = new Set();

  if (correos.length > 0) {
    const { data: aprobados } = await supabase
      .from('services')
      .select('created_by_ally_email')
      .in('created_by_ally_email', correos)
      .eq('review_status', 'approved');

    conServicioAprobado = new Set((aprobados || []).map(s => s.created_by_ally_email));
  }

  const resultado = (data || []).map(s => ({
    ...s,
    portfolio: fotosPorServicio[s.id] || [],
    es_primer_servicio: !conServicioAprobado.has(s.created_by_ally_email)
  }));
  res.json({ success: true, data: resultado });
});

/// Aprueba, rechaza o corrige un servicio propuesto. `name`/`description`/
/// `category_id` sobreescriben lo que puso el aliado (arreglar ortografía o
/// redirigir a una categoría existente que el aliado no encontró).
app.put('/api/admin/services/:id', async (req, res) => {
  const { id } = req.params;
  const { status, name, description, category_id, admin_note, rejected_fields } = req.body;

  if (!ESTADOS_REVISION.includes(status)) {
    return res.status(400).json({ error: "El estado debe ser 'approved' o 'rejected'" });
  }
  if (status === 'rejected' && (!admin_note || !admin_note.trim())) {
    return res.status(400).json({ error: 'Al rechazar hay que indicar el motivo' });
  }
  if (status === 'rejected' && (!Array.isArray(rejected_fields) || rejected_fields.length === 0)) {
    return res.status(400).json({
      error: 'Al rechazar hay que marcar qué campo hay que corregir',
      code: 'SIN_CAMPOS'
    });
  }

  const cambios = {
    review_status: status,
    reviewed_at: new Date().toISOString(),
    admin_note: admin_note ? admin_note.trim() : null,
    // Aprobar limpia lo marcado: si no, un servicio ya corregido seguiría
    // mostrándole al aliado los campos del rechazo anterior.
    rejected_fields: status === 'rejected' ? rejected_fields : null
  };
  if (name && name.trim()) cambios.name = name.trim();
  if (description !== undefined) cambios.description = description ? description.trim() : null;
  if (category_id) cambios.category_id = category_id;

  // Aprobar un servicio colgado de una categoría sin aprobar lo deja invisible:
  // `GET /categories` del backend de users solo devuelve categorías `approved`,
  // así que el servicio existiría sin forma de llegar a él. Se decide primero
  // la categoría (aprobarla o redirigir el servicio a una que ya exista).
  if (status === 'approved') {
    const { data: servicioActual } = await supabase
      .from('services').select('category_id').eq('id', id).single();

    const categoriaFinal = cambios.category_id || servicioActual?.category_id;
    if (!categoriaFinal) {
      return res.status(409).json({ error: 'El servicio no tiene categoría', code: 'SIN_CATEGORIA' });
    }

    const { data: categoria } = await supabase
      .from('categories').select('id, name, review_status').eq('id', categoriaFinal).single();

    if (!categoria || categoria.review_status !== 'approved') {
      return res.status(409).json({
        error: `Primero hay que resolver la categoría "${categoria?.name || ''}": aprobarla o redirigir el servicio a una existente`,
        code: 'CATEGORIA_PENDIENTE'
      });
    }
  }

  const { data, error } = await supabase
    .from('services')
    .update(cambios)
    .eq('id', id)
    .select('id, name, review_status')
    .single();

  if (error || !data) return res.status(500).json({ error: 'Error guardando la revisión' });

  console.log(`🛠️ Servicio ${id} (${data.name}): ${status}`);
  res.json({ success: true, data });
});

/// Borra una prueba concreta del portafolio. Sirve para aprobar un servicio
/// bueno al que el aliado le coló una foto que no corresponde, sin tener que
/// rechazar todo el servicio y hacerlo empezar de cero.
/// Eliminar la cuenta del aliado. Las reglas viven en la función de la base
/// (`tudu_borrar_cuenta_aliado`): con un trabajo en curso o dinero por recibir
/// no se puede, para que nadie se vaya dejando mal a un cliente.
app.delete('/allies/:email', async (req, res) => {
  const { email } = req.params;
  const { data, error } = await supabase.rpc('tudu_borrar_cuenta_aliado', { p_email: email });
  if (error) {
    console.error('Eliminar cuenta de aliado:', error.message);
    return res.status(500).json({ success: false, error: 'No pudimos eliminar tu cuenta. Intenta de nuevo.' });
  }
  if (data && data.success === false) {
    const estado = data.code === 'NOT_FOUND' ? 404 : 409;
    return res.status(estado).json({ ...data, error: data.message });
  }

  // Documentos, portafolio y foto: la carpeta del aliado en cada bucket. Si el
  // mismo correo sigue como cliente, sus archivos (misma carpeta) se quedan.
  const { data: esCliente } = await supabase.from('users').select('id').ilike('email', email).maybeSingle();
  const carpeta = String(email).toLowerCase().replace(/[^a-z0-9]/g, '_');
  for (const bucket of esCliente ? ['portfolio'] : ['kyc', 'portfolio', 'avatars']) {
    try {
      const { data: archivos } = await supabase.storage.from(bucket).list(carpeta, { limit: 1000 });
      if (archivos?.length) {
        await supabase.storage.from(bucket).remove(archivos.map((a) => `${carpeta}/${a.name}`));
      }
    } catch (e) {
      console.error(`Eliminar cuenta de aliado: no se borraron archivos de ${bucket}:`, e.message);
    }
  }
  res.json({ success: true, message: 'Cuenta eliminada' });
});

app.delete('/api/admin/portfolio-items/:id', async (req, res) => {
  const { id } = req.params;

  const { data: item, error: errorBusqueda } = await supabase
    .from('ally_portfolio_items')
    .select('id, image_path')
    .eq('id', id)
    .single();

  if (errorBusqueda || !item) return res.status(404).json({ error: 'Foto no encontrada' });

  // Primero el archivo: si falla, la fila queda y se puede reintentar. Al revés
  // quedaría un archivo huérfano en el bucket sin nada que lo referencie.
  await borrarImagen(supabase, 'portfolio', item.image_path);

  const { error } = await supabase.from('ally_portfolio_items').delete().eq('id', id);
  if (error) return res.status(500).json({ error: 'Error borrando la foto' });

  console.log(`🗑️  Prueba ${id} borrada por el admin`);
  res.json({ success: true });
});

/// Aprueba o rechaza una categoría propuesta por un aliado. Decisión
/// independiente de la del servicio: se puede aprobar la categoría y aun así
/// rechazar el servicio (o al revés).
app.put('/api/admin/categories/:id', async (req, res) => {
  const { id } = req.params;
  const { status, name, admin_note } = req.body;

  if (!ESTADOS_REVISION.includes(status)) {
    return res.status(400).json({ error: "El estado debe ser 'approved' o 'rejected'" });
  }
  if (status === 'rejected' && (!admin_note || !admin_note.trim())) {
    return res.status(400).json({ error: 'Al rechazar hay que indicar el motivo' });
  }

  const cambios = {
    review_status: status,
    reviewed_at: new Date().toISOString(),
    admin_note: admin_note ? admin_note.trim() : null
  };
  if (name && name.trim()) cambios.name = name.trim();

  const { data, error } = await supabase
    .from('categories')
    .update(cambios)
    .eq('id', id)
    .select('id, name, review_status')
    .single();

  if (error || !data) return res.status(500).json({ error: 'Error guardando la revisión' });
  res.json({ success: true, data });
});

/// El admin crea una categoría directo (para precargar el catálogo antes de
/// que ningún aliado la proponga) — entra aprobada de una, sin revisión.
app.post('/api/admin/categories', async (req, res) => {
  const { name } = req.body;
  if (!name || name.trim().length < 2) return res.status(400).json({ error: 'Nombre de categoría requerido' });

  const { data, error } = await supabase.from('categories').insert([{
    name: name.trim(),
    review_status: 'approved',
    reviewed_at: new Date().toISOString()
  }]).select('id, name, review_status').single();

  if (error) return res.status(500).json({ error: 'Error creando categoría' });
  res.status(201).json({ message: 'Categoría creada', data });
});

// ==========================================
// 3. SERVICIOS Y ASIGNACIONES
// ==========================================

// Categorías: nivel arriba de `services`. Igual que un servicio, una categoría
// que propone un aliado queda `pending` hasta que el admin la revisa — salvo
// que la cree el propio admin (POST /api/admin/categories), que entra
// aprobada de una.
app.get('/categories', async (req, res) => {
  const estado = req.query.estado || 'approved';

  let consulta = supabase.from('categories').select('id, name, review_status').order('name');
  if (estado !== 'todos') consulta = consulta.eq('review_status', estado);

  const { data, error } = await consulta;
  if (error) return res.status(500).json({ error: 'Error obteniendo categorías' });
  res.json({ categories: data || [] });
});

// El aliado propone una categoría nueva porque no encontró la suya.
app.post('/categories', async (req, res) => {
  const { name, ally_email } = req.body;
  if (!name || name.trim().length < 2) return res.status(400).json({ error: 'Nombre de categoría requerido' });
  if (!ally_email) return res.status(400).json({ error: 'Email del aliado requerido' });

  const { data, error } = await supabase.from('categories').insert([{
    name: name.trim(),
    review_status: 'pending',
    created_by_ally_email: ally_email
  }]).select('id, name, review_status').single();

  if (error) return res.status(500).json({ error: 'Error creando categoría' });
  res.status(201).json({ message: 'Categoría enviada a revisión', id: data.id, name: data.name, review_status: data.review_status });
});

app.get('/services', async (req, res) => {
  const { category_id, estado } = req.query;

  let consulta = supabase
    .from('services')
    .select('id, name, description, category_id, review_status')
    .order('name');

  const filtroEstado = estado || 'approved';
  if (filtroEstado !== 'todos') consulta = consulta.eq('review_status', filtroEstado);
  if (category_id) consulta = consulta.eq('category_id', category_id);

  const { data, error } = await consulta;
  if (error) return res.status(500).json({ error: 'Error obteniendo servicios' });
  res.json({ services: data || [] });
});

// El aliado propone un servicio nuevo (cuando no lo encuentra en su categoría),
// con pruebas: fotos de trabajos hechos. Queda `pending` — nunca se muestra a
// usuarios ni a otros aliados hasta que el admin lo aprueba.
app.post('/services', revisarFotosPortafolio, async (req, res) => {
  const { name, description, category_id, ally_email, images } = req.body;

  if (!name || name.trim().length < 2) return res.status(400).json({ error: 'Nombre del servicio requerido' });
  if (!category_id) return res.status(400).json({ error: 'Categoría requerida' });
  if (!ally_email) return res.status(400).json({ error: 'Email del aliado requerido' });

  const { data: servicio, error } = await supabase.from('services').insert([{
    name: name.trim(),
    description: description ? description.trim() : null,
    category_id,
    review_status: 'pending',
    created_by_ally_email: ally_email
  }]).select('id, name, description, category_id, review_status').single();

  if (error) {
    // Dos aliados pueden llamar igual a su servicio y eso es correcto: cada
    // fila es la oferta de UNO, no una entrada de catálogo compartido. Por eso
    // `services.name` ya no es único (migration
    // `20260812200000_services_name_no_unico.sql`). Si algún día vuelve a
    // aparecer un 23505 acá es un problema de schema, no algo que el aliado
    // pueda corregir: va como 500 y en pantalla sale el mensaje genérico.
    console.error('Error creando servicio:', error.message);
    return res.status(500).json({ error: 'Error creando servicio' });
  }

  // Pruebas: 0 a N fotos, bucket público (se ven en la app una vez aprobado).
  const lista = Array.isArray(images) ? images : [];
  if (lista.length > 0) {
    const subidas = await Promise.all(
      lista.map((img, i) => subirImagen(supabase, {
        bucket: 'portfolio',
        dueno: ally_email,
        etiqueta: `trabajo-${i}`,
        valor: img
      }))
    );

    const filas = subidas
      .filter(url => url)
      .map(url => ({ service_id: servicio.id, ally_email, image_path: url }));

    if (filas.length > 0) {
      const { error: errorFotos } = await supabase.from('ally_portfolio_items').insert(filas);
      if (errorFotos) console.error('Error guardando pruebas del servicio:', errorFotos.message);
    }
  }

  res.status(201).json({ message: 'Servicio enviado a revisión', id: servicio.id, name: servicio.name, review_status: servicio.review_status });
});

/// El aliado corrige un servicio que el admin le rechazó y lo vuelve a mandar.
///
/// Sin esto, un rechazo era definitivo: el aliado leía el motivo pero la única
/// salida era crear otro servicio desde cero y dejar el rechazado ahí colgado.
/// Solo se puede reenviar lo propio y solo si está `rejected` — reenviar algo
/// aprobado sería una forma de cambiarle el nombre al catálogo sin revisión.
app.put('/services/:id/resubmit', revisarFotosPortafolio, async (req, res) => {
  const { id } = req.params;
  const { name, description, ally_email, images, replace_images } = req.body;

  if (!ally_email) return res.status(400).json({ error: 'Email del aliado requerido' });
  if (!name || name.trim().length < 2) return res.status(400).json({ error: 'Nombre del servicio requerido' });

  const { data: servicio, error: errorBusqueda } = await supabase
    .from('services')
    .select('id, created_by_ally_email, review_status')
    .eq('id', id)
    .single();

  if (errorBusqueda || !servicio) return res.status(404).json({ error: 'Servicio no encontrado' });
  if (servicio.created_by_ally_email !== ally_email) {
    return res.status(403).json({ error: 'Este servicio no es tuyo', code: 'FORBIDDEN' });
  }
  if (servicio.review_status !== 'rejected') {
    return res.status(409).json({
      error: 'Solo se puede corregir un servicio rechazado',
      code: 'NO_RECHAZADO'
    });
  }

  // Fotos nuevas. `replace_images` borra las anteriores: el motivo más común de
  // rechazo es justamente la foto, así que reenviar sin poder quitarla no
  // arreglaría nada.
  const lista = Array.isArray(images) ? images : [];
  if (replace_images === true) {
    const { data: viejas } = await supabase
      .from('ally_portfolio_items')
      .select('id, image_path')
      .eq('service_id', id)
      .eq('ally_email', ally_email);

    for (const foto of viejas || []) await borrarImagen(supabase, 'portfolio', foto.image_path);
    await supabase.from('ally_portfolio_items').delete().eq('service_id', id).eq('ally_email', ally_email);
  }

  if (lista.length > 0) {
    const subidas = await Promise.all(
      lista.map((img, i) => subirImagen(supabase, {
        bucket: 'portfolio',
        dueno: ally_email,
        etiqueta: `trabajo-${i}`,
        valor: img
      }))
    );

    const filas = subidas
      .filter(url => url)
      .map(url => ({ service_id: Number(id), ally_email, image_path: url }));

    if (filas.length > 0) {
      const { error: errorFotos } = await supabase.from('ally_portfolio_items').insert(filas);
      if (errorFotos) console.error('Error guardando pruebas corregidas:', errorFotos.message);
    }
  }

  // Queda pendiente otra vez y se limpia la nota: la vieja ya no describe lo
  // que el admin está por mirar.
  const { data, error } = await supabase
    .from('services')
    .update({
      name: name.trim(),
      description: description ? description.trim() : null,
      review_status: 'pending',
      admin_note: null,
      rejected_fields: null,
      reviewed_at: null
    })
    .eq('id', id)
    .select('id, name, description, review_status')
    .single();

  if (error || !data) return res.status(500).json({ error: 'Error reenviando el servicio' });

  console.log(`🔁 Servicio ${id} corregido y reenviado por ${ally_email}`);
  res.json({ message: 'Servicio enviado a revisión', data });
});


// Campos que puede ver un aliado. Lista blanca a propósito: un `select('*')`
// filtraba cualquier columna nueva (dirección del cliente, pagos, cupones).
const CAMPOS_TABLON = 'id, title, description, time_quantity, time_unit, budget, worker_info, status, created_at, service_city_id, cities ( name )';
const CAMPOS_TRABAJO = 'id, title, description, time_quantity, time_unit, budget, worker_info, status, assigned, ally_email, '
  + 'price_net, created_at, paid_at, starts_at, due_at, delivered_at, address_virtual, service_city_id, cities ( name )';

app.get('/services-in-search', async (req, res) => {
  // Lista explícita de campos: nada del cliente (correo, dirección, pagos)
  // llega al tablón, aunque mañana se agreguen columnas a la tabla. Solo las
  // que siguen abiertas (EN ESPERA): las canceladas no se muestran.
  const { data, error } = await supabase.from('services_in_search')
    .select(CAMPOS_TABLON)
    .eq('assigned', 0).eq('status', 'EN ESPERA')
    .order('created_at', { ascending: false });
  if (error) return res.status(500).json({ error: 'Error obteniendo' });
  // El aliado no ve el correo del cliente en el tablón: antes de aceptar no
  // tiene por qué tenerlo. Tampoco el presupuesto tal cual: ve lo que
  // recibiría, sin la comisión (comision.js).
  // Primero las de la ciudad del aliado (su zona de trabajo), luego el resto;
  // dentro de cada grupo, las más nuevas arriba.
  const { data: yo } = await supabase.from('allies').select('city_id').ilike('email', req.auth?.email || '').maybeSingle();
  const miCiudad = yo?.city_id || null;
  const filas = (data || []).map(({ cities, ...resto }) => ({
    ...resto,
    city_name: cities?.name || null,
    in_my_city: miCiudad != null && resto.service_city_id === miCiudad,
    budget: presupuestoNeto(resto.budget),
  }));
  filas.sort((a, b) => Number(b.in_my_city) - Number(a.in_my_city));
  res.json({ services_in_search: filas });
});

app.put('/services-in-search/:id/assign', async (req, res) => {
  // Desde el chat con propuestas (users backend, chat.js), un aliado ya no
  // toma una solicitud directo: queda asignada cuando el cliente acepta su
  // propuesta, y pasa a PENDIENTE DE PAGO. Este atajo queda solo para admin.
  if (req.auth?.role !== 'admin') {
    return res.status(410).json({ error: 'Envía una propuesta desde el chat', code: 'USE_PROPOSAL' });
  }
  const { id } = req.params;
  const { ally_email } = req.body;
  if (!ally_email) return res.status(400).json({ error: 'Email del aliado es requerido' });

  // Validar si el aliado existe y ya pasó la revisión de KYC
  const { data: ally } = await supabase.from('allies').select('email, kyc_status').eq('email', ally_email).single();
  if (!ally) return res.status(404).json({ error: 'Aliado no encontrado' });
  if (ally.kyc_status !== 'approved') {
    return res.status(403).json({ error: 'Cuenta en revisión: no puedes tomar solicitudes todavía', code: 'KYC_PENDING' });
  }

  // Actualizar en services_in_search (asignando el email del aliado en vez de su ID)
  // Solo si sigue libre: antes no se miraba y, si dos aliados aceptaban la
  // misma solicitud, el segundo le quitaba el trabajo al primero.
  const { data: tomadas, error } = await supabase.from('services_in_search').update({
    assigned: 1,
    status: 'EN PROCESO',
    ally_email: ally_email
  }).eq('id', id).eq('assigned', 0).select('id');

  if (error) return res.status(500).json({ error: 'Error asignando servicio' });
  if (!tomadas || tomadas.length === 0) {
    return res.status(409).json({ error: 'Otro aliado ya tomó esta solicitud', code: 'ALREADY_TAKEN' });
  }
  // Sale del tablón de los demás aliados en el acto.
  io.emit('serviceRequestsChanged', { id: Number(req.params.id) });
  res.json({ message: 'Servicio asignado exitosamente' });
});

// Estados que el aliado puede poner en un trabajo suyo.
// EN PROCESO lo pone el pago (pagos.js), no el aliado: él solo entrega.
const ESTADOS_DEL_ALIADO = ['TERMINADO'];

app.put('/services-in-search/:id/status', async (req, res) => {
  const { status } = req.body;
  if (!status) return res.status(400).json({ error: 'Estado requerido' });

  // Antes cualquier aliado podía cambiar el estado de cualquier solicitud, y
  // a cualquier texto. Ahora solo el aliado asignado (o el admin), y solo a
  // un estado conocido.
  const esAdmin = req.auth?.role === 'admin';
  if (!esAdmin && !ESTADOS_DEL_ALIADO.includes(status)) {
    return res.status(400).json({ error: 'Estado no permitido' });
  }

  const cambios = { status, ...(status === 'TERMINADO' ? { delivered_at: new Date().toISOString() } : {}) };
  let consulta = supabase.from('services_in_search').update(cambios).eq('id', req.params.id);
  // Solo se entrega un trabajo pagado y en curso.
  if (!esAdmin) consulta = consulta.eq('ally_email', String(req.auth?.email || '').toLowerCase()).eq('status', 'EN PROCESO');
  const { data: cambiadas, error } = await consulta.select('id');
  if (error) return res.status(500).json({ error: 'Error actualizando estado' });
  if (!cambiadas || cambiadas.length === 0) {
    return res.status(404).json({ error: 'No es un trabajo tuyo o aún no está pagado', code: 'NOT_YOURS' });
  }

  res.json({ message: 'Estado actualizado exitosamente' });
});

// Presupuesto del cliente ("1,200,000") -> lo que recibiría el aliado, con el
// mismo formato de miles. Filas sin número quedan igual.
function presupuestoNeto(budget) {
  const n = parseInt(String(budget || '').replace(/\D/g, ''), 10);
  if (!n) return budget;
  return String(netoDesdeBruto(n).neto).replace(/\B(?=(\d{3})+(?!\d))/g, ',');
}

app.get('/my-services', async (req, res) => {
  const { ally_email } = req.query;
  if (!ally_email) return res.status(400).json({ error: 'Email requerido' });

  const { data, error } = await supabase.from('services_in_search').select(CAMPOS_TRABAJO)
    .eq('ally_email', ally_email).order('created_at', { ascending: false });

  if (error) return res.status(500).json({ error: 'Error obteniendo' });
  // El aliado ve su neto; el bruto, la comisión, el descuento y la dirección
  // no salen de aquí (la dirección tiene su propia ruta con sus reglas).
  res.json({ my_services: (data || []).map(({ cities, ...r }) => ({ ...r, city_name: cities?.name || null, budget: r.price_net != null ? String(r.price_net).replace(/\B(?=(\d{3})+(?!\d))/g, ',') : presupuestoNeto(r.budget) })) });
});

// ==========================================
// 4. SESIONES DE DISPOSITIVO PARA ALIADOS
// ==========================================

app.post('/ally-device-session/check', async (req, res) => {
  const { email, device_id, device_info } = req.body;
  if (!email || !device_id) return res.status(400).json({ error: 'Faltan campos' });

  const { data: ally } = await supabase.from('allies').select('email').eq('email', email).single();
  if (!ally) return res.status(404).json({ error: 'Aliado no encontrado' });

  const { data: session } = await supabase.from('ally_device_sessions').select('*').eq('ally_email', email).eq('device_id', device_id).single();
  if (session) {
    if (session.is_active === 1 && session.last_activity < fechaLimiteSesion()) {
      await supabase.from('ally_device_sessions').update({ is_active: 0 }).eq('id', session.id);
      return res.json({ requires_verification: true, session_active: false, expired: true });
    }

    if (session.is_active === 1) {
      await supabase.from('ally_device_sessions').update({ last_activity: new Date().toISOString() }).eq('id', session.id);
      return res.json({ requires_verification: false, session_active: true });
    }

    return res.json({ requires_verification: true, session_active: false });
  }

  // Igual que en users: dispositivo desconocido (incluye reinstalación) → siempre OTP.
  const { count } = await supabase.from('ally_device_sessions')
    .select('id', { count: 'exact', head: true })
    .eq('ally_email', email)
    .eq('is_active', 1);

  return res.json({ requires_verification: true, session_active: false, has_other_sessions: count > 0 });
});

app.post('/ally-device-session/register', async (req, res) => {
  const { email, device_id, device_info } = req.body;
  if (!email || !device_id) return res.status(400).json({ error: 'Faltan campos' });
  
  // 1. Cierra todas las demás sesiones de este aliado y les avisa en el acto
  //    por socket, en vez de que ellas pregunten cada 30 segundos.
  const { data: desplazadas } = await supabase.from('ally_device_sessions')
    .update({ is_active: 0 })
    .eq('ally_email', email)
    .neq('device_id', device_id)
    .eq('is_active', 1)
    .select('device_id');

  for (const s of desplazadas || []) {
    io.to(salaDispositivo(email, s.device_id)).emit('sessionClosed', {
      reason: 'other_device',
      device_id: s.device_id
    });
  }

  // 2. Registra o actualiza la actual
  const { data: existing } = await supabase.from('ally_device_sessions').select('id').eq('ally_email', email).eq('device_id', device_id).single();
  
  // Antes no se miraba el error y siempre se respondía `success: true`. Si el
  // insert fallaba (por ejemplo, la clave foránea contra `allies` cuando el
  // aliado no existe), el cliente creía tener sesión y no la tenía.
  const { error } = existing
    ? await supabase.from('ally_device_sessions')
        .update({ device_info, is_active: 1, last_activity: new Date().toISOString() })
        .eq('id', existing.id)
    : await supabase.from('ally_device_sessions')
        .insert([{ ally_email: email, device_id, device_info, is_active: 1, last_activity: new Date().toISOString() }]);

  if (error) {
    console.error('❌ No se pudo registrar la sesión del aliado:', error.message);
    return res.status(500).json({ error: 'No se pudo registrar la sesión', code: 'SESSION_NOT_CREATED' });
  }

  res.json({ success: true });
});

app.get('/ally-device-session/status', async (req, res) => {
  const { email, device_id } = req.query;
  const { data: session } = await supabase.from('ally_device_sessions').select('id, is_active, last_activity').eq('ally_email', email).eq('device_id', device_id).single();

  if (session && session.is_active === 1 && session.last_activity < fechaLimiteSesion()) {
    await supabase.from('ally_device_sessions').update({ is_active: 0 }).eq('id', session.id);
    return res.json({ is_active: false, closed_remotely: false, expired: true });
  }

  if (session && session.is_active === 1) {
    return res.json({ is_active: true, closed_remotely: false });
  }

  // Igual que en users: solo es cierre remoto si otro dispositivo está activo.
  const { count } = await supabase.from('ally_device_sessions')
    .select('id', { count: 'exact', head: true })
    .eq('ally_email', email)
    .eq('is_active', 1)
    .neq('device_id', device_id);

  res.json({ is_active: false, closed_remotely: count > 0 });
});

app.post('/ally-device-session/logout', async (req, res) => {
  const { email, device_id } = req.body;
  await supabase.from('ally_device_sessions').update({ is_active: 0 }).eq('ally_email', email).eq('device_id', device_id);
  res.json({ success: true });
});

app.get('/ally-device-session/list', async (req, res) => {
  const { email, current_device_id } = req.query;
  const { data } = await supabase.from('ally_device_sessions').select('*').eq('ally_email', email).order('last_activity', { ascending: false });
  
  const sessions = (data || []).map(row => ({
    id: row.id, device_id: row.device_id, device_info: row.device_info, last_activity: row.last_activity, is_active: row.is_active, is_current: row.device_id === current_device_id
  }));
  res.json({ sessions });
});

app.post('/ally-device-session/close-others', async (req, res) => {
  const { email, keep_device_id } = req.body;
  const { data: cerradas } = await supabase.from('ally_device_sessions')
    .update({ is_active: 0 })
    .eq('ally_email', email)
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
  console.log(`Backend Allies corriendo en puerto ${PORT} usando SUPABASE 🚀`);
  avisarConfiguracion('allies');
});
