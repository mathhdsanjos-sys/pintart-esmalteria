-- Run original forms migration + this additive migration + existing fixtures in an empty staging rollback transaction.
do $test$
declare d jsonb; r jsonb; rid uuid; cid text:='forms-test-a';
begin
 if has_function_privilege('anon','public.pintart_forms_admin(text,jsonb)','execute') or has_function_privilege('anon','pintart_private.forms_directory(text,jsonb)','execute') then raise exception 'Anonymous directory permission';end if;
 select x.id into rid from pintart_private.form_records x where x.client_id=cid and x.kind='technical' limit 1;
 if rid is null then raise exception 'Missing synthetic fixture';end if;
 -- Existing synthetic fixture retains the admin aal2 JWT after earlier test.
 d:=public.pintart_forms_admin('directory','{"kind":"technical"}');
 if d->>'total'<>'1' or jsonb_array_length(d->'records')<>1 or d->'records'->0->>'client_name'<>'Fictícia A' or d::text like '%DADO INTERNO%' or d::text like '%CONTRATEMPO%' or d::text like '%answers%' or d::text like '%fields%' then raise exception 'Metadata listing invalid';end if;
 d:=public.pintart_forms_admin('directory','{"kind":"anamnesis","status":"submitted","search":"fictícia a"}');
 if d->>'total'<>'1' or jsonb_array_length(d->'records')<>1 then raise exception 'Search or status filter invalid';end if;
 d:=public.pintart_forms_admin('directory','{"kind":"technical","search":"não existe"}');
 if d->>'total'<>'0' then raise exception 'Search returned unrelated forms';end if;
 d:=public.pintart_forms_admin('directory','{"kind":"technical","offset":30}');
 if d->>'total'<>'1' or jsonb_array_length(d->'records')<>0 then raise exception 'Pagination invalid';end if;
 r:=public.pintart_forms_admin('directory_record',jsonb_build_object('id',rid,'client_id',cid));
 if r->'answers'->>'notes'<>'DADO INTERNO' or r->>'client_name'<>'Fictícia A' then raise exception 'Individual answer view invalid';end if;
 begin perform public.pintart_forms_admin('directory_record',jsonb_build_object('id',rid,'client_id','forms-test-b'));raise exception 'Wrong client record opened';exception when sqlstate '22023' then null;end;
 begin perform public.pintart_forms_admin('directory','{"kind":"invalid"}');raise exception 'Invalid filter accepted';exception when sqlstate '22023' then null;end;
 -- Verify aal1 and non-admin authenticated claims cannot see cross-client metadata or answers.
 perform set_config('request.jwt.claims',jsonb_build_object('sub',auth.uid(),'role','authenticated','aal','aal1')::text,true);
 begin perform public.pintart_forms_admin('directory','{"kind":"technical"}');raise exception 'AAL1 accepted';exception when sqlstate '42501' then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',gen_random_uuid(),'role','authenticated','aal','aal2')::text,true);
 begin perform public.pintart_forms_admin('directory_record',jsonb_build_object('id',rid,'client_id',cid));raise exception 'Non-admin opened individual answers';exception when sqlstate '42501' then null;end;
end $test$;
-- Simulate authenticated AAL2 with explicit role, not only postgres.
select set_config('request.jwt.claims',jsonb_build_object('sub',(select user_id from pintart_private.admins where email='forms-admin@example.invalid'),'role','authenticated','aal','aal2')::text,true);
set local role authenticated;
do $$begin
 if public.pintart_forms_admin('directory','{"kind":"technical"}')->>'total'<>'1' then raise exception 'Authenticated directory gateway failed';end if;
 if jsonb_array_length(public.pintart_forms_admin('templates','{}'))<>3 then raise exception 'Prior template action no longer works';end if;
end$$;
reset role;
select 'forms directory assertions passed' as result;
