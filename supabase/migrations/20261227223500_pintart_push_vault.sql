-- Release activation: Vault-backed VAPID identity, generated inside the Edge worker.
-- No private key is included in the repository, sent to the browser, or returned to public roles.
CREATE FUNCTION pintart_private.push_vapid_key(action text,args jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE cfg pintart_private.push_config%rowtype; secret_value text; j jsonb; public_bytes bytea; derived_key text;
BEGIN
 IF coalesce(auth.jwt()->>'role','')<>'service_role' THEN RAISE EXCEPTION 'Worker only.' USING errcode='42501'; END IF;
 IF coalesce(args->>'challenge','') !~ '^[0-9a-f]{64}$' THEN RETURN jsonb_build_object('authorized',false); END IF;
 SELECT * INTO STRICT cfg FROM pintart_private.push_config WHERE id=1 FOR UPDATE;
 IF cfg.challenge_hash IS DISTINCT FROM sha256(convert_to(args->>'challenge','UTF8')) OR cfg.challenge_until IS NULL OR cfg.challenge_until<now() OR cfg.challenge_used_at IS NOT NULL THEN RETURN jsonb_build_object('authorized',false);END IF;
 SELECT decrypted_secret INTO secret_value FROM vault.decrypted_secrets WHERE name='pintart-web-push-vapid-v1';
 IF action='read' THEN
  IF secret_value IS NOT NULL AND cfg.public_key IS NOT NULL THEN
   RETURN jsonb_build_object('authorized',true,'identity',secret_value::jsonb);
  END IF;
  RETURN jsonb_build_object('authorized',true,'initialize',secret_value IS NULL AND cfg.public_key IS NULL AND NOT cfg.enabled);
 ELSIF action='initialize' THEN
  IF cfg.enabled OR cfg.public_key IS NOT NULL OR secret_value IS NOT NULL THEN RETURN jsonb_build_object('authorized',false);END IF;
  j:=args->'jwk';
  IF jsonb_typeof(j) IS DISTINCT FROM 'object' OR octet_length(j::text)>1024 OR j->>'kty' IS DISTINCT FROM 'EC' OR j->>'crv' IS DISTINCT FROM 'P-256'
   OR coalesce(j->>'x','') !~ '^[A-Za-z0-9_-]{43}$' OR coalesce(j->>'y','') !~ '^[A-Za-z0-9_-]{43}$' OR coalesce(j->>'d','') !~ '^[A-Za-z0-9_-]{43}$'
   OR coalesce(args->>'contact','') !~ '^mailto:[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' THEN
   RAISE EXCEPTION 'Invalid VAPID identity.' USING errcode='22023';
  END IF;
  public_bytes:=decode('04','hex')||decode(translate(j->>'x','-_','+/')||'=','base64')||decode(translate(j->>'y','-_','+/')||'=','base64');
  derived_key:=rtrim(translate(replace(encode(public_bytes,'base64'),E'\n',''),'+/','-_'),'=');
  IF length(public_bytes)<>65 OR derived_key IS DISTINCT FROM args->>'public_key' THEN RAISE EXCEPTION 'Invalid VAPID public key.' USING errcode='22023'; END IF;
  PERFORM vault.create_secret(jsonb_build_object('jwk',j,'contact',args->>'contact')::text,'pintart-web-push-vapid-v1','Pintart Web Push signing identity; only the service worker dispatcher may read it.');
  UPDATE pintart_private.push_config SET public_key=derived_key WHERE id=1;
  RETURN jsonb_build_object('authorized',true,'initialized',true);
 END IF;
 RAISE EXCEPTION 'Invalid operation.' USING errcode='22023';
END $$;
REVOKE ALL ON FUNCTION pintart_private.push_vapid_key(text,jsonb) FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.pintart_push_vapid_key(action text,args jsonb) RETURNS jsonb
LANGUAGE sql SECURITY INVOKER SET search_path='' AS $$ SELECT pintart_private.push_vapid_key(action,args) $$;
REVOKE ALL ON FUNCTION public.pintart_push_vapid_key(text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION pintart_private.push_vapid_key(text,jsonb),public.pintart_push_vapid_key(text,jsonb) TO service_role;
