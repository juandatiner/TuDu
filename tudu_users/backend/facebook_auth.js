// Verificación del login con Facebook, sin pasar por Supabase (Supabase no
// acepta tokens de Facebook desde apps nativas).
//
// Dos formatos, según lo que entregue el SDK:
// * iOS ("Limited Login"): un JWT OIDC firmado por Facebook. Se valida la
//   firma con sus llaves públicas (JWKS), que sea para nuestra app (aud), el
//   emisor y el nonce que generó la app para este intento.
// * Android ("classic"): un access token. Se pregunta a Facebook con
//   debug_token, usando la clave secreta de la app, que sea válido y de
//   nuestra app; luego se lee el correo con /me.
//
// En los dos casos solo se acepta un correo que venga de Facebook, nunca uno
// que mande el celular.
const crypto = require('crypto');
const jwt = require('jsonwebtoken');

const APP_ID = process.env.FACEBOOK_APP_ID || '2724697507985955';
const APP_SECRET = process.env.FACEBOOK_APP_SECRET || '';
const GRAPH = 'https://graph.facebook.com/v21.0';
const JWKS_URL = 'https://limited.facebook.com/.well-known/oauth/openid/jwks/';
const EMISORES = ['https://www.facebook.com', 'https://limited.facebook.com'];

let llaves = null;
let llavesHasta = 0;

async function llavePublica(kid) {
  if (!llaves || Date.now() > llavesHasta || !llaves[kid]) {
    const r = await fetch(JWKS_URL, { signal: AbortSignal.timeout(8000) });
    if (!r.ok) throw new Error(`JWKS ${r.status}`);
    const { keys } = await r.json();
    llaves = Object.fromEntries(keys.map((k) => [k.kid, crypto.createPublicKey({ key: k, format: 'jwk' })]));
    llavesHasta = Date.now() + 60 * 60 * 1000;
  }
  const llave = llaves[kid];
  if (!llave) throw new Error('Llave de Facebook desconocida');
  return llave;
}

class ErrorFacebook extends Error {
  constructor(mensaje, code, status = 401) {
    super(mensaje);
    this.code = code;
    this.status = status;
  }
}

async function verificarLimitado(token, nonce) {
  const cabecera = jwt.decode(token, { complete: true })?.header;
  if (!cabecera?.kid) throw new ErrorFacebook('Token de Facebook inválido', 'SOCIAL_FAILED');
  const datos = jwt.verify(token, await llavePublica(cabecera.kid), {
    algorithms: ['RS256'],
    audience: APP_ID,
    issuer: EMISORES,
  });
  // El nonce lo generó la app para este intento: evita que reusen un token
  // robado de otro inicio de sesión.
  if (!nonce || datos.nonce !== nonce) throw new ErrorFacebook('Token de Facebook inválido', 'SOCIAL_FAILED');
  return datos.email;
}

async function verificarClasico(token) {
  if (!APP_SECRET) {
    throw new ErrorFacebook('El inicio con Facebook no está disponible en este momento.', 'FACEBOOK_NOT_CONFIGURED', 503);
  }
  const appToken = `${APP_ID}|${APP_SECRET}`;
  const dbg = await fetch(
    `${GRAPH}/debug_token?input_token=${encodeURIComponent(token)}&access_token=${encodeURIComponent(appToken)}`,
    { signal: AbortSignal.timeout(8000) },
  ).then((r) => r.json());
  const d = dbg?.data;
  if (!d?.is_valid || String(d.app_id) !== APP_ID) throw new ErrorFacebook('Token de Facebook inválido', 'SOCIAL_FAILED');

  // appsecret_proof: Facebook exige que las llamadas del servidor demuestren
  // que conocen la clave secreta, así un token robado no basta.
  const proof = crypto.createHmac('sha256', APP_SECRET).update(token).digest('hex');
  const yo = await fetch(
    `${GRAPH}/me?fields=email&access_token=${encodeURIComponent(token)}&appsecret_proof=${proof}`,
    { signal: AbortSignal.timeout(8000) },
  ).then((r) => r.json());
  if (yo?.id && String(yo.id) !== String(d.user_id)) throw new ErrorFacebook('Token de Facebook inválido', 'SOCIAL_FAILED');
  return yo?.email;
}

/// Devuelve el correo verificado por Facebook o lanza ErrorFacebook.
async function correoDeFacebook({ token, token_type, nonce }) {
  if (!token || typeof token !== 'string') throw new ErrorFacebook('Falta el token de Facebook', 'SOCIAL_FAILED', 400);
  let email;
  try {
    email = token_type === 'limited' ? await verificarLimitado(token, nonce) : await verificarClasico(token);
  } catch (e) {
    if (e instanceof ErrorFacebook) throw e;
    console.error('Login Facebook:', e.message);
    throw new ErrorFacebook('No se pudo verificar tu cuenta de Facebook', 'SOCIAL_FAILED');
  }
  if (!email) {
    throw new ErrorFacebook(
      'Tu cuenta de Facebook no comparte un correo. Entra con tu correo o con Google.',
      'SOCIAL_NO_EMAIL',
      422,
    );
  }
  return String(email).toLowerCase();
}

module.exports = { correoDeFacebook, ErrorFacebook };
