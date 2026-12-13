// Filtro de contenido sexual en fotos, antes de guardarlas o mostrarlas.
//
// Corre en este servidor (NSFWJS, MobileNetV2 incluido en el paquete): la foto
// no sale a ningún servicio externo. Clases del modelo: Neutral, Drawing,
// Sexy, Porn, Hentai. En TuDu ninguna foto legítima (chat de un servicio,
// entrega de un trabajo, portafolio, foto de perfil) necesita desnudos, así
// que el umbral es estricto: ante la duda se rechaza.
//
// Límite conocido: el modelo detecta desnudos y actos sexuales (incluida la
// violencia sexual explícita), no violencia sin desnudos. Por eso las fotos
// también se pueden reportar y el admin las revisa.

const tf = require('@tensorflow/tfjs');
const nsfw = require('nsfwjs');
const Jimp = require('jimp');

// Sin esto TensorFlow avisa en cada arranque que no hay aceleración nativa.
tf.env().set('IS_NODE', true);

let modelo = null;
async function cargar() {
  if (!modelo) modelo = await nsfw.load('MobileNetV2');
  return modelo;
}

const UMBRAL = { Porn: 0.45, Hentai: 0.5, Sexy: 0.75, PornMasHentai: 0.55 };

/// Devuelve { motivo: 'contenido_sexual', puntajes } si la foto no se puede
/// aceptar, o null. Una imagen ilegible se rechaza: si no se puede revisar, no
/// se publica.
async function revisarContenido(buffer) {
  let img;
  try {
    img = await Jimp.read(buffer);
  } catch {
    return { motivo: 'ilegible' };
  }
  img.resize(224, 224);
  const { data, width, height } = img.bitmap;
  const rgb = new Int32Array(width * height * 3);
  for (let i = 0, j = 0; i < data.length; i += 4) {
    rgb[j++] = data[i];
    rgb[j++] = data[i + 1];
    rgb[j++] = data[i + 2];
  }
  const tensor = tf.tensor3d(rgb, [height, width, 3], 'int32');
  let preds;
  try {
    preds = await (await cargar()).classify(tensor, 5);
  } finally {
    tensor.dispose();
  }
  const p = Object.fromEntries(preds.map((x) => [x.className, x.probability]));
  const porn = p.Porn || 0;
  const hentai = p.Hentai || 0;
  const sexy = p.Sexy || 0;
  if (porn >= UMBRAL.Porn || hentai >= UMBRAL.Hentai || sexy >= UMBRAL.Sexy || porn + hentai >= UMBRAL.PornMasHentai) {
    return { motivo: 'contenido_sexual', puntajes: { porn, hentai, sexy } };
  }
  return null;
}

/// Calienta el modelo al arrancar, para que la primera foto no tarde.
function precargar() {
  cargar().catch((e) => console.error('Moderación de imágenes: no cargó el modelo:', e.message));
}

module.exports = { revisarContenido, precargar };
