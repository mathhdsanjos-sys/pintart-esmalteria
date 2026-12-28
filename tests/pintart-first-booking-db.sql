-- Synthetic staging only. Run inside a rollback transaction on empty homologation.
do $test$
declare
  uid uuid:=gen_random_uuid(); model uuid; other uuid; r jsonb; cid_old text; cid_new text; cid_after text; rid uuid; f jsonb;
  fields jsonb:='[{"id":"answer","label":"Pergunta obrigatória","section":"Teste","type":"yesno","required":true,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":false,"client_visible":true,"options":[]}]';
begin
  if (select version from public.pintart_state where id=1)<>0 or exists(select 1 from pintart_core.clients) then raise exception 'Only empty homologation';end if;
  if has_table_privilege('anon','pintart_private.form_first_booking_setting','select') or has_table_privilege('authenticated','pintart_private.form_first_booking_setting','update') or has_function_privilege('authenticated','pintart_private.forms_first_booking_create(text)','execute') or has_function_privilege('anon','pintart_private.forms_first_booking_setting(text,jsonb)','execute') then raise exception 'Private configuration exposed';end if;
  insert into auth.users(id,email,email_confirmed_at) values(uid,'onboarding-admin@example.invalid',now());
  insert into pintart_private.admins(email,user_id) values('onboarding-admin@example.invalid',uid);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated','aal','aal1')::text,true);
  begin perform public.pintart_forms_admin('first_booking_setting','{}');raise exception 'AAL1 access accepted';exception when sqlstate '42501' then null;end;
  perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated','aal','aal2')::text,true);
  if public.pintart_forms_admin('first_booking_setting','{}')->>'enabled'<>'false' then raise exception 'Must be opt-in';end if;
  select id into model from pintart_private.form_templates where kind='anamnesis';
  select id into other from pintart_private.form_templates where kind='technical';
  perform public.pintart_forms_admin('template_save',jsonb_build_object('id',model,'kind','anamnesis','title','Anamnese para cadastro','revision',1,'fields',fields));
  begin perform public.pintart_forms_admin('first_booking_setting_save','{"enabled":true}');raise exception 'Missing model accepted';exception when sqlstate '22023' then null;end;
  begin perform public.pintart_forms_admin('first_booking_setting_save',jsonb_build_object('enabled',true,'template_id',other));raise exception 'Technical model accepted';exception when sqlstate '22023' then null;end;
  -- Real registration API, while the feature is off.
  r:=pintart_private.phone_signup('{"name":"Pessoa Ficticia A","phone":"+5547991111111","birth":"2000-01-01","email":"onboarding-a@example.test","accept":true,"terms":[]}');
  if r->>'ok'<>'true' then raise exception 'Preexisting signup failed: %',r;end if;
  select id into strict cid_old from pintart_core.clients where email='onboarding-a@example.test';
  if exists(select 1 from pintart_private.form_records where client_id=cid_old) then raise exception 'Disabled policy created request';end if;
  r:=public.pintart_forms_admin('first_booking_setting_save',jsonb_build_object('enabled',true,'template_id',model));
  if r->>'enabled'<>'true' or r->>'template_id'<>model::text then raise exception 'Setting not persisted';end if;
  begin perform public.pintart_forms_admin('template_archive',jsonb_build_object('id',model,'revision',2));raise exception 'Required model archived';exception when sqlstate '22023' then null;end;
  if pintart_private.anamnesis_booking_required(cid_old) then raise exception 'Retroactive block';end if;
  r:=pintart_private.phone_signup('{"name":"Pessoa Ficticia B","phone":"+5547992222222","birth":"2000-02-01","email":"onboarding-b@example.test","accept":true,"terms":[]}');
  if r->>'ok'<>'true' then raise exception 'Required signup failed: %',r;end if;
  select id into strict cid_new from pintart_core.clients where email='onboarding-b@example.test';
  select id into strict rid from pintart_private.form_records where client_id=cid_new and kind='anamnesis' and booking_required and status='pending' and template_id=model and template_revision=2;
  if not pintart_private.online_booking_blocked(pintart_core.reconstruct_state(),cid_new) or pintart_private.online_booking_blocked(pintart_core.reconstruct_state(),cid_old) then raise exception 'Booking gate not applied only to new client';end if;
  if (select count(*) from pintart_private.form_records where client_id=cid_new)<>1 then raise exception 'Duplicate automatic request';end if;
  begin perform pintart_private.forms_submit(rid,cid_new,'client','{}','{}');raise exception 'Incomplete form accepted';exception when sqlstate '22023' then null;end;
  if not pintart_private.anamnesis_booking_required(cid_new) then raise exception 'Incomplete form unlocked';end if;
  perform pintart_private.forms_submit(rid,cid_new,'client','{"answer":"Não"}','{}');
  if pintart_private.online_booking_blocked(pintart_core.reconstruct_state(),cid_new) then raise exception 'Completed form did not unlock';end if;
  -- A manual request for an existing client is still independently supported.
  r:=public.pintart_forms_admin('create',jsonb_build_object('client_id',cid_old,'template_id',model,'require_before_booking',true));
  if not pintart_private.anamnesis_booking_required(cid_old) then raise exception 'Individual gate stopped working';end if;
  perform public.pintart_forms_admin('first_booking_setting_save',jsonb_build_object('enabled',false,'template_id',model));
  if not pintart_private.anamnesis_booking_required(cid_old) then raise exception 'Switch off cancelled individual request';end if;
  r:=pintart_private.phone_signup('{"name":"Pessoa Ficticia C","phone":"+5547993333333","birth":"2000-03-01","email":"onboarding-c@example.test","accept":true,"terms":[]}');
  if r->>'ok'<>'true' then raise exception 'Signup after disabling failed: %',r;end if;
  select id into strict cid_after from pintart_core.clients where email='onboarding-c@example.test';
  if exists(select 1 from pintart_private.form_records where client_id=cid_after) then raise exception 'Policy off still issued form';end if;
end $test$;
select 'first booking policy assertions passed' as result;
