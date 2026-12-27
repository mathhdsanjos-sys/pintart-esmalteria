-- Web Push: draft, disabled by default. No production credentials, URL or cron activation.
-- Notification payloads are generic; all data stays behind the existing portal authentication.
create table pintart_private.push_config (
 id integer primary key check(id=1),
 enabled boolean not null default false,
 public_key text check(public_key ~ '^B[A-Za-z0-9_-]{86}$'),
 dispatch_url text check(dispatch_url ~ '^https://[a-z0-9]+\.supabase\.co/functions/v1/pintart-push-dispatch$'),
 challenge_hash bytea, challenge_until timestamptz, challenge_used_at timestamptz
);
insert into pintart_private.push_config(id) values(1);
create table pintart_private.push_devices (
 id uuid primary key default gen_random_uuid(),
 device_hash bytea not null unique,
 audience text not null check(audience in ('admin','client')),
 owner_uid uuid not null, client_id text, revision integer, identity_hash bytea,
 endpoint text not null unique, p256dh text not null, auth_secret text not null,
 categories text[] not null, enabled_at timestamptz not null default now(),
 last_test_at timestamptz,
 check((audience='admin' and client_id is null and revision is null and identity_hash is null)
    or (audience='client' and client_id is not null and revision is not null and identity_hash is not null))
);
create index push_devices_audience_idx on pintart_private.push_devices(audience,client_id);
create table pintart_private.push_events (
 id uuid primary key default gen_random_uuid(),
 event_key text not null unique, audience text not null check(audience in ('admin','client','all_clients')),
 client_id text, category text not null, title text not null, body text not null,
 source text not null, subject_id text not null, expected text, target_device uuid,
 created_at timestamptz not null default clock_timestamp(), not_before timestamptz not null default now(),
 expires_at timestamptz not null,
 check(audience<>'client' or client_id is not null)
);
create index push_events_due_idx on pintart_private.push_events(not_before,expires_at);
create table pintart_private.push_deliveries (
 id uuid primary key default gen_random_uuid(),
 event_id uuid not null references pintart_private.push_events(id) on delete cascade,
 device_id uuid not null references pintart_private.push_devices(id) on delete cascade,
 status text not null default 'queued' check(status in ('queued','sending','sent','failed','expired')),
 attempts integer not null default 0, next_attempt timestamptz not null default now(),
 lease_until timestamptz, lease_id uuid, status_code integer, finished_at timestamptz,
 unique(event_id,device_id)
);
create index push_deliveries_due_idx on pintart_private.push_deliveries(status,next_attempt);
alter table pintart_private.push_config enable row level security;
alter table pintart_private.push_devices enable row level security;
alter table pintart_private.push_events enable row level security;
alter table pintart_private.push_deliveries enable row level security;
revoke all on pintart_private.push_config,pintart_private.push_devices,pintart_private.push_events,pintart_private.push_deliveries from public,anon,authenticated;

create function pintart_private.push_categories(audience text) returns text[] language sql immutable set search_path='' as $$
 select case audience when 'admin' then array['agenda','requests','reminders','payments'] else array['agenda','reminders','waitlist','payments','announcements'] end
$$;
-- Restrict server egress to recognized Web Push providers. HTTPS only, no userinfo,
-- ports, local addresses, redirects or arbitrary public hosts.
create function pintart_private.push_endpoint_valid(endpoint text) returns boolean language sql immutable set search_path='' as $$
 select coalesce(length(endpoint) between 30 and 2048 and endpoint ~
 '^https://(fcm\.googleapis\.com|android\.googleapis\.com|([a-z0-9-]+\.)?push\.services\.mozilla\.com|([a-z0-9-]+\.)?push\.apple\.com|([a-z0-9-]+\.)?notify\.windows\.com)/[^#[:space:]]+$',false)
$$;
create function pintart_private.push_device_valid(d pintart_private.push_devices) returns boolean language sql stable set search_path='' as $$
 select case when d.audience='client' then pintart_private.phone_portal_link_ok(d.client_id,d.owner_uid,d.revision,d.identity_hash)
 else exists(select 1 from auth.users u join pintart_private.admins a on a.user_id=u.id and a.email=lower(u.email)
 where u.id=d.owner_uid and u.email_confirmed_at is not null and (u.banned_until is null or u.banned_until<now())) end
$$;
create function pintart_private.push_enqueue(event_key text,audience text,client_id text,category text,title text,body text,source text,subject_id text,expected text,not_before timestamptz,expires_at timestamptz,target_device uuid default null)
returns void language plpgsql set search_path='' as $$
begin
 if not exists(select 1 from pintart_private.push_config c where c.id=1 and c.enabled and c.public_key is not null) then return; end if;
 if expires_at<=now() or not_before>=expires_at then return;end if;
 insert into pintart_private.push_events(event_key,audience,client_id,category,title,body,source,subject_id,expected,not_before,expires_at,target_device)
 values(event_key,audience,client_id,category,title,body,source,subject_id,expected,not_before,expires_at,target_device)
 on conflict on constraint push_events_event_key_key do nothing;
end $$;
-- Centralize role-specific device operations. Ownership is derived exclusively
-- from a validated admin or phone session, never client-supplied identities.
create function pintart_private.push_device_action(aud text,uid uuid,cid text,rev integer,fingerprint bytea,action text,args jsonb)
returns jsonb language plpgsql set search_path='' as $$
declare cfg pintart_private.push_config%rowtype; d pintart_private.push_devices%rowtype; h bytea; ep text; pk text; ak text; cats text[]; tok text:=args->>'device_token';
begin
 if jsonb_typeof(args) is distinct from 'object' or octet_length(args::text)>8000 or uid is null then raise exception 'Dados inválidos.' using errcode='22023';end if;
 if tok is not null and tok!~'^[0-9a-f]{64}$' then raise exception 'Dispositivo inválido.' using errcode='22023';end if;
 h:=case when tok is not null then sha256(convert_to(tok,'UTF8')) end;
 if h is not null then select * into d from pintart_private.push_devices x where x.device_hash=h and x.audience=aud and x.owner_uid=uid and x.client_id is not distinct from cid and x.revision is not distinct from rev and x.identity_hash is not distinct from fingerprint;end if;
 select * into strict cfg from pintart_private.push_config where id=1;
 if action='status' then
  return jsonb_build_object('available',cfg.enabled and cfg.public_key is not null,'public_key',case when cfg.enabled then cfg.public_key end,'registered',d.id is not null,'categories',coalesce(d.categories,pintart_private.push_categories(aud)));
 end if;
 if h is null then raise exception 'Dispositivo inválido.' using errcode='22023';end if;
 if action='disable' then
  delete from pintart_private.push_devices x where x.id=d.id;
  return jsonb_build_object('ok',true);
 end if;
 if not cfg.enabled or cfg.public_key is null then raise exception 'Notificações ainda não liberadas.' using errcode='22023';end if;
 if action in ('subscribe','preferences') then
  if jsonb_typeof(args->'categories') is distinct from 'array' or jsonb_array_length(args->'categories')>8 then raise exception 'Preferências inválidas.' using errcode='22023';end if;
  select coalesce(array_agg(distinct q order by q),array[]::text[]) into cats from jsonb_array_elements_text(args->'categories') q;
  if not cats <@ pintart_private.push_categories(aud) then raise exception 'Preferências inválidas.' using errcode='22023';end if;
  if action='preferences' then
   if d.id is null then raise exception 'Ative as notificações neste aparelho.' using errcode='22023';end if;
   update pintart_private.push_devices set categories=cats where id=d.id;
   return jsonb_build_object('ok',true);
  end if;
  ep:=args#>>'{subscription,endpoint}';pk:=args#>>'{subscription,keys,p256dh}';ak:=args#>>'{subscription,keys,auth}';
  if not pintart_private.push_endpoint_valid(ep) or coalesce(pk,'') !~ '^B[A-Za-z0-9_-]{86}$' or coalesce(ak,'') !~ '^[A-Za-z0-9_-]{22}$' then raise exception 'Inscrição de notificações inválida ou navegador não suportado.' using errcode='22023';end if;
  -- Endpoint/key proof prevents adopting a different device's subscription.
  if exists(select 1 from pintart_private.push_devices x where x.endpoint=ep and (x.p256dh<>pk or x.auth_secret<>ak) and x.device_hash<>h) then raise exception 'Inscrição indisponível. Reative neste aparelho.' using errcode='22023';end if;
  if (select count(*) from pintart_private.push_devices x where x.audience=aud and x.owner_uid=uid and x.client_id is not distinct from cid and x.device_hash<>h and x.endpoint<>ep)>=10 then raise exception 'Limite de dez aparelhos. Desative um aparelho antigo.' using errcode='22023';end if;
  delete from pintart_private.push_devices x where x.device_hash=h or x.endpoint=ep;
  insert into pintart_private.push_devices(device_hash,audience,owner_uid,client_id,revision,identity_hash,endpoint,p256dh,auth_secret,categories)
  values(h,aud,uid,cid,rev,fingerprint,ep,pk,ak,cats);
  return jsonb_build_object('ok',true);
 elsif action='test' then
  select * into d from pintart_private.push_devices x where x.id=d.id for update;
  if d.id is null then raise exception 'Ative as notificações neste aparelho.' using errcode='22023';end if;
  if d.last_test_at>now()-interval '1 minute' then raise exception 'Aguarde um minuto antes de enviar outro teste.' using errcode='22023';end if;
  if (select count(*) from pintart_private.push_events e where e.target_device=d.id and e.source='test' and e.created_at>now()-interval '1 day')>=5 then raise exception 'Limite diário de testes atingido.' using errcode='22023';end if;
  update pintart_private.push_devices set last_test_at=now() where id=d.id;
  perform pintart_private.push_enqueue('test:'||gen_random_uuid(),aud,cid,'test','Pintart','Notificação de teste. Os avisos deste aparelho estão ativos.','test',d.id::text,null,now(),now()+interval '5 minutes',d.id);
  return jsonb_build_object('ok',true);
 end if;
 raise exception 'Operação inválida.' using errcode='22023';
end $$;
create function pintart_private.push_admin(action text,args jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then raise exception 'Segundo fator obrigatório.' using errcode='42501';end if;
 return pintart_private.push_device_action('admin',auth.uid(),null,null,null,action,args);
end $$;
create function pintart_private.push_customer(token text,action text,args jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare s pintart_private.phone_portal_session%rowtype;
begin
 if coalesce(token,'')!~'^[a-f0-9]{64}$' then return jsonb_build_object('session_expired',true);end if;
 select * into s from pintart_private.phone_portal_session where token_hash=sha256(convert_to(token,'UTF8')) for update;
 if not found or s.expires_at<=now() or s.last_used<=now()-interval '30 minutes' or not pintart_private.phone_portal_link_ok(s.client_id,s.user_id,s.revision,s.identity_hash) then return jsonb_build_object('session_expired',true);end if;
 update pintart_private.phone_portal_session set last_used=now() where token_hash=s.token_hash;
 return pintart_private.push_device_action('client',s.user_id,s.client_id,s.revision,s.identity_hash,action,args);
end $$;
-- Revocation capability can only remove the device, even after the session expires.
create function pintart_private.push_revoke(device_token text) returns boolean language plpgsql security definer set search_path='' as $$
begin
 if coalesce(device_token,'')~'^[0-9a-f]{64}$' then delete from pintart_private.push_devices where device_hash=sha256(convert_to(device_token,'UTF8'));end if;
 return true;
end $$;
create function public.pintart_push_admin(action text,args jsonb default '{}'::jsonb) returns jsonb language sql set search_path='' as $$ select pintart_private.push_admin(action,args) $$;
create function public.pintart_push_customer(token text,action text,args jsonb default '{}'::jsonb) returns jsonb language sql set search_path='' as $$ select pintart_private.push_customer(token,action,args) $$;
create function public.pintart_push_revoke(device_token text) returns boolean language sql set search_path='' as $$ select pintart_private.push_revoke(device_token) $$;

-- Existing relationship notices already account for rules, consent and timing.
create function pintart_private.push_relationship_event() returns trigger language plpgsql set search_path='' as $$
declare cat text; title text; body text;
begin
 case new.kind
 when 'confirmation' then cat:='agenda';title:='Agendamento confirmado';body:='Seu horário foi reservado. Confira os detalhes na Pintart.';
 when 'cancellation' then cat:='agenda';title:='Horário cancelado';body:='Confira seu histórico e os próximos horários.';
 when 'reschedule' then cat:='agenda';title:='Horário alterado';body:='Consulte a nova data e horário no aplicativo.';
 when 'reminder_24h' then cat:='reminders';title:='Seu atendimento está chegando';body:='Você tem um horário amanhã. Confira os detalhes.';
 when 'reminder_2h' then cat:='reminders';title:='Lembrete de atendimento';body:='Seu próximo atendimento está próximo. Confira o horário.';
 when 'slot_available' then cat:='waitlist';title:='Horário disponível';body:='Abra a Pintart para consultar a disponibilidade.';
 when 'payment_due' then cat:='payments';title:='Aviso de pagamento';body:='Consulte Meus pagamentos na Pintart.';
 when 'maintenance_7d' then cat:='reminders';title:='Lembrete de manutenção';body:='Consulte seus próximos cuidados na Pintart.';
 when 'maintenance_due' then cat:='reminders';title:='Lembrete de manutenção';body:='Consulte seus próximos cuidados na Pintart.';
 when 'maintenance_3d' then cat:='reminders';title:='Lembrete de manutenção';body:='Consulte seus próximos cuidados na Pintart.';
 else return new;
 end case;
 perform pintart_private.push_enqueue('relationship:'||new.event_key,'client',new.client_id,cat,title,body,'relationship',new.id::text,null,now(),least(new.expires_at,now()+interval '24 hours'));
 return new;
exception when others then raise warning 'Pintart push: relationship event could not be queued';return new;
end $$;
create trigger pintart_push_relationship after insert on pintart_private.relationship_notices for each row execute function pintart_private.push_relationship_event();

-- Only customer-originated actual changes notify the professional; no echo of
-- her own manual changes, and no duplicates from the portal request lifecycle.
create function pintart_private.push_appointment_event() returns trigger language plpgsql set search_path='' as $$
declare k text; title text; uid uuid:=auth.uid(); slot text:=to_char(new.appointment_date+new.start_time,'YYYY-MM-DD HH24:MI');
begin
 if uid is null or not pintart_private.portal_owner_ok(new.client_id,uid) or exists(select 1 from pintart_private.admins a where a.user_id=uid) then return new;end if;
 if tg_op='INSERT' and new.status in ('Pendente','Confirmado') then k:='created';title:='Novo agendamento online';
 elsif tg_op='UPDATE' then
  if new.status='Cancelado' and old.status is distinct from new.status then k:='cancelled';title:='Cliente cancelou um horário';
  elsif new.status in ('Pendente','Confirmado') and (new.appointment_date,new.start_time) is distinct from (old.appointment_date,old.start_time) then k:='rescheduled';title:='Cliente alterou um horário';
  elsif new.status='Confirmado' and old.status='Pendente' then k:='confirmed';title:='Agendamento confirmado';end if;
 end if;
 if k is not null then
  perform pintart_private.push_enqueue('appointment:'||new.id||':'||k||':'||gen_random_uuid(),'admin',null,'agenda',title,'Abra a Central de notificações para conferir os detalhes.','appointment',new.id,new.status||'|'||slot,now(),now()+interval '12 hours');
 end if;
 return new;
exception when others then raise warning 'Pintart push: appointment event could not be queued';return new;
end $$;
create trigger pintart_push_appointment after insert or update on pintart_core.appointments for each row execute function pintart_private.push_appointment_event();

-- Requests and waiting-list events with status transitions only. Pending cards
-- become stale automatically when approved/rejected before the dispatch.
create function pintart_private.push_request_event() returns trigger language plpgsql set search_path='' as $$
declare j jsonb:=to_jsonb(new); oldj jsonb; st text:=j->>'status'; kind text:=j->>'kind'; src text:=tg_table_name;
 aud text; cat text:='requests'; title text; body text; expected text:=st; id text:=j->>'id'; cid text:=j->>'client_id';
begin
 if tg_op='UPDATE' then oldj:=to_jsonb(old);if st is not distinct from oldj->>'status' and j->>'customer_decision' is not distinct from oldj->>'customer_decision' and not (src='portal_waitlist' and st='Ofertada' and (j->>'expires_at',j->>'offer_time',j->>'offer_date') is distinct from (oldj->>'expires_at',oldj->>'offer_time',oldj->>'offer_date')) then return new;end if;end if;
 if src='portal_requests' then
  if st='Solicitado' then aud:='admin';title:='Solicitação de agendamento';
  elsif st='Recusado' then aud:='client';cat:='agenda';title:='Atualização da solicitação';end if;
 elsif src='portal_changes' then
  if st='Solicitado' then aud:='admin';title:=case when kind='cancel' then 'Cancelamento solicitado' else 'Reagendamento solicitado' end;
  elsif st='Recusado' then aud:='client';cat:='agenda';title:='Atualização do pedido de alteração';end if;
 elsif src='portal_waitlist' then
  if st='Aguardando' then aud:='admin';title:='Nova cliente na lista de espera';
  elsif st='Ofertada' then aud:='client';cat:='waitlist';title:='Uma vaga está disponível';expected:=st||'|'||coalesce(j->>'expires_at','')||'|'||coalesce(j->>'offer_time','')||'|'||coalesce(j->>'offer_date','');
  elsif st='Aceita' then aud:='admin';title:='Cliente aceitou uma vaga';end if;
 elsif src='special_schedule_requests' then
  if tg_op='INSERT' then aud:='admin';title:='Pedido de horário especial';
  elsif j->>'customer_decision' is distinct from oldj->>'customer_decision' then aud:='admin';title:='Resposta ao horário especial';expected:=st||'|'||coalesce(j->>'customer_decision','');
  else aud:='client';cat:='agenda';title:='Resposta ao horário especial';end if;
 elsif src='cashback_requests' then
  if st='Solicitado' then aud:='admin';title:='Solicitação de cashback';
  elsif st in ('Aprovado','Recusado') then aud:='client';cat:='payments';title:='Atualização de cashback';end if;
 end if;
 if aud is null then return new;end if;
 body:=case when aud='admin' then 'Abra a Central de notificações para conferir.' when src='portal_waitlist' then 'Abra Meus agendamentos para conferir e responder.' else 'Abra a Pintart para consultar os detalhes.' end;
 perform pintart_private.push_enqueue(src||':'||id||':'||coalesce(expected,'')||':'||gen_random_uuid(),aud,case when aud='client' then cid end,cat,title,body,src,id,expected,now(),
 case when src='portal_waitlist' and st='Ofertada' then least(coalesce((j->>'expires_at')::timestamptz,now()+interval '1 hour'),now()+interval '12 hours') else now()+interval '12 hours' end);
 return new;
exception when others then raise warning 'Pintart push: request event could not be queued';return new;
end $$;
create trigger pintart_push_requests after insert or update on pintart_private.portal_requests for each row execute function pintart_private.push_request_event();
create trigger pintart_push_changes after insert or update on pintart_private.portal_changes for each row execute function pintart_private.push_request_event();
create trigger pintart_push_waitlist after insert or update on pintart_private.portal_waitlist for each row execute function pintart_private.push_request_event();
create trigger pintart_push_special after insert or update on pintart_private.special_schedule_requests for each row execute function pintart_private.push_request_event();
create trigger pintart_push_cashback after insert or update on pintart_private.cashback_requests for each row execute function pintart_private.push_request_event();

-- Studio communications: only active notices, scheduled for their actual start
-- date. The hash identifies the published content revision without exposing it.
create function pintart_private.push_studio_notice() returns trigger language plpgsql set search_path='' as $$
declare j jsonb:=new.attributes; starts timestamptz; ends timestamptz; fingerprint text;
begin
 if new.collection<>'notices' or j->'active' is distinct from 'true'::jsonb or not pintart_private.valid_date(j->>'start') or not pintart_private.valid_date(j->>'end') then return new;end if;
 if tg_op='UPDATE' and old.attributes is not distinct from j then return new;end if;
 starts:=greatest(now(),(j->>'start')::date::timestamp at time zone 'America/Sao_Paulo');
 ends:=((j->>'end')::date+1)::timestamp at time zone 'America/Sao_Paulo';
 fingerprint:=encode(sha256(convert_to(j::text,'UTF8')),'hex');
 perform pintart_private.push_enqueue('studio:'||new.row_id||':'||fingerprint,'all_clients',null,'announcements','Comunicado da Pintart','Há um novo comunicado do estúdio. Abra o aplicativo para ler.','studio',new.row_id,fingerprint,starts,ends);
 return new;
exception when others then raise warning 'Pintart push: studio notice could not be queued';return new;
end $$;
create trigger pintart_push_studio_notice after insert or update on pintart_core.flex_records for each row execute function pintart_private.push_studio_notice();

create function pintart_private.push_event_valid(e pintart_private.push_events) returns boolean language plpgsql stable set search_path='' as $$
begin
 if e.expires_at<=now() or e.not_before>now() then return false;end if;
 case e.source
 when 'test' then return true;
 when 'daily_admin' then return true;
 when 'relationship' then return exists(select 1 from pintart_private.relationship_notices n where n.id::text=e.subject_id and n.client_id=e.client_id and n.read_at is null and pintart_private.relationship_notice_valid(n));
 when 'appointment' then return exists(select 1 from pintart_core.appointments a where a.id=e.subject_id and a.status||'|'||to_char(a.appointment_date+a.start_time,'YYYY-MM-DD HH24:MI')=e.expected);
 when 'portal_requests' then return exists(select 1 from pintart_private.portal_requests r where r.id::text=e.subject_id and r.status=e.expected and (e.client_id is null or r.client_id=e.client_id));
 when 'portal_changes' then return exists(select 1 from pintart_private.portal_changes r where r.id::text=e.subject_id and r.status=e.expected and (e.client_id is null or r.client_id=e.client_id));
 when 'portal_waitlist' then return exists(select 1 from pintart_private.portal_waitlist r where r.id::text=e.subject_id and (r.status=e.expected or r.status||'|'||coalesce(to_jsonb(r)->>'expires_at','')||'|'||coalesce(to_jsonb(r)->>'offer_time','')||'|'||coalesce(to_jsonb(r)->>'offer_date','')=e.expected) and (e.client_id is null or r.client_id=e.client_id) and (r.status<>'Ofertada' or r.expires_at>now()));
 when 'special_schedule_requests' then return exists(select 1 from pintart_private.special_schedule_requests r where r.id::text=e.subject_id and (r.status=e.expected or r.status||'|'||coalesce(to_jsonb(r)->>'customer_decision','')=e.expected) and (e.client_id is null or r.client_id=e.client_id));
 when 'cashback_requests' then return exists(select 1 from pintart_private.cashback_requests r where r.id::text=e.subject_id and r.status=e.expected and (e.client_id is null or r.client_id=e.client_id));
 when 'studio' then return exists(select 1 from pintart_core.flex_records r where r.collection='notices' and r.row_id=e.subject_id and r.attributes->'active'='true'::jsonb and encode(sha256(convert_to(r.attributes::text,'UTF8')),'hex')=e.expected);
 else return false;
 end case;
end $$;
create function pintart_private.push_transport(action text,args jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare cfg pintart_private.push_config%rowtype; rows jsonb; d pintart_private.push_deliveries%rowtype; outcome text; code integer; requested_id uuid; requested_lease uuid;
begin
 if coalesce(auth.jwt()->>'role','')<>'service_role' then raise exception 'Worker only.' using errcode='42501';end if;
 if action='claim' then
  if coalesce(args->>'challenge','')!~'^[0-9a-f]{64}$' then return jsonb_build_object('authorized',false);end if;
  select * into strict cfg from pintart_private.push_config where id=1 for update;
  if cfg.challenge_hash is distinct from sha256(convert_to(args->>'challenge','UTF8')) or cfg.challenge_until is null or cfg.challenge_until<now() or cfg.challenge_used_at is not null then return jsonb_build_object('authorized',false);end if;
  update pintart_private.push_config set challenge_used_at=now() where id=1;
  if not cfg.enabled or cfg.public_key is distinct from args->>'public_key' then return jsonb_build_object('authorized',true,'items','[]'::jsonb);end if;
  delete from pintart_private.push_devices x where not pintart_private.push_device_valid(x);
  -- One row per device/event; never deliver historical events after an opt-in.
  insert into pintart_private.push_deliveries(event_id,device_id)
  select e.id,x.id from pintart_private.push_events e join pintart_private.push_devices x on
   ((e.audience='admin' and x.audience='admin') or (e.audience='client' and x.audience='client' and x.client_id=e.client_id) or (e.audience='all_clients' and x.audience='client'))
   and x.enabled_at<=greatest(e.created_at,e.not_before) and (e.target_device is null or e.target_device=x.id)
   and (e.category='test' or e.category=any(x.categories))
  where e.not_before<=now() and e.expires_at>now() and pintart_private.push_event_valid(e)
  on conflict(event_id,device_id) do nothing;
  update pintart_private.push_deliveries z set status='expired',finished_at=now(),lease_id=null,lease_until=null
   from pintart_private.push_events e,pintart_private.push_devices x where e.id=z.event_id and x.id=z.device_id and z.status in ('queued','sending')
   and (not pintart_private.push_event_valid(e) or (e.category<>'test' and not(e.category=any(x.categories))) or z.attempts>=3 and z.lease_until<=now());
  with picked as (
   select z.id from pintart_private.push_deliveries z join pintart_private.push_events e on e.id=z.event_id
    where (z.status='queued' or z.status='sending' and z.lease_until<now()) and z.attempts<3 and z.next_attempt<=now()
     and e.expires_at>now() order by case when e.category='test' then 0 else 1 end,e.created_at,z.id limit 20 for update of z skip locked
  ), claimed as (
   update pintart_private.push_deliveries z set status='sending',attempts=z.attempts+1,lease_until=now()+interval '3 minutes',lease_id=gen_random_uuid()
    from picked where z.id=picked.id returning z.*
  )
  select coalesce(jsonb_agg(jsonb_build_object('id',z.id,'lease',z.lease_id,'event',e.id,'endpoint',x.endpoint,'p256dh',x.p256dh,'auth',x.auth_secret,
    'title',e.title,'body',e.body,'role',x.audience,'expires_at',e.expires_at)), '[]'::jsonb) into rows
    from claimed z join pintart_private.push_events e on e.id=z.event_id join pintart_private.push_devices x on x.id=z.device_id;
  return jsonb_build_object('authorized',true,'items',rows);
 elsif action='finish' then
  requested_id:=(args->>'id')::uuid;requested_lease:=(args->>'lease')::uuid;outcome:=args->>'outcome';code:=(args->>'status_code')::integer;
  if outcome not in ('sent','retry','expired','failed') then raise exception 'Resultado inválido.' using errcode='22023';end if;
  select * into d from pintart_private.push_deliveries where id=requested_id and lease_id=requested_lease and status='sending' for update;
  if not found then return jsonb_build_object('ok',false);end if;
  if outcome='expired' then delete from pintart_private.push_devices where id=d.device_id;return jsonb_build_object('ok',true);end if;
  update pintart_private.push_deliveries set status=case when outcome='retry' and attempts<3 then 'queued' when outcome='sent' then 'sent' else 'failed' end,
   next_attempt=now()+interval '2 minutes'*greatest(1,d.attempts),lease_id=null,lease_until=null,status_code=code,
   finished_at=case when outcome='retry' and attempts<3 then null else now() end where id=d.id;
  return jsonb_build_object('ok',true);
 end if;
 raise exception 'Operação inválida.' using errcode='22023';
end $$;
create function public.pintart_push_transport(action text,args jsonb default '{}'::jsonb) returns jsonb language sql set search_path='' as $$ select pintart_private.push_transport(action,args) $$;

-- Called by the project's existing pg_cron/pg_net model. Starts no HTTP request
-- until explicitly configured, enabled, and there is a relevant unsent event.
create function pintart_private.push_tick() returns void language plpgsql set search_path='' as $$
declare cfg pintart_private.push_config%rowtype; token text; t date:=(now() at time zone 'America/Sao_Paulo')::date; local_time time:=(now() at time zone 'America/Sao_Paulo')::time;
begin
 if not pg_try_advisory_xact_lock(hashtextextended('pintart_push_tick',0)) then return;end if;
 select * into strict cfg from pintart_private.push_config where id=1;
 if not cfg.enabled or cfg.public_key is null or cfg.dispatch_url is null then return;end if;
 delete from pintart_private.push_events where expires_at<now()-interval '7 days';
 if not exists(select 1 from pintart_private.push_devices) then return;end if;
 if local_time>=time '09:00' and local_time<time '18:00' then
  if exists(select 1 from pintart_private.automation_alerts a where a.status='open') then
   perform pintart_private.push_enqueue('daily:admin:reminders:'||t,'admin',null,'reminders','Lembretes do estúdio','Há lembretes de gestão para consultar na Pintart.','daily_admin',t::text,null,now(),((t+1)::timestamp at time zone 'America/Sao_Paulo'));
  end if;
  if exists(select 1 from pintart_core.ledger_entries l where l.status='A pagar' and l.entry_date<=t) then
   perform pintart_private.push_enqueue('daily:admin:payments:'||t,'admin',null,'payments','Contas do estúdio','Consulte as contas a pagar na gestão.','daily_admin',t::text,null,now(),((t+1)::timestamp at time zone 'America/Sao_Paulo'));
  end if;
 end if;
 if cfg.challenge_until>now() and cfg.challenge_used_at is null then return;end if;
 if not exists(select 1 from pintart_private.push_events e join pintart_private.push_devices x on
  ((e.audience='admin' and x.audience='admin') or (e.audience='client' and x.audience='client' and x.client_id=e.client_id) or (e.audience='all_clients' and x.audience='client'))
  and x.enabled_at<=greatest(e.created_at,e.not_before) and (e.target_device is null or e.target_device=x.id)
  and (e.category='test' or e.category=any(x.categories))
  left join pintart_private.push_deliveries z on z.event_id=e.id and z.device_id=x.id
  where e.expires_at>now() and e.not_before<=now() and pintart_private.push_event_valid(e) and pintart_private.push_device_valid(x)
  and (z.id is null or z.attempts<3 and z.next_attempt<=now() and (z.status='queued' or z.status='sending' and z.lease_until<now()))) then return;end if;
 token:=encode(extensions.gen_random_bytes(32),'hex');
 update pintart_private.push_config set challenge_hash=sha256(convert_to(token,'UTF8')),challenge_until=now()+interval '2 minutes',challenge_used_at=null where id=1;
 perform net.http_post(url:=cfg.dispatch_url,body:=jsonb_build_object('challenge',token),headers:='{"Content-Type":"application/json"}'::jsonb,timeout_milliseconds:=90000);
end $$;

-- Explicit grants; direct table access stays prohibited. Public wrappers are
-- security invoker; the private entrypoints enforce account ownership.
revoke all on function pintart_private.push_categories(text),pintart_private.push_endpoint_valid(text),pintart_private.push_device_valid(pintart_private.push_devices),pintart_private.push_enqueue(text,text,text,text,text,text,text,text,text,timestamptz,timestamptz,uuid),pintart_private.push_device_action(text,uuid,text,integer,bytea,text,jsonb),pintart_private.push_admin(text,jsonb),pintart_private.push_customer(text,text,jsonb),pintart_private.push_revoke(text),pintart_private.push_relationship_event(),pintart_private.push_appointment_event(),pintart_private.push_request_event(),pintart_private.push_studio_notice(),pintart_private.push_event_valid(pintart_private.push_events),pintart_private.push_transport(text,jsonb),pintart_private.push_tick() from public,anon,authenticated;
revoke all on function public.pintart_push_admin(text,jsonb),public.pintart_push_customer(text,text,jsonb),public.pintart_push_revoke(text),public.pintart_push_transport(text,jsonb) from public,anon,authenticated;
grant execute on function pintart_private.push_admin(text,jsonb),public.pintart_push_admin(text,jsonb) to authenticated;
grant execute on function pintart_private.push_customer(text,text,jsonb),public.pintart_push_customer(text,text,jsonb),pintart_private.push_revoke(text),public.pintart_push_revoke(text) to anon,authenticated;
grant execute on function pintart_private.push_transport(text,jsonb),public.pintart_push_transport(text,jsonb) to service_role;
