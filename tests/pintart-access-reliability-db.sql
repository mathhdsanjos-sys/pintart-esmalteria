-- Homologation only. Fixtures rollback, no email calls.
BEGIN;
DO $qa$
DECLARE doc text:='11144477735'; other_doc text:='52998224725'; em text:='access-reliability-qa@example.com'; uid uuid:=gen_random_uuid(); a jsonb; r jsonb; n integer; k bytea; recipient bytea;
BEGIN
 IF EXISTS(SELECT 1 FROM pintart_private.customer_details WHERE cpf IN (doc,other_doc)) THEN RAISE EXCEPTION 'QA CPF already in use'; END IF;
 IF has_function_privilege('anon','public.pintart_access_unlock(text,text,boolean)','EXECUTE') OR has_table_privilege('authenticated','pintart_private.access_unlocks','SELECT') THEN RAISE EXCEPTION 'Unlock access exposed'; END IF;
 a:=jsonb_build_object('cpf',doc,'origin_ip','192.0.2.211','action','signup','password','Teste123','name','Cliente Teste Acesso','email','qa@gmail.com.br','phone','+5547990000174','birth','2000-01-01','accept',true);
 SELECT count(*) INTO n FROM pintart_private.phone_login_attempt;
 r:=public.pintart_password_access(a);
 IF r->>'status' IS DISTINCT FROM 'email_typo' OR r?'pin' OR (SELECT count(*) FROM pintart_private.phone_login_attempt)<>n THEN RAISE EXCEPTION 'Typo not rejected before rate counter'; END IF;
 a:=a||jsonb_build_object('email',em);
 INSERT INTO pintart_private.first_limits(ip,recipient,ts)
 SELECT pintart_private.phone_login_digest('qa-network:'||i),pintart_private.phone_login_digest('qa-recipient:'||i),now()-interval '30 minutes' FROM generate_series(1,40) i;
 r:=public.pintart_password_access(a);
 IF NOT r?'pin' THEN RAISE EXCEPTION 'Collective quota still blocks at 40: %',r->>'status'; END IF;
 -- Resend of the same bound challenge must not consume another email.
 SELECT count(*) INTO n FROM pintart_private.first_limits;
 r:=public.pintart_password_access(a);
 IF r->>'waiting' IS DISTINCT FROM 'true' OR r?'pin' OR (SELECT count(*) FROM pintart_private.first_limits)<>n THEN RAISE EXCEPTION 'Duplicate code generated'; END IF;
 k:=pintart_private.phone_login_digest('cpf:'||doc);recipient:=pintart_private.access_recipient_hash(em);
 INSERT INTO pintart_private.phone_login_attempt(phone_hash,origin_hash,created_at,successful)
 SELECT k,pintart_private.phone_login_digest('qa-failed-origin'),now()-interval '20 minutes',false FROM generate_series(1,10);
 r:=public.pintart_password_access(a);
 IF r->>'status' IS DISTINCT FROM 'rate_limited' OR (r->>'retry_after_seconds')::int NOT BETWEEN 2390 AND 2410 THEN RAISE EXCEPTION 'Incorrect CPF cooldown: %',r; END IF;
 INSERT INTO auth.users(id,email,email_confirmed_at) VALUES(uid,'unlock-qa@example.invalid',now());
 INSERT INTO pintart_private.admins(user_id,email) VALUES(uid,'unlock-qa@example.invalid');
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated','aal','aal1')::text,true);
 BEGIN PERFORM public.pintart_access_unlock(doc,em,true);RAISE EXCEPTION 'AAL1 accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',gen_random_uuid(),'role','authenticated','aal','aal2')::text,true);
 BEGIN PERFORM public.pintart_access_unlock(doc,em,true);RAISE EXCEPTION 'Nonadmin accepted';EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated','aal','aal2')::text,true);
 BEGIN PERFORM public.pintart_access_unlock(doc,em,false);RAISE EXCEPTION 'Unconfirmed accepted';EXCEPTION WHEN invalid_parameter_value THEN NULL;END;
 r:=public.pintart_access_unlock(doc,em,true);
 IF r->>'ok' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Admin release failed'; END IF;
 IF (SELECT count(*) FROM pintart_private.phone_login_attempt WHERE phone_hash=k AND NOT successful)<10 THEN RAISE EXCEPTION 'History destroyed'; END IF;
 IF pintart_private.access_unlock_at(other_doc) IS DISTINCT FROM '-infinity'::timestamptz THEN RAISE EXCEPTION 'Other CPF released'; END IF;
 r:=public.pintart_access_unlock(doc,em,true);
 IF r->>'status' IS DISTINCT FROM 'already_unlocked' THEN RAISE EXCEPTION 'Duplicate release not limited';END IF;
 r:=public.pintart_password_access(a);
 IF r->>'waiting' IS DISTINCT FROM 'true' OR r?'token' THEN RAISE EXCEPTION 'Release bypassed OTP or failed: %',r->>'status';END IF;
 -- Network and collective capacity remain enforced, even after admin release.
 INSERT INTO pintart_private.first_limits(ip,recipient,ts)
 SELECT pintart_private.phone_login_digest('192.0.2.211'),recipient,now()-interval '10 minutes' FROM generate_series(1,10);
 IF pintart_private.access_otp_wait(doc,em,'192.0.2.211')<2900 THEN RAISE EXCEPTION 'IP guard bypassed'; END IF;
 INSERT INTO pintart_private.first_limits(ip,recipient,ts)
 SELECT pintart_private.phone_login_digest('qa-extra-ip:'||i),pintart_private.phone_login_digest('qa-extra-mail:'||i),now()-interval '1 hour' FROM generate_series(1,150) i;
 IF pintart_private.access_otp_wait(doc,em,'192.0.2.212')<82000 THEN RAISE EXCEPTION 'Collective cap bypassed'; END IF;
END $qa$;
ROLLBACK;
SELECT 'PASS: typo before quota, signup at 40, idempotent code, retry duration, admin-only scoped release, preserved history, network and collective guards' AS result;
