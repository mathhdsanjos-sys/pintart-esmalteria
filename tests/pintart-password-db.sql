begin;
do $test$
declare cid text:='password-test-a'; cpf text:='52998224725'; a jsonb; r jsonb; otp text; oldtoken text; token text;
 pw text:='Senha-de-teste-2026'; pw2 text:='Outra-senha-teste-2026';
begin
 if exists(select 1 from pintart_core.clients where id=cid) then raise exception 'Fixture collision';end if;
 if has_function_privilege('anon','public.pintart_password_access(jsonb)','execute') or has_function_privilege('authenticated','public.pintart_password_access(jsonb)','execute') or not has_function_privilege('service_role','public.pintart_password_access(jsonb)','execute') then raise exception 'Permissions';end if;
 insert into pintart_core.clients(id,name,email,phone,birth_date,cashback,no_show_count,consent)
 values(cid,'Teste senha','password-test@example.com','+5547990000101','2000-01-01',0,0,false);
 insert into pintart_private.customer_details(client_id,cpf) values(cid,cpf);
 a:=jsonb_build_object('cpf',cpf,'origin_ip','192.0.2.155');
 r:=public.pintart_password_access(a||jsonb_build_object('action','login','password',pw));
 if r?'token' then raise exception 'Login before activation';end if;
 r:=public.pintart_password_access(a||jsonb_build_object('action','send'));
 otp:=r->>'pin';if otp is null or r->>'recipient'<>'password-test@example.com' then raise exception 'Code not issued';end if;
 r:=public.pintart_password_access(a||jsonb_build_object('action','confirm','password',pw,'pin',case when otp='000000' then '999999' else '000000' end));
 if r?'token' then raise exception 'Wrong code accepted';end if;
 r:=public.pintart_password_access(a||jsonb_build_object('action','confirm','password',pw,'pin',otp));
 if not r?'token' then raise exception 'Correct code failed: %',r;end if;
 oldtoken:=r->>'token';
 if not exists(select 1 from pintart_private.customer_passwords where client_id=cid and password_hash<>pw) then raise exception 'Password not hashed';end if;
 r:=public.pintart_password_access(a||jsonb_build_object('action','confirm','password',pw2,'pin',otp));
 if r?'token' then raise exception 'Replay accepted';end if;
 r:=public.pintart_password_access(a||jsonb_build_object('action','login','password',pw));
 if not r?'token' then raise exception 'Password login failed %',r;end if;
 r:=public.pintart_password_access(a||jsonb_build_object('action','login','password',pw2));
 if r?'token' then raise exception 'Wrong password accepted';end if;
 r:=public.pintart_password_access(a||jsonb_build_object('action','send'));
 otp:=r->>'pin';if otp is null then raise exception 'Reset code unavailable';end if;
 r:=public.pintart_password_access(a||jsonb_build_object('action','confirm','password',pw2,'pin',otp));
 token:=r->>'token';if token is null then raise exception 'Reset failed %',r;end if;
 if exists(select 1 from pintart_private.phone_portal_session where token_hash=sha256(convert_to(oldtoken,'UTF8'))) then raise exception 'Old session retained';end if;
 r:=public.pintart_password_access(a||jsonb_build_object('action','login','password',pw));
 if r?'token' then raise exception 'Old password accepted';end if;
 r:=public.pintart_password_access(a||jsonb_build_object('action','login','password',pw2));
 if not r?'token' then raise exception 'New password rejected %',r;end if;
end $test$;
rollback;
select 'PASS: CPF password, email code, invalid code, replay, login, reset, old password rejected, grants' as result;
