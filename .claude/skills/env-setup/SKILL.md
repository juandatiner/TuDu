---
name: env-setup
description: Variables de entorno (.env) de los 3 backends de tudu — qué es requerido/opcional, defaults y qué exige producción. Usar cuando un backend no arranca, hay que configurar un .env nuevo o preparar un despliegue.
---

# Variables de entorno — tudu

Los `.env` están gitignored. La referencia es el `.env.example` de cada backend (actualizado el 2026-12-12 contra `grep process.env` del código):

- `tudu_users/backend/.env.example` — Supabase, JWT, CORS, MercadoPago (`MP_ACCESS_TOKEN`, `MP_PUBLIC_KEY`, `MP_WEBHOOK_SECRET`, `PUBLIC_BASE_URL`, `CANCEL_WINDOW_MIN`), Twilio.
- `tudu_allies/backend/.env.example` — Supabase, JWT, CORS, Twilio.
- `tudu_admin/backend/.env.example` — Supabase, JWT, CORS.

Reglas:
- `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `JWT_SECRET` son obligatorias: sin ellas cada backend hace `process.exit(1)`.
- `JWT_SECRET` igual en los 3 backends.
- Con `NODE_ENV=production`, `prod_check.js` impide arrancar si `DEV_MODE=true`, falta `CORS_ORIGINS` o `JWT_SECRET` tiene menos de 32 caracteres. En users además exige MercadoPago completo (incluido `MP_WEBHOOK_SECRET` y `PUBLIC_BASE_URL`) y Twilio.
- Flutter: los client IDs de Google van en `tudu_users/users/dart_defines.json` (gitignored; ver `dart_defines.example.json`), que `run-dev.sh` pasa a `flutter run`.
