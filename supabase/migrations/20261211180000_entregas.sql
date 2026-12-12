-- Entrega del aliado (mockup "Resultados del servicio"): nota y hasta 6 fotos
-- del trabajo terminado. Las fotos van al bucket privado 'entregas' y se leen
-- con URL firmada; pasan por el mismo OCR/QR que las del chat.
ALTER TABLE public.services_in_search
  ADD COLUMN IF NOT EXISTS delivery_note  text,
  ADD COLUMN IF NOT EXISTS delivery_files text[] NOT NULL DEFAULT '{}';

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('entregas', 'entregas', false, 5242880, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;
