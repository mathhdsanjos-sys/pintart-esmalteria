-- Homologation in rolled-back transaction. Cryptographic signatures are verified by the Edge function;
-- synthetic database assertions cover one-time challenges, identity and authorization boundaries.
do $test$
declare a text:='passkey-test-a';b text:='passkey-test-b'; ta text:=repeat('a',64); tb text:=repeat('b',64);
 ua uuid; ub uuid; r jsonb; enrollment jsonb; req uuid; authreq uuid; handle text; opaque text;
begin
 if (select version from public.pintart_state where id=1)<>0 then raise exception 'Only empty homologation';end if;
 if has_function_privilege('anon','public.pintart_passkey_edge(text,jsonb)','execute')
 or has_function_privilege('authenticated','public.pintart_passkey_edge(text,jsonb)','execute')
 or not has_function_privilege('service_role','public.pintart_passkey_edge(text,jsonb)','execute') then raise exception 'Unexpected grant';end if;
 insert into pintart_core.clients(id,name,email,phone,birth_date,cashback,no_show_count,consent)
 values(a,'Teste A','a-passkey@example.invalid','+5547990000101','2000-01-01',0,0,false),(b,'Teste B','b-passkey@example.invalid','+5547990000102','2000-01-01',0,0,false);
 insert into pintart_private.customer_details(client_id,cpf) values(a,'52998224725'),(b,'11144477735');
 insert into pintart_private.first_access(client_id,verified_at) values(a,now()),(b,now());
 insert into pintart_private.phone_identities(client_id) values(a) returning owner_uid into ua;
 insert into pintart_private.phone_identities(client_id) values(b) returning owner_uid into ub;
 insert into pintart_private.phone_portal_session(token_hash,client_id,user_id,revision,identity_hash)
 values(sha256(convert_to(ta,'UTF8')),a,ua,1,pintart_private.phone_login_digest('+5547990000101|2000-01-01')),
 (sha256(convert_to(tb,'UTF8')),b,ub,1,pintart_private.phone_login_digest('+5547990000102|2000-01-01'));
 if (public.pintart_passkey_edge('enroll_start',jsonb_build_object('token',repeat('c',64),'ip','test'))->>'ok')::boolean then raise exception 'Anonymous enrollment accepted';end if;
 enrollment:=public.pintart_passkey_edge('enroll_start',jsonb_build_object('token',ta,'ip','test'));
 if enrollment->>'ok'<>'true' then raise exception 'Enrollment start failed: %',enrollment;end if;
 req:=(enrollment->>'request_id')::uuid;
 r:=public.pintart_passkey_edge('enroll_code',jsonb_build_object('token',tb,'request_id',req,'pin',enrollment->>'pin'));
 if r->>'ok'<>'false' then raise exception 'Cross-account challenge accepted';end if;
 r:=public.pintart_passkey_edge('enroll_code',jsonb_build_object('token',ta,'request_id',req,'pin','wrong'));
 if r->>'ok'<>'false' then raise exception 'Invalid code accepted';end if;
 r:=public.pintart_passkey_edge('enroll_code',jsonb_build_object('token',ta,'request_id',req,'pin',enrollment->>'pin'));
 if r->>'ok'<>'true' then raise exception 'Valid code failed: %',r;end if;
 handle:=r->>'user_handle';
 if public.pintart_passkey_edge('enroll_code',jsonb_build_object('token',ta,'request_id',req,'pin',enrollment->>'pin'))->>'ok'<>'false' then raise exception 'OTP replay';end if;
 if public.pintart_passkey_edge('finish_enroll',jsonb_build_object('token',ta,'request_id',req,'credential_id','test_id','public_key','FAKEKEY','counter',0))->>'ok'<>'false' then raise exception 'Enrollment skipped verification';end if;
 if public.pintart_passkey_edge('take_enroll',jsonb_build_object('token',ta,'request_id',req))->>'ok'<>'true' then raise exception 'Challenge consume failed';end if;
 if public.pintart_passkey_edge('take_enroll',jsonb_build_object('token',ta,'request_id',req))->>'ok'<>'false' then raise exception 'Enrollment challenge replay';end if;
 if public.pintart_passkey_edge('finish_enroll',jsonb_build_object('token',ta,'request_id',req,'credential_id','test_id','public_key','FAKEKEY','counter',0))->>'ok'<>'true' then raise exception 'Trusted enrollment failed';end if;
 if public.pintart_passkey_edge('status',jsonb_build_object('token',tb))->>'count'<>'0' then raise exception 'Cross-account credential visible';end if;
 r:=public.pintart_passkey_edge('auth_start',jsonb_build_object('ip','test'));authreq:=(r->>'request_id')::uuid;
 if public.pintart_passkey_edge('finish_auth',jsonb_build_object('request_id',authreq,'counter',1))->>'ok'<>'false' then raise exception 'Minted session without challenge';end if;
 if public.pintart_passkey_edge('take_auth',jsonb_build_object('request_id',authreq,'credential_id','test_id','user_handle','incorrect'))->>'ok'<>'false' then raise exception 'Wrong account handle accepted';end if;
 if public.pintart_passkey_edge('take_auth',jsonb_build_object('request_id',authreq,'credential_id','test_id','user_handle',handle))->>'ok'<>'false' then raise exception 'Consumed auth replay';end if;
 r:=public.pintart_passkey_edge('auth_start',jsonb_build_object('ip','test'));authreq:=(r->>'request_id')::uuid;
 if public.pintart_passkey_edge('take_auth',jsonb_build_object('request_id',authreq,'credential_id','test_id','user_handle',handle))->>'ok'<>'true' then raise exception 'Valid challenge rejected';end if;
 r:=public.pintart_passkey_edge('finish_auth',jsonb_build_object('request_id',authreq,'counter',1));opaque:=r->>'token';
 if opaque !~ '^[a-f0-9]{64}$' or not exists(select 1 from pintart_private.phone_portal_session where token_hash=sha256(convert_to(opaque,'UTF8')) and client_id=a) then raise exception 'Trusted session mint failed';end if;
 if public.pintart_passkey_edge('finish_auth',jsonb_build_object('request_id',authreq,'counter',2))->>'ok'<>'false' then raise exception 'Session replay accepted';end if;
 r:=public.pintart_passkey_edge('auth_start',jsonb_build_object('ip','test'));authreq:=(r->>'request_id')::uuid;
 perform public.pintart_passkey_edge('take_auth',jsonb_build_object('request_id',authreq,'credential_id','test_id','user_handle',handle));
 if public.pintart_passkey_edge('finish_auth',jsonb_build_object('request_id',authreq,'counter',1))->>'ok'<>'false' then raise exception 'Counter replay accepted';end if;
 perform public.pintart_passkey_edge('revoke',jsonb_build_object('token',opaque));
 r:=public.pintart_passkey_edge('auth_start',jsonb_build_object('ip','test'));authreq:=(r->>'request_id')::uuid;
 if public.pintart_passkey_edge('take_auth',jsonb_build_object('request_id',authreq,'credential_id','test_id','user_handle',handle))->>'ok'<>'false' then raise exception 'Revoked passkey accepted';end if;
end;
$test$;
select 'passkey database assertions passed' as result;
