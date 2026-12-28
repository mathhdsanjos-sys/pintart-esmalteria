do $test$
declare uid uuid:=gen_random_uuid();
begin
 insert into auth.users(id,email,email_confirmed_at) values(uid,'bio-test-admin@example.invalid',now());
 insert into pintart_private.admins(user_id,email) values(uid,'bio-test-admin@example.invalid');
 perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated','aal','aal2')::text,true);
end $test$;
set local role authenticated;
do $test$
begin
 if (select count(*) from public.pintart_public_bio)<>2 then raise exception 'Admin cannot see draft';end if;
 update public.pintart_public_bio set published=true where id=2;
 if not found then raise exception 'Admin cannot edit draft';end if;
 update public.pintart_public_bio set published=false where id=2;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',gen_random_uuid(),'role','authenticated','aal','aal2')::text,true);
 if (select count(*) from public.pintart_public_bio)<>1 then raise exception 'Authenticated non-admin sees unpublished bio';end if;
 update public.pintart_public_bio set published=false where id=1;
 if found then raise exception 'Non-admin can edit bio';end if;
end $test$;
reset role;
set local role anon;
do $test$
begin
 if (select count(*) from public.pintart_public_bio)<>1 then raise exception 'Anonymous user sees draft or published bio is unavailable';end if;
end $test$;
reset role;
select 'Published bio visibility and admin-only edits passed' result;
