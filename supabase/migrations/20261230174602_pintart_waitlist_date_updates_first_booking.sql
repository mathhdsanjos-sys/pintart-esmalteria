-- First-completed booking wins. Offers are invitations, never temporary holds.;

CREATE OR REPLACE FUNCTION pintart_private.portal_slot_bookable(p jsonb, cid text, d date, t time without time zone, dur integer)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select not pintart_private.online_booking_blocked(p,cid)
 and coalesce(pintart_private.portal_slot_available(p,d,t,dur),false)
 and not exists(select 1 from pintart_private.portal_requests r where r.status='Solicitado' and r.appointment_date=d
 and tsrange(d+r.start_time,d+r.start_time+r.duration_minutes*interval '1 minute','[)') && tsrange(d+t,d+t+dur*interval '1 minute','[)'))
$function$;

CREATE OR REPLACE FUNCTION pintart_private.portal_change_slot(p jsonb, aid text, d date, t time without time zone, dur integer)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT t IS NOT NULL AND d+t>now() at time zone 'America/Sao_Paulo'
 AND pintart_private.slot_fits_work_period(p,d,t,dur,true) AND NOT pintart_private.slot_is_blocked(p,d,t,dur)
 AND NOT EXISTS(SELECT 1 FROM pintart_core.appointments a WHERE a.id<>aid AND a.status IN ('Pendente','Confirmado','Concluído') AND a.slot && tsrange(d+t,d+t+dur*interval '1 minute','[)'))
 AND NOT EXISTS(SELECT 1 FROM pintart_private.portal_requests r WHERE r.status='Solicitado' AND r.appointment_date=d AND tsrange(d+r.start_time,d+r.start_time+r.duration_minutes*interval '1 minute','[)') && tsrange(d+t,d+t+dur*interval '1 minute','[)'));
$function$;

CREATE OR REPLACE FUNCTION pintart_private.manual_wait_candidates(p jsonb, w pintart_private.portal_waitlist, dur integer)
 RETURNS text[]
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select coalesce(array_agg(to_char(t,'HH24:MI') order by t),'{}'::text[])
 from pintart_private.work_slot_starts(p,w.desired_date,dur) x(t)
 where not pintart_private.online_booking_blocked(p,w.client_id)
 and (cardinality(w.desired_times)=0 or to_char(t,'HH24:MI')=any(w.desired_times))
 and (w.desired_time is null or t::time=w.desired_time)
 and (w.period='any' or w.period='morning' and t::time<'12:00'::time or w.period='afternoon' and t::time>='12:00'::time)
 and pintart_private.portal_slot_available(p,w.desired_date,t::time,dur)
 and not exists(select 1 from pintart_private.portal_requests r where r.status='Solicitado' and r.appointment_date=w.desired_date
 and tsrange(r.appointment_date+r.start_time,r.appointment_date+r.start_time+r.duration_minutes*interval '1 minute','[)') && tsrange(t,t+dur*interval '1 minute','[)'))
$function$;

CREATE OR REPLACE FUNCTION pintart_private.slot_has_availability(p jsonb, d date, t time without time zone)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select p#>'{settings,publicOpen}'='true'::jsonb and coalesce(p#>'{settings,openMonths}','["2026-12"]'::jsonb) ? to_char(d,'YYYY-MM')
 and pintart_private.working_hours(p->'settings',d) is not null
 and exists(select 1 from pintart_core.services s where s.active and pintart_private.portal_category_visible(p,s.id)
 and coalesce(pintart_private.service_item(p,s.id)->'addonOnly','false'::jsonb)<>'true'::jsonb and pintart_private.portal_slot_available(p,d,t,s.duration_minutes)
 and not exists(select 1 from pintart_private.portal_requests r where r.status='Solicitado' and r.appointment_date=d and tsrange(d+r.start_time,d+r.start_time+r.duration_minutes*interval '1 minute','[)') && tsrange(d+t,d+t+s.duration_minutes*interval '1 minute','[)')))
$function$;

CREATE OR REPLACE FUNCTION pintart_private.portal_auto_confirm(rid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare r pintart_private.portal_requests%rowtype; prior jsonb; p jsonb; q jsonb; v integer; cid text; uid uuid; aid text; payment_policy jsonb; pct integer; amount numeric; new_extension boolean; deadline timestamptz;
begin
 cid:=pintart_private.portal_identity();uid:=auth.uid();
 if cid is null or uid is null then raise exception 'Acesso negado.' using errcode='42501';end if;
 -- The existing phone/auth gateway and canonical state lock remain authoritative.
 perform 1 from pintart_private.state_head where id=1 for update;
 select * into r from pintart_private.portal_requests where id=rid and client_id=cid and owner_uid=uid and status='Solicitado' for update;
 if not found then return null;end if;
 select payload,version into strict prior,v from public.pintart_state where id=1;
 payment_policy:=pintart_private.booking_payment_policy(prior,cid,r.service_id);
 pct:=(payment_policy->>'percent')::integer;
 new_extension:=(payment_policy->>'new_extension')::boolean;
 if pct>0 then
  if not pintart_private.portal_pix_config(prior) then raise exception 'Pix do estúdio indisponível. Entre em contato antes de reservar.' using errcode='22023';end if;
  amount:=round(r.price*pct/100,2);
  if amount<=0 then raise exception 'Valor de pagamento antecipado inválido. Consulte o estúdio.' using errcode='22023';end if;
  deadline:=least(now()+interval '15 minutes',(r.appointment_date+r.start_time) at time zone 'America/Sao_Paulo');
  update pintart_private.portal_requests set payment_percent=pct,payment_amount=amount,payment_new_extension=new_extension,payment_expires_at=deadline where id=rid returning * into r;
  return jsonb_build_object('id',rid,'status','Solicitado','confirmed',false)||pintart_private.payment_request_info(r);
 end if;
 if not pintart_private.portal_automatic_ok(prior,cid,r.service_id) or not pintart_private.portal_owner_ok(cid,uid) then return null;end if;
 -- Only an actual submitted booking request can hold a slot.
 if exists(select 1 from pintart_private.portal_requests o where o.id<>r.id and o.status='Solicitado' and o.appointment_date=r.appointment_date
   and tsrange(o.appointment_date+o.start_time,o.appointment_date+o.start_time+o.duration_minutes*interval '1 minute','[)') &&
   tsrange(r.appointment_date+r.start_time,r.appointment_date+r.start_time+r.duration_minutes*interval '1 minute','[)')) then return null;end if;
 q:=pintart_private.portal_quote_addons(prior,cid,r.service_id,r.appointment_date,r.addons);
 if (q->>'price')::numeric<>r.price or (q->>'duration')::int<>r.duration_minutes or q->'addons' is distinct from r.addons or
 not coalesce(pintart_private.portal_slot_available(prior,r.appointment_date,r.start_time,r.duration_minutes),false) then return null;end if;
 if not pintart_core.snapshot_integrity() or pintart_core.reconstruct_state() is distinct from prior or
 (select source_version from pintart_core.sync_cursor where id=1) is distinct from v then
  raise exception 'Dados relacionais inconsistentes.' using errcode='23514';end if;
 -- Purpose-limited append: no user-provided payload, no role elevation, no existing
 -- appointment changes, no financial, signal, cashback or settings changes.
 aid:=gen_random_uuid()::text;
 p:=jsonb_set(prior,'{appointments}',prior->'appointments'||jsonb_build_array(jsonb_build_object(
  'id',aid,'client',cid,'service',r.service_id,'date',r.appointment_date,'time',to_char(r.start_time,'HH24:MI'),
  'duration',r.duration_minutes,'price',r.price,'status','Confirmado','extras',0,
  'notes','Agendamento automático do portal'||case when r.inspiration_title is not null then ' · Inspiração: '||r.inspiration_title else '' end,
  'inspiration',coalesce(r.inspiration_id,''),'addons',r.addons,'reminderText',r.reminder_text)));
 if octet_length(p::text)>4000000 then raise exception 'Limite de dados atingido.' using errcode='23514';end if;
 perform pintart_private.validate_payload(p,prior);
 perform pintart_private.validate_care_payload(p,prior);
 perform pintart_private.validate_phone_format(p,prior);
 perform pintart_private.validate_recurring_metadata(p,prior);
 perform pintart_private.validate_finance_transition(p,prior);
 perform pintart_private.validate_fiscal(p);
 perform pintart_private.validate_directory(p,prior);
 perform pintart_private.validate_stock_packages(p,prior);
 insert into pintart_private.state_backup(id,version,payload,original_updated_at,original_updated_by,captured_at)
  select 1,v,prior,updated_at,updated_by,now() from pintart_private.state_head where id=1
  on conflict(id) do update set version=excluded.version,payload=excluded.payload,original_updated_at=excluded.original_updated_at,
   original_updated_by=excluded.original_updated_by,captured_at=excluded.captured_at;
 perform pintart_core.sync_state(p,v+1);
 -- Financial ledger is unchanged; do not invoke the admin-only Pix write path.
 perform pintart_core.sync_document_metadata(p);
 perform pintart_private.enqueue_care(p,prior);
 if not pintart_core.snapshot_integrity() or pintart_core.reconstruct_state() is distinct from p then
  raise exception 'Falha de integridade relacional.' using errcode='23514';end if;
 update pintart_private.state_head set version=v+1,updated_at=now(),updated_by=(select id from auth.users where id=uid) where id=1 and version=v;
 if not found then raise exception 'Agenda desatualizada.' using errcode='40001';end if;
 insert into pintart_private.audit(version,actor) values(v+1,uid);
 update pintart_private.portal_requests set status='Aprovado',appointment_id=aid,decided_at=now(),decided_by=uid where id=rid;
 return jsonb_build_object('id',rid,'status','Aprovado','appointment_id',aid,'confirmed',true,'awaiting_signal',false);
end $function$;

CREATE OR REPLACE FUNCTION pintart_private.customer_agenda_projection(d date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare p jsonb; periods jsonb; blocks jsonb; local_now timestamp:=now() at time zone 'America/Sao_Paulo'; released boolean;
begin
 if d is null or d<local_now::date or d>local_now::date+730 then raise exception 'Escolha uma data válida nos próximos 24 meses.' using errcode='22023';end if;
 select payload into strict p from public.pintart_state where id=1;
 released:=coalesce(p#>'{settings,openMonths}','[]'::jsonb) ? to_char(d,'YYYY-MM');
 -- Do not expose future private dates that Raquel has not opened yet.
 if not released and d<>local_now::date then return jsonb_build_object('date',d,'released',false,'periods','[]'::jsonb,'blocks','[]'::jsonb,'now',to_char(local_now,'HH24:MI'));end if;
 select coalesce(jsonb_agg(jsonb_build_object('start',r->>'start','end',r->>'end') order by r->>'start'),'[]'::jsonb) into periods
 from jsonb_array_elements(coalesce(pintart_private.working_hours(p->'settings',d)->'periods','[]'::jsonb)) r;
 select coalesce(jsonb_agg(jsonb_build_object('start',to_char(begin_at,'HH24:MI'),'end',case when finish_at::date>d then '24:00' else to_char(finish_at,'HH24:MI') end,'procedure',label,'state',progress) order by begin_at,finish_at,label),'[]'::jsonb)
 into blocks from (
  select a.appointment_date+a.start_time begin_at,a.appointment_date+a.start_time+a.duration_minutes*interval '1 minute' finish_at,
         pintart_private.customer_agenda_label(s.name,s.category) label,
         pintart_private.customer_agenda_progress(d,a.start_time,a.duration_minutes,a.status,sh.extras->'attendance',local_now) progress
  from pintart_core.appointments a left join pintart_core.services s on s.id=a.service_id
  left join pintart_core.record_shape sh on sh.collection='appointments' and sh.row_id=a.id
  where a.appointment_date=d and a.status in ('Pendente','Confirmado','Concluído') and a.duration_minutes>0
  union all
  select r.appointment_date+r.start_time,r.appointment_date+r.start_time+r.duration_minutes*interval '1 minute','Horário reservado','reserved'
  from pintart_private.portal_requests r where r.appointment_date=d and r.status='Solicitado' and r.duration_minutes>0
    and not exists(select 1 from pintart_core.appointments a where a.id=r.appointment_id and a.status in ('Pendente','Confirmado','Concluído'))
  union all
  select d+(b->>'start')::time,d+(b->>'end')::time,'Horário indisponível','blocked'
  from jsonb_array_elements(coalesce(p#>'{settings,agendaBlocks}','[]'::jsonb)) b
  where b->>'date'=d::text and b->>'start' ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' and b->>'end' ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
 ) q where finish_at>begin_at;
 return jsonb_build_object('date',d,'released',released,'periods',periods,'blocks',blocks,'now',to_char(local_now,'HH24:MI'));
end $function$;

CREATE OR REPLACE FUNCTION pintart_private.refresh_waitlist() RETURNS integer
 LANGUAGE plpgsql SET search_path TO '' AS $function$
declare p jsonb; w pintart_private.portal_waitlist%rowtype; today date:=(now() at time zone 'America/Sao_Paulo')::date;
begin
 perform 1 from pintart_private.state_head where id=1 for update;
 select payload into strict p from public.pintart_state where id=1;
 -- No automatic offers, no exclusive slot, no priority by order of arrival.
 -- Old automatically generated invitations become active wait entries again.
 update pintart_private.portal_waitlist set status='Aguardando',offer_date=null,offer_time=null,offer_times='{}',offer_price=null,offer_duration=null,expires_at=null,offered_by=null
 where status='Ofertada' and offered_by is null;
 -- Manual invitations are also nonexclusive; if they expire or are taken, keep the date interest.
 for w in select * from pintart_private.portal_waitlist where status='Ofertada' for update loop
  if w.expires_at<=now() or not pintart_private.wait_enabled(p) or pintart_private.online_booking_blocked(p,w.client_id) or not exists(
    select 1 from unnest(case when cardinality(w.offer_times)>0 then w.offer_times else array[to_char(w.offer_time,'HH24:MI')] end) ot
    where pintart_private.portal_slot_bookable(p,w.client_id,coalesce(w.offer_date,w.desired_date),ot::time,w.offer_duration)) then
   update pintart_private.portal_waitlist set status='Aguardando',offer_date=null,offer_time=null,offer_times='{}',offer_price=null,offer_duration=null,expires_at=null,offered_by=null where id=w.id;
  end if;
 end loop;
 update pintart_private.portal_waitlist set status='Expirada'
 where status='Aguardando' and not exists(select 1 from unnest(case when cardinality(desired_dates)>0 then desired_dates else array[desired_date] end) dd where dd>=today and (desired_time is null or dd+desired_time>now() at time zone 'America/Sao_Paulo'));
 return 0;
end $function$;

CREATE OR REPLACE FUNCTION pintart_private.waitlist_date_interest(cid text,d date) RETURNS boolean
 LANGUAGE sql STABLE SET search_path TO '' AS $function$
 select exists(select 1 from pintart_private.portal_waitlist w where w.client_id=cid and w.status in ('Aguardando','Ofertada')
   and (w.desired_date=d or d=any(w.desired_dates)) and pintart_private.portal_owner_ok(w.client_id,w.owner_uid))
$function$;

REVOKE ALL ON FUNCTION pintart_private.waitlist_date_interest(text,date) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION pintart_private.notify_waitlist_date(p jsonb,d date,event_scope text) RETURNS integer
 LANGUAGE plpgsql SET search_path TO '' AS $function$
declare c record; n uuid; ec text; expiry timestamptz; total integer:=0;
begin
 if not pintart_private.wait_enabled(p) or pintart_private.slot_lookup_closed_reason(p,d) is not null or d<(now() at time zone 'America/Sao_Paulo')::date then return 0;end if;
 if not exists(select 1 from pintart_private.portal_waitlist w where w.status in ('Aguardando','Ofertada') and (w.desired_date=d or d=any(w.desired_dates))) then return 0;end if;
 -- A cancellation can also be a blocked date or immediately replaced by another reservation.
 -- Do not advertise a date unless an actual service can still fit in at least one slot.
 if not exists(select 1 from pintart_private.work_slot_starts(p,d,1) x(t) where pintart_private.slot_has_availability(p,d,t::time)) then return 0;end if;
 expiry:=least(((d+1)::timestamp at time zone 'America/Sao_Paulo'),now()+interval '24 hours');
 if expiry<=now() then return 0;end if;
 for c in select distinct w.client_id from pintart_private.portal_waitlist w
   where w.status in ('Aguardando','Ofertada') and (w.desired_date=d or d=any(w.desired_dates))
   and pintart_private.portal_owner_ok(w.client_id,w.owner_uid) and not pintart_private.online_booking_blocked(p,w.client_id)
   order by w.client_id loop
  ec:='waitlist-date:'||d::text||':'||event_scope||':'||c.client_id;
  n:=null;
  insert into pintart_private.relationship_notices(event_key,kind,client_id,subject_id,slot,due_on,expires_at)
    values(ec,'slot_available',c.client_id,ec,d::timestamp,d,expiry) on conflict(event_key) do nothing returning id into n;
  if n is not null then total:=total+1;end if;
 end loop;
 return total;
end $function$;

REVOKE ALL ON FUNCTION pintart_private.notify_waitlist_date(jsonb,date,text) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION pintart_private.waitlist_cancelled_appointment() RETURNS trigger
 LANGUAGE plpgsql SET search_path TO '' AS $function$
declare p jsonb;
begin
 if old.status not in ('Pendente','Confirmado') or new.status<>'Cancelado' then return new;end if;
 -- Only actual customer/admin activity, not silent restore or maintenance.
 if auth.uid() is null or not (coalesce(pintart_private.portal_owner_ok(old.client_id,auth.uid()),false)
 or coalesce(pintart_private.portal_identity()=old.client_id,false) or coalesce(pintart_private.is_admin() and auth.jwt()->>'aal'='aal2',false)) then return new;end if;
 if not exists(select 1 from pintart_private.portal_waitlist w where w.status in ('Aguardando','Ofertada') and (w.desired_date=old.appointment_date or old.appointment_date=any(w.desired_dates))) then return new;end if;
 p:=pintart_core.reconstruct_state();
 perform pintart_private.notify_waitlist_date(p,old.appointment_date,'cancel:'||txid_current()::text);
 return new;
exception when others then raise warning 'Pintart waitlist: date update could not be queued';return new;
end $function$;

REVOKE ALL ON FUNCTION pintart_private.waitlist_cancelled_appointment() FROM PUBLIC,anon,authenticated;

CREATE TRIGGER pintart_waitlist_cancelled_appointment AFTER UPDATE OF status ON pintart_core.appointments FOR EACH ROW WHEN (OLD.status IN ('Pendente','Confirmado') AND NEW.status='Cancelado') EXECUTE FUNCTION pintart_private.waitlist_cancelled_appointment();

CREATE OR REPLACE FUNCTION pintart_private.relationship_notice_valid(n pintart_private.relationship_notices)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare c pintart_core.clients%rowtype; a pintart_core.appointments%rowtype; t date:=(now() at time zone 'America/Sao_Paulo')::date;
begin
 if n.withdrawn_at is not null or n.expires_at<=now() then return false;end if;
 select * into c from pintart_core.clients where id=n.client_id;
 if not found then return false;end if;
 if n.kind in ('wait_offer','slot_available') and exists(select 1 from pintart_core.record_shape r where r.collection='clients' and r.row_id=c.id and r.extras->'onlineBookingBlocked'='true'::jsonb) then return false;end if;
 if n.kind in ('confirmation','cancellation','reschedule','reminder_24h','reminder_2h') then
  select * into a from pintart_core.appointments where id=n.subject_id and client_id=c.id;
  return found and a.status=n.expected_status and a.appointment_date+a.start_time=n.slot
    and (n.kind not like 'reminder_%' or c.consent and pintart_private.relationship_rule('r1'));
 elsif n.kind like 'maintenance_%' then
  return c.consent and pintart_private.relationship_rule('r2') and n.due_on=pintart_private.maintenance_due_date(c.id) and pintart_private.email_no_future_booking(c.id);
 elsif n.kind='birthday' then
  return c.consent and pintart_private.relationship_rule('r3') and n.due_on=t and extract(month from c.birth_date)=extract(month from t) and extract(day from c.birth_date)=extract(day from t);
 elsif n.kind in ('post_application','retention') then
  return c.consent and pintart_private.relationship_rule(case when n.kind='retention' then 'r5' else 'r4' end)
    and exists(select 1 from pintart_core.appointments visit where visit.id=n.subject_id and visit.client_id=c.id and visit.status='Concluído')
    and (n.kind<>'retention' or pintart_private.email_no_future_booking(c.id));
 elsif n.kind='wait_offer' then
  return exists(select 1 from pintart_private.portal_waitlist w where w.id::text=n.subject_id and w.client_id=c.id and w.status='Ofertada' and w.expires_at>now() and coalesce(w.offer_date,w.desired_date)+w.offer_time=n.slot and w.expires_at=n.expires_at);
 elsif n.kind='slot_available' then
  if n.event_key like 'waitlist-date:%' then
   return n.due_on is not null and pintart_private.waitlist_date_interest(c.id,n.due_on) and not pintart_private.online_booking_blocked(pintart_core.reconstruct_state(),c.id);
  end if;
  return (case when n.event_key like 'slot_push:%' then pintart_private.slot_push_eligible(c.id) else pintart_private.slot_alert_eligible(c.id) end) and pintart_private.slot_has_availability(pintart_core.reconstruct_state(),n.slot::date,n.slot::time);
 elsif n.kind='payment_due' then
  return coalesce((pintart_private.customer_balance_summary(c.id)->>'overdue')::numeric,0)>0;
 end if;
 return false;
end $function$;

CREATE OR REPLACE FUNCTION pintart_private.relationship_message(n pintart_private.relationship_notices)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare title text; msg text; time_label text:=to_char(n.slot,'DD/MM/YYYY "às" HH24:MI'); tab text:='booking';
begin
 if n.kind='slot_available' and n.event_key like 'waitlist-date:%' then
  return jsonb_build_object('title','Novidade na sua lista de espera!','message','Há atualizações nos horários de '||to_char(n.due_on,'DD/MM/YYYY')||'. Consulte a agenda. A vaga é da primeira cliente que concluir o agendamento.','tab','booking','booking_date',n.due_on::text);
 end if;
 case n.kind
 when 'confirmation' then title:='Atendimento confirmado';msg:='Seu atendimento foi confirmado para '||time_label||'.';
 when 'cancellation' then title:='Atendimento cancelado';msg:='Seu atendimento de '||time_label||' foi cancelado. Você pode solicitar outro horário na agenda.';
 when 'reschedule' then title:='Horário atualizado';msg:='Seu horário mudou de '||to_char(n.previous_slot,'DD/MM/YYYY "às" HH24:MI')||' para '||time_label||'.'||case when n.expected_status='Pendente' then ' A confirmação ainda está pendente.' else '' end;
 when 'reminder_24h' then title:='Lembrete de atendimento';msg:='Seu atendimento está chegando: '||time_label||'.';
 when 'reminder_2h' then title:='Seu atendimento está próximo';msg:='Lembramos do seu horário de hoje, '||time_label||'.';
 when 'birthday' then title:='Feliz aniversário!';msg:='A Pintart deseja a você um dia especial, cheio de carinho e beleza.';tab:='overview';
 when 'post_application' then title:='Como estão suas unhas?';msg:='Queremos saber como está a sua aplicação. Se precisar de orientação ou reparo, fale com o estúdio.';tab:='overview';
 when 'retention' then title:='Reserve sua próxima visita';msg:='Ainda não encontramos um próximo atendimento reservado. Consulte os horários disponíveis para cuidar das suas unhas.';
 when 'wait_offer' then title:='Vaga da lista de espera disponível';msg:=coalesce((select 'Vaga em '||to_char(coalesce(w.offer_date,w.desired_date),'DD/MM/YYYY')||' · '||coalesce(nullif(array_to_string(w.offer_times,', '),''),to_char(w.offer_time,'HH24:MI'))||'. Responda em Meus agendamentos antes do prazo indicado.' from pintart_private.portal_waitlist w where w.id::text=n.subject_id),'Uma vaga compatível surgiu em '||time_label||'. Confira a oferta antes do prazo indicado.');tab:='appointments';
 when 'slot_available' then title:='Horário disponível';msg:='A Pintart tem uma vaga em '||time_label||'. Consulte os serviços e confirme seu agendamento enquanto houver disponibilidade.';
 when 'payment_due' then title:='Confira seus pagamentos';msg:='Há informações de pagamento para revisar. Consulte sua visão geral e fale com o estúdio se já tiver regularizado.';tab:='overview';
 else title:='Manutenção das unhas';msg:='Previsão de manutenção: '||to_char(n.due_on,'DD/MM/YYYY')||'. Consulte a agenda para reservar sua próxima visita.';
 end case;
 return jsonb_build_object('title',title,'message',msg,'tab',tab)||case when n.kind='slot_available' then jsonb_build_object('booking_date',n.slot::date::text,'booking_time',to_char(n.slot,'HH24:MI')) else '{}'::jsonb end;
end $function$;

CREATE OR REPLACE FUNCTION pintart_private.push_relationship_event()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare cat text; title text; body text;
begin
 case new.kind
 when 'confirmation' then cat:='agenda';title:='Agendamento confirmado';body:='Seu horário foi reservado. Confira os detalhes na Pintart.';
 when 'cancellation' then cat:='agenda';title:='Horário cancelado';body:='Confira seu histórico e os próximos horários.';
 when 'reschedule' then cat:='agenda';title:='Horário alterado';body:='Consulte a nova data e horário no aplicativo.';
 when 'reminder_24h' then cat:='reminders';title:='Seu atendimento está chegando';body:='Você tem um horário amanhã. Confira os detalhes.';
 when 'reminder_2h' then cat:='reminders';title:='Lembrete de atendimento';body:='Seu próximo atendimento está próximo. Confira o horário.';
 when 'slot_available' then cat:='waitlist';
  if new.event_key like 'waitlist-date:%' then title:='Novidade na sua lista de espera!';body:='Há atualizações nos horários de '||to_char(new.due_on,'DD/MM/YYYY')||'. Consulte a agenda e agende enquanto houver disponibilidade.';
  else title:='Horário disponível';body:='Vaga em '||to_char(new.slot,'DD/MM/YYYY "às" HH24:MI')||'. Acesse a agenda e reserve enquanto estiver disponível.';end if;
 when 'payment_due' then cat:='payments';title:='Aviso de pagamento';body:='Consulte Meus pagamentos na Pintart.';
 when 'maintenance_7d' then cat:='reminders';title:='Lembrete de manutenção';body:='Consulte seus próximos cuidados na Pintart.';
 when 'maintenance_due' then cat:='reminders';title:='Lembrete de manutenção';body:='Consulte seus próximos cuidados na Pintart.';
 when 'maintenance_3d' then cat:='reminders';title:='Lembrete de manutenção';body:='Consulte seus próximos cuidados na Pintart.';
 else return new;
 end case;
 perform pintart_private.push_enqueue('relationship:'||new.event_key,'client',new.client_id,cat,title,body,'relationship',new.id::text,null,now(),least(new.expires_at,now()+interval '24 hours'));
 return new;
exception when others then raise warning 'Pintart push: relationship event could not be queued';return new;
end $function$;

CREATE OR REPLACE FUNCTION pintart_private.priority_allows_new(p jsonb, cid text, d date)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare today date:=(now() at time zone 'America/Sao_Paulo')::date;
  start_at time; end_at time; capacity numeric; recurrent numeric; target integer;
begin
  -- A date update gives every interested and eligible waiter access to the same released date.
  -- General recurrence preference stays unchanged for all other dates/clients.
  if pintart_private.waitlist_date_interest(cid,d) and exists(select 1 from pintart_private.relationship_notices n where n.client_id=cid and n.due_on=d and n.event_key like 'waitlist-date:%' and n.withdrawn_at is null and n.expires_at>now()) then return true;end if;
  if p#>'{settings,portalPriority}' is distinct from 'true'::jsonb
    or pintart_private.client_recurring(cid,today+1)
    or d<=today+pintart_private.priority_release_days(p) then return true; end if;
  -- A malformed setting cannot grant a larger preference or crash queue processing.
  target:=case when coalesce(p#>>'{settings,priority}','') ~ '^([0-9]|[1-9][0-9]|100)$'
    then (p#>>'{settings,priority}')::integer else 80 end;
  if target=0 then return true; end if;
  start_at:=pintart_private.day_start(p,d);
  end_at:=pintart_private.day_end(p,d);
  capacity:=pintart_private.day_capacity(p,d);
  if capacity<=0 then return false; end if;
  -- Measure the union of occupied recurring-client intervals; simultaneous
  -- manual appointments must never inflate the published capacity.
  select coalesce(sum(extract(epoch from (upper(z.span)-lower(z.span)))/60),0) into recurrent
  from (
   select range_agg(a.slot * tsrange(d+(r->>'start')::time,d+(r->>'end')::time,'[)')) as occupied
   from pintart_core.appointments a
   cross join lateral jsonb_array_elements(coalesce(pintart_private.working_hours(p->'settings',d)->'periods','[]'::jsonb)) r
   where a.appointment_date=d and a.status in ('Pendente','Confirmado','Concluído')
     and a.slot && tsrange(d+(r->>'start')::time,d+(r->>'end')::time,'[)')
     and pintart_private.client_recurring(a.client_id,least(d,today+1))
  ) q cross join lateral unnest(q.occupied) z(span);
  return recurrent*100>=capacity*target;
end $function$;

CREATE OR REPLACE FUNCTION pintart_private.portal_dispatch(action text, args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := (select auth.uid()); cid text; p jsonb; v integer; d date; t time; sid text;
  quote jsonb; duration integer; price numeric; payment_policy jsonb; req pintart_private.portal_requests%rowtype; result jsonb;
  appt_id text; ref text; ref_title text; auto_result jsonb; required_amount numeric := 0; bank_ref text; credit_date date; admin_action boolean := action in ('admin_list','admin_decide');
begin
  if uid is null then raise exception 'Entre na sua conta.' using errcode='42501'; end if;
  if admin_action then
    if not (select pintart_private.is_admin()) or (select auth.jwt()->>'aal') is distinct from 'aal2' then
      raise exception 'Acesso administrativo com segundo fator obrigatório.' using errcode='42501';
    end if;
  elsif pintart_private.portal_identity() is null then
    raise exception 'Conta não vinculada a uma cliente autorizada.' using errcode='42501';
  end if;

  -- Serialize requests/decisions with canonical administrative writes. Other
  -- transactions only read the last committed projection.
  if action in ('request','admin_decide','cancel','deposit_details','deposit_claim') then
    perform 1 from pintart_private.state_head where id=1 for update;
    select payload,version into strict p,v from public.pintart_state where id=1;
  else
    perform 1 from pintart_private.state_head where id=1 for share;
    select payload,version into strict p,v from public.pintart_state where id=1;
  end if;
  if not admin_action then
    cid:=pintart_private.portal_identity();
    if cid is null then raise exception 'Conta não vinculada a uma cliente autorizada.' using errcode='42501'; end if;
  end if;
  if action in ('deposit_details','deposit_claim') then
    if admin_action then raise exception 'Acesso negado.' using errcode='42501';end if;
    select * into req from pintart_private.portal_requests r where r.id=(args->>'id')::uuid and r.client_id=cid and r.owner_uid=uid and r.status='Solicitado' and r.payment_amount>0 for update;
    if not found or (req.payment_expires_at is not null and req.payment_expires_at<=now()) then raise exception 'Pré-reserva indisponível ou expirada. Se já pagou, fale com o estúdio.' using errcode='22023';end if;
    if action='deposit_claim' then
      if req.payment_claimed_at is null then
        update pintart_private.portal_requests set payment_claimed_at=now(),payment_expires_at=case when payment_new_extension then least(now()+interval '48 hours',(appointment_date+start_time) at time zone 'America/Sao_Paulo') else null end where id=req.id returning * into req;
        insert into pintart_private.portal_activity(client_id,kind,title,message) values(cid,'portal_requests','Pix informado','Pagamento antecipado informado. Confira o extrato antes de aprovar a pré-reserva.');
      end if;
      return jsonb_build_object('id',req.id,'status',req.status)||pintart_private.payment_request_info(req);
    end if;
    if not pintart_private.portal_pix_config(p) then raise exception 'Pix indisponível. Consulte o estúdio.' using errcode='22023';end if;
    return jsonb_build_object('id',req.id,'amount',req.payment_amount,'pixKey',p#>>'{settings,pix}','name',p#>>'{settings,pixName}','city',p#>>'{settings,pixCity}')||pintart_private.payment_request_info(req);
  elsif action='catalog' then
    return jsonb_build_object('open',coalesce(p#>>'{settings,publicOpen}','false')='true',
      'today',(now() at time zone 'America/Sao_Paulo')::date,
      'name',(select name from pintart_core.clients where id=cid),
      'recurring',pintart_private.client_recurring(cid,(now() at time zone 'America/Sao_Paulo')::date+1),
      'priority_enabled',coalesce(p#>'{settings,portalPriority}'='true'::jsonb,false),
      'release_days',pintart_private.priority_release_days(p),
      'services',coalesce((WITH
  items AS MATERIALIZED (SELECT item, ord, item->>'id' AS id FROM jsonb_array_elements(p->'services') WITH ORDINALITY q(item,ord)),
  visible AS MATERIALIZED (SELECT s.*, i.item, i.ord, jsonb_build_object('services',jsonb_build_array(i.item),'settings',p->'settings','revisions',p->'revisions') AS small FROM pintart_core.services s JOIN items i ON i.id=s.id WHERE s.active),
  catalog AS MATERIALIZED (SELECT v.*, pintart_private.portal_category_order(v.small,v.id) AS cat_order,
      (SELECT jsonb_build_object('services',jsonb_agg(i.item ORDER BY i.ord),'revisions',p->'revisions') FROM items i WHERE i.id=v.id OR coalesce(v.item->'allowedAddons','[]'::jsonb)?i.id) AS addon_payload
    FROM visible v WHERE pintart_private.portal_category_visible(v.small,v.id))
  SELECT jsonb_agg(jsonb_build_object('id',s.id,'name',s.name,'category',s.category,'price',coalesce((select pr.price from pintart_core.price_revisions pr where pr.service_id=s.id and pr.effective_date<=(now() at time zone 'America/Sao_Paulo')::date order by pr.effective_date desc limit 1),s.base_price),
        'duration',s.duration_minutes,'description',left(coalesce(s.item->>'description',''),1200),
        'approval_mode',pintart_private.portal_approval_mode(s.small,s.id),'category_order',s.cat_order,
        'photos',coalesce((select jsonb_agg(f.item order by f.ordinal) from
          (select jsonb_build_object('id',g.row_id,'title',left(g.attributes->>'name',150),'image',left(g.attributes->>'image',2000)) item,g.ordinal
           from pintart_core.flex_records g where g.collection='gallery' and g.attributes->>'serviceId'=s.id and coalesce(g.attributes->>'galleryRole','')<>'inspiration' and g.attributes->'active'='true'::jsonb
           and g.attributes->>'image'~'^https://[^[:space:]]+$' order by g.ordinal limit 12) f),'[]'::jsonb)) || pintart_private.catalog_addon_config(s.addon_payload,s.id,(now() at time zone 'America/Sao_Paulo')::date) order by s.cat_order,s.category,
          coalesce((select min(ord) from jsonb_array_elements_text(case when jsonb_typeof(p#>'{settings,serviceDisplayOrder}')='array' then p#>'{settings,serviceDisplayOrder}' else '[]'::jsonb end) with ordinality as ranked(id,ord) where ranked.id=s.id),9223372036854775807::bigint),
          s.ord,s.name,s.id) FROM catalog s),'[]'::jsonb));
  elsif action='mine' then
    return jsonb_build_object('cashback',(select cashback from pintart_core.clients where id=cid),
      'attendance_no_shows',(select count(*) from pintart_core.appointments a where a.client_id=cid and a.status='No show'),
      'appointments',coalesce((select jsonb_agg(x order by x->>'date' desc,x->>'time' desc) from
        (select jsonb_build_object('id',a.id,'service',s.name,'date',a.appointment_date,'time',to_char(a.start_time,'HH24:MI'),'price',a.price,'status',a.status,'attendance',pintart_private.attendance_public((select j->'attendance' from jsonb_array_elements(p->'appointments') j where j->>'id'=a.id limit 1),a.start_time)) x
         from pintart_core.appointments a join pintart_core.services s on s.id=a.service_id where a.client_id=cid
         order by a.appointment_date desc,a.start_time desc) q),'[]'::jsonb),
      'requests',coalesce((select jsonb_agg(x order by x->>'created_at' desc) from
        (select jsonb_build_object('id',r.id,'service',r.service_name,'date',r.appointment_date,'time',to_char(r.start_time,'HH24:MI'),'price',r.price,'status',r.status,'addons',coalesce((select jsonb_agg(z-array['recipe','kit']) from jsonb_array_elements(r.addons) z),'[]'::jsonb),'created_at',r.created_at)||pintart_private.payment_request_info(r) x
         from pintart_private.portal_requests r where r.client_id=cid order by r.created_at desc limit 100) q),'[]'::jsonb));
  elsif action in ('slots','request') then
    if action='request' and pintart_private.online_booking_blocked(p,cid) then raise exception 'Horário indisponível. Atualize as vagas.' using errcode='22023';end if;
    sid:=args->>'service_id'; d:=(args->>'date')::date;
    quote:=pintart_private.portal_quote_addons(p,cid,sid,d,args->'addons');
    duration:=(quote->>'duration')::integer; price:=(quote->>'price')::numeric;
    if action='slots' then
      if pintart_private.online_booking_blocked(p,cid) then return (quote-'addons')||jsonb_build_object('slots','[]'::jsonb);end if;
      if not pintart_private.priority_allows_new(p,cid,d) then
        return (quote-'addons')||jsonb_build_object('slots','[]'::jsonb,'priority_limited',true,'release_date',d-pintart_private.priority_release_days(p));
      end if;
      select coalesce(jsonb_agg(to_char(x,'HH24:MI') order by x),'[]'::jsonb) into result
      from pintart_private.work_slot_starts(p,d,duration) x
      where pintart_private.portal_slot_bookable(p,cid,d,x::time,duration);
      payment_policy:=pintart_private.booking_payment_policy(p,cid,sid);
      return (quote-'addons')||jsonb_build_object('slots',result,'payment_percent',(payment_policy->>'percent')::integer,'payment_amount',round(price*(payment_policy->>'percent')::numeric/100,2));
    end if;
    if coalesce(args->>'time','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then raise exception 'Horário inválido.' using errcode='22023'; end if;
    t:=(args->>'time')::time;
    -- Honor an already issued offer if the preference rules were edited later.
    if not pintart_private.priority_allows_new(p,cid,d) and not exists(
      select 1 from pintart_private.portal_waitlist w where w.client_id=cid
        and w.service_id=sid and coalesce(w.offer_date,w.desired_date)=d and w.offer_time=t and w.offer_duration=duration
        and w.offer_price=price and w.status='Ofertada' and w.expires_at>now()
        and pintart_private.wait_enabled(p)
    ) then raise exception 'Data em janela de preferência para clientes recorrentes. Consulte a lista de espera.' using errcode='22023'; end if;
    if not coalesce(pintart_private.portal_slot_bookable(p,cid,d,t,duration),false) then raise exception 'Horário indisponível. Atualize as vagas.' using errcode='22023'; end if;
    if args->>'price' is null or args->>'duration' is null or (args->>'price')::numeric<>price or (args->>'duration')::integer<>duration then
      raise exception 'Preço ou duração atualizado. Consulte os horários novamente.' using errcode='22023';
    end if;
    if (select count(*) from pintart_private.portal_requests r where r.client_id=cid and r.status='Solicitado' and r.appointment_date>= (now() at time zone 'America/Sao_Paulo')::date)>=3 then
      raise exception 'Você já tem três solicitações pendentes. Aguarde o retorno.' using errcode='22023';
    end if;
    if (select count(*) from pintart_private.portal_requests r where r.client_id=cid and r.created_at>now()-interval '24 hours')>=10 then
      raise exception 'Limite de solicitações atingido. Tente amanhã.' using errcode='22023';
    end if;
    ref:=nullif(args->>'inspiration_id','');
    if ref is not null then ref_title:=pintart_private.portal_inspiration(sid,ref,cid);
      if ref_title is null then raise exception 'A inspiração não corresponde a este serviço ou não está mais publicada. Atualize o catálogo.' using errcode='22023';end if;
    end if;
    insert into pintart_private.portal_requests(owner_uid,client_id,service_id,service_name,appointment_date,start_time,duration_minutes,price,inspiration_id,inspiration_title,addons,reminder_text)
    values(uid,cid,sid,quote->>'name',d,t,duration,price,ref,ref_title,quote->'addons',pintart_private.portal_reminder(p,sid,args->'reminder_ack')) returning * into req;
    auto_result:=pintart_private.portal_auto_confirm(req.id);
    -- A normal booking after a date alert fulfils one matching wait entry.
    -- Explicit manual accept still links its own offer in portal_loyalty_wait.
    if not exists(select 1 from pintart_private.portal_waitlist w where w.client_id=cid and w.service_id=sid and w.status='Ofertada' and coalesce(w.offer_date,w.desired_date)=d) then
      update pintart_private.portal_waitlist set status='Aceita',request_id=req.id where id=(
        select w.id from pintart_private.portal_waitlist w where w.client_id=cid and w.service_id=sid and w.status='Aguardando' and (w.desired_date=d or d=any(w.desired_dates))
        order by (w.desired_date=d) desc,w.created_at,w.id limit 1);
    end if;
    return coalesce(auto_result,jsonb_build_object('id',req.id,'status',req.status,'confirmed',false));
  elsif action='cancel' then
    update pintart_private.portal_requests r set status='Cancelado',decided_at=now(),decided_by=uid
      where r.id=(args->>'id')::uuid and r.client_id=cid and r.status='Solicitado' and r.payment_claimed_at is null;
    if not found then raise exception 'Solicitação não encontrada ou já finalizada.' using errcode='22023'; end if;
    return jsonb_build_object('status','Cancelado');
  elsif action='admin_list' then
    return coalesce((select jsonb_agg(x order by x->>'date',x->>'time') from
      (select jsonb_build_object('id',r.id,'client',coalesce(c.name,'Cadastro indisponível'),'service',r.service_name,'date',r.appointment_date,'time',to_char(r.start_time,'HH24:MI'),
        'duration',r.duration_minutes,'price',r.price,'status',r.status,'inspiration_title',r.inspiration_title,'addons',r.addons,'reminder_text',r.reminder_text,'requires_review',coalesce(r.payment_amount>0,false))||pintart_private.payment_request_info(r) x
       from pintart_private.portal_requests r left join pintart_core.clients c on c.id=r.client_id where r.status='Solicitado'
       order by r.appointment_date,r.start_time limit 100) q),'[]'::jsonb);
  elsif action='admin_decide' then
    if args->>'decision' not in ('approve','reject') or args->>'decision' is null then raise exception 'Decisão inválida.' using errcode='22023'; end if;
    select * into req from pintart_private.portal_requests r where r.id=(args->>'id')::uuid and r.status='Solicitado' for update;
    if not found then raise exception 'Solicitação já finalizada.' using errcode='22023'; end if;
    if req.payment_amount is not null and req.payment_expires_at is not null and req.payment_expires_at<=now() then raise exception 'Pré-reserva expirada. Confira eventual Pix antes de tratar o caso.' using errcode='22023';end if;
    if args->>'decision'='reject' then
      update pintart_private.portal_requests set status='Recusado',decided_at=now(),decided_by=uid where id=req.id;
      return jsonb_build_object('status','Recusado');
    end if;
    if args->>'version' is null or (args->>'version')::integer<>v then raise exception 'Painel desatualizado. Recarregue antes de aprovar.' using errcode='40001'; end if;
    if not pintart_private.portal_owner_ok(req.client_id,req.owner_uid)
      then raise exception 'Conta da cliente não está mais autorizada.' using errcode='22023'; end if;
    quote:=pintart_private.portal_quote_addons(p,req.client_id,req.service_id,req.appointment_date,req.addons);
    duration:=(quote->>'duration')::integer; price:=(quote->>'price')::numeric;
    if duration<>req.duration_minutes or price<>req.price or quote->'addons' is distinct from req.addons then raise exception 'Preço ou duração mudou. Recuse e solicite um novo pedido.' using errcode='22023'; end if;
    if not coalesce(pintart_private.portal_slot_available(p,req.appointment_date,req.start_time,duration),false) then raise exception 'Horário não está mais disponível.' using errcode='22023'; end if;
    if req.payment_amount is not null then
      if req.payment_claimed_at is null or args->'payment_confirmed' is distinct from 'true'::jsonb then raise exception 'A cliente precisa informar o Pix e o estúdio conferir o extrato.' using errcode='22023';end if;
      bank_ref:=upper(trim(coalesce(args->>'bank_reference','')));
      if bank_ref !~ '^[A-Z0-9_-]{8,80}$' then raise exception 'Informe a referência bancária do Pix (8 a 80 caracteres).' using errcode='22023';end if;
      if not pintart_private.valid_date(args->>'credit_date') then raise exception 'Informe a data do crédito.' using errcode='22023';end if;
      credit_date:=(args->>'credit_date')::date;
      if credit_date>(now() at time zone 'America/Sao_Paulo')::date then raise exception 'Data de crédito futura.' using errcode='22023';end if;
      required_amount:=req.payment_amount;
    elsif (pintart_private.booking_payment_policy(p,req.client_id,req.service_id)->>'percent')::int>0 then
      raise exception 'Solicitação anterior à política de Pix. Oriente a cliente a fazer nova reserva com pagamento antecipado.' using errcode='22023';
    end if;
    appt_id:=gen_random_uuid()::text;
    p:=jsonb_set(p,'{appointments}',(p->'appointments')||jsonb_build_array(jsonb_build_object(
      'id',appt_id,'client',req.client_id,'service',req.service_id,'date',req.appointment_date,
      'time',to_char(req.start_time,'HH24:MI'),'duration',duration,'price',price,'status',case when required_amount>0 then 'Pendente' else 'Confirmado' end,
      'extras',0,'notes','Solicitação do portal'||case when req.inspiration_title is not null then ' · Inspiração: '||req.inspiration_title else '' end,'inspiration',coalesce(req.inspiration_id,''),'addons',req.addons,'reminderText',req.reminder_text)||case when required_amount>0 then jsonb_build_object('portalSignalRequired',required_amount) else '{}'::jsonb end));
    update public.pintart_state set payload=p,version=v+1 where id=1 and version=v;
    if not found then raise exception 'Painel desatualizado.' using errcode='40001'; end if;
    if required_amount>0 then
      -- First write created a pending canonical appointment. Record verified receipt and confirm
      -- in the same transaction, using the existing immutable Pix ledger validation.
      select payload into strict p from public.pintart_state where id=1;
      p:=jsonb_set(p,'{ledger}',p->'ledger'||jsonb_build_array(jsonb_build_object('id',gen_random_uuid()::text,'date',credit_date,'type','Entrada','desc','Sinal Pix: '||req.service_name,'cat','Sinal de atendimento','amount',required_amount,'status','Pago','method','Pix','pixAdvanceFor',appt_id,'pixBankRef',bank_ref)));
      p:=jsonb_set(p,'{appointments}',(select jsonb_agg(case when j->>'id'=appt_id then j||'{"status":"Confirmado"}'::jsonb else j end order by ord) from jsonb_array_elements(p->'appointments') with ordinality as z(j,ord)));
      update public.pintart_state set payload=p,version=v+2 where id=1 and version=v+1;
      if not found then raise exception 'Painel desatualizado.' using errcode='40001';end if;
    end if;
    update pintart_private.portal_requests set status='Aprovado',appointment_id=appt_id,decided_at=now(),decided_by=uid where id=req.id;
    return jsonb_build_object('status','Aprovado','appointment_id',appt_id,'awaiting_signal',false);
  end if;
  raise exception 'Operação inválida.' using errcode='22023';
end $function$;

CREATE OR REPLACE FUNCTION pintart_private.slot_push(args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare p jsonb; d date; t time; aud text:=args->>'audience'; c record; n uuid; sent_count int:=0; dev_count int:=0; waiting int:=0; expiry timestamptz; event text;
begin
 if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then raise exception 'Segundo fator administrativo obrigatório.' using errcode='42501';end if;
 if aud not in ('all','waitlist') or aud is null or not pintart_private.valid_date(args->>'date') or coalesce(args->>'time','')!~'^([01][0-9]|2[0-3]):[0-5][0-9]$' or args->'confirmed' is distinct from 'true'::jsonb then raise exception 'Confira data, horário, público e confirme o envio.' using errcode='22023';end if;
 d:=(args->>'date')::date;t:=(args->>'time')::time;
 perform 1 from pintart_private.state_head where id=1 for update;
 select payload into strict p from public.pintart_state where id=1;
 if d+t<=now() at time zone 'America/Sao_Paulo' or pintart_private.working_hours(p->'settings',d) is null or p#>'{settings,publicOpen}' is distinct from 'true'::jsonb or not(coalesce(p#>'{settings,openMonths}','["2026-12"]'::jsonb) ? to_char(d,'YYYY-MM')) then
  raise exception 'Esse horário ainda não está liberado para agendamento online ou já passou.' using errcode='22023';end if;
 if not exists(select 1 from pintart_private.push_config where id=1 and enabled and public_key is not null) then raise exception 'As notificações push não estão disponíveis no momento.' using errcode='22023';end if;
 if aud='waitlist' then
  sent_count:=pintart_private.notify_waitlist_date(p,d,'manual:'||txid_current()::text);
  return jsonb_build_object('count',sent_count,'waitlist_offers',0,'message',sent_count||' cliente(s) da lista de espera avisada(s) sobre a data. Nenhuma vaga foi reservada.');
 end if;
 if not pintart_private.slot_has_availability(p,d,t) then return jsonb_build_object('count',0,'message','O horário não está mais disponível para reserva online; nenhum aviso geral foi enviado.');end if;
 expiry:=least((d+t) at time zone 'America/Sao_Paulo',now()+interval '24 hours');
 for c in select cl.id from pintart_core.clients cl where pintart_private.slot_push_eligible(cl.id) order by cl.id loop
  event:='slot_push:'||c.id||':'||to_char(d+t,'YYYY-MM-DD HH24:MI');
  n:=null;
  insert into pintart_private.relationship_notices(event_key,kind,client_id,subject_id,slot,due_on,expires_at)
  values(event,'slot_available',c.id,event,d+t,d,expiry) on conflict(event_key) do nothing returning id into n;
  if n is not null then
   sent_count:=sent_count+1;
   dev_count:=dev_count+(select count(*) from pintart_private.push_devices pd where pd.audience='client' and pd.client_id=c.id and 'waitlist'=any(pd.categories) and pintart_private.push_device_valid(pd));
  end if;
 end loop;
 return jsonb_build_object('count',sent_count,'devices',dev_count,'message',case when sent_count=0 then 'Nenhum novo aviso: não há clientes inscritas elegíveis ou a vaga já foi divulgada.' else sent_count||' cliente(s) inscrita(s), '||dev_count||' aparelho(s) elegível(is). Avisos adicionados à fila; não houve reserva automática.' end);
end $function$;

CREATE OR REPLACE FUNCTION pintart_private.slot_alert(args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare p jsonb; d date; t time; audience text:=args->>'audience'; c record; n pintart_private.relationship_notices%rowtype; count_sent int:=0; expiry timestamptz; event text;
begin
 if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then raise exception 'Segundo fator administrativo obrigatório.' using errcode='42501';end if;
 if audience not in ('waitlist','selected','all') or coalesce(args->>'time','')!~'^([01][0-9]|2[0-3]):[0-5][0-9]$' then raise exception 'Selecione horário e público válidos.' using errcode='22023';end if;
 d:=(args->>'date')::date;t:=(args->>'time')::time;
 perform 1 from pintart_private.state_head where id=1 for update;
 select payload into strict p from public.pintart_state where id=1;
 if d+t<=now() at time zone 'America/Sao_Paulo' or pintart_private.working_hours(p->'settings',d) is null then raise exception 'Horário passado ou fora do expediente.' using errcode='22023';end if;
 perform pintart_private.refresh_waitlist();
 if audience='waitlist' then
  count_sent:=pintart_private.notify_waitlist_date(p,d,'manual:'||txid_current()::text);
  return jsonb_build_object('count',count_sent,'message',count_sent||' aviso(s) da lista de espera registrados no portal e no push; nenhuma vaga reservada.');
 end if;
 if not pintart_private.slot_has_availability(p,d,t) then raise exception 'Vaga preenchida, bloqueada ou reservada temporariamente para a fila de espera.' using errcode='22023';end if;
 if audience='selected' and (jsonb_typeof(args->'client_ids') is distinct from 'array' or jsonb_array_length(args->'client_ids') not between 1 and 200) then raise exception 'Selecione até 200 clientes autorizadas.' using errcode='22023';end if;
 expiry:=least((d+t) at time zone 'America/Sao_Paulo',now()+interval '24 hours');
 -- Dedupe by client and slot; bounded fanout and existing email daily budget.
 for c in select cl.id from pintart_core.clients cl where pintart_private.slot_alert_eligible(cl.id)
  and (audience='all' or args->'client_ids' ? cl.id) order by cl.id limit 240 loop
  event:='slot:'||c.id||':'||to_char(d+t,'YYYY-MM-DD HH24:MI');
  insert into pintart_private.relationship_notices(event_key,kind,client_id,subject_id,slot,due_on,expires_at)
  values(event,'slot_available',c.id,event,d+t,d,expiry) on conflict(event_key) do nothing returning * into n;
  if found then count_sent:=count_sent+1;perform pintart_private.enqueue_vacancy_email(n);end if;
 end loop;
 return jsonb_build_object('count',count_sent,'message',count_sent||' aviso(s) registrados; envios por e-mail respeitam consentimento e limite diário.');
end
$function$;
