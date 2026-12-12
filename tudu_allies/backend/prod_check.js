// Con NODE_ENV=production el backend no arranca si la configuración es la de
// desarrollo. Mejor un arranque fallido y explícito que una app publicada con
// el código OTP maestro activo o CORS abierto.
//
// Copia idéntica en los 3 backends; cada uno pasa sus variables extra.

module.exports = function verificarProduccion(extras = []) {
  if (process.env.NODE_ENV !== 'production') return;
  const errores = [];
  if (process.env.DEV_MODE === 'true') errores.push('DEV_MODE=true (activa el código OTP maestro para cualquier correo)');
  if (!process.env.CORS_ORIGINS) errores.push('falta CORS_ORIGINS (CORS quedaría abierto a cualquier origen)');
  if ((process.env.JWT_SECRET || '').length < 32) errores.push('JWT_SECRET debe tener al menos 32 caracteres');
  for (const v of extras) if (!process.env[v]) errores.push(`falta ${v}`);
  if (errores.length) {
    console.error('❌ Configuración no apta para producción:\n  - ' + errores.join('\n  - '));
    process.exit(1);
  }
};
