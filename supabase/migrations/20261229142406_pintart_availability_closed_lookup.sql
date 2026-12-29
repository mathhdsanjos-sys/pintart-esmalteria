-- Safe, read-only availability decisions before taking the write lock.
-- Explicit reservation actions keep the existing transactional validation.
create or replace function pintart_private.slot_lookup_closed_reason(p jsonb,d date)
returns text language sql stable set search_path to '' as $$
 select case
  when d is null then null
  when coalesce(p#>>'{settings,publicOpen}','false')<>'true' then 'agenda_closed'
  when not (coalesce(p#>'{settings,openMonths}','["2026-12"]'::jsonb) ? to_char(d,'YYYY-MM')) then 'month_closed'
  when pintart_private.working_hours(p->'settings',d) is null then 'day_closed'
  else null end
$$;
revoke all on function pintart_private.slot_lookup_closed_reason(jsonb,date) from public, anon, authenticated;
do $patch$
declare original text; changed text;
begin
 select pg_get_functiondef('pintart_private.portal_gateway(text,jsonb)'::regprocedure) into original;
 if position('slot_lookup_closed_reason' in original)>0 then return; end if;
 changed:=replace(original,
 $old$  perform pintart_private.expire_payment_reservations();
 end if;$old$,
 $new$  if action='slots' and pintart_private.valid_date(args->>'date') then
   select payload into strict p from public.pintart_state where id=1;
   d:=(args->>'date')::date;
   alt:=pintart_private.slot_lookup_closed_reason(p,d);
   if alt is not null then return jsonb_build_object('slots','[]'::jsonb,'availability_closed',alt); end if;
  end if;
  perform pintart_private.expire_payment_reservations();
 end if;$new$);
 if changed=original then raise exception 'Unexpected portal_gateway expiry guard'; end if;
 original:=changed;
 changed:=replace(original,
 $old$  -- Return a deadline decision before a quote can fail on a shorter maintenance tier.
  if action='slots' then$old$,
 $new$  -- Return a deadline decision before a quote can fail on a shorter maintenance tier.
  if action='slots' then
   alt:=pintart_private.slot_lookup_closed_reason(p,d);
   if alt is not null then return jsonb_build_object('slots','[]'::jsonb,'availability_closed',alt); end if;$new$);
 if changed=original then raise exception 'Unexpected portal_gateway quote guard'; end if;
 execute changed;
end $patch$;
-- Avoid taking the canonical agenda write lock on a no-op cleanup.
create or replace function pintart_private.expire_payment_reservations()
returns integer language plpgsql set search_path to '' as $$
declare n integer;
begin
 if not exists(select 1 from pintart_private.portal_requests where status='Solicitado' and payment_expires_at is not null and payment_expires_at<=now()) then return 0; end if;
 perform 1 from pintart_private.state_head where id=1 for update;
 update pintart_private.portal_requests set status='Cancelado',decided_at=now()
 where status='Solicitado' and payment_expires_at is not null and payment_expires_at<=now();
 get diagnostics n=row_count;return n;
end $$;
