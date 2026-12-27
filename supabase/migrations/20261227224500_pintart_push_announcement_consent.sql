-- General announcements require explicit per-publication consent. Direct notifications remain client-ID bound.
create or replace function pintart_private.push_device_valid(d pintart_private.push_devices) returns boolean language sql stable set search_path='' as $$
 select case when d.audience='client' then pintart_private.phone_portal_link_ok(d.client_id,d.owner_uid,d.revision,d.identity_hash) and not exists(select 1 from pintart_core.record_shape r where r.collection='clients' and r.row_id=d.client_id and nullif(r.extras->>'archivedAt','') is not null)
 else exists(select 1 from auth.users u join pintart_private.admins a on a.user_id=u.id and a.email=lower(u.email)
 where u.id=d.owner_uid and u.email_confirmed_at is not null and (u.banned_until is null or u.banned_until<now())) end
$$;
create or replace function pintart_private.push_studio_notice() returns trigger language plpgsql set search_path='' as $$
declare j jsonb:=new.attributes; starts timestamptz; ends timestamptz; fingerprint text;
begin
 if new.collection<>'notices' or coalesce(j->>'pushNoticeToken','') !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' or nullif(j->>'archivedAt','') is not null or j->'active' is distinct from 'true'::jsonb or not pintart_private.valid_date(j->>'start') or not pintart_private.valid_date(j->>'end') then return new;end if;
 if tg_op='UPDATE' and old.attributes->>'pushNoticeToken' is not distinct from j->>'pushNoticeToken' then return new;end if;
 starts:=greatest(now(),(j->>'start')::date::timestamp at time zone 'America/Sao_Paulo');
 ends:=((j->>'end')::date+1)::timestamp at time zone 'America/Sao_Paulo';
 fingerprint:=encode(sha256(convert_to(j::text,'UTF8')),'hex');
 perform pintart_private.push_enqueue('studio:'||new.row_id||':'||(j->>'pushNoticeToken'),'all_clients',null,'announcements','Comunicado da Pintart','Há um novo comunicado do estúdio. Abra o aplicativo para ler.','studio',new.row_id,fingerprint,starts,ends);
 return new;
exception when others then raise warning 'Pintart push: studio notice could not be queued';return new;
end $$;
create or replace function pintart_private.push_event_valid(e pintart_private.push_events) returns boolean language plpgsql stable set search_path='' as $$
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
 when 'studio' then return exists(select 1 from pintart_core.flex_records r where r.collection='notices' and r.row_id=e.subject_id and r.attributes->'active'='true'::jsonb and nullif(r.attributes->>'archivedAt','') is null and coalesce(r.attributes->>'pushNoticeToken','') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' and e.event_key='studio:'||r.row_id||':'||(r.attributes->>'pushNoticeToken') and encode(sha256(convert_to(r.attributes::text,'UTF8')),'hex')=e.expected);
 else return false;
 end case;
end $$;

ALTER TABLE pintart_private.push_events ADD CONSTRAINT push_broadcast_only_approved_announcement CHECK (audience <> 'all_clients' OR (source='studio' AND category='announcements'));
