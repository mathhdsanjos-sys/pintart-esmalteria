-- Run in empty homologation, in a rollback transaction after migrations and
-- passkey synthetic fixtures. Never creates real device subscriptions or sends.
do $test$
declare uid uuid:=gen_random_uuid(); fingerprint bytea; cust_uid uuid;
begin
 if (select version from public.pintart_state where id=1)<>0 then raise exception 'Only empty homologation';end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('pintart_push_admin','pintart_push_customer','pintart_push_revoke') and (p.prosecdef or p.prosqlbody is null)) then raise exception 'Public notification gateway is privileged or body not bound';end if;
 if has_schema_privilege('anon','pintart_private','usage') then raise exception 'Private schema widened';end if;
 if has_function_privilege('anon','public.pintart_push_admin(text,jsonb)','execute') or has_function_privilege('anon','pintart_private.push_admin(text,jsonb)','execute') or has_function_privilege('authenticated','pintart_private.push_device_action(text,uuid,text,integer,bytea,text,jsonb)','execute') then raise exception 'Notification grant widened';end if;
 if (select count(*) from pg_policies where schemaname='pintart_private' and tablename in ('passkey_credentials','passkey_challenges') and permissive='RESTRICTIVE' and qual='false' and with_check='false')<>2 then raise exception 'Missing deny policy';end if;
 if has_table_privilege('anon','pintart_private.passkey_credentials','select') or has_table_privilege('authenticated','pintart_private.passkey_challenges','select') or has_table_privilege('service_role','pintart_private.passkey_credentials','select') then raise exception 'Biometric grants widened';end if;
 insert into auth.users(id,email,email_confirmed_at) values(uid,'push-test-admin@example.invalid',now());
 insert into pintart_private.admins(user_id,email) values(uid,'push-test-admin@example.invalid');
 insert into pintart_core.clients(id,name,email,phone,birth_date,cashback,no_show_count,consent)
 values('push-test-a','Fictícia','push-test-a@example.invalid','+5547990000199','2000-01-01',0,0,false);
 insert into pintart_private.phone_identities(client_id) values('push-test-a') returning owner_uid into cust_uid;
 fingerprint:=pintart_private.phone_login_digest('+5547990000199|2000-01-01');
 insert into pintart_private.phone_portal_session(token_hash,client_id,user_id,revision,identity_hash,created_at,last_used,expires_at)
 values(sha256(convert_to(repeat('d',64),'UTF8')),'push-test-a',cust_uid,1,fingerprint,now(),now(),now()+interval '1 hour');
 -- Fake keys, HTTP never dispatched because stage is rolled back and no job runs.
 update pintart_private.push_config set enabled=true,public_key='B'||repeat('a',86);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated','aal','aal2')::text,true);
end $test$;
set local role authenticated;
do $test$
begin
 if public.pintart_push_admin('status')->>'available'<>'true' then raise exception 'Admin status failed';end if;
 if public.pintart_push_admin('client_statuses')<>'[]'::jsonb then raise exception 'Admin client listing failed';end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',auth.uid(),'role','authenticated','aal','aal1')::text,true);
 begin perform public.pintart_push_admin('status');raise exception 'AAL1 accepted';exception when sqlstate '42501' then null;end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',gen_random_uuid(),'role','authenticated','aal','aal2')::text,true);
 begin perform public.pintart_push_admin('status');raise exception 'Non-admin accepted';exception when sqlstate '42501' then null;end;
end $test$;
reset role;
set local role anon;
do $test$
declare r jsonb; tok text:=repeat('e',64); ses text:=repeat('d',64);
begin
 if public.pintart_push_customer(repeat('f',64),'status')->>'session_expired'<>'true' then raise exception 'Invalid session accepted';end if;
 if public.pintart_push_customer(ses,'status')->>'available'<>'true' then raise exception 'Valid customer status failed';end if;
 r:=public.pintart_push_customer(ses,'subscribe',jsonb_build_object('device_token',tok,'categories',jsonb_build_array('agenda','reminders','waitlist','payments','announcements'),'subscription',jsonb_build_object('endpoint','https://fcm.googleapis.com/fcm/send/synthetic-security-test','keys',jsonb_build_object('p256dh','B'||repeat('a',86),'auth',repeat('b',22)))));
 if r->>'ok'<>'true' then raise exception 'Synthetic subscription failed';end if;
 if public.pintart_push_customer(ses,'status',jsonb_build_object('device_token',tok))->>'registered'<>'true' then raise exception 'Own device not visible';end if;
 if public.pintart_push_customer(repeat('f',64),'status',jsonb_build_object('device_token',tok))->>'session_expired'<>'true' then raise exception 'Invalid session could read device';end if;
 if not public.pintart_push_revoke(tok) then raise exception 'Revocation failed';end if;
 if public.pintart_push_customer(ses,'status',jsonb_build_object('device_token',tok))->>'registered'<>'false' then raise exception 'Revoked device still registered';end if;
end $test$;
reset role;
select 'Security advisor checks passed: admin MFA, anonymous customer status, subscribe, revoke, denied direct access' as result;
