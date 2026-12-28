-- Execute only in a rollback transaction in an isolated, migrated test database
-- after the onboarding/admin fixture has established an authenticated AAL2 context.
do $test$
declare unused uuid; linked uuid; model jsonb; cid text; fields jsonb:='[{"id":"answer","label":"Pergunta de teste","section":"Geral","type":"yesno","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":false,"client_visible":false,"options":[]}]';
begin
 select id into strict cid from pintart_core.clients where email='onboarding-b@example.test';
 model:=public.pintart_forms_admin('template_save',jsonb_build_object('kind','customer_form','title','Modelo de teste descartável','fields',fields));unused:=(model->>'id')::uuid;
 model:=public.pintart_forms_admin('template_save',jsonb_build_object('kind','customer_form','title','Modelo com vínculo','fields',fields));linked:=(model->>'id')::uuid;
 perform public.pintart_forms_admin('create',jsonb_build_object('client_id',cid,'template_id',linked,'require_before_booking',false));
 if not exists(select 1 from jsonb_array_elements(public.pintart_forms_admin('templates','{}')) m where m->>'id'=unused::text and m->>'can_delete'='true') then raise exception 'Unused model cannot be deleted';end if;
 if not exists(select 1 from jsonb_array_elements(public.pintart_forms_admin('templates','{}')) m where m->>'id'=linked::text and m->>'can_delete'='false') then raise exception 'Linked model marked deletable';end if;
 begin perform public.pintart_forms_admin('template_delete',jsonb_build_object('id',linked,'revision',1));raise exception 'Linked model deleted';exception when sqlstate '22023' then null;end;
 begin perform public.pintart_forms_admin('template_delete',jsonb_build_object('id',unused,'revision',0));raise exception 'Wrong revision deleted';exception when sqlstate '22023' then null;end;
 perform public.pintart_forms_admin('template_delete',jsonb_build_object('id',unused,'revision',1));
 if exists(select 1 from pintart_private.form_templates where id=unused) then raise exception 'Unused model still exists';end if;
 if not exists(select 1 from pintart_private.form_records where template_id=linked) then raise exception 'Linked record lost';end if;
 if has_function_privilege('anon','pintart_private.forms_template_management(text,jsonb)','execute') then raise exception 'Anonymous deletion exposed';end if;
end $test$;
