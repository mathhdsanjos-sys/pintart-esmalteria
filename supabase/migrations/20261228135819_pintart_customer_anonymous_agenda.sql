-- Customer-only calendar projection: no identifiers, client names, prices, notes,
-- photos, actual attendance times or administrative data leave the database.
create or replace function pintart_private.customer_agenda_label(service_name text, service_category text)
returns text language sql immutable set search_path to ''
as $$
 select case
   when v like '%manutenc%' and v like '%alongamento%' then 'Manutenção de alongamento'
   when v like '%manutenc%' and v like '%blindagem%' then 'Manutenção de blindagem'
   when v like '%manutenc%' and v like '%gel%' then 'Manutenção em gel'
   when v like '%manutenc%' then 'Manutenção'
   when v like '%alongamento%' then 'Alongamento'
   when v like '%blindagem%' then 'Blindagem'
   when v like '%banho%gel%' then 'Banho de gel'
   when v like '%esmalta%gel%' then 'Esmaltação em gel'
   when v like '%esmalta%' or v like '%esmalte%' then 'Esmaltação'
   when v like '%pedicure%' then 'Pedicure'
   when v like '%manicure%' then 'Manicure'
   when v like '%repar%' or v like '%reposi%' then 'Reparo'
   when v like '%remoc%' then 'Remoção'
   else 'Procedimento' end
 from (select translate(lower(concat_ws(' ',service_name,service_category)), 'áàãâéêíóôõúç', 'aaaaeeiooouc') v) s
$$;

create or replace function pintart_private.customer_agenda_progress(d date, scheduled time, duration integer, appointment_status text, attendance jsonb, local_now timestamp)
returns text language sql immutable set search_path to ''
as $$
 select case
   when appointment_status='Concluído' or valid_end then 'finished'
   when d=local_now::date and valid_start and local_now>d+scheduled+duration*interval '1 minute' then 'overrun'
   when d=local_now::date and valid_start then 'in_progress'
   when d=local_now::date and appointment_status='Confirmado' and local_now>d+scheduled then 'start_unrecorded'
   when appointment_status='Pendente' then 'reserved'
   else 'scheduled' end
 from (select coalesce(attendance->>'start' ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$',false) valid_start,
              coalesce(attendance->>'end' ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$',false) valid_end) a
$$;

create or replace function pintart_private.customer_agenda_projection(d date)
returns jsonb language plpgsql stable set search_path to ''
as $$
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
  union all
  select d+ot::time,d+ot::time+w.offer_duration*interval '1 minute','Horário reservado','reserved'
  from pintart_private.portal_waitlist w cross join lateral unnest(case when cardinality(w.offer_times)>0 then w.offer_times else array[to_char(w.offer_time,'HH24:MI')] end) ot
  where w.status='Ofertada' and w.expires_at>now() and coalesce(w.offer_date,w.desired_date)=d and w.offer_duration>0 and ot is not null
 ) q where finish_at>begin_at;
 return jsonb_build_object('date',d,'released',released,'periods',periods,'blocks',blocks,'now',to_char(local_now,'HH24:MI'));
end $$;

-- Reuse the existing password session and reject callers before any projection.
create or replace function pintart_private.customer_agenda_workspace(token text, args jsonb)
returns jsonb language plpgsql security definer set search_path to ''
as $$
declare s pintart_private.phone_portal_session%rowtype; d date;
begin
 if coalesce(token,'') !~ '^[a-f0-9]{64}$' then return jsonb_build_object('session_expired',true);end if;
 select * into s from pintart_private.phone_portal_session where token_hash=sha256(convert_to(token,'UTF8')) for update;
 if not found or s.expires_at<=now() or s.last_used<=now()-interval '30 minutes'
    or not pintart_private.phone_portal_link_ok(s.client_id,s.user_id,s.revision,s.identity_hash)
 then return jsonb_build_object('session_expired',true);end if;
 if jsonb_typeof(args) is distinct from 'object' or args - 'date' <> '{}'::jsonb or coalesce(args->>'date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
  raise exception 'Consulta de agenda inválida.' using errcode='22023';
 end if;
 d:=(args->>'date')::date;
 update pintart_private.phone_portal_session set last_used=now() where token_hash=s.token_hash;
 return pintart_private.customer_agenda_projection(d);
end $$;

-- Keep the existing REST entry point; all other operations retain their exact handler.
create or replace function public.pintart_customer_workspace(token text, action text, args jsonb default '{}'::jsonb)
returns jsonb language sql set search_path to ''
return case when action='agenda_day' then pintart_private.customer_agenda_workspace(token,args)
       else pintart_private.customer_workspace(token,action,args) end;

revoke all on function pintart_private.customer_agenda_label(text,text) from public,anon,authenticated;
revoke all on function pintart_private.customer_agenda_progress(date,time,integer,text,jsonb,timestamp) from public,anon,authenticated;
revoke all on function pintart_private.customer_agenda_projection(date) from public,anon,authenticated;
revoke all on function pintart_private.customer_agenda_workspace(text,jsonb) from public,anon,authenticated;
grant execute on function pintart_private.customer_agenda_workspace(text,jsonb) to anon,authenticated;
