-- Admin-only durable activity, using the existing backup-covered portal_activity table.
alter table pintart_private.portal_activity add column if not exists admin_only boolean not null default false;
alter table pintart_private.portal_activity add column if not exists admin_subject_id text;
create or replace function pintart_private.emit_admin_named_activity(cid text, event_kind text, event_key text, label text, detail text, cat text, src text, subject text, expected_status text)
returns void language plpgsql set search_path='' as $fn$
declare nm text; eid uuid:=md5('admin-event:'||event_key)::uuid;
begin
 select nullif(btrim(c.name),'') into nm from pintart_core.clients c where c.id=cid;
 if nm is null then return;end if;
 insert into pintart_private.portal_activity(id,client_id,kind,title,message,requires_ack,admin_only,admin_subject_id)
 values(eid,cid,event_kind,label,detail,false,true,subject) on conflict(id) do nothing;
 if not found then return;end if;
 perform pintart_private.push_enqueue(event_key,'admin',cid,cat,left(label||' · '||nm,120),left(detail,220),src,subject,expected_status,now(),now()+interval '12 hours');
end $fn$;
revoke all on function pintart_private.emit_admin_named_activity(text,text,text,text,text,text,text,text,text) from public,anon,authenticated;

create or replace function pintart_private.admin_registration_event() returns trigger language plpgsql set search_path='' as $fn$
begin
 perform pintart_private.emit_admin_named_activity(new.id,'admin_client_registered','admin-registration:'||new.id,'Novo cadastro de cliente','Novo cadastro de cliente. Consulte o perfil.','requests','admin_registration',new.id,null);
 return new;
exception when others then raise warning 'Pintart admin: registration event could not be saved';return new;
end $fn$;
revoke all on function pintart_private.admin_registration_event() from public,anon,authenticated;

create or replace function pintart_private.admin_form_submission_event() returns trigger language plpgsql set search_path='' as $fn$
declare label text;
begin
 if new.status<>'submitted' or new.submitted_by is distinct from 'client' then return new;end if;
 if tg_op='UPDATE' and old.status='submitted' and old.submitted_by='client' then return new;end if;
 label:=case when new.kind='anamnesis' then 'Anamnese preenchida' else 'Ficha preenchida' end;
 perform pintart_private.emit_admin_named_activity(new.client_id,'admin_form_submitted','admin-form-submission:'||new.id::text,label,label||'. Consulte a ficha enviada no painel.','requests','admin_form_submission',new.id::text,'submitted');
 return new;
exception when others then raise warning 'Pintart admin: form submission event could not be saved';return new;
end $fn$;
revoke all on function pintart_private.admin_form_submission_event() from public,anon,authenticated;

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
 if action='ack' then
  if args->'confirmed' is distinct from 'true'::jsonb then raise exception 'Confirme que leu o aviso.' using errcode='22023';end if;
  rid:=(args->>'id')::uuid;
  insert into pintart_private.publication_reads(publication_id,client_id,acknowledged_at)
  select p.id,s.client_id,now() from pintart_private.publication_log p join pintart_private.publication_recipients rec on rec.publication_id=p.id and rec.client_id=s.client_id
  where p.id=rid and pintart_private.publication_current(p)
  on conflict(publication_id,client_id) do update set acknowledged_at=coalesce(pintart_private.publication_reads.acknowledged_at,excluded.acknowledged_at);
  update pintart_private.portal_activity set read_at=coalesce(read_at,now()),acknowledged_at=coalesce(acknowledged_at,now()) where id=rid and client_id=s.client_id and not admin_only;
  update pintart_private.relationship_notices n set read_at=coalesce(n.read_at,now()),acknowledged_at=coalesce(n.acknowledged_at,now()) where n.id=rid and n.client_id=s.client_id and pintart_private.relationship_notice_valid(n);
 elsif action='read' then
  rid:=(args->>'id')::uuid;
  insert into pintart_private.publication_reads(publication_id,client_id) select p.id,s.client_id from pintart_private.publication_log p join pintart_private.publication_recipients rec on rec.publication_id=p.id and rec.client_id=s.client_id where p.id=rid and pintart_private.publication_current(p) on conflict do nothing;
  update pintart_private.portal_activity set read_at=coalesce(read_at,now()) where id=rid and client_id=s.client_id and not admin_only and not requires_ack;
  update pintart_private.relationship_notices n set read_at=coalesce(n.read_at,now()) where n.id=rid and n.client_id=s.client_id and not n.requires_ack and pintart_private.relationship_notice_valid(n);
 elsif action='read_all' then
  update pintart_private.portal_activity set read_at=coalesce(read_at,now()) where client_id=s.client_id and not admin_only and read_at is null and not requires_ack;
  update pintart_private.relationship_notices n set read_at=coalesce(n.read_at,now()) where n.client_id=s.client_id and n.read_at is null and not n.requires_ack and pintart_private.relationship_notice_valid(n);
 elsif action is distinct from 'list' then raise exception 'Operação inválida.' using errcode='22023';end if;
 select coalesce(jsonb_agg(x order by (x->>'created_at')::timestamptz desc),'[]'::jsonb) into rows
 from (select jsonb_build_object('id',n.id,'kind',n.kind,'created_at',n.created_at,'expires_at',n.expires_at,'read_at',n.read_at,'acknowledged_at',n.acknowledged_at,'requires_ack',n.requires_ack)||pintart_private.relationship_message(n) x
 from pintart_private.relationship_notices n where n.client_id=s.client_id and pintart_private.relationship_notice_valid(n)
 order by n.created_at desc limit 100) q;
 select coalesce(jsonb_agg(x order by x->>'created_at' desc),'[]'::jsonb) into rows from (select value x from jsonb_array_elements(rows) union all select jsonb_build_object('id',e.id,'kind',e.kind,'title',e.title,'message',e.message,'tab',case when e.kind='form_request' then 'forms' else 'booking' end,'created_at',e.created_at,'read_at',e.read_at,'acknowledged_at',e.acknowledged_at,'requires_ack',e.requires_ack) from pintart_private.portal_activity e where e.client_id=s.client_id and not e.admin_only order by 1 limit 250) z;
 select coalesce(jsonb_agg(x order by x->>'created_at' desc),'[]'::jsonb) into rows from
 (select value x from jsonb_array_elements(rows)
  union all select jsonb_build_object('id',p.id,'kind','publication_'||p.kind,'title',p.title,'message',p.message,'tab',case p.kind when 'agenda' then 'booking' when 'exception' then 'booking' when 'hours' then 'booking' when 'forms' then 'anamnesis' when 'rules' then 'rules' when 'products' then 'products' when 'prices' then 'services' when 'services' then 'services' when 'gallery' then 'inspirations' else 'overview' end,'created_at',p.starts_at,'read_at',r.read_at,'acknowledged_at',r.acknowledged_at,'requires_ack',true,'booking_date',case when p.kind='exception' then p.ref_id end)
  from pintart_private.publication_log p join pintart_private.publication_recipients rec on rec.publication_id=p.id and rec.client_id=s.client_id
  left join pintart_private.publication_reads r on r.publication_id=p.id and r.client_id=s.client_id where pintart_private.publication_current(p)) q;
 return jsonb_build_object('rows',rows,'unread',(select count(*) from pintart_private.publication_log p join pintart_private.publication_recipients rec on rec.publication_id=p.id and rec.client_id=s.client_id where pintart_private.publication_current(p) and not exists(select 1 from pintart_private.publication_reads r where r.publication_id=p.id and r.client_id=s.client_id and r.acknowledged_at is not null))+
  (select count(*) from pintart_private.relationship_notices n where n.client_id=s.client_id and (case when n.requires_ack then n.acknowledged_at is null else n.read_at is null end) and pintart_private.relationship_notice_valid(n))+
  (select count(*) from pintart_private.portal_activity e where e.client_id=s.client_id and not e.admin_only and (case when e.requires_ack then e.acknowledged_at is null else e.read_at is null end)));
end $function$;

CREATE OR REPLACE FUNCTION pintart_private.portal_gateway(action text, args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cid text; result jsonb; p jsonb; d date; sid text; reqs jsonb; revised jsonb; t jsonb; alt text; deadline jsonb; sv pintart_core.services%rowtype; cl pintart_core.clients%rowtype;
begin
 if jsonb_typeof(args) is distinct from 'object' or octet_length(args::text)>12000 then raise exception 'Dados inválidos.' using errcode='22023';end if;
 if action in ('repair_options','repair_quote','repair_apply') then return pintart_private.customer_repair_action(action,args);end if;
 if action in ('catalog','mine','slots','request','wait_join','wait_accept','admin_list','admin_decide','admin_waitlist','admin_wait_refresh','deposit_details','deposit_claim','cancel','change_slots','change_request') then
  -- Authenticate before the expiry writer and use the same scheduling lock.
  if action like 'admin_%' then
   if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then raise exception 'Acesso administrativo obrigatório.' using errcode='42501';end if;
  elsif pintart_private.portal_identity() is null then raise exception 'Acesso negado.' using errcode='42501';end if;
  if action='slots' and pintart_private.valid_date(args->>'date') then
   select payload into strict p from public.pintart_state where id=1;
   d:=(args->>'date')::date;
   alt:=pintart_private.slot_lookup_closed_reason(p,d);
   if alt is not null then return jsonb_build_object('slots','[]'::jsonb,'availability_closed',alt); end if;
  end if;
  perform pintart_private.expire_payment_reservations();
 end if;
 if action='admin_events' then
 if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then raise exception 'Segundo fator administrativo obrigatório.' using errcode='42501';end if;
 return coalesce((select jsonb_agg(x order by x->>'created_at' desc) from (select jsonb_build_object('id',e.id,'client',coalesce(c.name,'Cliente'),'client_id',e.client_id,'title',e.title,'kind',e.kind,'message',e.message,'created_at',e.created_at,'admin_only',e.admin_only,'subject_id',e.admin_subject_id) x from pintart_private.portal_activity e left join pintart_core.clients c on c.id=e.client_id order by e.created_at desc limit 250) z),'[]'::jsonb);
 end if;
 if action='admin_product_metrics' then return pintart_private.portal_product_report(args);end if;
 if action='product_event' then return pintart_private.portal_record_product(pintart_private.portal_identity(),args);end if;
 if action='admin_acceptances' then
  if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then raise exception 'Segundo fator administrativo obrigatório.' using errcode='42501';end if;
  return coalesce((select jsonb_agg(q.item order by q.item->>'accepted_at' desc) from
    (select jsonb_build_object('name',c.name,'kind',a.kind,'content',a.content,'accepted_at',a.accepted_at) item from pintart_private.portal_acknowledgments a join pintart_core.clients c on c.id=a.client_id where (args->>'client_id' is null or c.id=args->>'client_id') order by a.accepted_at desc limit 250) q),'[]'::jsonb);
 end if;
 if action in ('requirements','accept_requirements','slots','request','wait_join','wait_accept','change_slots','change_request') then
  cid:=pintart_private.portal_identity();
  if cid is null then raise exception 'Acesso negado.' using errcode='42501';end if;
  if action in ('slots','request','wait_join','wait_accept','change_request') then perform 1 from pintart_private.state_head where id=1 for update;else perform 1 from pintart_private.state_head where id=1 for share;end if;
  if action in ('slots','wait_join','change_slots','request','wait_accept','change_request') and (action<>'change_request' or args->>'kind'='reschedule') then
   select payload into strict p from public.pintart_state where id=1;
   if pintart_private.forms_booking_required(cid) then
    if pintart_private.anamnesis_booking_required(cid) then
     if not exists(select 1 from pintart_private.form_records r where r.client_id=cid and r.kind='anamnesis' and r.status='pending') and not exists(select 1 from pintart_private.form_templates t where t.kind='anamnesis' and t.portal_published_at is not null and not t.archived) then
      raise exception 'Sua anamnese aguarda publicação da Raquel. Você poderá agendar após preencher a ficha.' using errcode='22023';
     end if;
     raise exception 'Preencha sua anamnese antes de agendar.' using errcode='22023';
    end if;
    raise exception 'Preencha a ficha solicitada antes de agendar.' using errcode='22023';
   end if;
   if pintart_private.online_booking_blocked(p,cid) then
    if action='wait_accept' then raise exception 'Oferta indisponível ou expirada.' using errcode='22023';end if;
    if action='change_request' then raise exception 'Novo horário indisponível.' using errcode='22023';end if;
    raise exception 'Agendamento online indisponível no momento. Fale com a Raquel para marcar seu horário.' using errcode='22023';
   end if;
  end if;
  reqs:=pintart_private.portal_requirements(cid);
  if action='requirements' then return reqs;end if;
  if action='accept_requirements' then
   perform pintart_private.portal_accept_items(cid,reqs,args->'accepted');return jsonb_build_object('ok',true);
  end if;
  if jsonb_array_length(reqs)>0 then raise exception 'Leia e confirme os termos e comunicados atualizados antes de agendar.' using errcode='22023';end if;
 end if;
 if action in ('slots','request','wait_join') and nullif(args->>'inspiration_id','') is not null then select payload into p from public.pintart_state where id=1;perform pintart_private.require_inspiration_addons(p,args);end if;
 if action in ('slots','request','wait_accept') then perform pintart_private.refresh_waitlist();end if;
 if action in ('slots','request') then
  d:=(args->>'date')::date;sid:=args->>'service_id';
  select payload into p from public.pintart_state where id=1;
  -- Return a deadline decision before a quote can fail on a shorter maintenance tier.
  if action='slots' then
   alt:=pintart_private.slot_lookup_closed_reason(p,d);
   if alt is not null then return jsonb_build_object('slots','[]'::jsonb,'availability_closed',alt); end if;
   select * into sv from pintart_core.services where id=sid and active and pintart_private.portal_category_visible(p,sid);
   select * into cl from pintart_core.clients where id=cid;
   if sv.id is not null and cl.id is not null and pintart_private.service_item(p,sid)->'addonOnly' is distinct from 'true'::jsonb
      and sv.maximum_days>0 and cl.last_visit is not null and d>cl.last_visit+sv.maximum_days then
    deadline:=jsonb_build_object('elapsed_days',d-cl.last_visit,'maximum_days',sv.maximum_days,'last_valid_date',cl.last_visit+sv.maximum_days);
    alt:=pintart_private.maintenance_replacement_id(p,sid,d-cl.last_visit);
    if alt is not null and exists(select 1 from pintart_core.services a where a.id=alt and a.active and a.maximum_days>=d-cl.last_visit and pintart_private.portal_category_visible(p,a.id)) then
     begin
      t:=pintart_private.portal_quote(p,cid,alt,d);
      deadline:=deadline||jsonb_build_object('replacement',jsonb_build_object('id',alt,'name',t->>'name','price',t->'price','duration',t->'duration'));
     exception when sqlstate '22023' then
      -- The candidate must also satisfy the existing online booking rules.
      null;
     end;
    end if;
    return jsonb_build_object('maintenance_deadline',deadline,'replacement',deadline->'replacement','slots','[]'::jsonb);
   end if;
  end if;
  revised:=pintart_private.portal_price_item(sid,d);
  if action='request' and revised is not null and not exists(select 1 from pintart_private.portal_acknowledgments a where a.client_id=cid and a.kind='price' and a.subject_id=revised->>'id' and a.version=revised->>'version') then
   if args->>'price_ack' is distinct from revised->>'version' then raise exception 'Confirme a ciência do reajuste programado antes de solicitar o horário.' using errcode='22023';end if;
   insert into pintart_private.portal_acknowledgments(client_id,kind,subject_id,version,content) values(cid,'price',revised->>'id',revised->>'version',revised) on conflict(client_id,kind,subject_id,version) do nothing;
  end if;
 end if;
 if action='catalog' then perform pintart_private.ensure_published_anamnesis(pintart_private.portal_identity());end if;
 result:=pintart_private.portal_loyalty_wait(action,args);
 if action='mine' then
  select payload into p from public.pintart_state where id=1;
  select coalesce(jsonb_agg(x||jsonb_build_object('tracking',pintart_private.appointment_public_tracking(pintart_private.portal_identity(),x->>'id'),'timeline',pintart_private.appointment_public_timeline(pintart_private.portal_identity(),x->>'id'),'duration',ap->'duration','repair_addons',pintart_private.customer_repair_public_lines(p,ap),'can_repair',coalesce(x->'can_change'='true'::jsonb,false)) order by ord),'[]') into t
   from jsonb_array_elements(coalesce(result->'appointments','[]')) with ordinality items(x,ord)
   join lateral (select j ap from jsonb_array_elements(p->'appointments') j where j->>'id'=x->>'id' and j->>'client'=pintart_private.portal_identity()) a on true;
  result:=jsonb_set(result,'{appointments}',t);
 end if;
 if action='catalog' then
  select payload into p from public.pintart_state where id=1;
  result:=result||jsonb_build_object('content',pintart_private.portal_content(),'open_months',coalesce(p#>'{settings,openMonths}','["2026-12"]'::jsonb),
    'studio_open',result->'open','self_booking_allowed',not pintart_private.online_booking_blocked(p,pintart_private.portal_identity()),
    'anamnesis_required',pintart_private.anamnesis_booking_required(pintart_private.portal_identity()),
    'anamnesis_available',exists(select 1 from pintart_private.form_records r where r.client_id=pintart_private.portal_identity() and r.kind='anamnesis' and r.status='pending'),
    'booking_form_required',pintart_private.forms_booking_required(pintart_private.portal_identity()));
  if pintart_private.online_booking_blocked(p,pintart_private.portal_identity()) then result:=result||jsonb_build_object('open',false,'wait_open',false);end if;
  return result;
 end if;
 if action='slots' then
  if revised is not null and not exists(select 1 from pintart_private.portal_acknowledgments a where a.client_id=cid and a.kind='price' and a.subject_id=revised->>'id' and a.version=revised->>'version') then result:=result||jsonb_build_object('price_ack',revised);end if;
  if p#>'{settings,group}'='true'::jsonb and jsonb_array_length(coalesce(result->'slots','[]'::jsonb))>0 then
   select coalesce(jsonb_agg(x.time order by x.time),'[]'::jsonb) into t from jsonb_array_elements_text(result->'slots') x(time) where exists(
     select 1 from pintart_core.appointments a where a.appointment_date=d and a.status in ('Pendente','Confirmado')
      and (a.start_time+a.duration_minutes*interval '1 minute'=x.time::time or x.time::time+(result->>'duration')::int*interval '1 minute'=a.start_time));
   if jsonb_array_length(t)=0 then t:=jsonb_build_array(result->'slots'->0);end if;
   result:=result||jsonb_build_object('recommended',t);
  end if;
 end if;
 return result;
end $function$;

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
 when 'admin_registration' then return e.audience='admin' and e.category='requests' and e.client_id=e.subject_id and exists(select 1 from pintart_core.clients c where c.id=e.client_id);
 when 'admin_form_submission' then return e.audience='admin' and e.category='requests' and exists(select 1 from pintart_private.form_records r where r.id::text=e.subject_id and r.client_id=e.client_id and r.status='submitted' and r.submitted_by='client');
 when 'appointment' then return exists(select 1 from pintart_core.appointments a where a.id=e.subject_id and (e.client_id is null or a.client_id=e.client_id) and a.status||'|'||to_char(a.appointment_date+a.start_time,'YYYY-MM-DD HH24:MI')=e.expected);
 when 'portal_requests' then return exists(select 1 from pintart_private.portal_requests r where r.id::text=e.subject_id and r.status=e.expected and (e.client_id is null or r.client_id=e.client_id));
 when 'portal_changes' then return exists(select 1 from pintart_private.portal_changes r where r.id::text=e.subject_id and r.status=e.expected and (e.client_id is null or r.client_id=e.client_id));
 when 'portal_waitlist' then return exists(select 1 from pintart_private.portal_waitlist r where r.id::text=e.subject_id and (r.status=e.expected or r.status||'|'||coalesce(to_jsonb(r)->>'expires_at','')||'|'||coalesce(to_jsonb(r)->>'offer_time','')||'|'||coalesce(to_jsonb(r)->>'offer_date','')=e.expected or r.status||'|'||coalesce(to_jsonb(r)->>'expires_at','')||'|'||coalesce(to_jsonb(r)->>'offer_time','')||'|'||coalesce(to_jsonb(r)->>'offer_date','')||'|'||coalesce((to_jsonb(r)->'offer_times')::text,'')=e.expected) and (e.client_id is null or r.client_id=e.client_id) and (r.status<>'Ofertada' or r.expires_at>now()));
 when 'special_schedule_requests' then return exists(select 1 from pintart_private.special_schedule_requests r where r.id::text=e.subject_id and (r.status=e.expected or r.status||'|'||coalesce(to_jsonb(r)->>'customer_decision','')=e.expected) and (e.client_id is null or r.client_id=e.client_id));
 when 'cashback_requests' then return exists(select 1 from pintart_private.cashback_requests r where r.id::text=e.subject_id and r.status=e.expected and (e.client_id is null or r.client_id=e.client_id));
 when 'studio' then return exists(select 1 from pintart_core.flex_records r where r.collection='notices' and r.row_id=e.subject_id and r.attributes->'active'='true'::jsonb and nullif(r.attributes->>'archivedAt','') is null and coalesce(r.attributes->>'pushNoticeToken','') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' and e.event_key='studio:'||r.row_id||':'||(r.attributes->>'pushNoticeToken') and encode(sha256(convert_to(r.attributes::text,'UTF8')),'hex')=e.expected);
 else return false;
 end case;
end $function$;

CREATE OR REPLACE FUNCTION pintart_private.push_request_event()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare j jsonb:=to_jsonb(new); oldj jsonb; st text:=j->>'status'; kind text:=j->>'kind'; src text:=tg_table_name;
 aud text; cat text:='requests'; title text; body text; expected text:=st; id text:=j->>'id'; cid text:=j->>'client_id';
begin
 if tg_op='UPDATE' then oldj:=to_jsonb(old);if st is not distinct from oldj->>'status' and j->>'customer_decision' is not distinct from oldj->>'customer_decision' and not (src='portal_waitlist' and st='Ofertada' and (j->>'expires_at',j->>'offer_time',j->>'offer_date',j->'offer_times') is distinct from (oldj->>'expires_at',oldj->>'offer_time',oldj->>'offer_date',oldj->'offer_times')) then return new;end if;end if;
 if src='portal_requests' then
  if st='Solicitado' then aud:='admin';title:='Solicitação de agendamento';
  elsif st='Recusado' then aud:='client';cat:='agenda';title:='Atualização da solicitação';end if;
 elsif src='portal_changes' then
  if st='Solicitado' then aud:='admin';title:=case when kind='cancel' then 'Cancelamento solicitado' else 'Reagendamento solicitado' end;
  elsif st='Recusado' then aud:='client';cat:='agenda';title:='Atualização do pedido de alteração';end if;
 elsif src='portal_waitlist' then
  if st='Aguardando' then aud:='admin';title:='Nova cliente na lista de espera';
  elsif st='Ofertada' then aud:='client';cat:='waitlist';title:='Uma vaga está disponível';expected:=st||'|'||coalesce(j->>'expires_at','')||'|'||coalesce(j->>'offer_time','')||'|'||coalesce(j->>'offer_date','')||'|'||coalesce((j->'offer_times')::text,'');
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
 if aud='admin' then
  title:=left(title||' · '||coalesce((select nullif(btrim(c.name),'') from pintart_core.clients c where c.id=cid),'Cliente'),120);
 end if;
 body:=case when aud='admin' then 'Abra a Central de notificações para conferir.' when src='portal_waitlist' and st='Ofertada' then 'Vaga da lista de espera em '||pintart_private.publication_date_label(coalesce(j->>'offer_date',j->>'desired_date'))||', '||coalesce((select string_agg(x,', ' order by ord) from jsonb_array_elements_text(case when jsonb_typeof(j->'offer_times')='array' then j->'offer_times' else '[]'::jsonb end) with ordinality t(x,ord)),left(j->>'offer_time',5),'horário disponível')||'. Confirme em Meus agendamentos antes do prazo.' when src='portal_waitlist' then 'Abra Meus agendamentos para conferir e responder.' else 'Abra a Pintart para consultar os detalhes.' end;
 perform pintart_private.push_enqueue(src||':'||id||':'||coalesce(expected,'')||':'||gen_random_uuid(),aud,cid,cat,title,body,src,id,expected,now(),
 case when src='portal_waitlist' and st='Ofertada' then least(coalesce((j->>'expires_at')::timestamptz,now()+interval '1 hour'),now()+interval '12 hours') else now()+interval '12 hours' end);
 return new;
exception when others then raise warning 'Pintart push: request event could not be queued';return new;
end $function$;

CREATE OR REPLACE FUNCTION pintart_private.push_appointment_event()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare k text; title text; uid uuid:=auth.uid(); slot text:=to_char(new.appointment_date+new.start_time,'YYYY-MM-DD HH24:MI');
begin
 -- Allow only genuine customer-originated or administrative changes; no system maintenance alert.
 if uid is null or not (coalesce(pintart_private.portal_owner_ok(new.client_id,uid),false) or coalesce(pintart_private.portal_identity()=new.client_id,false) or coalesce(pintart_private.is_admin() and auth.jwt()->>'aal'='aal2',false)) then return new;end if;
 if tg_op='INSERT' and new.status in ('Pendente','Confirmado') then k:='created';title:='Novo agendamento';
 elsif tg_op='UPDATE' then
  if new.status='Cancelado' and old.status is distinct from new.status then k:='cancelled';title:='Agendamento cancelado';
  elsif new.status in ('Pendente','Confirmado') and (new.appointment_date,new.start_time) is distinct from (old.appointment_date,old.start_time) then k:='rescheduled';title:='Agendamento reagendado';
  elsif new.status='Confirmado' and old.status='Pendente' then k:='confirmed';title:='Agendamento confirmado';end if;
 end if;
 if k is not null then
  perform pintart_private.emit_admin_named_activity(new.client_id,'admin_appointment_'||k, 'appointment:'||new.id||':'||k||':'||gen_random_uuid(),title,
    title||' · '||to_char(new.appointment_date,'DD/MM/YYYY')||' às '||to_char(new.appointment_date+new.start_time,'HH24:MI'),
    'agenda','appointment',new.id,new.status||'|'||slot);
 end if;
 return new;
exception when others then raise warning 'Pintart push: appointment event could not be queued';return new;
end $function$;

create trigger pintart_admin_client_registered after insert on pintart_core.clients for each row execute function pintart_private.admin_registration_event();
create trigger pintart_admin_form_submitted after insert or update of status,submitted_by on pintart_private.form_records for each row execute function pintart_private.admin_form_submission_event();
