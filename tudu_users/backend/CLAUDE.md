# tudu_users/backend — API endpoints (puerto 3000)

> Detalle de rutas de `index.js`. Contexto general (roles, auth, tablas) en `@CLAUDE.md` de la raíz.

**Auth y registro**
| Método | Ruta | Notas |
|--------|------|-------|
| POST | `/send-otp` | Rate limit por correo. Supabase Auth `signInWithOtp`. Con `DEV_MODE=true` se salta el envío para **cualquier** correo |
| POST | `/verify-otp` | Rate limit por correo. Supabase Auth `verifyOtp`. Con `DEV_MODE=true`, código maestro `DEV_OTP` (default `123456`) para cualquier correo — apagado por completo si `DEV_MODE` no está en `true`. Responde `signSession()`: `{ token, refresh_token, expires_in }` |
| POST | `/users/phone/send-otp` | Rate limit por correo. OTP por SMS real vía Twilio (`sms_otp.js`) si hay credenciales; si no, error explícito (ya no finge el envío) |
| POST | `/users/phone/verify-otp` | Rate limit por correo. Contra el código emitido por `sms_otp.js` |
| POST | `/auth/refresh` | Canjea `refresh_token` por una sesión nueva. Revoca si la sesión ya no está activa en `device_sessions` |
| POST | `/check-user` | `{exists, user}` — pública |
| POST | `/register-user` | |

> `/check-ally` y `/register-ally` **ya no existen en este backend** (fueron borrados, no solo dejados de documentar — verificado por `grep`). Los aliados se gestionan enteramente en el backend de allies (3002); esas copias quedaban desactualizadas y dejaban aliados en un estado inconsistente que el otro backend no reconocía.
>
> Fuera de las rutas listadas como públicas (más `/departments`, `/cities`, `/countries`, `/services`, `/search-services`, `/categories`, `/category-offers`, `/device-session/check`), **todo el resto exige `Authorization: Bearer <token>`** válido, y el dueño del token solo puede operar sobre su propio email/fila (ver §5 de la raíz).

**Perfil**
| Método | Ruta | Notas |
|--------|------|-------|
| GET | `/users/profile/:email` | `?lite=true` omite `avatar_image` |
| PUT | `/users/profile/avatar` | `avatar_image: null` vuelve a color+icono; con imagen resetea color a `#78BF32` |
| PUT | `/users/profile/data` | upsert de `user_phones` si vienen `country_code` + `phone_number` |
| DELETE | `/users/:email` | Llama al RPC `tudu_borrar_cuenta(email)` — borrado transaccional en Postgres, no deletes secuenciales desde Node. Exige token y que el email coincida con el dueño (o rol admin) |

**Fotos (usuario ↔ admin)**
| Método | Ruta |
|--------|------|
| POST | `/api/user/photo-change-request` |
| GET | `/api/user/photo-change-request/pending` |
| GET | `/api/user/photo-change-request/unnotified` |
| PUT | `/api/user/photo-change-request/mark-notified/:id` |
| GET | `/api/admin/photo-change-requests` |
| PUT | `/api/admin/photo-change-requests/:id` |
| PUT | `/api/admin/photo-change-requests/:id/read` |

`PUT /api/admin/photo-change-requests/:id` con `status: 'approved'` copia `new_avatar_image` a `users.avatar_image` y emite `photoRequestUpdated` por socket **incluyendo `new_avatar_image`** — el Provider de Flutter depende de ese campo.

**Ubicaciones y direcciones**
`GET /departments` · `GET /cities?department_id=` · `GET /countries` · `GET /user-addresses?user_email=` · `POST /user-addresses` · `PUT /user-addresses/:id` · `DELETE /user-addresses/:id`

Validación: `number_principal` debe contener al menos un dígito; `address_name` único por usuario.

**Tarjetas**
`GET /users/cards/:userEmail` · `POST /users/cards` · `DELETE /users/cards/:id` · `PUT /users/cards/:id/default`

**Servicios y búsqueda**
`GET /services` · `POST /publish-service` · `GET /services-in-search?user_email=` · `PUT /services-in-search/:id/assign` · `PUT /services-in-search/:id/status` · `DELETE /services-in-search/:id?user_email=` · `GET /search-services?query=` (ilike) · `POST /search-history` · `GET /search-history?user_email=` · `DELETE /search-history/:id`

**Sesiones de dispositivo**
`POST /device-session/check` · `POST /device-session/register` · `GET /device-session/status` · `POST /device-session/logout` · `GET /device-session/list` · `POST /device-session/close-others`

**Chat (`chat.js`) — clientes y aliados, ambos contra este backend**
`POST /chats` (cliente: `{ally_id, service_id?}` · aliado: `{service_request_id}`) · `GET /chats` · `GET /chats/:id/messages` · `POST /chats/:id/messages` (422 `CONTACT_BLOCKED` si `contacto.js` detecta datos de contacto) · `POST /chats/:id/proposals` (`price` = neto si es aliado, bruto si es cliente) · `POST /chats/:id/proposals/:pid/respond` (`accept` → `PENDIENTE DE PAGO`) · `GET /api/admin/contact-violations` · `PUT /api/admin/contact-violations/:id/reviewed`. Sockets: `chatMessage`, `chatsChanged` a `user:<email>` de ambos lados.

**Pagos (`pagos.js`)** — MercadoPago API de Orders. `GET /payments/config` (pública) · `GET /services-in-search/:id/checkout` · `POST /:id/pay` (tarjeta tokenizada) · `GET /payments/pse-banks` · `POST /:id/pay-offline` (`pse` → `redirect_url`; `efecty` → `ticket_url`/`reference`) · `POST /mp/webhook` (pública) · `POST /:id/cancel` · `/:id/release` · `/:id/dispute` · `GET/PUT /api/admin/disputes` · `GET /api/admin/payouts` · `PUT /api/admin/payouts/:id/paid` · `GET/POST/DELETE /payments/cards`. `POST /users/cards` responde 410.

**Fotos en el chat** — `POST /chats/:id/images` (base64). `imagen_contacto.js` corre OCR (tesseract.js) y lectura de QR (jsqr) en este servidor; con datos de contacto responde 422 y no la guarda. Bucket privado `chat`.

**Reseñas (`resenas.js`)** — `POST /services-in-search/:id/review` (solo FINALIZADO, una vez, comentario filtrado) · `GET /my-reviews` · `GET /allies/:allyId/reviews?order=recent|best|worst` (autor como "Ana G.", nunca el correo).

**Entregas (`entregas.js`)** — `POST /deliveries/:id` (aliado asignado, EN PROCESO → TERMINADO, nota + hasta 6 fotos con OCR, bucket `entregas`) · `GET /deliveries/:id` (cliente, aliado o admin; URLs firmadas).

**Soporte (`soporte.js`)** — `GET/POST /support/messages` (hilo propio, cliente o aliado) · `GET /api/admin/support` · `GET/POST /api/admin/support/:email`. Sockets: `supportChanged` a la sala `admins`, `supportMessage` a `user:<email>`.

**Panel y resúmenes** — `GET /services-in-search/:id/chat` (chat del servicio, cliente o aliado) · `GET /ally-summary` (aliado: calificación, reseñas, pagos netos) · `GET /api/admin/directory?type=users|allies&q=` · `GET /api/admin/directory/:email?type=`. `/category-offers` incluye `rating` y `reviews_count`. `chatMessage` lleva `from` (rol que escribe).
