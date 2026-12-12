-- Fotos en el chat. Antes de guardarse pasan por OCR y lectura de QR
-- (imagen_contacto.js): si traen un teléfono, correo, red o dirección no se
-- envían. Bucket privado: se leen con URL firmada.
ALTER TABLE public.messages ADD COLUMN IF NOT EXISTS image_path text;
ALTER TABLE public.messages DROP CONSTRAINT IF EXISTS messages_kind_check;
ALTER TABLE public.messages ADD CONSTRAINT messages_kind_check
  CHECK (kind IN ('text', 'proposal', 'system', 'image'));

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('chat', 'chat', false, 5242880, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;
