-- Dirección del servicio.
--
-- El cliente la elige al pagar entre SUS direcciones guardadas (o marca que
-- el servicio es virtual). Se guarda una copia del texto en el servicio, para
-- que editar o borrar la dirección después no cambie dónde se pactó el trabajo.
--
-- La ve solo el aliado asignado, y solo mientras el servicio está pagado y en
-- curso (EN PROCESO, TERMINADO, EN DISPUTA): antes del pago no, para que nadie
-- se lleve la dirección y haga el trato por fuera; y después de cerrado
-- tampoco, porque ya no la necesita.

alter table public.services_in_search
  add column if not exists service_address      text,
  add column if not exists service_address_note text,
  add column if not exists service_city_id      bigint references public.cities(id),
  add column if not exists address_virtual      boolean not null default false,
  add column if not exists address_set_at       timestamptz;

comment on column public.services_in_search.service_address is
  'Copia de la dirección elegida al pagar. Solo la ve el aliado asignado con el servicio pagado y en curso.';

-- Eliminar cuenta: la dirección del historial también se borra.
-- ---------------------------------------------------------------- Cliente
create or replace function public.tudu_borrar_cuenta(p_email text)
returns json
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_email text;
  v_anon  text;
begin
  select email into v_email from users where lower(email) = lower(trim(p_email));
  if v_email is null then
    return json_build_object('success', false, 'code', 'NOT_FOUND', 'message', 'Usuario no encontrado');
  end if;

  if exists (
    select 1 from services_in_search
     where user_email = v_email
       and status in ('PENDIENTE DE PAGO', 'EN PROCESO', 'TERMINADO', 'EN DISPUTA')
  ) then
    return json_build_object(
      'success', false,
      'code', 'ACTIVE_SERVICES',
      'message', 'Tienes un servicio en curso. Cuando termine o lo canceles podrás eliminar tu cuenta.'
    );
  end if;

  v_anon := 'eliminado-' || substr(md5(v_email || clock_timestamp()::text), 1, 16) || '@tudu.invalid';

  -- Solicitudes publicadas que nunca se pagaron (en espera o canceladas).
  delete from services_in_search where user_email = v_email and paid_at is null;
  -- Chats que no quedaron ligados a un servicio pagado.
  delete from conversations where user_email = v_email and service_request_id is null;

  -- Historial de servicios pagados: se queda, sin el correo ni la dirección.
  update services_in_search
     set user_email = v_anon, service_address = null, service_address_note = null
   where user_email = v_email;
  update conversations      set user_email = v_anon where user_email = v_email;
  update payments           set user_email = v_anon where user_email = v_email;
  update reviews            set user_email = v_anon where user_email = v_email;
  update coupon_redemptions set user_email = v_anon where user_email = v_email;

  delete from contact_violations    where sender_email = v_email;
  delete from support_messages      where owner_email = v_email and owner_role = 'user';
  delete from photo_change_requests where user_email = v_email and owner_role = 'user';
  delete from user_addresses        where user_email = v_email;
  delete from user_phones           where user_email = v_email;
  delete from user_cards            where user_email = v_email;
  delete from device_sessions       where user_email = v_email;
  delete from search_history        where user_email = v_email;
  delete from user_sessions         where user_email = v_email;
  delete from users                 where email      = v_email;

  perform tudu_borrar_auth_si_libre(v_email);
  return json_build_object('success', true, 'message', 'Cuenta eliminada');
end;
$function$;
revoke all on function public.tudu_borrar_cuenta(text) from public, anon, authenticated;
grant execute on function public.tudu_borrar_cuenta(text) to service_role;

