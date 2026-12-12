-- Precio acordado, fechas y datos de pago de cada solicitud. Todo nullable:
-- las filas existentes siguen igual. Estados nuevos (texto, sin CHECK):
-- 'PENDIENTE DE PAGO' y 'EN DISPUTA'. "Retrasado" no se guarda: es
-- EN PROCESO con due_at vencido, se calcula al leer.
ALTER TABLE public.services_in_search
  ADD COLUMN IF NOT EXISTS price_gross    integer,      -- lo que paga el cliente
  ADD COLUMN IF NOT EXISTS price_net      integer,      -- lo que recibe el aliado
  ADD COLUMN IF NOT EXISTS commission     integer,      -- price_gross - price_net
  ADD COLUMN IF NOT EXISTS commission_pct numeric(4,3),
  ADD COLUMN IF NOT EXISTS starts_at      timestamptz,
  ADD COLUMN IF NOT EXISTS due_at         timestamptz,  -- entrega estimada
  ADD COLUMN IF NOT EXISTS paid_at        timestamptz,  -- pago retenido
  ADD COLUMN IF NOT EXISTS delivered_at   timestamptz,  -- aliado marca TERMINADO
  ADD COLUMN IF NOT EXISTS released_at    timestamptz,  -- pago liberado al aliado
  ADD COLUMN IF NOT EXISTS cancel_reason  text,
  ADD COLUMN IF NOT EXISTS refund_amount  integer,
  ADD COLUMN IF NOT EXISTS dispute_reason text;
