-- Synthetic customer forms and categories, after the onboarding test in an isolated staging transaction.
do $test$
declare cid text; other text; one uuid; two uuid; three uuid; cat uuid; cat2 uuid; r1 uuid; r2 uuid; r3 uuid; rr jsonb; res jsonb; token text:=repeat('d',64); owner uuid; admin_uid uuid:=auth.uid(); foreign_id uuid;
 fields jsonb:='[{"id":"answer","label":"Pergunta obrigatória","section":"Pesquisa","type":"yesno","required":true,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":false,"client_visible":true,"options":[]}]';
begin
 select id into strict cid from pintart_core.clients where email='onboarding-b@example.test';
 select id into strict other from pintart_core.clients where email='onboarding-c@example.test';
 if has_table_privilege('authenticated','pintart_private.form_categories','select') or has_function_privilege('anon','pintart_private.forms_booking_required(text)','execute') then raise exception 'Category or gate exposed';end if;
 rr:=public.pintart_forms_admin('category_create','{"title":"Pesquisas"}');cat:=(rr->>'id')::uuid;
 rr:=public.pintart_forms_admin('category_create','{"title":"Preferências"}');cat2:=(rr->>'id')::uuid;
 begin perform public.pintart_forms_admin('category_create','{"title":"pesquisas"}');raise exception 'Duplicate category accepted';exception when sqlstate '22023' then null;end;
 if jsonb_array_length(public.pintart_forms_admin('categories','{}'))<>2 then raise exception 'Category listing';end if;
 rr:=public.pintart_forms_admin('template_save',jsonb_build_object('kind','customer_form','title','Pesquisa de satisfação','fields',fields,'category_id',cat));one:=(rr->>'id')::uuid;
 rr:=public.pintart_forms_admin('template_save',jsonb_build_object('kind','customer_form','title','Escolha de estilo','fields',fields,'category_id',cat2));two:=(rr->>'id')::uuid;
 rr:=public.pintart_forms_admin('template_save',jsonb_build_object('kind','customer_form','title','Outra pergunta','fields',fields));three:=(rr->>'id')::uuid;
 rr:=public.pintart_forms_admin('create',jsonb_build_object('client_id',cid,'template_id',one,'require_before_booking',true));r1:=(rr->>'id')::uuid;
 rr:=public.pintart_forms_admin('create',jsonb_build_object('client_id',cid,'template_id',two,'require_before_booking',true));r2:=(rr->>'id')::uuid;
 rr:=public.pintart_forms_admin('create',jsonb_build_object('client_id',cid,'template_id',three));r3:=(rr->>'id')::uuid;
 if not pintart_private.forms_booking_required(cid) or pintart_private.forms_booking_required(other) then raise exception 'Wrong client blocked';end if;
 if not pintart_private.online_booking_blocked(pintart_core.reconstruct_state(),cid) then raise exception 'Custom form gate absent';end if;
 if not pintart_private.push_event_valid(jsonb_populate_record(null::pintart_private.push_events,jsonb_build_object('expires_at',now()+interval '1 hour','not_before',now(),'source','form_request','audience','client','category','reminders','subject_id',r1::text,'client_id',cid))) then raise exception 'Custom form notification invalid';end if;
 begin perform public.pintart_forms_admin('create',jsonb_build_object('client_id',cid,'template_id',one,'require_before_booking',true));raise exception 'Duplicate pending template';exception when sqlstate '22023' then null;end;
 res:=public.pintart_forms_admin('directory',jsonb_build_object('kind','customer_form','category_id',cat));
 if res->>'total'<>'1' or res->'records'->0->>'id'<>r1::text or res->'records'->0->>'category_title'<>'Pesquisas' or res::text like '%"answers"%' then raise exception 'Wrong category or response data';end if;
 res:=public.pintart_forms_admin('directory','{"kind":"customer_form","category_id":"uncategorized"}');
 if res->>'total'<>'1' or res->'records'->0->>'id'<>r3::text then raise exception 'Uncategorized filter failed';end if;
 -- Existing response classification follows the edited model rather than rewriting the response.
 perform public.pintart_forms_admin('template_save',jsonb_build_object('id',one,'revision',1,'kind','customer_form','title','Pesquisa de satisfação','fields',fields,'category_id',cat2));
 res:=public.pintart_forms_admin('directory',jsonb_build_object('kind','customer_form','category_id',cat2));
 if res->>'total'<>'2' then raise exception 'Reclassification did not follow model';end if;
 select owner_uid into owner from pintart_private.phone_identities where client_id=cid;
 insert into pintart_private.phone_portal_session(token_hash,client_id,user_id,revision,identity_hash,created_at,last_used,expires_at)
 values (sha256(convert_to(token,'UTF8')),cid,owner,1,pintart_private.phone_login_digest('+5547992222222|2000-02-01'),now(),now(),now()+interval '1 hour');
 rr:=public.pintart_forms_admin('create',jsonb_build_object('client_id',other,'template_id',one));foreign_id:=(rr->>'id')::uuid;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner,'role','authenticated','aal','aal1')::text,true);
 perform set_config('pintart.phone_session_hash',encode(sha256(convert_to(token,'UTF8')),'hex'),true);
 begin perform pintart_private.portal_gateway('request','{}');raise exception 'Custom form gateway bypassed';exception when sqlstate '22023' then if sqlerrm<>'Preencha a ficha solicitada antes de agendar.' then raise;end if;end;
 begin perform public.pintart_forms_customer(token,'submit',jsonb_build_object('id',foreign_id,'answers','{"answer":"Sim"}'::jsonb,'photos','{}'::jsonb));raise exception 'Foreign form submitted';exception when sqlstate '22023' then null;end;
 res:=public.pintart_forms_customer(token,'status','{}');
 if res->>'pending'<>'3' then raise exception 'Customer badge not updated';end if;
 res:=public.pintart_forms_customer(token,'list','{}');
 if not exists(select 1 from jsonb_array_elements(res) j where j->>'id'=r1::text and j->>'kind'='customer_form' and j->>'title'='Pesquisa de satisfação') then raise exception 'Own custom form not available';end if;
 if exists(select 1 from jsonb_array_elements(res) j where j->>'client_id' is not null or j->>'category_id' is not null) then raise exception 'Private metadata exposed';end if;
 begin perform public.pintart_forms_customer(token,'submit',jsonb_build_object('id',r1,'answers','{}'::jsonb,'photos','{}'::jsonb));raise exception 'Incomplete customer form accepted';exception when sqlstate '22023' then null;end;
 perform public.pintart_forms_customer(token,'submit',jsonb_build_object('id',r1,'answers','{"answer":"Sim"}'::jsonb,'photos','{}'::jsonb));
 if not pintart_private.forms_booking_required(cid) then raise exception 'First of two requirements incorrectly unlocked';end if;
 perform public.pintart_forms_customer(token,'submit',jsonb_build_object('id',r2,'answers','{"answer":"Não"}'::jsonb,'photos','{}'::jsonb));
 if pintart_private.forms_booking_required(cid) then raise exception 'Optional pending request blocked booking';end if;
 if not exists(select 1 from pintart_private.form_records where id=r3 and status='pending' and not booking_required) then raise exception 'Optional form lost';end if;
 if pintart_private.push_event_valid(jsonb_populate_record(null::pintart_private.push_events,jsonb_build_object('expires_at',now()+interval '1 hour','not_before',now(),'source','form_request','audience','client','category','reminders','subject_id',r1::text,'client_id',cid))) then raise exception 'Finalized notification still valid';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',admin_uid,'role','authenticated','aal','aal2')::text,true);
 res:=public.pintart_forms_admin('backup','{}');
 if jsonb_array_length(res->'form_categories')<>2 or res->'form_first_booking_setting'->0->>'id'<>'1' then raise exception 'Configuration not backed up';end if;
end $test$;
select 'custom forms, category and multi-gate assertions passed' as result;
