-- DRAFT: do not apply to production until the release is explicitly approved.
-- Only the trusted Edge function may read challenges, verify results and mint sessions.
create table pintart_private.passkey_credentials (
 credential_id text primary key check(length(credential_id) between 1 and 2048 and credential_id ~ '^[A-Za-z0-9_-]+$'),
 client_id text not null references pintart_core.clients(id) on delete cascade,
 user_id uuid not null, revision integer not null, identity_hash bytea not null,
 profile_hash bytea not null, user_handle text not null,
 public_key text not null check(length(public_key) between 1 and 8192 and public_key ~ '^[A-Za-z0-9_-]+$'),
 sign_count bigint not null check(sign_count between 0 and 4294967295),
 created_at timestamptz not null default now(), last_used timestamptz,
 revoked_at timestamptz
);
create index passkey_credentials_client on pintart_private.passkey_credentials(client_id) where revoked_at is null;
create table pintart_private.passkey_challenges (
 id uuid primary key default gen_random_uuid(),
 flow text not null check(flow in ('enroll','auth')),
 phase text not null check(phase in ('code','challenge','taken','done')),
 client_id text references pintart_core.clients(id) on delete cascade,
 session_hash bytea, profile_hash bytea, user_handle text, credential_id text,
 previous_count bigint, challenge text not null, otp_hash bytea,
 attempts integer not null default 0, ip_hash bytea not null,
 created_at timestamptz not null default now(), expires_at timestamptz not null
);
create index passkey_challenges_recent on pintart_private.passkey_challenges(flow,created_at);
create index passkey_challenges_client on pintart_private.passkey_challenges(client_id,created_at);
alter table pintart_private.passkey_credentials enable row level security;
alter table pintart_private.passkey_challenges enable row level security;
revoke all on pintart_private.passkey_credentials,pintart_private.passkey_challenges from public,anon,authenticated,service_role;

create function pintart_private.passkey_b64(v bytea) returns text language sql immutable set search_path='' as
$$select rtrim(translate(replace(encode(v,'base64'),chr(10),''),'+/','-_'),'=')$$;

-- Include the existing verified identity, current e-mail and CPF; no raw data is stored in a key.
create function pintart_private.passkey_profile(cid text) returns bytea language sql stable set search_path='' as
$$
 select pintart_private.phone_login_digest(jsonb_build_array(c.id,c.email,c.phone,c.birth_date,d.cpf,f.verified_at)::text)
 from pintart_core.clients c join pintart_private.customer_details d on d.client_id=c.id
 join pintart_private.first_access f on f.client_id=c.id
 where c.id=cid and nullif(c.email,'') is not null and nullif(d.cpf,'') is not null and f.verified_at is not null
$$;

create function pintart_private.passkey_session(token text) returns pintart_private.phone_portal_session language plpgsql set search_path='' as $$
declare s pintart_private.phone_portal_session%rowtype;
begin
 if coalesce(token,'') !~ '^[a-f0-9]{64}$' then return null;end if;
 select * into s from pintart_private.phone_portal_session where token_hash=sha256(convert_to(token,'UTF8')) for update;
 if not found or s.expires_at<=now() or s.last_used<=now()-interval '30 minutes'
 or not coalesce(pintart_private.phone_portal_link_ok(s.client_id,s.user_id,s.revision,s.identity_hash),false)
 then return null;end if;
 return s;
end $$;

create function pintart_private.passkey_edge(action text,args jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare s pintart_private.phone_portal_session%rowtype;
 ch pintart_private.passkey_challenges%rowtype; k pintart_private.passkey_credentials%rowtype;
 cid text; handle text; ip bytea; request_id uuid; pin text; opaque text; mail text; count_new bigint;
 fingerprint bytea; generic jsonb:=jsonb_build_object('ok',false,'status','invalid');
begin
 -- Serialize all challenge/credential writes (tiny studio; prevents quota and replay races).
 perform pg_advisory_xact_lock(hashtextextended('pintart_passkey_edge',0));
 if action in ('enroll_start','enroll_code','take_enroll','finish_enroll','status','revoke') then
  s:=pintart_private.passkey_session(args->>'token');
  if s.client_id is null then return jsonb_build_object('ok',false,'status','session_expired');end if;
  fingerprint:=pintart_private.passkey_profile(s.client_id);
  if fingerprint is null then return jsonb_build_object('ok',false,'status','not_eligible');end if;
 end if;
 if action in ('enroll_start','auth_start') then
  delete from pintart_private.passkey_challenges where created_at<now()-interval '24 hours';
  ip:=pintart_private.phone_login_digest('passkey-ip:'||left(coalesce(args->>'ip','unknown'),100));
  if (select count(*) from pintart_private.passkey_challenges where created_at>now()-interval '15 minutes')>=120
   or (select count(*) from pintart_private.passkey_challenges where ip_hash=ip and created_at>now()-interval '15 minutes')>=15
  then return jsonb_build_object('ok',false,'status','rate_limited');end if;
 end if;
 if action='status' then
  return jsonb_build_object('ok',true,'count',(select count(*) from pintart_private.passkey_credentials where client_id=s.client_id and revoked_at is null and profile_hash=fingerprint and user_id=s.user_id and revision=s.revision and identity_hash=s.identity_hash));
 elsif action='revoke' then
  update pintart_private.passkey_credentials set revoked_at=now() where client_id=s.client_id and revoked_at is null;
  update pintart_private.passkey_challenges set phase='done',otp_hash=null where client_id=s.client_id and phase<>'done';
  return jsonb_build_object('ok',true);
 elsif action='enroll_start' then
  if (select count(*) from pintart_private.passkey_challenges where flow='enroll' and created_at>now()-interval '24 hours')>=75
   or (select count(*) from pintart_private.passkey_challenges where client_id=s.client_id and flow='enroll' and created_at>now()-interval '24 hours')>=5
   or exists(select 1 from pintart_private.passkey_challenges where client_id=s.client_id and flow='enroll' and created_at>now()-interval '1 minute')
  then return jsonb_build_object('ok',false,'status','rate_limited');end if;
  if (select count(*) from pintart_private.passkey_credentials where client_id=s.client_id and revoked_at is null and profile_hash=fingerprint and user_id=s.user_id and revision=s.revision and identity_hash=s.identity_hash)>=5 then return jsonb_build_object('ok',false,'status','limit');end if;
  select c.email into mail from pintart_core.clients c where c.id=s.client_id;
  if mail is null then return generic;end if;
  -- Use the same opaque stable handle across devices; no CPF, name or e-mail in authenticator metadata.
  handle:=pintart_private.passkey_b64(pintart_private.phone_login_digest('passkey-user:'||s.client_id));
  request_id:=gen_random_uuid();
  pin:=lpad(((('x'||encode(extensions.gen_random_bytes(4),'hex'))::bit(32)::bigint)%1000000)::text,6,'0');
  update pintart_private.passkey_challenges set phase='done',otp_hash=null where client_id=s.client_id and flow='enroll' and phase<>'done';
  insert into pintart_private.passkey_challenges(id,flow,phase,client_id,session_hash,profile_hash,user_handle,challenge,otp_hash,ip_hash,expires_at)
  values(request_id,'enroll','code',s.client_id,s.token_hash,fingerprint,handle,pintart_private.passkey_b64(extensions.gen_random_bytes(32)),pintart_private.phone_login_digest('passkey-otp:'||request_id::text||':'||pin),ip,now()+interval '10 minutes');
  return jsonb_build_object('ok',true,'request_id',request_id,'email',mail,'pin',pin);
 elsif action='auth_start' then
  insert into pintart_private.passkey_challenges(flow,phase,challenge,ip_hash,expires_at)
  values('auth','challenge',pintart_private.passkey_b64(extensions.gen_random_bytes(32)),ip,now()+interval '3 minutes') returning * into ch;
  return jsonb_build_object('ok',true,'request_id',ch.id,'challenge',ch.challenge);
 end if;
 if coalesce(args->>'request_id','')!~'^[0-9a-fA-F-]{36}$' then return generic;end if;
 begin request_id:=(args->>'request_id')::uuid; exception when invalid_text_representation then return generic;end;
 select * into ch from pintart_private.passkey_challenges where id=request_id for update;
 if not found or ch.expires_at<=now() then return generic;end if;
 if action in ('enroll_code','take_enroll','finish_enroll') then
  if ch.flow<>'enroll' or ch.client_id<>s.client_id or ch.session_hash<>s.token_hash or ch.profile_hash<>fingerprint then return generic;end if;
  if action='enroll_code' then
   if ch.phase<>'code' or ch.attempts>=5 then return generic;end if;
   update pintart_private.passkey_challenges set attempts=attempts+1 where id=request_id;
   if coalesce(args->>'pin','')!~'^[0-9]{6}$' or ch.otp_hash is distinct from pintart_private.phone_login_digest('passkey-otp:'||ch.id::text||':'||(args->>'pin')) then return generic;end if;
   update pintart_private.passkey_challenges set phase='challenge',otp_hash=null,expires_at=now()+interval '3 minutes' where id=request_id;
   return jsonb_build_object('ok',true,'challenge',ch.challenge,'user_handle',ch.user_handle,
    'exclude_ids',coalesce((select jsonb_agg(credential_id) from pintart_private.passkey_credentials where client_id=s.client_id and revoked_at is null and profile_hash=fingerprint),'[]'::jsonb));
  elsif action='take_enroll' then
   if ch.phase<>'challenge' then return generic;end if;
   update pintart_private.passkey_challenges set phase='taken' where id=request_id;
   return jsonb_build_object('ok',true,'challenge',ch.challenge);
  elsif action='finish_enroll' then
   if ch.phase<>'taken' then return generic;end if;
   update pintart_private.passkey_challenges set phase='done' where id=request_id;
   if (select count(*) from pintart_private.passkey_credentials where client_id=s.client_id and revoked_at is null and profile_hash=fingerprint and user_id=s.user_id and revision=s.revision and identity_hash=s.identity_hash)>=5 then return jsonb_build_object('ok',false,'status','limit');end if;
   insert into pintart_private.passkey_credentials(credential_id,client_id,user_id,revision,identity_hash,profile_hash,user_handle,public_key,sign_count)
   values(args->>'credential_id',s.client_id,s.user_id,s.revision,s.identity_hash,fingerprint,ch.user_handle,args->>'public_key',(args->>'counter')::bigint) on conflict do nothing;
   if not found then return generic;end if;
   return jsonb_build_object('ok',true);
  end if;
 end if;
 if ch.flow<>'auth' then return generic;end if;
 if action='take_auth' then
  if ch.phase<>'challenge' then return generic;end if;
  update pintart_private.passkey_challenges set phase='done' where id=request_id;
  select * into k from pintart_private.passkey_credentials where credential_id=args->>'credential_id' and revoked_at is null;
  if not found or k.user_handle is distinct from args->>'user_handle' or k.profile_hash is distinct from pintart_private.passkey_profile(k.client_id)
    or not coalesce(pintart_private.phone_portal_link_ok(k.client_id,k.user_id,k.revision,k.identity_hash),false) then return generic;end if;
  update pintart_private.passkey_challenges set phase='taken',credential_id=k.credential_id,client_id=k.client_id,profile_hash=k.profile_hash,previous_count=k.sign_count where id=request_id;
  return jsonb_build_object('ok',true,'challenge',ch.challenge,'credential_id',k.credential_id,'public_key',k.public_key,'counter',k.sign_count);
 elsif action='finish_auth' then
  if ch.phase<>'taken' then return generic;end if;
  update pintart_private.passkey_challenges set phase='done' where id=request_id;
  select * into k from pintart_private.passkey_credentials where credential_id=ch.credential_id and revoked_at is null for update;
  if not found or k.sign_count<>ch.previous_count or k.profile_hash is distinct from ch.profile_hash
   or k.profile_hash is distinct from pintart_private.passkey_profile(k.client_id)
   or not coalesce(pintart_private.phone_portal_link_ok(k.client_id,k.user_id,k.revision,k.identity_hash),false) then return generic;end if;
  count_new:=(args->>'counter')::bigint;
  if count_new is null or count_new not between 0 and 4294967295 or (k.sign_count>0 and count_new<=k.sign_count) then return generic;end if;
  update pintart_private.passkey_credentials set sign_count=count_new,last_used=now() where credential_id=k.credential_id;
  opaque:=encode(extensions.gen_random_bytes(32),'hex');
  -- Same session expiry and identity checks as ordinary customer login.
  delete from pintart_private.phone_portal_session where expires_at<=now() or last_used<now()-interval '30 minutes' or client_id=k.client_id;
  insert into pintart_private.phone_portal_session(token_hash,client_id,user_id,revision,identity_hash)
   values(sha256(convert_to(opaque,'UTF8')),k.client_id,k.user_id,k.revision,k.identity_hash);
  return jsonb_build_object('ok',true,'token',opaque);
 end if;
 return generic;
end $$;
revoke all on function pintart_private.passkey_b64(bytea),pintart_private.passkey_profile(text),pintart_private.passkey_session(text),pintart_private.passkey_edge(text,jsonb) from public,anon,authenticated,service_role;
-- SQL-standard body resolves the private function at definition, without granting exposed schema access.
create function public.pintart_passkey_edge(action text,args jsonb) returns jsonb
language sql security definer set search_path='' return pintart_private.passkey_edge(action,args);
revoke all on function public.pintart_passkey_edge(text,jsonb) from public,anon,authenticated;
grant execute on function public.pintart_passkey_edge(text,jsonb) to service_role;
