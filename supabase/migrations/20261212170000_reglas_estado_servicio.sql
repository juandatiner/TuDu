-- Reglas del ciclo de vida de un servicio, en la base de datos: así ningún
-- backend, script o edición manual puede dejar un servicio incoherente
-- (por ejemplo TERMINADO sin aliado o sin pago).
--
--   EN ESPERA ──► PENDIENTE DE PAGO ──► EN PROCESO ──► TERMINADO ──► FINALIZADO
--        │               │                  │  ▲            │
--        └──► CANCELADO ◄┴──────────────────┤  └── EN DISPUTA ◄┘
--                                           └──► EN DISPUTA ──► FINALIZADO / CANCELADO
--
-- Requisitos por estado:
--   PENDIENTE DE PAGO: aliado asignado y precio acordado.
--   EN PROCESO, TERMINADO, EN DISPUTA, FINALIZADO: además, pago registrado.
--   TERMINADO: además, fecha de entrega.
-- Las filas que ya existen no se tocan; la regla aplica al insertar o cambiar.

create or replace function public.tudu_validar_estado_servicio() returns trigger
language plpgsql as $$
declare
  permitidas text[];
begin
  if new.status not in ('EN ESPERA', 'PENDIENTE DE PAGO', 'EN PROCESO', 'TERMINADO',
                        'FINALIZADO', 'CANCELADO', 'EN DISPUTA') then
    raise exception 'Estado desconocido: %', new.status using errcode = 'check_violation';
  end if;

  if tg_op = 'UPDATE' and new.status is distinct from old.status then
    permitidas := case old.status
      when 'EN ESPERA'         then array['PENDIENTE DE PAGO', 'CANCELADO']
      when 'PENDIENTE DE PAGO' then array['EN PROCESO', 'CANCELADO', 'EN ESPERA']
      when 'EN PROCESO'        then array['TERMINADO', 'EN DISPUTA', 'CANCELADO']
      when 'TERMINADO'         then array['FINALIZADO', 'EN DISPUTA']
      when 'EN DISPUTA'        then array['TERMINADO', 'FINALIZADO', 'CANCELADO']
      else array[]::text[]     -- FINALIZADO y CANCELADO son finales
    end;
    if not (new.status = any(permitidas)) then
      raise exception 'Un servicio % no puede pasar a %', old.status, new.status using errcode = 'check_violation';
    end if;
  elsif tg_op = 'INSERT' and new.status not in ('EN ESPERA', 'PENDIENTE DE PAGO') then
    raise exception 'Un servicio nuevo no puede nacer %', new.status using errcode = 'check_violation';
  end if;

  -- Volver a EN ESPERA (el cliente rechazó el acuerdo) libera al aliado.
  if new.status = 'EN ESPERA' then
    new.assigned := 0; new.ally_email := null;
  end if;

  if new.status not in ('EN ESPERA', 'CANCELADO') then
    if new.ally_email is null or coalesce(new.assigned, 0) <> 1 then
      raise exception 'Un servicio % necesita un aliado asignado', new.status using errcode = 'check_violation';
    end if;
    if new.price_gross is null or new.price_gross <= 0 then
      raise exception 'Un servicio % necesita un precio acordado', new.status using errcode = 'check_violation';
    end if;
  end if;

  if new.status in ('EN PROCESO', 'TERMINADO', 'EN DISPUTA', 'FINALIZADO') and new.paid_at is null then
    raise exception 'Un servicio % necesita el pago registrado', new.status using errcode = 'check_violation';
  end if;

  if new.status = 'TERMINADO' and new.delivered_at is null then
    new.delivered_at := now();
  end if;

  return new;
end $$;

drop trigger if exists tudu_validar_estado_servicio on public.services_in_search;
create trigger tudu_validar_estado_servicio
  before insert or update on public.services_in_search
  for each row execute function public.tudu_validar_estado_servicio();
