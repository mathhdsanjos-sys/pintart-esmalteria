-- Synthetic rollback-only staging assertions; run after individual forms fixtures.
do $test$
declare
  a text:='forms-test-a'; b text:='forms-test-b';
  token text:=repeat('b',64); model uuid; technical uuid; rid uuid; r jsonb; prior uuid;
  uid uuid; admin_uid uuid:=auth.uid();
  p jsonb:='{"clients":[{"id":"forms-test-a","paymentFlag":"green"},{"id":"forms-test-b","paymentFlag":"green"}]}';
  bad jsonb:='{"clients":[{"id":"forms-test-b","paymentFlag":"red"}]}';
  f jsonb:='[{"id":"answer","section":"Teste","label":"Pergunta obrigatória","type":"yesno","required":true,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":false,"client_visible":true,"options":[]}]';
begin
  if has_function_privilege('anon','pintart_private.anamnesis_booking_required(text)','execute') or has_function_privilege('authenticated','pintart_private.anamnesis_booking_required(text)','execute') then raise exception 'Private helper exposed';end if;
  if pintart_private.online_booking_blocked(p,a) or pintart_private.online_booking_blocked(p,b) then raise exception 'Existing forms or other clients blocked';end if;
  select id into model from pintart_private.form_templates where kind='anamnesis';
  select id into technical from pintart_private.form_templates where kind='technical';
  update pintart_private.form_templates set fields=f where id=model;
  begin perform public.pintart_forms_admin('create',jsonb_build_object('client_id',b,'template_id',technical,'require_before_booking',true));raise exception 'Technical form gate allowed';exception when sqlstate '22023' then null;end;
  begin perform public.pintart_forms_admin('create',jsonb_build_object('client_id',b,'template_id',model,'require_before_booking','true'));raise exception 'String gate accepted';exception when sqlstate '22023' then null;end;
  -- Legacy payload, no option sent: no restriction.
  r:=public.pintart_forms_admin('create',jsonb_build_object('client_id',b,'template_id',model));
  prior:=(r->>'id')::uuid;
  if pintart_private.online_booking_blocked(p,b) then raise exception 'Default not optional';end if;
  perform public.pintart_forms_admin('cancel',jsonb_build_object('client_id',b,'id',prior));
  r:=public.pintart_forms_admin('create',jsonb_build_object('client_id',b,'template_id',model,'require_before_booking',true));
  rid:=(r->>'id')::uuid;
  if not pintart_private.online_booking_blocked(p,b) or pintart_private.online_booking_blocked(p,a) then raise exception 'Individual gate broken';end if;
  -- Actual gateway checks the authenticated requesting client before evaluating any slot.
  select owner_uid into uid from pintart_private.phone_identities where client_id=b;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated','aal','aal1')::text,true);
  perform set_config('pintart.phone_session_hash',encode(sha256(convert_to(token,'UTF8')),'hex'),true);
  if pintart_private.portal_identity() is distinct from b then raise exception 'Fixture session not authorized';end if;
  begin perform pintart_private.portal_gateway('request','{}');raise exception 'Direct booking bypassed the gate';exception when sqlstate '22023' then
    if sqlerrm<>'Preencha a anamnese solicitada antes de agendar.' then raise;end if;
  end;
  begin perform pintart_private.portal_gateway('wait_accept','{}');raise exception 'Waiting offer bypassed the gate';exception when sqlstate '22023' then
    if sqlerrm<>'Preencha a anamnese solicitada antes de agendar.' then raise;end if;
  end;
  begin perform public.pintart_forms_customer(token,'submit',jsonb_build_object('id',rid,'answers','{}'::jsonb,'photos','{}'::jsonb));raise exception 'Incomplete form accepted';exception when sqlstate '22023' then null;end;
  if not pintart_private.online_booking_blocked(p,b) then raise exception 'Incomplete form unlocked booking';end if;
  begin perform public.pintart_forms_customer(repeat('a',64),'submit',jsonb_build_object('id',rid,'answers','{"answer":"Sim"}'::jsonb,'photos','{}'::jsonb));raise exception 'Other client submitted form';exception when sqlstate '22023' then null;end;
  perform public.pintart_forms_customer(token,'submit',jsonb_build_object('id',rid,'answers','{"answer":"Não"}'::jsonb,'photos','{}'::jsonb));
  if pintart_private.online_booking_blocked(p,b) then raise exception 'Completion did not unlock';end if;
  if not pintart_private.online_booking_blocked(bad,b) then raise exception 'Payment flag bypassed';end if;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',admin_uid,'role','authenticated','aal','aal2')::text,true);
  r:=public.pintart_forms_admin('create',jsonb_build_object('client_id',b,'template_id',model,'require_before_booking',true));
  rid:=(r->>'id')::uuid;
  if not pintart_private.online_booking_blocked(p,b) then raise exception 'New renewal did not activate';end if;
  perform public.pintart_forms_admin('cancel',jsonb_build_object('client_id',b,'id',rid));
  if pintart_private.online_booking_blocked(p,b) then raise exception 'Cancelled requirement left blockage';end if;
  if exists(select 1 from pg_trigger where tgrelid='pintart_private.form_records'::regclass and tgname='prune_empty_cancelled_form') then
    if exists(select 1 from pintart_private.form_records x where x.id=rid) then raise exception 'Empty cancelled form not deleted';end if;
  elsif not exists(select 1 from pintart_private.form_records x where x.id=rid and x.status='cancelled' and x.booking_required) then raise exception 'History lost original choice';end if;
end $test$;
select 'anamnesis booking gate assertions passed' as result;
