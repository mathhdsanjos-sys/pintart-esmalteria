-- Synthetic homologation only. Run the migration (without production push setup) and this file inside a rollback transaction.
do $test$
declare t pintart_private.form_templates%rowtype; r pintart_private.form_records%rowtype; tech pintart_private.form_records%rowtype; f jsonb; a jsonb; one uuid; two uuid; uid uuid:=gen_random_uuid(); token1 text:=repeat('a',64); token2 text:=repeat('b',64); fp1 bytea; fp2 bytea; jpg text:=encode(decode('ffd8ffd9','hex'),'base64'); p1 uuid; x jsonb;
begin
 if (select version from public.pintart_state where id=1)<>0 then raise exception 'Only empty homologation';end if;
 for t in select * from pintart_private.form_templates loop perform pintart_private.forms_validate_template(t.kind,t.fields);end loop;
 if has_table_privilege('anon','pintart_private.form_records','select') or has_table_privilege('authenticated','pintart_private.form_photos','select') or has_function_privilege('anon','public.pintart_forms_admin(text,jsonb)','execute') or has_function_privilege('authenticated','pintart_private.forms_submit(uuid,text,text,jsonb,jsonb)','execute') then raise exception 'Invalid grants';end if;
 begin perform public.pintart_forms_admin('templates','{}');raise exception 'Admin authorization failed';exception when sqlstate '42501' then null;end;
 if public.pintart_forms_customer(repeat('c',64),'list','{}')<>'{"session_expired":true}' then raise exception 'Invalid session accepted';end if;
 insert into pintart_core.clients(id,name,email,phone,birth_date,cashback,no_show_count,consent)
 values ('forms-test-a','Fictícia A','forms-test-a@example.invalid','+5547990000001','2000-01-01',0,0,false),('forms-test-b','Fictícia B','forms-test-b@example.invalid','+5547990000002','2000-01-01',0,0,false);
 insert into pintart_private.phone_identities(client_id) values('forms-test-a') returning owner_uid into one;
 insert into pintart_private.phone_identities(client_id) values('forms-test-b') returning owner_uid into two;
 fp1:=pintart_private.phone_login_digest('+5547990000001|2000-01-01');fp2:=pintart_private.phone_login_digest('+5547990000002|2000-01-01');
 insert into pintart_private.phone_portal_session(token_hash,client_id,user_id,revision,identity_hash,created_at,last_used,expires_at)
 values (sha256(convert_to(token1,'UTF8')),'forms-test-a',one,1,fp1,now(),now(),now()+interval '1 hour'),(sha256(convert_to(token2,'UTF8')),'forms-test-b',two,1,fp2,now(),now(),now()+interval '1 hour');
 if not pintart_private.phone_portal_link_ok('forms-test-a',one,1,fp1) then raise exception 'Invalid fixture';end if;
 select * into t from pintart_private.form_templates where kind='anamnesis';
 f:='[{"id":"required","label":"Obrigatória","section":"Teste","type":"yesno","required":true,"photo":true,"photo_required":true,"photo_max":1,"photo_label":"Polegar esquerdo","options":[],"reuse":false,"client_visible":true},{"id":"conditional","label":"Se sim","section":"Teste","type":"text","required":true,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","options":[],"reuse":false,"client_visible":true,"when":{"field":"required","equals":"Sim"}}]';
 perform pintart_private.forms_validate_template('anamnesis',f);
 insert into pintart_private.form_records(client_id,kind,template_id,template_revision,title,fields) values('forms-test-a','anamnesis',t.id,1,'Anamnese fictícia',f) returning * into r;
 if jsonb_array_length(public.pintart_forms_customer(token1,'list','{}'))<>1 or jsonb_array_length(public.pintart_forms_customer(token2,'list','{}'))<>0 then raise exception 'Cross-client list leak';end if;
 begin perform public.pintart_forms_customer(token2,'submit',jsonb_build_object('id',r.id,'answers','{}'::jsonb,'photos','{}'::jsonb));raise exception 'Cross-client write';exception when sqlstate '22023' then null;end;
 begin perform public.pintart_forms_customer(token1,'submit',jsonb_build_object('id',r.id,'answers','{}'::jsonb,'photos','{}'::jsonb));raise exception 'Missing required question';exception when sqlstate '22023' then null;end;
 begin perform public.pintart_forms_customer(token1,'submit',jsonb_build_object('id',r.id,'answers','{"required":"Não"}'::jsonb,'photos','{}'::jsonb));raise exception 'Missing required photo';exception when sqlstate '22023' then null;end;
 begin perform public.pintart_forms_customer(token1,'submit',jsonb_build_object('id',r.id,'answers','{"required":"Sim"}'::jsonb,'photos',jsonb_build_object('required',jsonb_build_array(jpg))));raise exception 'Missing conditional field';exception when sqlstate '22023' then null;end;
 if exists(select 1 from pintart_private.form_photos where record_id=r.id) then raise exception 'Failed submissions retained photos';end if;
 perform public.pintart_forms_customer(token1,'submit',jsonb_build_object('id',r.id,'answers','{"required":"Não"}'::jsonb,'photos',jsonb_build_object('required',jsonb_build_array(jpg))));
 select id into p1 from pintart_private.form_photos where record_id=r.id;
 if p1 is null then raise exception 'Photo not saved';end if;
 begin perform public.pintart_forms_customer(token1,'submit',jsonb_build_object('id',r.id,'answers','{"required":"Sim","conditional":"Alterado"}'::jsonb,'photos','{}'::jsonb));raise exception 'Submitted record editable';exception when sqlstate '22023' then null;end;
 begin perform public.pintart_forms_customer(token2,'photo',jsonb_build_object('id',r.id,'photo_id',p1));raise exception 'Cross-client photo leak';exception when sqlstate '22023' then null;end;
 if public.pintart_forms_customer(token1,'photo',jsonb_build_object('id',r.id,'photo_id',p1))->>'base64'<>jpg then raise exception 'Own photo not available';end if;
 update pintart_private.form_records set submitted_at=now()-interval '7 months' where id=r.id;
 if not exists(select 1 from pintart_private.forms_due() d where d.id=r.id) then raise exception 'Renewal not detected';end if;
 insert into pintart_private.form_records(client_id,kind,template_id,template_revision,title,fields) values('forms-test-a','anamnesis',t.id,1,'Nova versão',f);
 if exists(select 1 from pintart_private.forms_due() d where d.id=r.id) then raise exception 'Duplicate renewal alert';end if;
 select * into t from pintart_private.form_templates where kind='technical';
 insert into pintart_private.form_records(client_id,appointment_id,service_id,kind,template_id,template_revision,title,fields,status,answers,submitted_at,submitted_by)
 values('forms-test-a','synthetic-atendimento','synthetic-service','technical',t.id,1,'Privada',t.fields,'submitted','{"hygiene":"Sim","notes":"DADO INTERNO","incident":"CONTRATEMPO"}',now(),'admin') returning * into tech;
 a:=public.pintart_forms_customer(token1,'list','{}');
 if a::text like '%DADO INTERNO%' or a::text like '%Privada%' then raise exception 'Private tech leak';end if;
 update pintart_private.form_records set shared=true where id=tech.id;
 a:=public.pintart_forms_customer(token1,'list','{}');
 if a::text like '%DADO INTERNO%' or a::text like '%CONTRATEMPO%' or not exists(select 1 from jsonb_array_elements(a) j where j->>'id'=tech.id::text and j->'answers'->>'hygiene'='Sim') then raise exception 'Shared tech projection invalid';end if;
 begin perform public.pintart_forms_customer(token1,'submit',jsonb_build_object('id',tech.id,'answers','{}'::jsonb,'photos','{}'::jsonb));raise exception 'Client tech write accepted';exception when sqlstate '22023' then null;end;
 -- Actual admin role with fixture Auth identity and an aal2 claim.
 insert into auth.users(id,email,email_confirmed_at) values(uid,'forms-admin@example.invalid',now());
 insert into pintart_private.admins(email,user_id) values('forms-admin@example.invalid',uid);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated','aal','aal1')::text,true);
 begin perform public.pintart_forms_admin('templates','{}');raise exception 'aal1 accepted';exception when sqlstate '42501' then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated','aal','aal2')::text,true);
 if jsonb_array_length(public.pintart_forms_admin('templates','{}'))<>3 then raise exception 'Admin denied';end if;
 if not exists(select 1 from jsonb_array_elements(public.pintart_forms_admin('list','{"client_id":"forms-test-a"}')) j where j->>'id'=tech.id::text and j->'answers'->>'notes'='DADO INTERNO') then raise exception 'Admin lost notes';end if;
 raise notice 'Forms tests passed: mandatory fields, photographs, conditional, immutable submissions, isolation, renewal, sharing, AAL2';
end $test$;
-- Use the exact API roles (anon cannot access the private schema directly).
set local role anon;
do $$begin
 if public.pintart_forms_customer(repeat('c',64),'list','{}')<>'{"session_expired":true}' then raise exception 'Invalid session via anon role';end if;
 if jsonb_array_length(public.pintart_forms_customer(repeat('a',64),'list','{}'))<>3 or jsonb_array_length(public.pintart_forms_customer(repeat('b',64),'list','{}'))<>0 then raise exception 'Client role gateway or isolation invalid';end if;
end$$;
reset role;
set local role authenticated;
do $$begin
 if jsonb_array_length(public.pintart_forms_admin('templates','{}'))<>3 then raise exception 'Admin role gateway invalid';end if;
end$$;
reset role;
