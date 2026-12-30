-- Keep account, form, financial and session data intact. Only additive access controls.
CREATE TABLE IF NOT EXISTS pintart_private.access_unlocks(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 cpf_hash bytea NOT NULL, recipient_hash bytea NOT NULL,
 actor uuid NOT NULL, created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE pintart_private.access_unlocks ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON pintart_private.access_unlocks FROM PUBLIC,anon,authenticated;
CREATE INDEX IF NOT EXISTS access_unlocks_cpf_created_idx ON pintart_private.access_unlocks(cpf_hash,created_at DESC);
DO $backup$ BEGIN
 IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname='pintart_backup_reader') THEN
  GRANT SELECT ON pintart_private.access_unlocks TO pintart_backup_reader;
  CREATE POLICY access_unlocks_backup_read ON pintart_private.access_unlocks FOR SELECT TO pintart_backup_reader USING (true);
 END IF;
END $backup$;

-- No silent email substitutions. Reject obvious provider-domain typos before recording attempts.
CREATE OR REPLACE FUNCTION pintart_private.access_email_typo(em text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path='' AS $$
 SELECT lower(split_part(trim(coalesce(em,'')),'@',2)) IN
 ('gmail.com.br','gmail.con','gmail.comm','gmail.co','gmai.com','gmial.com','gmaill.com','gnail.com','gmail.cmo','hotmial.com','hotmail.con','outlok.com','outlook.con','yahoo.con')
$$;
CREATE OR REPLACE FUNCTION pintart_private.access_recipient_hash(em text) RETURNS bytea
LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT pintart_private.phone_login_digest(split_part(split_part(lower(trim(em)),'@',1),'+',1)||'@'||split_part(lower(trim(em)),'@',2))
$$;
CREATE OR REPLACE FUNCTION pintart_private.access_unlock_at(doc text, recipient bytea DEFAULT NULL) RETURNS timestamptz
LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT coalesce(max(created_at), '-infinity'::timestamptz) FROM pintart_private.access_unlocks
 WHERE cpf_hash=pintart_private.phone_login_digest('access-unlock:'||doc)
 AND created_at>now()-interval '1 hour'
 AND (recipient IS NULL OR recipient_hash=recipient)
$$;
-- Array must be most recent first. The Nth newest event determines when capacity opens.
CREATE OR REPLACE FUNCTION pintart_private.access_retry(attempts timestamptz[], cap integer, period interval) RETURNS integer
LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT coalesce(greatest(0,ceil(extract(epoch FROM attempts[cap]+period-now()))::integer),0)
$$;
CREATE OR REPLACE FUNCTION pintart_private.access_limited(seconds integer) RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path='' AS $$
 SELECT jsonb_build_object('ok',false,'status','rate_limited','retry_after_seconds',greatest(1,seconds))
$$;
-- Shared quota for signup and recovery, within existing free email allocation.
-- Admin unlock only resets the individual counters; collective and network limits always remain.
CREATE OR REPLACE FUNCTION pintart_private.access_otp_wait(doc text, em text, origin_ip text) RETURNS integer
LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT greatest(
  pintart_private.access_retry((SELECT array_agg(ts ORDER BY ts DESC) FROM pintart_private.first_limits WHERE ts>now()-interval '24 hours'),150,interval '24 hours'),
  pintart_private.access_retry((SELECT array_agg(ts ORDER BY ts DESC) FROM pintart_private.first_limits WHERE ip=pintart_private.phone_login_digest(origin_ip) AND ts>now()-interval '1 hour'),10,interval '1 hour'),
  pintart_private.access_retry((SELECT array_agg(ts ORDER BY ts DESC) FROM pintart_private.first_limits WHERE recipient=pintart_private.access_recipient_hash(em) AND ts>greatest(now()-interval '24 hours',pintart_private.access_unlock_at(doc,pintart_private.access_recipient_hash(em)))),5,interval '24 hours')
 )
$$;
CREATE OR REPLACE FUNCTION pintart_private.access_session_wait(ph bytea) RETURNS integer
LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT greatest(
  pintart_private.access_retry((SELECT array_agg(created_at ORDER BY created_at DESC) FROM pintart_private.phone_login_attempt WHERE created_at>now()-interval '15 minutes'),250,interval '15 minutes'),
  pintart_private.access_retry((SELECT array_agg(created_at ORDER BY created_at DESC) FROM pintart_private.phone_login_attempt WHERE phone_hash=ph AND NOT successful AND created_at>now()-interval '1 hour'),5,interval '1 hour'),
  pintart_private.access_retry((SELECT array_agg(created_at ORDER BY created_at DESC) FROM pintart_private.phone_login_attempt WHERE phone_hash=ph AND successful AND created_at>now()-interval '24 hours'),30,interval '24 hours')
 )
$$;
CREATE OR REPLACE FUNCTION pintart_private.access_admin_unlock(doc text, em text, confirmed boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE cid text; stored_email text; normalized text:=lower(trim(coalesce(em,''))); t timestamptz;
BEGIN
 IF auth.uid() IS NULL OR NOT pintart_private.is_admin() OR auth.jwt()->>'aal' IS DISTINCT FROM 'aal2' THEN
  RAISE EXCEPTION 'Acesso administrativo com segundo fator obrigatório.' USING errcode='42501';
 END IF;
 IF confirmed IS DISTINCT FROM true OR NOT coalesce(pintart_private.valid_profile_cpf(doc),false) OR
  normalized !~ '^[a-z0-9_.+%-]+@[a-z0-9.-]+[.][a-z]{2,}$' OR length(normalized)>254 OR normalized LIKE '%.invalid' OR pintart_private.access_email_typo(normalized)
 THEN RAISE EXCEPTION 'Confirme a identidade e informe CPF e e-mail válidos.' USING errcode='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('first_access',0));
 SELECT c.id,lower(trim(c.email)) INTO cid,stored_email FROM pintart_private.customer_details d JOIN pintart_core.clients c ON c.id=d.client_id WHERE d.cpf=doc;
 IF cid IS NOT NULL AND stored_email IS DISTINCT FROM normalized THEN
  RAISE EXCEPTION 'O e-mail não coincide com o cadastro. Confira ou atualize o cadastro primeiro.' USING errcode='22023';
 END IF;
 IF EXISTS(SELECT 1 FROM pintart_core.clients c WHERE lower(trim(c.email))=normalized AND c.id IS DISTINCT FROM cid) THEN
  RAISE EXCEPTION 'Este e-mail pertence a outro cadastro. Confira a identidade.' USING errcode='22023';
 END IF;
 SELECT max(created_at) INTO t FROM pintart_private.access_unlocks WHERE
  (cpf_hash=pintart_private.phone_login_digest('access-unlock:'||doc) OR recipient_hash=pintart_private.access_recipient_hash(normalized)) AND created_at>now()-interval '1 hour';
 IF t IS NOT NULL THEN RETURN jsonb_build_object('ok',false,'status','already_unlocked','expires_at',t+interval '1 hour'); END IF;
 INSERT INTO pintart_private.access_unlocks(cpf_hash,recipient_hash,actor) VALUES(pintart_private.phone_login_digest('access-unlock:'||doc),pintart_private.access_recipient_hash(normalized),auth.uid());
 RETURN jsonb_build_object('ok',true,'expires_at',now()+interval '1 hour');
END $$;
CREATE OR REPLACE FUNCTION public.pintart_access_unlock(cpf text,email text,confirmed boolean)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path='' AS $$
 SELECT pintart_private.access_admin_unlock(cpf,email,confirmed)
$$;
REVOKE ALL ON FUNCTION public.pintart_access_unlock(text,text,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.pintart_access_unlock(text,text,boolean) TO authenticated;
REVOKE ALL ON FUNCTION pintart_private.access_admin_unlock(text,text,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION pintart_private.access_admin_unlock(text,text,boolean) TO authenticated;
REVOKE ALL ON FUNCTION pintart_private.access_email_typo(text),pintart_private.access_recipient_hash(text),pintart_private.access_unlock_at(text,bytea),pintart_private.access_retry(timestamptz[],integer,interval),pintart_private.access_limited(integer),pintart_private.access_otp_wait(text,text,text),pintart_private.access_session_wait(bytea) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION pintart_private.pintart_phone_login(phone text, birth text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare normalized text; ph bytea; dob date; chosen record; linked record; ident record; opaque text; fp bytea; attempt_id bigint; retry integer;
 generic jsonb:=jsonb_build_object('ok',false,'message','Não foi possível entrar. Confira o telefone e a data de nascimento cadastrados ou consulte o estúdio.');
begin
 normalized:=pintart_private.phone_login_normalize(phone);
 ph:=pintart_private.phone_login_digest(coalesce(normalized,'invalid'));
 perform pg_advisory_xact_lock(hashtextextended('pintart_phone_login',0));
 delete from pintart_private.phone_login_attempt where created_at<now()-interval '24 hours';
 delete from pintart_private.phone_portal_session where expires_at<=now() or last_used<now()-interval '30 minutes';
 retry:=pintart_private.access_session_wait(ph);
 if retry>0 then return pintart_private.access_limited(retry);end if;
 insert into pintart_private.phone_login_attempt(phone_hash,successful) values(ph,false) returning id into attempt_id;
 if normalized is null or coalesce(birth,'')!~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then return generic; end if;
 begin dob:=birth::date; exception when datetime_field_overflow or invalid_datetime_format then return generic; end;
 if dob<date '1900-01-01' or dob>current_date then return generic; end if;
 if (select count(*) from pintart_core.clients c where c.phone=normalized)<>1 then return generic; end if;
 select c.id into chosen from pintart_core.clients c where c.phone=normalized and c.birth_date=dob;
 if not found or not pintart_private.phone_identity_enabled(chosen.id) then return generic; end if;
 fp:=pintart_private.phone_login_digest(normalized||'|'||dob::text);
 select b.user_id,b.revision into linked from pintart_private.customer_access b where b.client_id=chosen.id and b.enabled;
 if exists(select 1 from pintart_private.phone_identities i where i.client_id=chosen.id) or not found
 or not coalesce(pintart_private.phone_portal_link_ok(chosen.id,linked.user_id,linked.revision,fp),false) then
   insert into pintart_private.phone_identities(client_id) values(chosen.id) on conflict(client_id) do nothing;
   select i.owner_uid as user_id,i.revision into ident from pintart_private.phone_identities i where i.client_id=chosen.id and i.enabled;
 else ident:=linked; end if;
 if ident.user_id is null or not pintart_private.phone_portal_link_ok(chosen.id,ident.user_id,ident.revision,fp) then return generic; end if;
 opaque:=encode(extensions.gen_random_bytes(32),'hex');
 delete from pintart_private.phone_portal_session where client_id=chosen.id;
 insert into pintart_private.phone_portal_session(token_hash,client_id,user_id,revision,identity_hash)
 values(sha256(convert_to(opaque,'UTF8')),chosen.id,ident.user_id,ident.revision,fp);
 update pintart_private.phone_login_attempt set successful=true where id=attempt_id;
 return jsonb_build_object('ok',true,'token',opaque);
end $function$
;

CREATE OR REPLACE FUNCTION pintart_private.phone_signup(args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare ph text; dob date; nm text; em text; phash bytea; cid text; p jsonb; prior jsonb; h pintart_private.state_head%rowtype;
 terms jsonb; retry integer; generic jsonb:=jsonb_build_object('ok',false,'message','Não foi possível criar o cadastro. Se já possui cadastro, use Entrar; caso contrário, confira os dados ou fale com o estúdio.');
begin
 if jsonb_typeof(args) is distinct from 'object' or octet_length(args::text)>3000 then return generic;end if;
 ph:=pintart_private.phone_login_normalize(args->>'phone');
 phash:=pintart_private.phone_login_digest(coalesce(ph,'invalid-signup'));
 -- Bound storage and abuse from unauthenticated signup. Separate from login attempts.
 perform pg_advisory_xact_lock(hashtextextended('pintart_phone_signup',0));
 delete from pintart_private.phone_signup_attempt where created_at<now()-interval '24 hours';
 retry:=greatest(
  pintart_private.access_retry((select array_agg(created_at order by created_at desc) from pintart_private.phone_signup_attempt where created_at>now()-interval '1 hour'),100,interval '1 hour'),
  pintart_private.access_retry((select array_agg(created_at order by created_at desc) from pintart_private.phone_signup_attempt where phone_hash=phash and created_at>now()-interval '1 hour'),3,interval '1 hour'),
  pintart_private.access_retry((select array_agg(created_at order by created_at desc) from pintart_private.phone_signup_attempt where phone_hash=phash and created_at>now()-interval '24 hours'),8,interval '24 hours')
 );
 if retry>0 then return pintart_private.access_limited(retry);end if;
 insert into pintart_private.phone_signup_attempt(phone_hash) values(phash);
 nm:=trim(regexp_replace(coalesce(args->>'name',''),'[[:space:]]+',' ','g'));
 em:=lower(trim(coalesce(args->>'email','')));
 if ph is null or char_length(nm) not between 3 and 120 or nm!~ '[[:alpha:]]' or coalesce(args->>'birth','')!~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
 or (em<>'' and (char_length(em)>254 or em !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' or em like '%.invalid'))
 or args->'accept' is distinct from 'true'::jsonb then return generic;end if;
 begin dob:=(args->>'birth')::date;exception when datetime_field_overflow or invalid_datetime_format then return generic;end;
 if dob<date '1900-01-01' or dob>(now() at time zone 'America/Sao_Paulo')::date then return generic;end if;
 select * into strict h from pintart_private.state_head where id=1 for update;
 terms:=pintart_private.portal_term_items();
 if jsonb_array_length(terms)>0 and (jsonb_typeof(args->'terms') is distinct from 'array' or jsonb_array_length(args->'terms')<>jsonb_array_length(terms)
 or exists(select 1 from jsonb_array_elements(terms) x where not args->'terms' @> jsonb_build_array(jsonb_build_object('kind',x->>'kind','id',x->>'id','version',x->>'version')))) then return generic;end if;
 if exists(select 1 from pintart_core.clients c where pintart_private.phone_login_normalize(c.phone)=ph or (em<>'' and c.email=em) or (c.birth_date=dob and lower(trim(regexp_replace(c.name,'[[:space:]]+',' ','g')))=lower(nm))) then return generic;end if;
 prior:=pintart_core.reconstruct_state();
 if not pintart_core.snapshot_integrity() or (select source_version from pintart_core.sync_cursor where id=1) is distinct from h.version then raise exception 'Dados indisponíveis. Consulte o estúdio.' using errcode='23514';end if;
 cid:=gen_random_uuid()::text;
 if em='' then em:='portal-'||cid||'@pintart.invalid';end if;
 p:=jsonb_set(prior,'{clients}',(prior->'clients')||jsonb_build_array(jsonb_build_object(
 'id',cid,'name',nm,'phone',ph,'birth',dob::text,'email',em,'last','','cashback',0,'noshow',0,'notes','','consent',false,
 'emailNotifications',false,'maintenanceEmailConsent',false,'signupSource','portal','registeredAt',now())));
 perform pintart_private.validate_payload(p,prior);
 perform pintart_private.validate_finance_transition(p,prior);
 perform pintart_private.validate_fiscal(p);
 perform pintart_private.validate_directory(p,prior);
 perform pintart_private.validate_stock_packages(p,prior);
 -- Only an appended client; administrative financial transitions are unchanged.
 insert into pintart_private.state_backup(id,version,payload,original_updated_at,original_updated_by,captured_at)
 values(1,h.version,prior,h.updated_at,h.updated_by,now()) on conflict(id) do update set version=excluded.version,payload=excluded.payload,original_updated_at=excluded.original_updated_at,original_updated_by=excluded.original_updated_by,captured_at=excluded.captured_at;
 perform pintart_core.sync_state(p,h.version+1);
 -- PIX projection is unchanged: the ledger was not touched.
 perform pintart_core.sync_document_metadata(p);
 if not pintart_core.snapshot_integrity() or pintart_core.reconstruct_state() is distinct from p then raise exception 'Falha de integridade.' using errcode='23514';end if;
 update pintart_private.state_head set version=h.version+1,updated_at=now(),updated_by=null where id=1;
 insert into pintart_private.audit(version,actor) values(h.version+1,null);
 insert into pintart_private.phone_identities(client_id) values(cid);
 -- A verified new registration receives its private form in the same transaction.
 perform pintart_private.forms_first_booking_create(cid);
 if jsonb_array_length(terms)>0 then perform pintart_private.portal_accept_items(cid,terms,args->'terms');end if;
 return jsonb_build_object('ok',true);
exception when unique_violation then return generic;
end $function$
;

CREATE OR REPLACE FUNCTION public.pintart_first_access(a jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 doc text:=a->>'cpf'; dob text:=a->>'birth'; signup boolean:=a?'name'; em text; cid text; ph text; registered_birth date;
 k1 bytea; k2 bytea; ip_key bytea; pin text:=coalesce(a->>'pin',''); rec record; res jsonb;
 attempt_id bigint; retry integer; reset_at timestamptz; failures integer; last_success bigint; recovery boolean:=false; verified boolean:=false; matches boolean:=false;
 fail jsonb:='{"ok":false,"status":"invalid_data"}'; limited jsonb:='{"ok":false,"status":"rate_limited"}';
begin
 if coalesce(a->>'origin_ip','')!~'^[a-fA-F0-9:.]{3,48}$' or not coalesce(pintart_private.valid_profile_cpf(doc),false) or coalesce(dob,'')!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or length(a::text)>12000 then return fail; end if;
 begin perform dob::date; exception when datetime_field_overflow or invalid_datetime_format then return fail;end;
 if signup and pintart_private.access_email_typo(a->>'email') then return jsonb_build_object('ok',false,'status','email_typo');end if;
 perform pg_advisory_xact_lock(hashtextextended('first_access',0));
 reset_at:=pintart_private.access_unlock_at(doc);
 k1:=pintart_private.phone_login_digest('cpf:'||doc);
 ip_key:=pintart_private.phone_login_digest('login-ip:'||(a->>'origin_ip'));
 delete from pintart_private.phone_login_attempt where created_at<now()-interval '24 hours';
 -- A successful login consumes only the daily successful-access quota. All requests still count toward the global guard.
 select greatest(
  pintart_private.access_retry((select array_agg(created_at order by created_at desc) from pintart_private.phone_login_attempt where created_at>now()-interval '15 minutes'),250,interval '15 minutes'),
  pintart_private.access_retry((select array_agg(created_at order by created_at desc) from pintart_private.phone_login_attempt where phone_hash=k1 and successful and created_at>now()-interval '24 hours'),30,interval '24 hours'),
  pintart_private.access_retry((select array_agg(created_at order by created_at desc) from pintart_private.phone_login_attempt where phone_hash=k1 and not successful and coalesce(failure_kind,'') NOT IN ('code_sent','quota_wait') and created_at>greatest(now()-interval '1 hour',reset_at)),10,interval '1 hour'),
  pintart_private.access_retry((select array_agg(created_at order by created_at desc) from pintart_private.phone_login_attempt where origin_hash=ip_key and not successful and created_at>now()-interval '1 hour'),40,interval '1 hour')
 ) into retry;
 if retry>0 then return pintart_private.access_limited(retry);end if;
 insert into pintart_private.phone_login_attempt(phone_hash,origin_hash,successful) values(k1,ip_key,false) returning id into attempt_id;
 if signup then
  if exists(select from pintart_private.customer_details where cpf=doc) then return jsonb_build_object('ok',false,'status','already_registered');end if;
  em:=lower(trim(a->>'email'));ph:=pintart_private.phone_login_normalize(a->>'phone');
  if ph is null or a->'accept' is distinct from 'true'::jsonb then return fail;end if;
  if exists(select from pintart_core.clients where pintart_private.phone_login_normalize(phone)=ph or lower(trim(email))=em) then return jsonb_build_object('ok',false,'status','contact_studio');end if;
 else
  if not exists(select 1 from pintart_private.customer_details where cpf=doc) then return jsonb_build_object('ok',false,'status','not_registered');end if;
  if (select count(*) from pintart_private.customer_details where cpf=doc)<>1 then return fail;end if;
  select c.id,c.phone,lower(trim(c.email)),c.birth_date into cid,ph,em,registered_birth from pintart_core.clients c join pintart_private.customer_details d on d.client_id=c.id where d.cpf=doc for update of c,d;
  if cid is null or ph is null or not pintart_private.phone_identity_enabled(cid) then return fail;end if;
  matches:=registered_birth is not null and registered_birth::text=dob;
  verified:=exists(select 1 from pintart_private.first_access where client_id=cid);
  select max(id) into last_success from pintart_private.phone_login_attempt where phone_hash=k1 and successful=true;
  if not matches then update pintart_private.phone_login_attempt set failure_kind='credentials' where id=attempt_id;end if;
  select count(*) into failures from pintart_private.phone_login_attempt where phone_hash=k1 and failure_kind='credentials' and successful=false and (last_success is null or id>last_success);
  recovery:=failures>=3;
  if not matches and not recovery then return jsonb_build_object('ok',false,'status','invalid_credentials');end if;
  if matches and verified and not recovery then
   res:=pintart_private.pintart_phone_login(ph,dob);
   if res->>'ok'='true' then update pintart_private.phone_login_attempt set successful=true where id=attempt_id;return res;end if;
   if res->>'status'='rate_limited' then update pintart_private.phone_login_attempt set failure_kind='quota_wait' where id=attempt_id;return res;end if;
   return fail;
  end if;
 end if;
 if coalesce(em,'')!~'^[a-z0-9_.+%-]+@[a-z0-9.-]+[.][a-z]{2,}$' or length(em)>254 or em like '%.invalid' then return jsonb_build_object('ok',false,'status','contact_studio');end if;
 -- Recovery binds to the registered identity, not to the mistyped birth date.
 k2:=pintart_private.phone_login_digest(case when recovery then 'recovery|'||cid||'|'||em else (a-'pin'-'origin_ip')::text||'|'||em||'|'||coalesce(cid,'new') end);
 delete from pintart_private.first_codes where sent<now()-interval '10 minutes';
 select * into rec from pintart_private.first_codes where k=k1;
 if pin='' then
  if rec.sent>now()-interval '60 seconds' and rec.binding=k2 then
   update pintart_private.phone_login_attempt set failure_kind='code_sent' where id=attempt_id;
   return jsonb_build_object('waiting',true,'status',case when recovery then 'recovery_required' else 'first_access_required' end);
  end if;
  delete from pintart_private.first_limits where ts<now()-interval '24 hours';
  retry:=pintart_private.access_otp_wait(doc,em,a->>'origin_ip');
  if retry>0 then update pintart_private.phone_login_attempt set failure_kind='quota_wait' where id=attempt_id;return pintart_private.access_limited(retry);end if;
  insert into pintart_private.first_limits(ip,recipient) values(pintart_private.phone_login_digest(a->>'origin_ip'),pintart_private.phone_login_digest(split_part(split_part(em,'@',1),'+',1)||'@'||split_part(em,'@',2)));
  pin:=lpad((('x'||encode(extensions.gen_random_bytes(4),'hex'))::bit(32)::bigint%1000000)::text,6,'0');
  insert into pintart_private.first_codes(k,binding,digest,sent,tries) values(k1,k2,pintart_private.phone_login_digest(doc||pin),now(),0) on conflict(k) do update set binding=k2,digest=excluded.digest,sent=now(),tries=0;
  update pintart_private.phone_login_attempt set failure_kind='code_sent' where id=attempt_id;
  return jsonb_build_object('recipient',em,'pin',pin,'status',case when recovery then 'recovery_required' else 'first_access_required' end);
 end if;
 if rec.k is null or rec.tries>=5 then return jsonb_build_object('ok',false,'status',case when recovery then 'recovery_invalid_code' else 'invalid_code' end);end if;
 if rec.binding<>k2 or rec.digest<>pintart_private.phone_login_digest(doc||pin) then
  update pintart_private.first_codes set tries=tries+1 where k=k1;
  return jsonb_build_object('ok',false,'status',case when recovery then 'recovery_invalid_code' else 'invalid_code' end);
 end if;
 -- Do not create a profile or consume a valid code if the session guard is full.
 perform pg_advisory_xact_lock(hashtextextended('pintart_phone_login',0));
 retry:=pintart_private.access_session_wait(pintart_private.phone_login_digest(ph));
 if retry>0 then return pintart_private.access_limited(retry);end if;
 if recovery and not matches then return jsonb_build_object('ok',false,'status','recovery_invalid_data');end if;
 begin
 if signup then
  res:=pintart_private.phone_signup(a-'pin'-'cpf'-'origin_ip');
  if res->>'status'='rate_limited' then update pintart_private.phone_login_attempt set failure_kind='quota_wait' where id=attempt_id;return res;end if;
  if res->>'ok' is distinct from 'true' then return fail;end if;
  select id into strict cid from pintart_core.clients where phone=ph and email=em;
  insert into pintart_private.customer_details(client_id,cpf) values(cid,doc) on conflict(client_id) do update set cpf=excluded.cpf;
 end if;
 insert into pintart_private.first_access(client_id) values(cid) on conflict(client_id) do nothing;
 delete from pintart_private.first_codes where k=k1;
 res:=pintart_private.pintart_phone_login(ph,dob);
 if res->>'ok'='true' then update pintart_private.phone_login_attempt set successful=true where id=attempt_id;return res;end if;
 if signup then raise exception 'signup_session_failed' using errcode='P0001';end if;
 if res->>'status'='rate_limited' then update pintart_private.phone_login_attempt set failure_kind='quota_wait' where id=attempt_id;return res;end if;
 return fail;
 exception when raise_exception then
  if sqlerrm='signup_session_failed' then return jsonb_build_object('ok',false,'status','contact_studio');end if;
  raise;
 end;
end $function$
;

CREATE OR REPLACE FUNCTION public.pintart_password_access(a jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 doc text:=a->>'cpf'; mode text:=a->>'action'; recovery boolean:=coalesce(a->'recovery'='true'::jsonb,false); masked text; pw text:=coalesce(a->>'password',''); pin text:=coalesce(a->>'pin','');
 cid text; em text; ph text; dob date; saved text; k bytea; ip bytea; eh bytea; rec record; attempt bigint; r jsonb; retry integer; reset_at timestamptz;
 fail jsonb:='{"ok":false,"status":"invalid_credentials"}'; waiting jsonb:='{"waiting":true}'; limited jsonb:='{"ok":false,"status":"rate_limited"}'; unconfirmed jsonb:='{"ok":false,"status":"recovery_unconfirmed"}';
begin
 if coalesce(mode,'') not in ('login','send','confirm','signup') or not coalesce(pintart_private.valid_profile_cpf(doc),false)
 or coalesce(a->>'origin_ip','')!~'^[a-fA-F0-9:.]{3,48}$' or length(a::text)>12000 then return fail; end if;
 if mode in ('confirm','signup') and (length(pw)<8 or length(pw)>128 or pw!~'[[:alpha:]]') then return jsonb_build_object('ok',false,'status','weak_password');end if;
 if mode='login' and (length(pw)<8 or length(pw)>128) then return fail;end if;
 if (mode='signup' and pintart_private.access_email_typo(a->>'email')) OR (mode='send' and recovery and a->>'recovery_method'='email' and pintart_private.access_email_typo(a->>'recovery_email')) then return jsonb_build_object('ok',false,'status','email_typo');end if;
 perform pg_advisory_xact_lock(hashtextextended('first_access',0));
 reset_at:=pintart_private.access_unlock_at(doc);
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
 select greatest(
  pintart_private.access_retry((select array_agg(created_at order by created_at desc) from pintart_private.phone_login_attempt where phone_hash=k and not successful and coalesce(failure_kind,'') NOT IN ('code_sent','quota_wait') and created_at>greatest(now()-interval '1 hour',reset_at)),10,interval '1 hour'),
  pintart_private.access_retry((select array_agg(created_at order by created_at desc) from pintart_private.phone_login_attempt where origin_hash=ip and not successful and created_at>now()-interval '1 hour'),40,interval '1 hour')
 ) into retry;
 if retry>0 then return pintart_private.access_limited(retry);end if;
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
   or pintart_private.access_email_typo(em) or (select count(*) from pintart_core.clients where lower(trim(email))=em)<>1 then return case when mode='send' and recovery then unconfirmed when mode='send' then waiting else fail end;end if;
  if mode='send' and recovery then
   masked:=left(split_part(em,'@',1),case when length(split_part(em,'@',1))>3 then 2 else 1 end)||'•••@'||left(split_part(em,'@',2),1)||'•••.'||regexp_replace(split_part(em,'@',2),'^.*[.]','');
  end if;
  eh:=pintart_private.phone_login_digest('password-email:'||em);
  select * into rec from pintart_private.customer_password_codes where client_id=cid;
  if mode='send' then
   if rec.sent>now()-interval '60 seconds' then update pintart_private.phone_login_attempt set failure_kind='code_sent' where id=attempt; return waiting||case when masked is not null then jsonb_build_object('recipient_hint',masked,'cooldown',true) else '{}'::jsonb end;end if;
   delete from pintart_private.first_limits where ts<now()-interval '24 hours';
   retry:=pintart_private.access_otp_wait(doc,em,a->>'origin_ip');
   if retry>0 then update pintart_private.phone_login_attempt set failure_kind='quota_wait' where id=attempt;return pintart_private.access_limited(retry);end if;
   insert into pintart_private.first_limits(ip,recipient) values(pintart_private.phone_login_digest(a->>'origin_ip'),pintart_private.phone_login_digest(split_part(split_part(em,'@',1),'+',1)||'@'||split_part(em,'@',2)));
   pin:=lpad((('x'||encode(extensions.gen_random_bytes(4),'hex'))::bit(32)::bigint%1000000)::text,6,'0');
   insert into pintart_private.customer_password_codes(client_id,digest,email_hash) values(cid,pintart_private.phone_login_digest('password-code:'||cid||':'||pin),eh)
    on conflict(client_id) do update set digest=excluded.digest,email_hash=excluded.email_hash,sent=now(),tries=0;
   update pintart_private.phone_login_attempt set failure_kind='code_sent' where id=attempt;
   return jsonb_build_object('recipient',em,'pin',pin,'waiting',true)||case when masked is not null then jsonb_build_object('recipient_hint',masked) else '{}'::jsonb end;
  end if;
  if rec.sent is null or rec.sent<now()-interval '10 minutes' or rec.tries>=5 then return fail;end if;
  if rec.email_hash is distinct from eh or rec.digest is distinct from pintart_private.phone_login_digest('password-code:'||cid||':'||pin) then
   update pintart_private.customer_password_codes set tries=tries+1 where client_id=cid;return fail;
  end if;
  perform pg_advisory_xact_lock(hashtextextended('pintart_phone_login',0));
  retry:=pintart_private.access_session_wait(pintart_private.phone_login_digest(pintart_private.phone_login_normalize(ph)));
  if retry>0 then update pintart_private.phone_login_attempt set failure_kind='quota_wait' where id=attempt;return pintart_private.access_limited(retry);end if;
  insert into pintart_private.customer_passwords(client_id,password_hash) values(cid,extensions.crypt(encode(pintart_private.phone_login_digest('password:'||cid||':'||doc||':'||pw),'hex'),extensions.gen_salt('bf',12)))
   on conflict(client_id) do update set password_hash=excluded.password_hash,changed_at=now();
  delete from pintart_private.customer_password_codes where client_id=cid;
  insert into pintart_private.first_access(client_id) values(cid) on conflict do nothing;
  delete from pintart_private.phone_portal_session where client_id=cid;
 end if;
 r:=pintart_private.pintart_phone_login(ph,dob::text);
 if r->>'ok'='true' then update pintart_private.phone_login_attempt set successful=true where id=attempt;elsif r->>'status'='rate_limited' then update pintart_private.phone_login_attempt set failure_kind='quota_wait' where id=attempt;end if;
 return r;
end $function$
;

REVOKE ALL ON FUNCTION public.pintart_password_access(jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.pintart_password_access(jsonb) TO service_role;
