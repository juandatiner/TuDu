// Servidor estático mínimo para las páginas legales de TuDu (sin dependencias).
const http = require('http');
const fs = require('fs');
const path = require('path');

const RAIZ = path.join(__dirname, 'public');
const TIPOS = { '.html': 'text/html; charset=utf-8', '.css': 'text/css; charset=utf-8', '.png': 'image/png', '.ico': 'image/x-icon' };
const RUTAS = { '/': 'index.html', '/privacidad': 'privacidad.html', '/eliminar-datos': 'eliminar-datos.html' };

http.createServer((req, res) => {
  const url = decodeURIComponent((req.url || '/').split('?')[0]).replace(/\/+$/, '') || '/';
  const archivo = RUTAS[url] || url.slice(1);
  const ruta = path.normalize(path.join(RAIZ, archivo));
  if (!ruta.startsWith(RAIZ)) { res.writeHead(400); return res.end(); }
  fs.readFile(ruta, (err, datos) => {
    if (err) {
      res.writeHead(404, { 'Content-Type': 'text/html; charset=utf-8' });
      return res.end('<h1>Página no encontrada</h1><p><a href="/">Volver a TuDu</a></p>');
    }
    res.writeHead(200, {
      'Content-Type': TIPOS[path.extname(ruta)] || 'application/octet-stream',
      'Cache-Control': 'public, max-age=300',
      'X-Content-Type-Options': 'nosniff',
      'Access-Control-Allow-Origin': '*',
    });
    res.end(datos);
  });
}).listen(process.env.PORT || 8080, () => console.log('TuDu legal escuchando'));
