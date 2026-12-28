-- HOMOLOGATION ONLY. Synthetic data and all effects rolled back.
begin;
do $test$
declare p jsonb; base jsonb; ver integer; result jsonb; d date:=(now() at time zone 'America/Sao_Paulo')::date; uid uuid:=gen_random_uuid(); token text:=encode(sha256(convert_to(gen_random_uuid()::text,'UTF8')),'hex'); n timestamp:=now() at time zone 'America/Sao_Paulo';
begin
 if exists(select 1 from pintart_core.clients) or exists(select 1 from pintart_core.appointments) then raise exception 'Requires empty homologation';end if;
 select payload,version into strict base,ver from public.pintart_state where id=1;
 p:=base||jsonb_build_object('settings',(base->'settings')||jsonb_build_object('openMonths',jsonb_build_array(to_char(d,'YYYY-MM'),to_char(d+1,'YYYY-MM')),'publicOpen',true,'agendaExceptions',jsonb_build_array(jsonb_build_object('date',d+1,'enabled',true,'start','07:00','end','18:00','periods',jsonb_build_array(jsonb_build_object('start','07:00','end','18:00'))))),
  'clients','[{"id":"qa-viewer-agenda","name":"QA viewer","email":"qa-viewer-agenda@example.invalid","phone":"+5547999990000","birth":"2000-01-01","cashback":0,"noshow":0,"consent":false},{"id":"qa-private-agenda","name":"PRIVATE-NAME","email":"private-agenda@example.invalid","phone":"+5547999990001","birth":"2000-01-01","cashback":0,"noshow":0,"consent":false}]'::jsonb,
  'services','[{"id":"qa-agenda-service","name":"Manutenção de alongamento PRIVATE-SERVICE","cat":"Alongamento","price":100,"duration":60,"active":true}]'::jsonb,
  'appointments',jsonb_build_array(jsonb_build_object('id','qa-private-appt','client','qa-private-agenda','service','qa-agenda-service','date',d,'time','08:00','duration',60,'price',100,'status','Confirmado','extras',0,'cost',0,'attendance',jsonb_build_object('start','08:00','notes','PRIVATE-NOTE'),'notes','PRIVATE-NOTE'),jsonb_build_object('id','qa-agenda-next','client','qa-private-agenda','service','qa-agenda-service','date',d+1,'time','10:00','duration',60,'price',100,'status','Confirmado','extras',0,'cost',0)));
 perform pintart_core.sync_state(p,ver+1);perform pintart_core.sync_document_metadata(p);
 update pintart_private.state_head set version=ver+1 where id=1;
 insert into pintart_private.phone_identities(client_id,owner_uid,enabled,revision) values('qa-viewer-agenda',uid,true,1);
 insert into pintart_private.phone_portal_session(token_hash,client_id,user_id,revision,identity_hash) values(sha256(convert_to(token,'UTF8')),'qa-viewer-agenda',uid,1,pintart_private.phone_login_digest('+5547999990000|2000-01-01'));
 result:=public.pintart_customer_workspace(token,'agenda_day',jsonb_build_object('date',d));
 if result#>>'{blocks,0,procedure}' is distinct from 'Manutenção de alongamento' or result#>>'{blocks,0,start}' is distinct from '08:00' or result#>>'{blocks,0,end}' is distinct from '09:00' then raise exception 'Missing projected appointment';end if;
 if result::text like '%PRIVATE-%' or result::text like '%qa-private%' or exists(select 1 from jsonb_array_elements(result->'blocks') x where x-array['start','end','procedure','state']<>'{}') then raise exception 'Private field leaked';end if;
 if pintart_private.portal_slot_available(p,d+1,time '10:00',60) or not pintart_private.portal_slot_available(p,d+1,time '11:00',60) then raise exception 'Overlap or adjacent slot incorrect';end if;
 if result#>>'{blocks,0,state}' not in ('in_progress','overrun') then raise exception 'Attendance state missing';end if;
 update pintart_core.record_shape set extras=jsonb_set(extras,'{attendance,end}','"09:00"') where collection='appointments' and row_id='qa-private-appt';
 result:=public.pintart_customer_workspace(token,'agenda_day',jsonb_build_object('date',d));
 if result#>>'{blocks,0,state}' is distinct from 'finished' then raise exception 'Finish not reflected';end if;
 if public.pintart_customer_workspace('invalid','agenda_day',jsonb_build_object('date',d)) is distinct from '{"session_expired":true}'::jsonb then raise exception 'Anonymous request accepted';end if;
 if has_function_privilege('anon','pintart_private.customer_agenda_projection(date)','EXECUTE') then raise exception 'Projection directly callable';end if;
 if (public.pintart_customer_workspace(token,'agenda_day',jsonb_build_object('date',d+62))->'blocks') <> '[]'::jsonb then raise exception 'Unreleased month disclosed';end if;
end $test$;
rollback;
select 'PASS: authenticated anonymized projection, reserved interval, overlap protection, attendance progress, finish, no private fields, unreleased dates, denied anonymous access' result;
