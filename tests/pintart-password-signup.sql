begin;
do $test$
declare a jsonb; r jsonb; otp text; cid text;
begin
 a:=jsonb_build_object('cpf','11144477735','origin_ip','192.0.2.175','action','signup','password','Teste123','name','Cliente Teste Senha','email','signup-password@example.com','phone','+5547990000112','birth','2000-01-01','accept',true,'terms',(select coalesce(jsonb_agg(jsonb_build_object('kind',v->>'kind','id',v->>'id','version',v->>'version')),'[]') from jsonb_array_elements(pintart_private.portal_term_items()) v));
 r:=public.pintart_password_access(a||jsonb_build_object('password','Teste12'));
 if r->>'status'<>'weak_password' then raise exception 'Seven character signup password passed';end if;
 r:=public.pintart_password_access(a);
 otp:=r->>'pin';if otp is null then raise exception 'Signup challenge unavailable: %',r;end if;
 r:=public.pintart_password_access(a||jsonb_build_object('pin',otp));
 if not r?'token' then raise exception 'Signup confirmation failed: %',r;end if;
 select client_id into cid from pintart_private.customer_details where cpf='11144477735';
 if cid is null or not exists(select 1 from pintart_private.customer_passwords where client_id=cid) then raise exception 'Password signup not saved';end if;
 r:=public.pintart_password_access(jsonb_build_object('cpf','11144477735','origin_ip','192.0.2.175','action','login','password','Teste123'));
 if not r?'token' then raise exception 'Signup login failed: %',r;end if;
end $test$;
rollback;
select 'PASS: new signup email code, password persistence, subsequent login' as result;
