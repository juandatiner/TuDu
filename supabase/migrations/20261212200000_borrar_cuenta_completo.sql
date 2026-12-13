-- Eliminar cuenta, para clientes y aliados (lo exigen Apple, Google Play y
-- Meta, y es un derecho del titular según la Ley 1581 de 2012).
--
-- Reglas:
-- * No se puede eliminar con algo en curso que deje mal a la otra parte:
--   - Cliente: un servicio con propuesta aceptada, pagado, en curso, entregado
--     sin liberar o en disputa.
--   - Aliado: lo mismo del lado del aliado, y además dinero por recibir
--     (payouts pendientes), para que nadie se vaya con un trabajo a medias.
-- * Se borra todo lo de la persona: datos, direcciones, teléfonos, tarjetas,
--   sesiones, búsquedas, soporte, solicitudes publicadas sin pago, chats que
--   no llegaron a un servicio pagado, perfil, portafolio y servicios ofrecidos.
-- * Lo que ya quedó como servicio pagado (historial, pagos, pagos al aliado,
--   reseñas, cupones usados y su chat) se conserva porque la ley obliga a
--   guardar registros contables y la otra parte tiene derecho a su historial;
--   el correo se cambia por un marcador anónimo que no permite volver a él.
-- * Se borra el usuario de Supabase Auth si el correo no sigue en uso en la
--   otra app (un mismo correo puede ser cliente y aliado).

-- Los servicios pagados sobreviven al titular (anónimos): no pueden exigir que
-- su correo siga existiendo.
alter table public.services_in_search drop constraint if exists services_in_search_user_email_fkey;
alter table public.ally_portfolio_items drop constraint if exists ally_portfolio_items_ally_email_fkey;
alter table public.ally_portfolio_items
  add constraint ally_portfolio_items_ally_email_fkey foreign key (ally_email)
  references public.allies(email) on delete cascade;
alter table public.categories drop constraint if exists categories_created_by_ally_email_fkey;
alter table public.categories
  add constraint categories_created_by_ally_email_fkey foreign key (created_by_ally_email)
  references public.allies(email) on delete set null;
alter table public.services drop constraint if exists services_created_by_ally_email_fkey;
alter table public.services
  add constraint services_created_by_ally_email_fkey foreign key (created_by_ally_email)
  references public.allies(email) on delete set null;

-- Borra el usuario de Supabase Auth si nadie más usa el correo.
create or replace function public.tudu_borrar_auth_si_libre(p_email text)
returns void
language plpgsql
security definer
set search_path to 'public'
as $function$
begin
  if exists (select 1 from users  where lower(email) = lower(p_email))
  or exists (select 1 from allies where lower(email) = lower(p_email)) then
    return;
  end if;
  begin
    delete from auth.users where lower(email) = lower(p_email);
  exception when insufficient_privilege then
    raise warning 'tudu_borrar_auth_si_libre: sin permiso sobre auth.users';
  end;
end;
$function$;
revoke all on function public.tudu_borrar_auth_si_libre(text) from public, anon, authenticated;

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

  -- Historial de servicios pagados: se queda, sin el correo.
  update services_in_search set user_email = v_anon where user_email = v_email;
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

-- ---------------------------------------------------------------- Aliado
create or replace function public.tudu_borrar_cuenta_aliado(p_email text)
returns json
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_email text;
  v_anon  text;
begin
  select email into v_email from allies where lower(email) = lower(trim(p_email));
  if v_email is null then
    return json_build_object('success', false, 'code', 'NOT_FOUND', 'message', 'Aliado no encontrado');
  end if;

  if exists (
    select 1 from services_in_search
     where ally_email = v_email
       and status in ('PENDIENTE DE PAGO', 'EN PROCESO', 'TERMINADO', 'EN DISPUTA')
  ) then
    return json_build_object(
      'success', false,
      'code', 'ACTIVE_SERVICES',
      'message', 'Tienes un trabajo en curso. Cuando lo entregues y el cliente lo libere podrás eliminar tu cuenta.'
    );
  end if;

  if exists (select 1 from payouts where ally_email = v_email and status = 'pending') then
    return json_build_object(
      'success', false,
      'code', 'PENDING_PAYOUTS',
      'message', 'Tienes dinero por recibir. Cuando te lo paguemos podrás eliminar tu cuenta.'
    );
  end if;

  v_anon := 'eliminado-' || substr(md5(v_email || clock_timestamp()::text), 1, 16) || '@tudu.invalid';

  -- Chats sin servicio pagado con este aliado (propuestas abiertas incluidas).
  delete from conversations c
   where c.ally_email = v_email
     and not exists (
       select 1 from services_in_search s
        where s.id = c.service_request_id and s.ally_email = v_email and s.paid_at is not null
     );

  -- Historial de trabajos pagados: se queda, sin el correo.
  update services_in_search set ally_email = v_anon where ally_email = v_email;
  update conversations      set ally_email = v_anon where ally_email = v_email;
  update payouts            set ally_email = v_anon where ally_email = v_email;
  update reviews            set ally_email = v_anon where ally_email = v_email;

  delete from contact_violations            where sender_email = v_email;
  delete from support_messages              where owner_email = v_email and owner_role = 'ally';
  delete from photo_change_requests         where user_email = v_email and owner_role = 'ally';
  delete from ally_profile_change_requests  where ally_email = v_email;
  delete from ally_services                 where ally_email = v_email;
  -- Perfil, portafolio y sesiones caen en cascada con la fila.
  delete from allies                        where email = v_email;

  perform tudu_borrar_auth_si_libre(v_email);
  return json_build_object('success', true, 'message', 'Cuenta eliminada');
end;
$function$;
revoke all on function public.tudu_borrar_cuenta_aliado(text) from public, anon, authenticated;
grant execute on function public.tudu_borrar_cuenta_aliado(text) to service_role;
