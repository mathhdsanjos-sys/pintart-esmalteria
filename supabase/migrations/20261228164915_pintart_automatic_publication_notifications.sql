-- Automatic notifications for public changes only; keep the existing Web Push transport.
create table pintart_private.publication_log (
 id uuid primary key default gen_random_uuid(),
 event_key text not null unique,
 kind text not null check(kind in ('forms','agenda','rules','prices','products','gallery','courses','services','news','studio')),
 title text not null,
 message text not null,
 ref_id text,
 fingerprint text,
 created_at timestamptz not null default now(),
 starts_at timestamptz not null,
 ends_at timestamptz not null
);
create table pintart_private.publication_reads (
 publication_id uuid not null references pintart_private.publication_log(id) on delete cascade,
 client_id text not null,
 read_at timestamptz not null default now(),
 primary key(publication_id,client_id)
);
alter table pintart_private.publication_log enable row level security;
alter table pintart_private.publication_reads enable row level security;
revoke all on pintart_private.publication_log,pintart_private.publication_reads from public,anon,authenticated;
create index publication_log_starts_idx on pintart_private.publication_log(starts_at,ends_at);
create index publication_reads_client_idx on pintart_private.publication_reads(client_id,publication_id);

create function pintart_private.publication_notice_fingerprint(j jsonb) returns text
language sql immutable set search_path='' as $$
 select encode(sha256(convert_to(jsonb_build_object('name',j->'name','text',j->'text','start',j->'start','end',j->'end','mandatory',coalesce(j->'mandatory','false'::jsonb))::text,'UTF8')),'hex')
$$;
create function pintart_private.publication_form_fingerprint(t pintart_private.form_templates) returns text
language sql stable set search_path='' as $$
 select extract(epoch from t.portal_published_at)::text||':'||t.revision::text
$$;
create function pintart_private.publication_current(p pintart_private.publication_log) returns boolean
language sql stable set search_path='' as $$
 select p.starts_at<=now() and p.ends_at>now() and
 case p.kind
 when 'forms' then exists(select 1 from pintart_private.form_templates t where t.id::text=p.ref_id and t.portal_published_at is not null and not t.archived and pintart_private.publication_form_fingerprint(t)=p.fingerprint)
 when 'news' then exists(select 1 from pintart_core.flex_records r where r.collection='notices' and r.row_id=p.ref_id and r.attributes->'active'='true'::jsonb and nullif(r.attributes->>'archivedAt','') is null and pintart_private.publication_notice_fingerprint(r.attributes)=p.fingerprint)
 else true end
$$;
alter table pintart_private.push_events drop constraint push_broadcast_only_approved_announcement;
alter table pintart_private.push_events add constraint push_broadcast_only_approved_announcement
 check(audience<>'all_clients' or (source in ('studio','publication') and category='announcements'));

create function pintart_private.publication_emit(k text, event_key text, ttl text, msg text, reference_id text default null, fingerprint text default null, starts timestamptz default now(), ends timestamptz default now()+interval '30 days', push_starts timestamptz default null)
returns void language plpgsql set search_path='' as $$
declare publication_id uuid; delivery_start timestamptz:=coalesce(push_starts,starts);
begin
 if starts>=ends or ends<=now() then return;end if;
 insert into pintart_private.publication_log(kind,event_key,title,message,ref_id,fingerprint,starts_at,ends_at)
 values(k,event_key,ttl,msg,reference_id,fingerprint,starts,ends)
 on conflict on constraint publication_log_event_key_key do nothing returning id into publication_id;
 if publication_id is null then return;end if;
 perform pintart_private.push_enqueue('publication:'||event_key,'all_clients',null,'announcements',ttl,msg,'publication',publication_id::text,null,delivery_start,least(ends,delivery_start+interval '24 hours'));
end $$;

-- Compare only public fields; ignoring clicks, reorder, drafts, internal stock and finance.
create function pintart_private.publication_state_kinds(p jsonb, prior jsonb) returns text[]
language plpgsql stable set search_path='' as $$
declare kinds text[]:='{}'; k text; s jsonb:=coalesce(p->'settings','{}'); old_s jsonb:=coalesce(prior->'settings','{}');
begin
 if s->'publicOpen'='true'::jsonb and (
   old_s->'publicOpen' is distinct from 'true'::jsonb
   or exists(select 1 from jsonb_array_elements_text(coalesce(s->'openMonths','["2026-12"]'::jsonb)) m
     where m>=to_char(now() at time zone 'America/Sao_Paulo','YYYY-MM') and not (coalesce(old_s->'openMonths','["2026-12"]'::jsonb) ? m))
 ) then kinds:=array_append(kinds,'agenda');end if;
 if coalesce(s->>'portalRules','') is distinct from coalesce(old_s->>'portalRules','')
 or coalesce(s->'cancelNoticeHours','24'::jsonb) is distinct from coalesce(old_s->'cancelNoticeHours','24'::jsonb)
 then kinds:=array_append(kinds,'rules');end if;
 if exists(select 1 from jsonb_array_elements(coalesce(p->'services','[]')) a
  join jsonb_array_elements(coalesce(prior->'services','[]')) b on b->>'id'=a->>'id'
  where pintart_private.portal_category_visible(p,a->>'id') and a->'price' is distinct from b->'price')
 or exists(select 1 from jsonb_array_elements(coalesce(p->'revisions','[]')) a
  where pintart_private.portal_category_visible(p,a->>'service')
  and not exists(select 1 from jsonb_array_elements(coalesce(prior->'revisions','[]')) b
  where b->>'id'=a->>'id' and b->'price' is not distinct from a->'price' and b->'date' is not distinct from a->'date' and b->'service' is not distinct from a->'service'))
 then kinds:=array_append(kinds,'prices');end if;
 if exists(select 1 from jsonb_array_elements(coalesce(p->'services','[]')) a
  where pintart_private.portal_category_visible(p,a->>'id')
  and not pintart_private.portal_category_visible(prior,a->>'id'))
 then kinds:=array_append(kinds,'services');end if;
 foreach k in array array['products','gallery','courses'] loop
  if k='products' and s->'shop' is distinct from 'true'::jsonb then continue;end if;
  if exists(select 1 from jsonb_array_elements(coalesce(p->k,'[]')) a
    where a->'active'='true'::jsonb and nullif(a->>'archivedAt','') is null and nullif(a->>'deletedAt','') is null
    and (
      (k='products' and old_s->'shop' is distinct from 'true'::jsonb)
      or not exists(select 1 from jsonb_array_elements(coalesce(prior->k,'[]')) b
       where b->>'id'=a->>'id' and b->'active'='true'::jsonb and nullif(b->>'archivedAt','') is null and nullif(b->>'deletedAt','') is null
       and (a-array['clicks','views','updatedAt','createdAt','order','ordinal','archivedWasActive'])=(b-array['clicks','views','updatedAt','createdAt','order','ordinal','archivedWasActive']))
    )) then kinds:=array_append(kinds,k);end if;
 end loop;
 if exists(select 1 from unnest(array['portalTitle','portalSubtitle','portalAbout','portalAddress','portalAdditional']) v
 where coalesce(s->>v,'') is distinct from coalesce(old_s->>v,'')) then kinds:=array_append(kinds,'studio');end if;
 return kinds;
end $$;

create function pintart_private.publication_state_changes(p jsonb, prior jsonb) returns void
language plpgsql set search_path='' as $$
declare k text; ttl text; msg text;
begin
 foreach k in array pintart_private.publication_state_kinds(p,prior) loop
  case k
   when 'agenda' then ttl:='Agenda liberada';msg:='Novos períodos estão disponíveis para agendamento. Confira na Pintart.';
   when 'rules' then ttl:='Regras do estúdio atualizadas';msg:='Consulte as novas orientações no portal da Pintart.';
   when 'prices' then ttl:='Tabela de preços atualizada';msg:='Há novos valores ou reajustes programados. Confira os serviços no portal.';
   when 'services' then ttl:='Novos serviços disponíveis';msg:='Confira as novidades nos serviços da Pintart.';
   when 'products' then ttl:='Novidades na vitrine';msg:='Há novos produtos ou informações atualizadas. Confira na loja da Pintart.';
   when 'gallery' then ttl:='Novas inspirações';msg:='Confira as novidades no álbum da Pintart.';
   when 'courses' then ttl:='Novidades do estúdio';msg:='Confira os cursos e novidades publicados na Pintart.';
   when 'studio' then ttl:='Informações do estúdio atualizadas';msg:='Confira as novidades no portal da Pintart.';
   else continue;
  end case;
  perform pintart_private.publication_emit(k,'state:'||txid_current()::text||':'||k,ttl,msg);
 end loop;
end $$;

create function pintart_private.publication_form_trigger() returns trigger
language plpgsql set search_path='' as $$
declare f text;
begin
 if new.portal_published_at is null or new.archived then return new;end if;
 if tg_op='UPDATE' and old.portal_published_at is not distinct from new.portal_published_at and old.revision=new.revision then return new;end if;
 f:=pintart_private.publication_form_fingerprint(new);
 perform pintart_private.publication_emit('forms','form:'||new.id::text||':'||f,'Ficha disponível na Pintart','Uma ficha foi publicada ou atualizada. Consulte seu portal.',new.id::text,f);
 return new;
exception when others then raise warning 'Pintart: falha ao enfileirar publicação de ficha (SQLSTATE %)',SQLSTATE;return new;
end $$;
create trigger pintart_publication_form after insert or update of portal_published_at,revision on pintart_private.form_templates for each row execute function pintart_private.publication_form_trigger();

create or replace function pintart_private.push_studio_notice() returns trigger language plpgsql set search_path='' as $$
declare j jsonb:=new.attributes; starts timestamptz; ends timestamptz; f text;
begin
 if new.collection<>'notices' or nullif(j->>'archivedAt','') is not null or j->'active' is distinct from 'true'::jsonb or not pintart_private.valid_date(j->>'start') or not pintart_private.valid_date(j->>'end') then return new;end if;
 f:=pintart_private.publication_notice_fingerprint(j);
 if tg_op='UPDATE' and old.attributes->'active'='true'::jsonb and nullif(old.attributes->>'archivedAt','') is null and pintart_private.publication_notice_fingerprint(old.attributes)=f then return new;end if;
 starts:=greatest(now(),(j->>'start')::date::timestamp at time zone 'America/Sao_Paulo');
 ends:=((j->>'end')::date+1)::timestamp at time zone 'America/Sao_Paulo';
 perform pintart_private.publication_emit('news','news:'||new.row_id||':'||txid_current()::text||':'||f,'Comunicado da Pintart','Há um novo comunicado do estúdio. Abra o portal para ler.',new.row_id,f,starts,ends);
 return new;
exception when others then raise warning 'Pintart: falha ao enfileirar comunicado (SQLSTATE %)',SQLSTATE;return new;
end $$;

create function pintart_private.publication_inspiration_trigger() returns trigger language plpgsql set search_path='' as $$
begin
 if new.published and (tg_op='INSERT' or not old.published) then
  perform pintart_private.publication_emit('gallery','shared:'||new.id::text||':'||txid_current()::text,'Novas inspirações','Confira as novidades no álbum da Pintart.');
 end if;
 return new;
exception when others then raise warning 'Pintart: falha ao enfileirar inspiração (SQLSTATE %)',SQLSTATE;return new;
end $$;
create trigger pintart_publication_inspiration after insert or update of published on pintart_private.customer_inspiration_uploads for each row execute function pintart_private.publication_inspiration_trigger();

revoke all on function pintart_private.publication_notice_fingerprint(jsonb),pintart_private.publication_form_fingerprint(pintart_private.form_templates),pintart_private.publication_current(pintart_private.publication_log),pintart_private.publication_emit(text,text,text,text,text,text,timestamptz,timestamptz,timestamptz),pintart_private.publication_state_kinds(jsonb,jsonb),pintart_private.publication_state_changes(jsonb,jsonb),pintart_private.publication_form_trigger(),pintart_private.publication_inspiration_trigger() from public,anon,authenticated;

CREATE OR REPLACE FUNCTION pintart_private.write_relational_state()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare hv integer; prior jsonb;
begin
 if (select auth.uid()) is null or not (select pintart_private.is_admin()) then raise exception 'Acesso negado' using errcode='42501';end if;
 select version into strict hv from pintart_private.state_head where id=1 for update;
 prior:=pintart_core.reconstruct_state();
 if new.id is distinct from old.id or new.version is distinct from old.version+1 or hv<>old.version or prior is distinct from old.payload
 then raise exception 'Versão inválida. Recarregue os dados.' using errcode='40001';end if;
 if jsonb_typeof(new.payload) is distinct from 'object' or octet_length(new.payload::text)>4000000
 then raise exception 'Documento inválido.' using errcode='23514';end if;
 if not pintart_core.snapshot_integrity() or (select source_version from pintart_core.sync_cursor where id=1) is distinct from hv
 then raise exception 'Dados relacionais inconsistentes.' using errcode='23514';end if;
 perform pintart_private.validate_payload(new.payload,prior);
 perform pintart_private.validate_care_payload(new.payload,prior);
 perform pintart_private.validate_phone_format(new.payload,prior);
 perform pintart_private.validate_recurring_metadata(new.payload,prior);
 perform pintart_private.validate_finance_transition(new.payload,prior);
 perform pintart_private.validate_fiscal(new.payload);
 perform pintart_private.validate_directory(new.payload,prior);
 perform pintart_private.validate_stock_packages(new.payload,prior);
 perform pintart_private.validate_signal_transition(new.payload,prior);
 perform pintart_private.validate_cashback_transition(new.payload,prior);
 insert into pintart_private.state_backup(id,version,payload,original_updated_at,original_updated_by,captured_at)
   values(old.id,old.version,prior,old.updated_at,old.updated_by,now())
   on conflict (id) do update set version=excluded.version,payload=excluded.payload,
     original_updated_at=excluded.original_updated_at,original_updated_by=excluded.original_updated_by,captured_at=excluded.captured_at;
 perform pintart_core.sync_state(new.payload,new.version);
 perform pintart_core.sync_pix_document(new.payload);
 perform pintart_core.sync_document_metadata(new.payload);
 perform pintart_private.enqueue_care(new.payload,prior);
 if not pintart_core.snapshot_integrity() or pintart_core.reconstruct_state() is distinct from new.payload
 then raise exception 'Falha de integridade relacional.' using errcode='23514';end if;
 new.updated_at:=now();new.updated_by:=(select auth.uid());
 update pintart_private.state_head set version=new.version,updated_at=new.updated_at,updated_by=new.updated_by where id=1;
 insert into pintart_private.audit(version,actor) values(new.version,new.updated_by);
 -- Dispatch is best effort and never jeopardizes the business transaction.
 begin
  perform pintart_private.kick_daily_after_closure(prior);
 exception when others then
  raise warning 'Pintart immediate daily dispatch deferred (SQLSTATE %)',SQLSTATE;
 end;
 begin
  perform pintart_private.publication_state_changes(new.payload,prior);
 exception when others then raise warning 'Pintart: falha ao enfileirar publicação (SQLSTATE %)',SQLSTATE;
 end;
 return new;
end $function$
;
CREATE OR REPLACE FUNCTION pintart_private.push_event_valid(e pintart_private.push_events)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
begin
 if e.expires_at<=now() or e.not_before>now() then return false;end if;
 case e.source
 when 'publication' then return e.audience='all_clients' and e.category='announcements' and exists(select 1 from pintart_private.publication_log p where p.id::text=e.subject_id and pintart_private.publication_current(p));
 when 'test' then return true;
 when 'daily_admin' then return true;
 when 'form_request' then return e.audience='client' and e.category='reminders' and exists(select 1 from pintart_private.form_records r where r.id::text=e.subject_id and r.client_id=e.client_id and r.kind in ('anamnesis','customer_form') and r.status='pending');
 when 'form_renewal' then return e.audience='admin' and e.category='reminders' and exists(select 1 from pintart_private.forms_due() d where d.id::text=e.subject_id);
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
end $function$
;
CREATE OR REPLACE FUNCTION pintart_private.relationship_customer(token text, action text, args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s pintart_private.phone_portal_session%rowtype; rid uuid; rows jsonb;
begin
 if coalesce(token,'')!~'^[a-f0-9]{64}$' then return jsonb_build_object('session_expired',true);end if;
 select * into s from pintart_private.phone_portal_session where token_hash=sha256(convert_to(token,'UTF8')) for update;
 if not found or s.expires_at<=now() or s.last_used<=now()-interval '30 minutes' or not pintart_private.phone_portal_link_ok(s.client_id,s.user_id,s.revision,s.identity_hash) then return jsonb_build_object('session_expired',true);end if;
 update pintart_private.phone_portal_session set last_used=now() where token_hash=s.token_hash;
 if action='read' then
  rid:=(args->>'id')::uuid;
  insert into pintart_private.publication_reads(publication_id,client_id) select p.id,s.client_id from pintart_private.publication_log p where p.id=rid and pintart_private.publication_current(p) on conflict do nothing;
  update pintart_private.portal_activity set read_at=coalesce(read_at,now()) where id=rid and client_id=s.client_id;
  update pintart_private.relationship_notices n set read_at=coalesce(n.read_at,now()) where n.id=rid and n.client_id=s.client_id and pintart_private.relationship_notice_valid(n);
 elsif action='read_all' then
  insert into pintart_private.publication_reads(publication_id,client_id) select p.id,s.client_id from pintart_private.publication_log p where pintart_private.publication_current(p) on conflict do nothing;
  update pintart_private.portal_activity set read_at=coalesce(read_at,now()) where client_id=s.client_id and read_at is null;
  update pintart_private.relationship_notices n set read_at=coalesce(n.read_at,now()) where n.client_id=s.client_id and n.read_at is null and pintart_private.relationship_notice_valid(n);
 elsif action is distinct from 'list' then raise exception 'Operação inválida.' using errcode='22023';end if;
 select coalesce(jsonb_agg(x order by (x->>'created_at')::timestamptz desc),'[]'::jsonb) into rows
 from (select jsonb_build_object('id',n.id,'kind',n.kind,'created_at',n.created_at,'expires_at',n.expires_at,'read_at',n.read_at)||pintart_private.relationship_message(n) x
 from pintart_private.relationship_notices n where n.client_id=s.client_id and pintart_private.relationship_notice_valid(n)
 order by n.created_at desc limit 100) q;
 select coalesce(jsonb_agg(x order by x->>'created_at' desc),'[]'::jsonb) into rows from (select value x from jsonb_array_elements(rows) union all select jsonb_build_object('id',e.id,'kind',e.kind,'title',e.title,'message',e.message,'tab','booking','created_at',e.created_at,'read_at',e.read_at) from pintart_private.portal_activity e where e.client_id=s.client_id order by 1 limit 250) z;
 select coalesce(jsonb_agg(x order by x->>'created_at' desc),'[]'::jsonb) into rows from
 (select value x from jsonb_array_elements(rows)
  union all select jsonb_build_object('id',p.id,'kind','publication_'||p.kind,'title',p.title,'message',p.message,'tab',case p.kind when 'agenda' then 'booking' when 'forms' then 'forms' when 'rules' then 'about' when 'products' then 'products' when 'prices' then 'services' when 'services' then 'services' when 'gallery' then 'inspirations' else 'overview' end,'created_at',p.starts_at,'read_at',r.read_at)
  from pintart_private.publication_log p left join pintart_private.publication_reads r on r.publication_id=p.id and r.client_id=s.client_id where pintart_private.publication_current(p)) q;
 return jsonb_build_object('rows',rows,'unread',(select count(*) from pintart_private.publication_log p where pintart_private.publication_current(p) and not exists(select 1 from pintart_private.publication_reads r where r.publication_id=p.id and r.client_id=s.client_id))+(select count(*) from pintart_private.relationship_notices n where n.client_id=s.client_id and n.read_at is null and pintart_private.relationship_notice_valid(n))+(select count(*) from pintart_private.portal_activity e where e.client_id=s.client_id and e.read_at is null));
end $function$
;
