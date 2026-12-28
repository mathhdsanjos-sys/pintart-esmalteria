-- Transactional verification; use an isolated test environment or rollback-only DBA session.
begin;
do $test$
declare a text:='qa-anamnese-a-'||gen_random_uuid()::text; b text:='qa-anamnese-b-'||gen_random_uuid()::text; c text:='qa-anamnese-c-'||gen_random_uuid()::text;
 tid uuid; rid uuid; previous uuid; uid uuid:=gen_random_uuid(); token text:=encode(sha256(convert_to(gen_random_uuid()::text,'UTF8')),'hex'); listing jsonb; r pintart_private.form_records%rowtype; f jsonb:='[{"id":"q1","label":"Pergunta de teste","section":"Geral","type":"text","required":true,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","options":[],"reuse":false,"client_visible":false}]';
begin
 insert into pintart_core.clients(id,name,email,phone,birth_date,cashback,no_show_count,consent)
 values(a,'QA A','qa-a@example.invalid','+5547999999801','2000-01-01',0,0,false),(b,'QA B','qa-b@example.invalid','+5547999999802','2000-01-01',0,0,false),(c,'QA C','qa-c@example.invalid','+5547999999803','2000-01-01',0,0,false);
 perform pintart_private.forms_validate_template('anamnesis',f);
 insert into pintart_private.form_templates(kind,title,fields) values('anamnesis','QA Modelo',f) returning id into tid;
 if not pintart_private.forms_booking_required(a) then raise exception 'Unpublished gate not active';end if;
 perform pintart_private.ensure_published_anamnesis(a);
 if exists(select 1 from pintart_private.form_records where client_id=a) then raise exception 'Draft leaked';end if;
 -- A completed historic record must never be regenerated or modified.
 insert into pintart_private.form_records(client_id,kind,template_id,template_revision,title,fields,status,answers,submitted_at,submitted_by)
 values(b,'anamnesis',tid,1,'QA histórico',f,'submitted','{"q1":"Histórico"}',now(),'client') returning id into previous;
 update pintart_private.form_templates set portal_published_at=now() where id=tid;
 perform pintart_private.ensure_published_anamnesis(a);perform pintart_private.ensure_published_anamnesis(a);
 perform pintart_private.ensure_published_anamnesis(b);perform pintart_private.ensure_published_anamnesis(c);
 if (select count(*) from pintart_private.form_records where client_id=a and status='pending')<>1 then raise exception 'Duplicate/missing publication';end if;
 if (select count(*) from pintart_private.form_records where client_id=b)<>1 or pintart_private.forms_booking_required(b) then raise exception 'Historic record gated';end if;
 select id into strict rid from pintart_private.form_records where client_id=a and status='pending';
 insert into pintart_private.phone_identities(client_id,owner_uid,enabled,revision) values(a,uid,true,1);
 insert into pintart_private.phone_portal_session(token_hash,client_id,user_id,revision,identity_hash) values(sha256(convert_to(token,'UTF8')),a,uid,1,pintart_private.phone_login_digest('+5547999999801|2000-01-01'));
 listing:=public.pintart_forms_customer(token,'list','{}');
 if jsonb_array_length(listing)<>1 or listing#>>'{0,id}'<>rid::text or listing#>>'{0,template_revision}'<>'1' then raise exception 'Private authenticated list invalid';end if;
 begin perform public.pintart_forms_customer(token,'record_revision',jsonb_build_object('id',previous));raise exception 'Cross identity access allowed';exception when sqlstate '22023' then null;end;
 update pintart_private.form_templates set title='QA modelo revisado',revision=2,fields=jsonb_set(f,'{0,label}','"Pergunta revisada"') where id=tid;
 select * into strict r from pintart_private.form_records where id=rid;
 if r.template_revision<>2 or r.fields#>>'{0,label}'<>'Pergunta revisada' or not r.revision_synced or not pintart_private.forms_booking_required(a) then raise exception 'Pending copy not updated';end if;
 if (select template_revision from pintart_private.form_records where id=previous)<>1 or (select answers->>'q1' from pintart_private.form_records where id=previous)<>'Histórico' then raise exception 'Historic data changed';end if;
 begin perform public.pintart_forms_customer(token,'submit',jsonb_build_object('id',rid,'template_revision',1,'answers','{"q1":"Antiga"}'::jsonb,'photos','{}'::jsonb));raise exception 'Stale revision accepted';exception when sqlstate '22023' then null;end;
 if (public.pintart_forms_customer(token,'record_revision',jsonb_build_object('id',rid))->>'template_revision')<>'2' then raise exception 'Revision not reported';end if;
 perform public.pintart_forms_customer(token,'submit',jsonb_build_object('id',rid,'template_revision',2,'answers','{"q1":"Resposta QA"}'::jsonb,'photos','{}'::jsonb));
 if pintart_private.forms_booking_required(a) then raise exception 'Completion did not unlock';end if;
 perform pintart_private.ensure_published_anamnesis(a);
 if (select count(*) from pintart_private.form_records where client_id=a)<>1 then raise exception 'Completed record regenerated';end if;
 if public.pintart_forms_customer('invalid','list','{}') is distinct from '{"session_expired":true}'::jsonb then raise exception 'Anonymous list accepted';end if;
 begin perform pintart_private.forms_publish_anamnesis(jsonb_build_object('id',tid,'revision',2,'published',false));raise exception 'Unauthenticated publication accepted';exception when sqlstate '42501' then null;end;
 if has_function_privilege('anon','pintart_private.ensure_published_anamnesis(text)','EXECUTE') or has_function_privilege('authenticated','pintart_private.forms_publish_anamnesis(jsonb)','EXECUTE') then raise exception 'Private helper exposed';end if;
end $test$;
rollback;
select 'PASS: anamnesis publication and mandatory booking gate' as result;
