CREATE OR REPLACE FUNCTION public.pintart_password_access(a jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 doc text:=a->>'cpf'; mode text:=a->>'action'; recovery boolean:=coalesce(a->'recovery'='true'::jsonb,false); masked text; pw text:=coalesce(a->>'password',''); pin text:=coalesce(a->>'pin','');
 cid text; em text; ph text; dob date; saved text; k bytea; ip bytea; eh bytea; rec record; attempt bigint; r jsonb;
 fail jsonb:='{"ok":false,"status":"invalid_credentials"}'; waiting jsonb:='{"waiting":true}'; limited jsonb:='{"ok":false,"status":"rate_limited"}'; unconfirmed jsonb:='{"ok":false,"status":"recovery_unconfirmed"}';
begin
 if coalesce(mode,'') not in ('login','send','confirm','signup') or not coalesce(pintart_private.valid_profile_cpf(doc),false)
 or coalesce(a->>'origin_ip','')!~'^[a-fA-F0-9:.]{3,48}$' or length(a::text)>12000 then return fail; end if;
 if mode in ('confirm','signup') and (length(pw)<8 or length(pw)>128 or pw!~'[[:alpha:]]') then return jsonb_build_object('ok',false,'status','weak_password');end if;
 if mode='login' and (length(pw)<8 or length(pw)>128) then return fail;end if;
 perform pg_advisory_xact_lock(hashtextextended('first_access',0));
 if mode='signup' then
  if not (a?'name') or jsonb_typeof(a->'name')<>'string' then return fail;end if;
  r:=public.pintart_first_access(a-'action'-'password');
  if r->>'ok'='true' and r?'token' then
   select client_id into strict cid from pintart_private.customer_details where cpf=doc;
   insert into pintart_private.customer_passwords(client_id,password_hash) values(cid,extensions.crypt(encode(pintart_private.phone_login_digest('password:'||cid||':'||doc||':'||pw),'hex'),extensions.gen_salt('bf',12)));
  end if;
  return r;
 end if;
 k:=pintart_private.phone_login_digest('password-cpf:'||doc); ip:=pintart_private.phone_login_digest('password-ip:'||(a->>'origin_ip'));
 delete from pintart_private.phone_login_attempt where created_at<now()-interval '24 hours';
 if (select count(*) from pintart_private.phone_login_attempt where phone_hash=k and successful=false and created_at>now()-interval '1 hour')>=10
 or (select count(*) from pintart_private.phone_login_attempt where origin_hash=ip and successful=false and created_at>now()-interval '1 hour')>=30 then return limited;end if;
 insert into pintart_private.phone_login_attempt(phone_hash,origin_hash,successful) values(k,ip,false) returning id into attempt;
 if (select count(*) from pintart_private.customer_details where cpf=doc)<>1 then return case when mode='send' and recovery then unconfirmed when mode='send' then waiting else fail end;end if;
 select c.id,c.phone,c.birth_date,lower(trim(c.email)) into cid,ph,dob,em from pintart_core.clients c join pintart_private.customer_details d on d.client_id=c.id where d.cpf=doc for update of c,d;
 if not coalesce(pintart_private.phone_identity_enabled(cid),false) or ph is null or dob is null then return case when mode='send' and recovery then unconfirmed when mode='send' then waiting else fail end;end if;
 -- Never disclose a destination hint for CPF alone. All mismatches give the same response.
 if mode='send' and recovery then
  if a->>'recovery_method'='email' then
   if coalesce(trim(lower(a->>'recovery_email')),'')='' OR length(coalesce(a->>'recovery_email',''))>254 OR trim(lower(a->>'recovery_email')) IS DISTINCT FROM em then return unconfirmed;end if;
  elsif a->>'recovery_method'='details' then
   if coalesce(a->>'birth','') IS DISTINCT FROM dob::text OR
      coalesce(a->>'phone_last4','') !~ '^[0-9]{4}$' OR
      right(regexp_replace(coalesce(ph,''),'[^0-9]','','g'),4) IS DISTINCT FROM a->>'phone_last4' then return unconfirmed;end if;
  else return unconfirmed;
  end if;
 end if;
 if mode='login' then
  select password_hash into saved from pintart_private.customer_passwords where client_id=cid;
  if saved is null or extensions.crypt(encode(pintart_private.phone_login_digest('password:'||cid||':'||doc||':'||pw),'hex'),saved) is distinct from saved then return fail;end if;
 else
  if coalesce(em,'')!~'^[a-z0-9_.+%-]+@[a-z0-9.-]+[.][a-z]{2,}$' or length(em)>254 or em like '%.invalid'
   or (select count(*) from pintart_core.clients where lower(trim(email))=em)<>1 then return case when mode='send' and recovery then unconfirmed when mode='send' then waiting else fail end;end if;
  if mode='send' and recovery then
   masked:=left(split_part(em,'@',1),case when length(split_part(em,'@',1))>3 then 2 else 1 end)||'•••@'||left(split_part(em,'@',2),1)||'•••.'||regexp_replace(split_part(em,'@',2),'^.*[.]','');
  end if;
  eh:=pintart_private.phone_login_digest('password-email:'||em);
  select * into rec from pintart_private.customer_password_codes where client_id=cid;
  if mode='send' then
   if rec.sent>now()-interval '60 seconds' then return waiting||case when masked is not null then jsonb_build_object('recipient_hint',masked,'cooldown',true) else '{}'::jsonb end;end if;
   delete from pintart_private.first_limits where ts<now()-interval '24 hours';
   if (select count(*) from pintart_private.first_limits)>=150 or (select count(*) from pintart_private.first_limits as fl where fl.ip=pintart_private.phone_login_digest(a->>'origin_ip') and ts>now()-interval '1 hour')>=5
    or (select count(*) from pintart_private.first_limits where recipient=pintart_private.phone_login_digest(split_part(split_part(em,'@',1),'+',1)||'@'||split_part(em,'@',2)))>=3 then return limited;end if;
   insert into pintart_private.first_limits(ip,recipient) values(pintart_private.phone_login_digest(a->>'origin_ip'),pintart_private.phone_login_digest(split_part(split_part(em,'@',1),'+',1)||'@'||split_part(em,'@',2)));
   pin:=lpad((('x'||encode(extensions.gen_random_bytes(4),'hex'))::bit(32)::bigint%1000000)::text,6,'0');
   insert into pintart_private.customer_password_codes(client_id,digest,email_hash) values(cid,pintart_private.phone_login_digest('password-code:'||cid||':'||pin),eh)
    on conflict(client_id) do update set digest=excluded.digest,email_hash=excluded.email_hash,sent=now(),tries=0;
   return jsonb_build_object('recipient',em,'pin',pin,'waiting',true)||case when masked is not null then jsonb_build_object('recipient_hint',masked) else '{}'::jsonb end;
  end if;
  if rec.sent is null or rec.sent<now()-interval '10 minutes' or rec.tries>=5 then return fail;end if;
  update pintart_private.customer_password_codes set tries=tries+1 where client_id=cid;
  if rec.email_hash is distinct from eh or rec.digest is distinct from pintart_private.phone_login_digest('password-code:'||cid||':'||pin) then return fail;end if;
  insert into pintart_private.customer_passwords(client_id,password_hash) values(cid,extensions.crypt(encode(pintart_private.phone_login_digest('password:'||cid||':'||doc||':'||pw),'hex'),extensions.gen_salt('bf',12)))
   on conflict(client_id) do update set password_hash=excluded.password_hash,changed_at=now();
  delete from pintart_private.customer_password_codes where client_id=cid;
  insert into pintart_private.first_access(client_id) values(cid) on conflict do nothing;
  delete from pintart_private.phone_portal_session where client_id=cid;
 end if;
 r:=pintart_private.pintart_phone_login(ph,dob::text);
 if r->>'ok'='true' then update pintart_private.phone_login_attempt set successful=true where id=attempt;end if;
 return r;
end $function$
;
