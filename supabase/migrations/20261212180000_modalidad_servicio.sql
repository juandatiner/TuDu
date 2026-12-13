-- Modalidad de cada servicio del catálogo: presencial (el aliado va al lugar,
-- se filtra por ciudad), virtual (clases, asesorías: cualquier ciudad) o
-- mixta (ambas: aparece en la ciudad del cliente y también a distancia).
alter table public.services
  add column if not exists modality text not null default 'presencial'
  check (modality in ('presencial', 'virtual', 'mixta'));
