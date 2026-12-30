-- Keep admin notification text complete, without changing reservation data,
-- delivery preferences, customer notifications or historical events.
CREATE OR REPLACE FUNCTION pintart_private.emit_admin_named_activity(cid text, event_kind text, event_key text, label text, detail text, cat text, src text, subject text, expected_status text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare nm text; eid uuid:=md5('admin-event:'||event_key)::uuid;
begin
 select nullif(btrim(c.name),'') into nm from pintart_core.clients c where c.id=cid;
 if nm is null then return;end if;
 insert into pintart_private.portal_activity(id,client_id,kind,title,message,requires_ack,admin_only,admin_subject_id)
 values(eid,cid,event_kind,label,detail,false,true,subject) on conflict(id) do nothing;
 if not found then return;end if;
 perform pintart_private.push_enqueue(event_key,'admin',cid,cat,left(nm||' · '||label,120),left(case when event_kind='admin_client_registered' then label||' · '||nm else detail end,220),src,subject,expected_status,now(),now()+interval '12 hours');
end $function$;

CREATE OR REPLACE FUNCTION pintart_private.admin_form_submission_event()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare label text;
begin
 if new.status<>'submitted' or new.submitted_by is distinct from 'client' then return new;end if;
 if tg_op='UPDATE' and old.status='submitted' and old.submitted_by='client' then return new;end if;
 label:=case when new.kind='anamnesis' then 'Anamnese preenchida' else 'Ficha preenchida' end;
 perform pintart_private.emit_admin_named_activity(new.client_id,'admin_form_submitted','admin-form-submission:'||new.id::text,label,label||' · '||coalesce(nullif(btrim(new.title),''),'Ficha sem título'),'requests','admin_form_submission',new.id::text,'submitted');
 return new;
exception when others then raise warning 'Pintart admin: form submission event could not be saved';return new;
end $function$;

CREATE OR REPLACE FUNCTION pintart_private.push_appointment_event()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare k text; title text; procedure_name text; event_date date; event_time time; event_service_id text; uid uuid:=auth.uid(); slot text:=to_char(new.appointment_date+new.start_time,'YYYY-MM-DD HH24:MI');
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
  -- A cancellation describes the reservation that was cancelled, never the day the request was made.
  if k='cancelled' then event_date:=old.appointment_date;event_time:=old.start_time;event_service_id:=old.service_id;
  else event_date:=new.appointment_date;event_time:=new.start_time;event_service_id:=new.service_id;end if;
  select nullif(btrim(s.name),'') into procedure_name from pintart_core.services s where s.id=event_service_id;
  perform pintart_private.emit_admin_named_activity(new.client_id,'admin_appointment_'||k, 'appointment:'||new.id||':'||k||':'||gen_random_uuid(),title,
    title||' · '||to_char(event_date,'DD/MM/YYYY')||' às '||to_char(event_date+event_time,'HH24:MI')||' · '||coalesce(procedure_name,'Procedimento não identificado'),
    'agenda','appointment',new.id,new.status||'|'||slot);
 end if;
 return new;
exception when others then raise warning 'Pintart push: appointment event could not be queued';return new;
end $function$;

CREATE OR REPLACE FUNCTION pintart_private.push_request_event()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare j jsonb:=to_jsonb(new); oldj jsonb; st text:=j->>'status'; kind text:=j->>'kind'; src text:=tg_table_name;
 aud text; cat text:='requests'; title text; body text; label text; client_name text; procedure_name text; slot_label text; expected text:=st; id text:=j->>'id'; cid text:=j->>'client_id';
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
 label:=title;
 if aud='admin' then
  select nullif(btrim(c.name),'') into client_name from pintart_core.clients c where c.id=cid;
  title:=left(coalesce(client_name,'Cliente')||' · '||label,120);
 end if;
 body:=case when aud='admin' then 'Abra a Central de notificações para conferir.' when src='portal_waitlist' and st='Ofertada' then 'Vaga da lista de espera em '||pintart_private.publication_date_label(coalesce(j->>'offer_date',j->>'desired_date'))||', '||coalesce((select string_agg(x,', ' order by ord) from jsonb_array_elements_text(case when jsonb_typeof(j->'offer_times')='array' then j->'offer_times' else '[]'::jsonb end) with ordinality t(x,ord)),left(j->>'offer_time',5),'horário disponível')||'. Confirme em Meus agendamentos antes do prazo.' when src='portal_waitlist' then 'Abra Meus agendamentos para conferir e responder.' else 'Abra a Pintart para consultar os detalhes.' end;
 if aud='admin' and src='portal_requests' then
  procedure_name:=coalesce(nullif(btrim(j->>'service_name'),''),(select nullif(btrim(s.name),'') from pintart_core.services s where s.id=j->>'service_id'));
  slot_label:=to_char((j->>'appointment_date')::date,'DD/MM/YYYY')||' às '||left(j->>'start_time',5);
  body:=label||' · '||slot_label||' · '||coalesce(procedure_name,'Procedimento não identificado');
 elsif aud='admin' and src='portal_changes' then
  select nullif(btrim(s.name),'') into procedure_name from pintart_core.appointments a join pintart_core.services s on s.id=a.service_id where a.id=j->>'appointment_id';
  slot_label:=to_char((j->>'old_date')::date,'DD/MM/YYYY')||' às '||left(j->>'old_time',5);
  if kind='reschedule' then slot_label:=slot_label||' → '||to_char((j->>'new_date')::date,'DD/MM/YYYY')||' às '||left(j->>'new_time',5);end if;
  body:=label||' · '||slot_label||' · '||coalesce(procedure_name,'Procedimento não identificado');
 end if;
 perform pintart_private.push_enqueue(src||':'||id||':'||coalesce(expected,'')||':'||gen_random_uuid(),aud,cid,cat,title,case when aud='admin' then left(body,220) else body end,src,id,expected,now(),
 case when src='portal_waitlist' and st='Ofertada' then least(coalesce((j->>'expires_at')::timestamptz,now()+interval '1 hour'),now()+interval '12 hours') else now()+interval '12 hours' end);
 return new;
exception when others then raise warning 'Pintart push: request event could not be queued';return new;
end $function$;
