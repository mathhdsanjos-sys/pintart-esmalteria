-- Appointment centre: immutable provenance, presence confirmation separate from reserved slot,
-- server-audited timeline. No changes to appointment availability, payments or the existing snapshot.
create table pintart_private.appointment_tracking (
 appointment_id text primary key,
 client_id text not null,
 created_at timestamptz,
 origin text not null check(origin in ('online','manual','unknown')),
 professional text,
 creator_uid uuid,
 presence_status text not null default 'pending' check(presence_status in ('pending','confirmed')),
 presence_updated_at timestamptz,
 presence_actor uuid
);
alter table pintart_private.appointment_tracking enable row level security;
revoke all on table pintart_private.appointment_tracking from public,anon,authenticated;
create index if not exists pintart_appointment_tracking_client_idx on pintart_private.appointment_tracking(client_id,created_at desc);
create index if not exists pintart_history_appointment_lookup on pintart_private.client_history_events(client_id,source_id,source,occurred_at desc);

create or replace function pintart_private.appointment_professional()
returns text language sql stable set search_path='' as $$
 select nullif(left(trim(value#>>'{}'),150),'') from pintart_core.document_properties where section='settings' and property='professional' limit 1
$$;

-- Historical actor labels are only emitted where an authenticated role can be verified.
create or replace function pintart_private.appointment_actor_origin(cid text,uid uuid,at_time timestamptz)
returns text language sql stable set search_path='' as $$
 select case when uid is null then 'unknown'
 when exists(select 1 from pintart_private.admins a where a.user_id=uid and a.granted_at<=at_time) then 'manual'
 when exists(select 1 from pintart_private.portal_requests r where r.client_id=cid and r.owner_uid=uid)
   or coalesce(pintart_private.portal_owner_ok(cid,uid),false) then 'online'
 else 'unknown' end
$$;

-- Backfill ONLY when a real linked portal request or a recorded creation proves the origin.
insert into pintart_private.appointment_tracking(appointment_id,client_id,created_at,origin,professional,creator_uid)
select a.id,a.client_id,coalesce(r.created_at,h.occurred_at),
 case when r.id is not null then 'online' when h.id is not null then pintart_private.appointment_actor_origin(a.client_id,h.actor,h.occurred_at) else 'unknown' end,
 pintart_private.appointment_professional(),coalesce(r.owner_uid,h.actor)
from pintart_core.appointments a
left join lateral (select pr.id,pr.created_at,pr.owner_uid from pintart_private.portal_requests pr where pr.appointment_id=a.id and pr.client_id=a.client_id order by pr.created_at,pr.id limit 1) r on true
left join lateral (select he.id,he.occurred_at,he.actor from pintart_private.client_history_events he where he.client_id=a.client_id and he.source='appointments' and he.source_id=a.id and he.operation='insert' order by he.occurred_at,he.id limit 1) h on true;

create or replace function pintart_private.appointment_tracking_history()
returns trigger language plpgsql security definer set search_path='' as $$
declare b jsonb;n jsonb;
begin
 if tg_op='UPDATE' then b:=to_jsonb(old)-array['creator_uid','presence_actor'];end if;
 n:=to_jsonb(new)-array['creator_uid','presence_actor'];
 if b is not distinct from n then return null;end if;
 insert into pintart_private.client_history_events(client_id,source,source_id,operation,actor,before_data,after_data)
 values(new.client_id,'appointment_tracking',new.appointment_id,lower(tg_op),auth.uid(),b,n);
 return null;
end $$;
create trigger pintart_appointment_tracking_history after insert or update on pintart_private.appointment_tracking for each row execute function pintart_private.appointment_tracking_history();

create or replace function pintart_private.track_appointment()
returns trigger language plpgsql security definer set search_path='' as $$
declare uid uuid:=auth.uid(); origin_code text; req record;
begin
 if tg_op='INSERT' then
  select r.created_at,r.owner_uid into req from pintart_private.portal_requests r where r.appointment_id=new.id and r.client_id=new.client_id order by r.created_at,r.id limit 1;
  origin_code:=case when found then 'online' when uid is not null and pintart_private.is_admin() and auth.jwt()->>'aal'='aal2' then 'manual'
   when uid is not null and not pintart_private.is_admin() and pintart_private.portal_owner_ok(new.client_id,uid) then 'online' else 'unknown' end;
  insert into pintart_private.appointment_tracking(appointment_id,client_id,created_at,origin,professional,creator_uid)
  values(new.id,new.client_id,coalesce(req.created_at,clock_timestamp()),origin_code,pintart_private.appointment_professional(),coalesce(req.owner_uid,uid))
  on conflict(appointment_id) do nothing;
 elsif (old.appointment_date,old.start_time) is distinct from (new.appointment_date,new.start_time) then
  -- A previous presence confirmation pertains to the former slot, not the new one.
  update pintart_private.appointment_tracking set presence_status='pending',presence_updated_at=clock_timestamp(),presence_actor=uid
  where appointment_id=new.id and client_id=new.client_id and presence_status='confirmed';
 end if;
 return null;
end $$;
create trigger pintart_track_appointment after insert or update of appointment_date,start_time on pintart_core.appointments for each row execute function pintart_private.track_appointment();

-- For a portal request approved by staff, the original request still proves the client's authorship.
create or replace function pintart_private.track_portal_booking_origin()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.appointment_id is null then return null;end if;
 if tg_op='UPDATE' and old.appointment_id is not distinct from new.appointment_id then return null;end if;
 update pintart_private.appointment_tracking t set origin='online',created_at=new.created_at,creator_uid=new.owner_uid
 where t.appointment_id=new.appointment_id and t.client_id=new.client_id
 and exists(select 1 from pintart_core.appointments a where a.id=t.appointment_id and a.client_id=t.client_id)
 and (t.origin<>'online' or t.created_at is null or new.created_at<t.created_at);
 return null;
end $$;
create trigger pintart_track_portal_booking after insert or update of appointment_id on pintart_private.portal_requests for each row execute function pintart_private.track_portal_booking_origin();

-- Preserve the scheduled time at the moment attendance was recorded, so historical lateness
-- cannot change if a later correction moves an appointment.
create or replace function pintart_private.track_appointment_attendance()
returns trigger language plpgsql security definer set search_path='' as $$
declare old_att jsonb; new_att jsonb; a pintart_core.appointments%rowtype;
begin
 if new.collection<>'appointments' then return null;end if;
 if tg_op='UPDATE' then old_att:=old.extras->'attendance';end if;
 new_att:=new.extras->'attendance';
 if coalesce(old_att,'{}')=coalesce(new_att,'{}') then return null;end if;
 select * into a from pintart_core.appointments where id=new.row_id;
 if not found then return null;end if;
 insert into pintart_private.client_history_events(client_id,source,source_id,operation,actor,before_data,after_data)
 values(a.client_id,'appointment_attendance',a.id,case when old_att is null then 'insert' else 'update' end,auth.uid(),
 jsonb_build_object('scheduled_date',a.appointment_date,'scheduled_time',to_char(a.start_time,'HH24:MI'),'attendance',pintart_private.attendance_public(old_att,a.start_time)),
 jsonb_build_object('scheduled_date',a.appointment_date,'scheduled_time',to_char(a.start_time,'HH24:MI'),'attendance',pintart_private.attendance_public(new_att,a.start_time)));
 return null;
end $$;
create trigger pintart_track_appointment_attendance after insert or update of extras on pintart_core.record_shape for each row execute function pintart_private.track_appointment_attendance();

-- Only the explicitly allowed, non-private tracking fields are projected into the customer's own portal.
create or replace function pintart_private.appointment_public_timeline(cid text,aid text)
returns jsonb language sql stable set search_path='' as $$
 select coalesce(jsonb_agg(item order by occurred_at,id),'[]') from (
 select h.id,h.occurred_at,
 jsonb_strip_nulls(jsonb_build_object('when',h.occurred_at,'actor_origin',pintart_private.appointment_actor_origin(cid,h.actor,h.occurred_at))
 ||case
 when h.source='appointments' and (h.before_data->>'appointment_date',h.before_data->>'start_time') is distinct from (h.after_data->>'appointment_date',h.after_data->>'start_time') then
  jsonb_build_object('kind','reschedule','old_date',h.before_data->>'appointment_date','old_time',left(h.before_data->>'start_time',5),'new_date',h.after_data->>'appointment_date','new_time',left(h.after_data->>'start_time',5))
 when h.source='appointments' then jsonb_build_object('kind','status','old_status',h.before_data->>'status','new_status',h.after_data->>'status')
 when h.source='appointment_tracking' then jsonb_build_object('kind','presence','old_status',h.before_data->>'presence_status','new_status',h.after_data->>'presence_status')
 when h.source='appointment_attendance' then jsonb_build_object('kind','attendance','date',h.after_data->'scheduled_date','time',h.after_data->'scheduled_time','attendance',h.after_data->'attendance')
 else '{}'::jsonb end) item
 from pintart_private.client_history_events h
 where h.client_id=cid and h.source_id=aid and (
  (h.source='appointments' and h.operation='update' and ((h.before_data->>'appointment_date',h.before_data->>'start_time',h.before_data->>'status') is distinct from (h.after_data->>'appointment_date',h.after_data->>'start_time',h.after_data->>'status')))
  or (h.source='appointment_tracking' and h.operation='update' and h.before_data->>'presence_status' is distinct from h.after_data->>'presence_status')
  or h.source='appointment_attendance')
 ) q
$$;

create or replace function pintart_private.appointment_public_tracking(cid text,aid text)
returns jsonb language sql stable set search_path='' as $$
 select coalesce((select jsonb_build_object('origin',t.origin,'created_at',t.created_at,'professional',coalesce(t.professional,pintart_private.appointment_professional()),'presence_status',t.presence_status,'presence_updated_at',t.presence_updated_at) from pintart_private.appointment_tracking t where t.appointment_id=aid and t.client_id=cid),jsonb_build_object('origin','unknown','presence_status','pending','professional',pintart_private.appointment_professional()))
$$;

-- AAL2-only private admin API. Presence status is never sent into the appointment state save.
create or replace function pintart_private.appointment_center_dispatch(args jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare action text:=coalesce(args->>'action','list'); aid text:=args->>'appointment_id'; desired text:=args->>'presence_status'; a pintart_core.appointments%rowtype; result jsonb;
begin
 if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then raise exception 'Acesso administrativo com segundo fator obrigatório.' using errcode='42501';end if;
 if action='list' then
  -- The management snapshot already contains the appointments; only their tracking metadata
  -- and latest actual change are required here. No client secrets or free-text notes.
  select coalesce(jsonb_agg(jsonb_build_object('id',a0.id,'client_id',a0.client_id,'tracking',pintart_private.appointment_public_tracking(a0.client_id,a0.id),
   'last_change',(select j from jsonb_array_elements(pintart_private.appointment_public_timeline(a0.client_id,a0.id)) with ordinality q(j,ord) where j->>'kind' in ('reschedule','status') order by ord desc limit 1),
   'pending_change',(select jsonb_build_object('id',c.id,'kind',c.kind,'created_at',c.created_at,'new_date',c.new_date,'new_time',left(c.new_time::text,5)) from pintart_private.portal_changes c where c.appointment_id=a0.id and c.client_id=a0.client_id and c.status='Solicitado' order by c.created_at desc limit 1)) order by a0.appointment_date desc,a0.start_time desc),'[]') into result from pintart_core.appointments a0;
  return result;
 elsif action='set_presence' then
  if desired not in ('pending','confirmed') or desired is null or aid is null then raise exception 'Confirmação inválida.' using errcode='22023';end if;
  -- Same lock order as booking/administrative saves; no reservation status is modified.
  perform 1 from pintart_private.state_head where id=1 for share;
  select * into a from pintart_core.appointments where id=aid for update;
  if not found or a.status not in ('Pendente','Confirmado') then raise exception 'Atendimento encerrado ou indisponível.' using errcode='22023';end if;
  if args->>'expected_date' is distinct from a.appointment_date::text or args->>'expected_time' is distinct from to_char(a.start_time,'HH24:MI') then raise exception 'O horário mudou. Atualize antes de confirmar presença.' using errcode='40001';end if;
  update pintart_private.appointment_tracking set presence_status=desired,presence_updated_at=clock_timestamp(),presence_actor=auth.uid()
  where appointment_id=aid and client_id=a.client_id and presence_status is distinct from desired;
  if not exists(select 1 from pintart_private.appointment_tracking where appointment_id=aid and client_id=a.client_id) then raise exception 'Registro de agendamento indisponível.' using errcode='40001';end if;
  return pintart_private.appointment_public_tracking(a.client_id,aid);
 else raise exception 'Operação inválida.' using errcode='22023';end if;
end $$;

revoke all on function pintart_private.appointment_professional(),pintart_private.appointment_actor_origin(text,uuid,timestamptz),pintart_private.appointment_tracking_history(),pintart_private.track_appointment(),pintart_private.track_portal_booking_origin(),pintart_private.track_appointment_attendance(),pintart_private.appointment_public_timeline(text,text),pintart_private.appointment_public_tracking(text,text),pintart_private.appointment_center_dispatch(jsonb) from public,anon,authenticated;
grant execute on function pintart_private.appointment_center_dispatch(jsonb) to authenticated;
create or replace function public.pintart_appointment_center(args jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path='' as $$ select pintart_private.appointment_center_dispatch(args) $$;
revoke all on function public.pintart_appointment_center(jsonb) from public,anon;
grant execute on function public.pintart_appointment_center(jsonb) to authenticated;

do $migration$
declare old_def text;new_def text;
begin
 old_def:=pg_get_functiondef('pintart_private.portal_gateway(text,jsonb)'::regprocedure);
 new_def:=replace(old_def,$anchor$'title',e.title,'message',e.message,'created_at',e.created_at$anchor$,$body$'title',e.title,'kind',e.kind,'message',e.message,'created_at',e.created_at$body$);
 if old_def=new_def then raise exception 'Admin events base inesperado';end if;
 new_def:=replace(new_def,$anchor$x||jsonb_build_object('duration',ap->'duration'$anchor$,$body$x||jsonb_build_object('tracking',pintart_private.appointment_public_tracking(pintart_private.portal_identity(),x->>'id'),'timeline',pintart_private.appointment_public_timeline(pintart_private.portal_identity(),x->>'id'),'duration',ap->'duration'$body$);
 if position('appointment_public_timeline(pintart_private.portal_identity()' in new_def)=0 then raise exception 'Gateway histórico base inesperado';end if;
 execute new_def;
 -- Preserve all recorded appointments in the client's history, including older visits.
 old_def:=pg_get_functiondef('pintart_private.portal_dispatch(text,jsonb)'::regprocedure);
 new_def:=replace(old_def,$anchor$and (a.appointment_date >= (now() at time zone 'America/Sao_Paulo')::date or a.id in (select h.id from pintart_core.appointments h where h.client_id=cid and h.appointment_date<(now() at time zone 'America/Sao_Paulo')::date order by h.appointment_date desc,h.start_time desc limit 100)) order by a.appointment_date desc,a.start_time desc$anchor$,$body$order by a.appointment_date desc,a.start_time desc$body$);
 if old_def=new_def then raise exception 'Histórico base inesperado';end if;
 execute new_def;
end $migration$;
