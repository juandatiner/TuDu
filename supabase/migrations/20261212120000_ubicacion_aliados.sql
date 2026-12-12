-- Zona de trabajo del aliado (mockup: "Juan el de la luz · Kennedy, Bogotá").
-- La ciudad filtra la búsqueda del cliente; el barrio solo se muestra.
ALTER TABLE public.allies
  ADD COLUMN IF NOT EXISTS department_id bigint REFERENCES public.departments(id),
  ADD COLUMN IF NOT EXISTS city_id       bigint REFERENCES public.cities(id),
  ADD COLUMN IF NOT EXISTS neighborhood  text;
CREATE INDEX IF NOT EXISTS allies_por_ciudad ON public.allies (city_id);
