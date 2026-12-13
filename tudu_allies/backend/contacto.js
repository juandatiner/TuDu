// Filtro anti-contacto del chat usuario <-> aliado. Si los dos se pasan el
// teléfono, el correo o la dirección, el trato se cierra por fuera de tudu y
// el cliente pierde la protección del pago. Se valida aquí, en el servidor:
// lo que haga la app es solo un aviso previo.
//
// Regla base: como máximo 2 dígitos seguidos, contando dígitos escritos con
// letras ("tres", "O" por 0) y separados por espacios, puntos o guiones.

const PALABRAS_DIGITO = {
  cero: 0, uno: 1, una: 1, dos: 2, tres: 3, cuatro: 4, cinco: 5, seis: 6, siete: 7,
  ocho: 8, nueve: 9, diez: 10, once: 11, doce: 12, trece: 13, catorce: 14, quince: 15,
  veinte: 20, treinta: 30, cuarenta: 40, cincuenta: 50, sesenta: 60, setenta: 70,
  ochenta: 80, noventa: 90, cien: 100, ciento: 100, mil: 1000,
  zero: 0, one: 1, two: 2, three: 3, four: 4, five: 5, six: 6, seven: 7, eight: 8, nine: 9,
};

// Letras que se usan para disfrazar dígitos.
const LEET = { o: '0', l: '1', i: '1', z: '2', e: '3', a: '4', s: '5', b: '8', g: '9' };

const REDES = /\b(whats?app|wa\.me|wsp|wpp|guasap|telegram|t\.me|instagram|insta|ig|facebook|fb|tiktok|signal|messenger|gmail|hotmail|outlook|yahoo|llamame|ll[aá]mame|escr[ií]beme al|mi (n[uú]mero|cel|celular|tel[eé]fono|correo|whats?|insta)|n[uú]mero de (cel|tel)|celular|tel[eé]fono)\b/i;
const CORREO = /[a-z0-9._%+-]+\s*(@|\(at\)|\[at\]|\sarroba\s)\s*[a-z0-9.-]+\s*(\.|\sdot\s|\spunto\s)\s*[a-z]{2,}/i;
const ARROBA_USUARIO = /(^|\s)@[a-z0-9._]{3,}/i;
const LINK = /\b(https?:\/\/|www\.)\S+|\b[a-z0-9-]+\.(com|co|net|org|me|io|link|ly)\b/i;
const DIRECCION = /\b(calle|cll|cl|carrera|cra|kr|cr|avenida|av|diagonal|dg|transversal|tv|manzana|mz|torre|apto|apartamento|barrio|conjunto|edificio|casa)\b\.?\s*\d|\b(n[uú]mero|no\.?|#)\s*\d+\s*-\s*\d+/i;

function normalizar(texto) {
  return String(texto || '')
    .toLowerCase()
    .normalize('NFD').replace(/[̀-ͯ]/g, '');
}

// Convierte el texto en una secuencia donde cada "dígito" (real, en palabra o
// disfrazado) es un número, y lo demás rompe la racha. Separadores cortos
// (espacio, punto, guion, coma, paréntesis) no rompen la racha.
function rachaMaximaDeDigitos(texto) {
  const tokens = normalizar(texto).split(/([\s.,\-_()\/+*|]+)/);
  let racha = 0, max = 0;
  for (const tk of tokens) {
    if (!tk) continue;
    if (/^[\s.,\-_()\/+*|]+$/.test(tk)) continue; // separador: no corta
    if (PALABRAS_DIGITO[tk] !== undefined) { racha += String(PALABRAS_DIGITO[tk]).length; max = Math.max(max, racha); continue; }
    if (/^\d+$/.test(tk)) { racha += tk.length; max = Math.max(max, racha); continue; }
    // Mezcla de dígitos y letras disfrazadas: "3o1" o "31z". Solo cuenta si
    // tiene al menos un dígito real, para no marcar palabras normales.
    if (/\d/.test(tk) && /^[\dolizeasbg]+$/.test(tk)) {
      racha += tk.split('').map(c => LEET[c] ?? c).join('').length; max = Math.max(max, racha); continue;
    }
    // Palabra con dígitos pegados ("cel3124"): cuenta su racha interna.
    const interna = (tk.match(/\d+/g) || []).reduce((m, d) => Math.max(m, d.length), 0);
    max = Math.max(max, racha + interna);
    racha = 0;
  }
  return max;
}

const MAX_DIGITOS = 2;

// Devuelve null si el texto es aceptable, o el motivo del bloqueo.
function detectarContacto(texto) {
  const t = normalizar(texto);
  if (CORREO.test(t)) return 'correo';
  if (LINK.test(t)) return 'link';
  if (ARROBA_USUARIO.test(t)) return 'usuario_red';
  if (REDES.test(t)) return 'red_social';
  if (DIRECCION.test(t)) return 'direccion';
  if (rachaMaximaDeDigitos(texto) > MAX_DIGITOS) return 'numeros';
  return null;
}

module.exports = { detectarContacto, rachaMaximaDeDigitos, MAX_DIGITOS };
