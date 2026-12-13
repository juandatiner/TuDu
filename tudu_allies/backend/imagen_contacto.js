// Revisa una foto del chat antes de entregarla: lee el texto (OCR, español
// e inglés) y cualquier código QR, y les pasa el mismo filtro que a los
// mensajes (contacto.js). Todo corre en este servidor: la foto no sale a
// ningún servicio externo.
//
// Una foto de una tarjeta de presentación, un pantallazo de WhatsApp o un
// QR con el número es la forma más fácil de saltarse el filtro de texto.

const Tesseract = require('tesseract.js');
const jsQR = require('jsqr');
const Jimp = require('jimp');
const { detectarContacto } = require('./contacto');
const { revisarContenido } = require('./moderacion_imagen');

let trabajador = null;
async function ocr() {
  if (!trabajador) trabajador = await Tesseract.createWorker(['spa', 'eng']);
  return trabajador;
}

// Devuelve { motivo, texto } si la imagen trae datos de contacto, o null.
//
// Antes que nada, el filtro de contenido sexual (moderacion_imagen.js): una
// foto así no se guarda ni la ve nadie.
async function revisarImagen(buffer) {
  const contenido = await revisarContenido(buffer);
  if (contenido) return { motivo: contenido.motivo, texto: '[imagen rechazada por contenido]' };

  const img = await Jimp.read(buffer);
  // Tamaño acotado: más rápido y suficiente para leer texto y QR.
  if (img.bitmap.width > 1600) img.resize(1600, Jimp.AUTO);

  const qr = jsQR(new Uint8ClampedArray(img.bitmap.data), img.bitmap.width, img.bitmap.height);
  if (qr && qr.data) return { motivo: 'qr', texto: qr.data.slice(0, 300) };

  const limpia = await img.clone().greyscale().contrast(0.3).getBufferAsync(Jimp.MIME_PNG);
  const { data } = await (await ocr()).recognize(limpia);
  const texto = String(data.text || '').replace(/\s+/g, ' ').trim();
  const motivo = texto ? detectarContacto(texto) : null;
  return motivo ? { motivo, texto: texto.slice(0, 500) } : null;
}

module.exports = { revisarImagen };
