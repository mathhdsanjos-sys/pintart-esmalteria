-- Synthetic committed-data-free test: execute inside its own rolled-back subtransaction.
DO $qa$
DECLARE p jsonb; v int; d date:=(now() at time zone 'America/Sao_Paulo')::date+20; d2 date; suffix text:=left(gen_random_uuid()::text,8);
ids text[]; phones text[]:='{}'; tokens text[]:='{}'; uids uuid[]:='{}'; cid text; ph text; tok text; uid uuid; i int;
svc text; aid text; aid2 text; tpl uuid; rec uuid; q jsonb; req jsonb; cnt int; first_id uuid; failed boolean:=false; n pintart_private.relationship_notices%rowtype; 
BEGIN
 BEGIN
 perform 1 from pintart_private.state_head where id=1 for update;
 select payload,version into strict p,v from public.pintart_state where id=1;
 while exists(select 1 from pintart_core.appointments where appointment_date in (d,d+1)) or exists(select 1 from pintart_private.portal_requests where appointment_date in (d,d+1) and status='Solicitado') loop d:=d+2; end loop;
 d2:=d+1;
 ids:=array['qa-wait-date-cancel-'||suffix,'qa-wait-date-one-'||suffix,'qa-wait-date-two-'||suffix,'qa-wait-date-other-'||suffix];
 svc:='qa-wait-date-service-'||suffix; aid:='qa-wait-date-appt-'||suffix; aid2:=aid||'-other';
 for i in 1..4 loop
   select '+5547'||x::text into strict ph from generate_series(900008000+i*100,900008099+i*100) x where not exists(select 1 from pintart_core.clients c where c.phone='+5547'||x::text) limit 1;
   phones:=array_append(phones,ph);
   p:=jsonb_set(p,'{clients}',p->'clients'||jsonb_build_array(jsonb_build_object('id',ids[i],'name','Cliente QA Fila '||i,'phone',ph,'birth','1990-01-02','email',ids[i]||'@example.invalid','cashback',0,'noshow',0,'consent',false,'clientActive',true)));
 end loop;
 p:=p||jsonb_build_object('services',p->'services'||jsonb_build_array(jsonb_build_object('id',svc,'name','Serviço QA Fila','cat','QA Fila','price',100,'duration',60,'active',true,'reviewMode','automatic')),
 'settings',p->'settings'||jsonb_build_object('publicOpen',true,'portalWait',true,'portalPriority',false,'cancelNoticeHours',24,'openMonths',jsonb_build_array(to_char(d,'YYYY-MM'),to_char(d2,'YYYY-MM')),'portalCategoryConfig','[]'::jsonb,'weeklyHours',(select jsonb_object_agg(j,jsonb_build_object('enabled',true,'start','09:00','end','10:00','periods',jsonb_build_array(jsonb_build_object('start','09:00','end','10:00')))) from generate_series(0,6) j),'agendaBlocks','[]'::jsonb,'agendaExceptions','[]'::jsonb));
 p:=jsonb_set(p,'{appointments}',p->'appointments'||jsonb_build_array(
 jsonb_build_object('id',aid,'client',ids[1],'service',svc,'date',d,'time','09:00','duration',60,'price',100,'status','Confirmado','extras',0),
 jsonb_build_object('id',aid2,'client',ids[1],'service',svc,'date',d2,'time','09:00','duration',60,'price',100,'status','Confirmado','extras',0)));
 perform pintart_core.sync_state(p,v+1);perform pintart_core.sync_document_metadata(p);update pintart_private.state_head set version=v+1 where id=1;
 if not pintart_core.snapshot_integrity() then raise exception 'fixture integrity failed';end if;
 insert into pintart_private.form_templates(kind,title,fields) values('anamnesis','QA anamnese fila','[]') returning id into tpl;
 for i in 1..4 loop
  cid:=ids[i];uid:=gen_random_uuid();tok:=encode(sha256(convert_to(gen_random_uuid()::text,'UTF8')),'hex');
  tokens:=array_append(tokens,tok);uids:=array_append(uids,uid);
  insert into pintart_private.phone_identities(client_id,owner_uid,enabled,revision) values(cid,uid,true,1);
  insert into pintart_private.phone_portal_session(token_hash,client_id,user_id,revision,identity_hash) values(sha256(convert_to(tok,'UTF8')),cid,uid,1,pintart_private.phone_login_digest(phones[i]||'|1990-01-02'));
  insert into pintart_private.form_records(client_id,kind,template_id,template_revision,title,fields,status,submitted_by,submitted_at) values(cid,'anamnesis',tpl,1,'QA anamnese fila','[]','submitted','client',now());
  q:=public.pintart_phone_portal(tok,'requirements','{}');
  if jsonb_typeof(q)<>'array' then raise exception 'fixture session/requirements invalid';end if;
  if jsonb_array_length(q)>0 then
   perform public.pintart_phone_portal(tok,'accept_requirements',jsonb_build_object('accepted',(select jsonb_agg(jsonb_build_object('kind',x->>'kind','id',x->>'id','version',x->>'version')) from jsonb_array_elements(q) x)));
  end if;
 end loop;
 for i in 2..4 loop
  q:=public.pintart_phone_portal(tokens[i],'wait_join',jsonb_build_object('service_id',svc,'date',case when i=4 then d2 else d end,'period','any'));
  if q->>'status'<>'Aguardando' then raise exception 'wait entry not active: %',q->>'status';end if;
 end loop;
 -- Same customer waits for more than one date and has another matching row: dedupe by person and date.
 insert into pintart_private.portal_waitlist(owner_uid,client_id,service_id,desired_date,period,desired_dates) values(uids[2],ids[2],svc,d2,'any',array[d,d2]);
 if exists(select 1 from pintart_private.relationship_notices where client_id=any(ids) and event_key like 'waitlist-date:%') then raise exception 'premature date update';end if;
 q:=public.pintart_phone_portal(tokens[1],'change_request',jsonb_build_object('appointment_id',aid,'kind','cancel'));
 if q->>'status'<>'Aprovado' then raise exception 'customer cancellation not automatic';end if;
 if (select count(*) from pintart_private.relationship_notices where client_id=any(ids) and event_key like 'waitlist-date:%')<>2 then raise exception 'expected exactly two date notices';end if;
 if exists(select 1 from pintart_private.relationship_notices where client_id in (ids[1],ids[4]) and event_key like 'waitlist-date:%') then raise exception 'notification went to unrelated client/date';end if;
 for i in 2..3 loop
  select * into strict n from pintart_private.relationship_notices where client_id=ids[i] and event_key like 'waitlist-date:%';
  if n.due_on<>d or not pintart_private.relationship_notice_valid(n) then raise exception 'incorrect date or notice invalid';end if;
  q:=pintart_private.relationship_message(n);
  if q->>'booking_date'<>d::text or q ? 'booking_time' or q->>'message' not like '%'||to_char(d,'DD/MM/YYYY')||'%' then raise exception 'notice text/date deep link incorrect';end if;
  if not exists(select 1 from pintart_private.push_events e where e.subject_id=n.id::text and e.audience='client' and e.client_id=ids[i] and e.category='waitlist' and e.title='Novidade na sua lista de espera!' and e.body like '%'||to_char(d,'DD/MM/YYYY')||'%' and pintart_private.push_event_valid(e)) then raise exception 'valid individual push missing';end if;
  q:=public.pintart_phone_portal(tokens[i],'slots',jsonb_build_object('service_id',svc,'date',d,'addons','[]'::jsonb));
  if q->'slots' is distinct from '["09:00"]'::jsonb then raise exception 'all waiters must see same open slot';end if;
 end loop;
 if pintart_private.notify_waitlist_date(pintart_core.reconstruct_state(),d,'cancel:'||txid_current()::text)<>0 then raise exception 'duplicate cancellation notice';end if;
 if exists(select 1 from pintart_private.portal_waitlist where client_id=any(ids) and status='Ofertada') then raise exception 'exclusive offer created';end if;
 -- The second enrollee books first. No arrival-order priority or double reservation.
 req:=jsonb_build_object('service_id',svc,'date',d,'time','09:00','price',100,'duration',60,'addons','[]'::jsonb);
 q:=public.pintart_phone_portal(tokens[3],'request',req);
 if q->>'confirmed'<>'true' then raise exception 'first booking not automatically confirmed: %',q->>'status';end if;
 first_id:=(q->>'id')::uuid;
 if not exists(select 1 from pintart_private.portal_waitlist where client_id=ids[3] and status='Aceita' and request_id=first_id and offer_date=d and offer_time='09:00'::time) then raise exception 'completed wait entry not linked';end if;
 begin
  perform public.pintart_phone_portal(tokens[2],'request',req);
 exception when invalid_parameter_value then failed:=true;end;
 if not failed then raise exception 'duplicate booking admitted';end if;
 if (select count(*) from pintart_core.appointments where appointment_date=d and start_time='09:00' and status in ('Pendente','Confirmado'))<>1 then raise exception 'agenda overlap';end if;
 if not exists(select 1 from pintart_private.portal_waitlist where client_id=ids[2] and status='Aguardando') then raise exception 'other waiter lost list interest';end if;
 raise exception using errcode='P0004',message='pintart_wait_date_rollback';
 EXCEPTION WHEN sqlstate 'P0004' THEN if sqlerrm<>'pintart_wait_date_rollback' then raise;end if;
 END;
END $qa$;
SELECT 'PASS: cancellation, date-only notifications, all waiters, multiple-date dedupe, first completion, no duplicate reservation; fixtures rolled back' AS result;