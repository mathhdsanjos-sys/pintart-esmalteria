-- Match the active-client rule already used by the production dispatcher.
create or replace function pintart_private.client_active_for_announcements(cid text) returns boolean language sql stable set search_path='' as $$
 select exists(select 1 from pintart_core.clients c join pintart_core.record_shape r on r.collection='clients' and r.row_id=c.id
 where c.id=cid and r.extras->'clientActive' is distinct from 'false'::jsonb and nullif(r.extras->>'archivedAt','') is null)
$$;
revoke all on function pintart_private.client_active_for_announcements(text) from public,anon,authenticated;
-- Explicit acknowledgments and publication recipient snapshots. No new push provider.
alter table pintart_private.publication_reads add column acknowledged_at timestamptz;
alter table pintart_private.relationship_notices add column acknowledged_at timestamptz;
alter table pintart_private.relationship_notices add column requires_ack boolean not null default false;
alter table pintart_private.relationship_notices alter column requires_ack set default true;
alter table pintart_private.portal_activity add column acknowledged_at timestamptz;
alter table pintart_private.portal_activity add column requires_ack boolean not null default false;
alter table pintart_private.portal_activity alter column requires_ack set default true;
alter table pintart_private.publication_log drop constraint publication_log_kind_check;
alter table pintart_private.publication_log add constraint publication_log_kind_check
 check(kind in ('forms','agenda','rules','prices','products','gallery','courses','services','news','studio','exception','hours'));
create table pintart_private.publication_recipients (
 publication_id uuid not null references pintart_private.publication_log(id) on delete cascade,
 client_id text not null,
 included_at timestamptz not null default now(),
 enrolled_devices integer not null default 0,
 push_accepted_at timestamptz,
 primary key(publication_id,client_id)
);
alter table pintart_private.publication_recipients enable row level security;
revoke all on pintart_private.publication_recipients from public,anon,authenticated;
create index publication_recipients_client_idx on pintart_private.publication_recipients(client_id,publication_id);
-- Preserve the actual already-dispatched publication; snapshot current audience for its acknowledgment.
insert into pintart_private.publication_recipients(publication_id,client_id,enrolled_devices,push_accepted_at)
select p.id,c.id,(select count(*) from pintart_private.push_devices d where d.audience='client' and d.client_id=c.id and pintart_private.push_device_valid(d) and 'announcements'=any(d.categories)),
 (select min(z.finished_at) from pintart_private.push_events e join pintart_private.push_deliveries z on z.event_id=e.id join pintart_private.push_devices d on d.id=z.device_id
  where e.source='publication' and e.subject_id=p.id::text and d.client_id=c.id and z.status='sent')
from pintart_private.publication_log p cross join pintart_core.clients c
where pintart_private.client_active_for_announcements(c.id);
-- This is an in-portal copy update only; do not resend the notification already accepted by the push service.
update pintart_private.publication_log set title='Preencha sua ficha de anamnese',message='A Raquel disponibilizou a ficha de anamnese atualizada. Se ela estiver pendente no seu portal, preencha antes de agendar. Caso já tenha enviado a ficha, confira o histórico.'
where kind='forms' and pintart_private.publication_current(publication_log);

create or replace function pintart_private.publication_emit(k text, event_key text, ttl text, msg text, reference_id text DEFAULT NULL::text, fingerprint text DEFAULT NULL::text, starts timestamptz DEFAULT now(), ends timestamptz DEFAULT (now() + interval '30 days'), push_starts timestamptz DEFAULT NULL::timestamptz)
returns void language plpgsql set search_path='' as $$
declare pub_id uuid; delivery_start timestamptz:=coalesce(push_starts,starts); preview text;
begin
 if starts>=ends or ends<=now() then return;end if;
 if k is null or coalesce(trim(ttl),'')='' or coalesce(trim(msg),'')='' then return;end if;
 insert into pintart_private.publication_log(kind,event_key,title,message,ref_id,fingerprint,starts_at,ends_at)
 values(k,event_key,left(ttl,180),left(msg,20000),reference_id,fingerprint,starts,ends)
 on conflict on constraint publication_log_event_key_key do nothing returning id into pub_id;
 if pub_id is null then return;end if;
 insert into pintart_private.publication_recipients(publication_id,client_id,enrolled_devices)
 select pub_id,c.id,(select count(*) from pintart_private.push_devices d where d.audience='client' and d.client_id=c.id and pintart_private.push_device_valid(d) and 'announcements'=any(d.categories))
 from pintart_core.clients c where pintart_private.client_active_for_announcements(c.id);
 preview:=regexp_replace(trim(msg),'[[:space:]]+',' ','g');
 if length(preview)>200 then preview:=left(preview,180)||'… Leia no portal.';end if;
 perform pintart_private.push_enqueue('publication:'||event_key,'all_clients',null,'announcements',left(ttl,120),preview,'publication',pub_id::text,null,delivery_start,least(ends,delivery_start+interval '24 hours'));
end $$;

create function pintart_private.publication_currency(v jsonb) returns text language sql immutable set search_path='' as $$
 select case when (v #>> '{}') ~ '^[0-9]+([.][0-9]+)?$' then 'R$ '||replace(to_char((v#>>'{}')::numeric,'FM999999990.00'),'.',',') else 'valor atualizado' end
$$;
create function pintart_private.publication_date_label(v text) returns text language sql immutable set search_path='' as $$
 select case when v ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then substr(v,9,2)||'/'||substr(v,6,2)||'/'||substr(v,1,4) else coalesce(v,'') end
$$;
create function pintart_private.publication_month_label(v text) returns text language sql immutable set search_path='' as $$
 select case when v ~ '^[0-9]{4}-(0[1-9]|1[0-2])$' then (array['janeiro','fevereiro','março','abril','maio','junho','julho','agosto','setembro','outubro','novembro','dezembro'])[substr(v,6,2)::int]||'/'||left(v,4) else coalesce(v,'') end
$$;
create function pintart_private.publication_period_label(h jsonb) returns text language sql immutable set search_path='' as $$
 select case when h is null or h='null'::jsonb then 'sem atendimento' else coalesce((select string_agg((x->>'start')||' às '||(x->>'end'),' e ' order by ord) from jsonb_array_elements(coalesce(h->'periods','[]'::jsonb)) with ordinality z(x,ord)),'sem atendimento') end
$$;
create function pintart_private.publication_price_details(p jsonb, prior jsonb) returns text[]
language plpgsql stable set search_path='' as $$
declare result text[]:='{}'; r record; svc text; label text; line text; v jsonb;
begin
 for r in select a,b from jsonb_array_elements(coalesce(p->'services','[]')) a
 join jsonb_array_elements(coalesce(prior->'services','[]')) b on a->>'id'=b->>'id'
 where pintart_private.portal_category_visible(p,a->>'id') and a->'price' is distinct from b->'price' loop
  result:=array_append(result,coalesce(r.a->>'name','Procedimento')||': novo valor '||pintart_private.publication_currency(r.a->'price')||' (anterior: '||pintart_private.publication_currency(r.b->'price')||').');
 end loop;
 for r in select a,b from jsonb_array_elements(coalesce(p->'services','[]')) a
 join jsonb_array_elements(coalesce(prior->'services','[]')) b on a->>'id'=b->>'id'
 where pintart_private.portal_category_visible(p,a->>'id') and coalesce(a->'addonRates','{}') is distinct from coalesce(b->'addonRates','{}') loop
  svc:=coalesce(r.a->>'name','Procedimento');
  for v in select jsonb_build_object('key',x.key,'rate',x.value) from jsonb_each(case when jsonb_typeof(r.a->'addonRates')='object' then r.a->'addonRates' else '{}'::jsonb end) x
   where x.value is distinct from r.b->'addonRates'->x.key loop
   label:=coalesce(v#>>'{rate,name}',(select x->>'name' from jsonb_array_elements(coalesce(p->'services','[]')) x where x->>'id'=v->>'key'),'Adicional');
   result:=array_append(result,svc||' · '||label||': '||case when v#>'{rate,active}'='false'::jsonb then 'adicional desativado' when v#>'{rate,price}' is not null then 'valor '||pintart_private.publication_currency(v#>'{rate,price}') else 'condições atualizadas' end||'.');
  end loop;
  if not exists(select 1 from unnest(result) x where x like svc||' · %') then
    result:=array_append(result,svc||': tabela de adicionais atualizada.');end if;
 end loop;
 for r in select a from jsonb_array_elements(coalesce(p->'revisions','[]')) a
 where pintart_private.portal_category_visible(p,a->>'service') and not exists(select 1 from jsonb_array_elements(coalesce(prior->'revisions','[]')) b
 where b->>'id'=a->>'id' and b->'price' is not distinct from a->'price' and b->'date' is not distinct from a->'date' and b->'service' is not distinct from a->'service') order by a->>'date',a->>'id' loop
  select coalesce(x->>'name','Procedimento') into svc from jsonb_array_elements(coalesce(p->'services','[]')) x where x->>'id'=r.a->>'service';
  result:=array_append(result,'A partir de '||pintart_private.publication_date_label(r.a->>'date')||', '||coalesce(svc,'procedimento')||' terá o novo valor de '||pintart_private.publication_currency(r.a->'price')||'.');
 end loop;
 for r in select b from jsonb_array_elements(coalesce(prior->'revisions','[]')) b
 where pintart_private.portal_category_visible(p,b->>'service') and b->>'date'>=(now() at time zone 'America/Sao_Paulo')::date::text
 and not exists(select 1 from jsonb_array_elements(coalesce(p->'revisions','[]')) a where a->>'id'=b->>'id') loop
  select coalesce(x->>'name','Procedimento') into svc from jsonb_array_elements(coalesce(p->'services','[]')) x where x->>'id'=r.b->>'service';
  result:=array_append(result,'O reajuste de '||coalesce(svc,'procedimento')||' previsto para '||pintart_private.publication_date_label(r.b->>'date')||' foi cancelado.');
 end loop;
 return result;
end $$;

-- Produce audience-visible descriptions; called only inside the secured administrative save.
create function pintart_private.publication_descriptions(p jsonb, prior jsonb)
returns table(kind text,title text,message text,ref_id text,fingerprint text) language plpgsql stable set search_path='' as $$
declare k text; s jsonb:=coalesce(p->'settings','{}'); old_s jsonb:=coalesce(prior->'settings','{}'); lines text[]; names text[]; d date; h jsonb; oldh jsonb; public_new boolean; public_old boolean; rec record; today date:=(now() at time zone 'America/Sao_Paulo')::date; m text; new_open text[]; closed text[]; first_month text;
begin
 -- Monthly booking availability.
 select coalesce(array_agg(pintart_private.publication_month_label(x) order by x),'{}') into new_open
 from jsonb_array_elements_text(coalesce(s->'openMonths','["2026-12"]'::jsonb)) x
 where s->'publicOpen'='true'::jsonb and x>=to_char(today,'YYYY-MM') and (old_s->'publicOpen' is distinct from 'true'::jsonb or not(coalesce(old_s->'openMonths','["2026-12"]'::jsonb) ? x));
 select coalesce(array_agg(pintart_private.publication_month_label(x) order by x),'{}') into closed
 from jsonb_array_elements_text(coalesce(old_s->'openMonths','["2026-12"]'::jsonb)) x
 where old_s->'publicOpen'='true'::jsonb and x>=to_char(today,'YYYY-MM') and (s->'publicOpen' is distinct from 'true'::jsonb or not(coalesce(s->'openMonths','["2026-12"]'::jsonb) ? x));
 if cardinality(new_open)>0 or cardinality(closed)>0 then
  kind:='agenda';title:=case when cardinality(new_open)=1 and cardinality(closed)=0 then 'Agenda de '||new_open[1]||' aberta' when cardinality(new_open)>0 then 'Novos meses da agenda liberados' else 'Agenda do estúdio atualizada' end;
  message:=concat_ws(E'\n',case when cardinality(new_open)>0 then 'Agendamentos liberados para '||array_to_string(new_open,', ')||'. Escolha seu procedimento e reserve um horário.' end,
    case when cardinality(closed)>0 then 'Novas reservas fechadas para '||array_to_string(closed,', ')||'. Os agendamentos existentes permanecem.' end);
  ref_id:=null;fingerprint:=null;return next;
 end if;
 -- Exceptional dates, including changes or closure of an already published date.
 for rec in select distinct x->>'date' as day_key from (select x from jsonb_array_elements(coalesce(s->'agendaExceptions','[]')) x union all select x from jsonb_array_elements(coalesce(old_s->'agendaExceptions','[]')) x) q where x->>'date'>=today::text and pintart_private.valid_date(x->>'date') order by 1 loop
  d:=rec.day_key::date; m:=left(rec.day_key,7);
  public_new:=s->'publicOpen'='true'::jsonb and coalesce(s->'openMonths','["2026-12"]'::jsonb) ? m;
  public_old:=old_s->'publicOpen'='true'::jsonb and coalesce(old_s->'openMonths','["2026-12"]'::jsonb) ? m;
  if not coalesce(public_new,false) then continue;end if;
  h:=pintart_private.working_hours(s,d);oldh:=case when public_old then pintart_private.working_hours(old_s,d) end;
  if h is not distinct from oldh then continue;end if;
  kind:='exception';title:=case when h is null then 'Agenda excepcional fechada em '||pintart_private.publication_date_label(rec.day_key) when oldh is null then 'Horário excepcional aberto em '||pintart_private.publication_date_label(rec.day_key) else 'Horário excepcional atualizado em '||pintart_private.publication_date_label(rec.day_key) end;
  message:=case when h is null then 'Não haverá novas reservas nessa data. Os agendamentos existentes permanecem.' else 'Atendimento em '||pintart_private.publication_date_label(rec.day_key)||', das '||pintart_private.publication_period_label(h)||'. Consulte a disponibilidade e agende enquanto houver vaga.' end;
  ref_id:=rec.day_key;fingerprint:=encode(sha256(convert_to(coalesce(h,'null'::jsonb)::text,'UTF8')),'hex');return next;
 end loop;
 -- Compare public weekly working hours without sending for changes to client-specific blocks.
 if s->'publicOpen'='true'::jsonb and ((s->'weeklyHours',s->'days',s->'start',s->'end') is distinct from (old_s->'weeklyHours',old_s->'days',old_s->'start',old_s->'end')) then
  lines:='{}';for rec in select i,(array['domingo','segunda-feira','terça-feira','quarta-feira','quinta-feira','sexta-feira','sábado'])[i+1] as day_name from generate_series(0,6) i loop
   d:=date '2027-01-03'+rec.i;h:=pintart_private.working_hours(s-'agendaExceptions',d);oldh:=pintart_private.working_hours(old_s-'agendaExceptions',d);
   if h is distinct from oldh then lines:=array_append(lines,initcap(rec.day_name)||': '||pintart_private.publication_period_label(h)||'.');end if;
  end loop;
  if cardinality(lines)>0 then kind:='hours';title:='Horários de atendimento atualizados';message:=array_to_string(lines,E'\n')||E'\nConsulte a agenda antes de escolher seu horário.';ref_id:=null;fingerprint:=null;return next;end if;
 end if;
 foreach k in array pintart_private.publication_state_kinds(p,prior) loop
  kind:=k;ref_id:=null;fingerprint:=null;lines:='{}';names:='{}';
  case k
   when 'agenda' then continue;
   when 'rules' then
    title:='Leia as regras atualizadas do estúdio';message:='';
    if coalesce(s->'cancelNoticeHours','24'::jsonb) is distinct from coalesce(old_s->'cancelNoticeHours','24'::jsonb) then message:='Cancelamentos e reagendamentos: antecedência geral de '||coalesce(s->>'cancelNoticeHours','24')||' horas.'||E'\n\n';end if;
    if coalesce(s->>'portalRules','') is distinct from coalesce(old_s->>'portalRules','') then message:=message||'Regras publicadas pela Raquel:'||E'\n'||coalesce(nullif(s->>'portalRules',''),'As regras anteriores foram retiradas.');end if;
   when 'prices' then
    lines:=pintart_private.publication_price_details(p,prior);title:=case when exists(select 1 from unnest(lines) l where l like 'A partir de %') then 'Reajuste de preço programado' else 'Valores dos procedimentos atualizados' end;
    message:=coalesce(nullif(array_to_string(lines,E'\n'),''),'A tabela de valores foi atualizada. Consulte os serviços no portal.');
   when 'services' then
    title:='Procedimentos atualizados';
    for rec in select a,b from jsonb_array_elements(coalesce(p->'services','[]')) a left join jsonb_array_elements(coalesce(prior->'services','[]')) b on a->>'id'=b->>'id'
      where pintart_private.portal_category_visible(p,a->>'id') and (not pintart_private.portal_category_visible(prior,a->>'id') or exists(select 1 from unnest(array['name','cat','description','duration','maintenance','max','application','secondary','addonOnly','addonMax','billingMode','sharedNails','allowedAddons','addonReminder','approvalMode','reviewMode']) f where a->f is distinct from b->f)) loop
      lines:=array_append(lines,coalesce(rec.a->>'name','Procedimento')||case when rec.b is null or not pintart_private.portal_category_visible(prior,rec.a->>'id') then ': novo procedimento disponível' else ': condições atualizadas' end||
       case when rec.a->'duration' is distinct from rec.b->'duration' and rec.a->>'duration' is not null then ' · duração '||(rec.a->>'duration')||' min' else '' end||
       case when rec.a->'maintenance' is distinct from rec.b->'maintenance' and rec.a->>'maintenance' is not null then ' · manutenção em até '||(rec.a->>'maintenance')||' dias' else '' end||
       case when rec.a->'description' is distinct from rec.b->'description' and nullif(rec.a->>'description','') is not null then ' · '||left(rec.a->>'description',500) else '' end||'.');
    end loop;
    message:=coalesce(nullif(array_to_string(lines,E'\n'),''),'Os procedimentos foram atualizados. Consulte as condições na lista de serviços.');
   when 'products','gallery','courses' then
    title:=case k when 'products' then 'Novidades na vitrine' when 'gallery' then 'Novas inspirações da Pintart' else 'Novidades em cursos e workshops' end;
    for rec in select a from jsonb_array_elements(coalesce(p->k,'[]')) a where a->'active'='true'::jsonb and nullif(a->>'archivedAt','') is null and nullif(a->>'deletedAt','') is null and
      (k='products' and old_s->'shop' is distinct from 'true'::jsonb or not exists(select 1 from jsonb_array_elements(coalesce(prior->k,'[]')) b where a->>'id'=b->>'id' and b->'active'='true'::jsonb and nullif(b->>'archivedAt','') is null and nullif(b->>'deletedAt','') is null and (a-array['clicks','views','updatedAt','createdAt','order','ordinal','archivedWasActive'])=(b-array['clicks','views','updatedAt','createdAt','order','ordinal','archivedWasActive']))) loop
     lines:=array_append(lines,coalesce(nullif(rec.a->>'name',''),case k when 'products' then 'Produto' when 'gallery' then 'Inspiração' else 'Curso' end)||case when k='products' and rec.a?'price' then ' · '||pintart_private.publication_currency(rec.a->'price') else '' end);
    end loop;
    message:='Publicações novas ou atualizadas:'||E'\n'||coalesce(nullif(array_to_string(lines,E'\n'),''),'Confira no portal.');
   when 'studio' then
    title:='Informações do estúdio atualizadas';
    message:=concat_ws(E'\n',case when s->>'portalTitle' is distinct from old_s->>'portalTitle' then 'Título: '||coalesce(s->>'portalTitle','') end,
      case when s->>'portalSubtitle' is distinct from old_s->>'portalSubtitle' then coalesce(s->>'portalSubtitle','') end,
      case when s->>'portalAbout' is distinct from old_s->>'portalAbout' then 'Sobre o estúdio: '||coalesce(s->>'portalAbout','') end,
      case when s->>'portalAddress' is distinct from old_s->>'portalAddress' then 'Endereço: '||coalesce(s->>'portalAddress','') end,
      case when s->>'portalAdditional' is distinct from old_s->>'portalAdditional' then coalesce(s->>'portalAdditional','') end);
   else continue;
  end case;
  if coalesce(trim(message),'')<>'' then return next;end if;
 end loop;
end $$;

create or replace function pintart_private.publication_state_changes(p jsonb, prior jsonb) returns void
language plpgsql set search_path='' as $$
declare r record;
begin
 for r in select * from pintart_private.publication_descriptions(p,prior) loop
  perform pintart_private.publication_emit(r.kind,'state:'||txid_current()::text||':'||r.kind||coalesce(':'||r.ref_id,''),r.title,r.message,r.ref_id,r.fingerprint,now(),
   case when r.kind='exception' then least(now()+interval '30 days',((r.ref_id::date+1)::timestamp at time zone 'America/Sao_Paulo')) else now()+interval '30 days' end);
 end loop;
end $$;

revoke all on function pintart_private.publication_currency(jsonb),pintart_private.publication_date_label(text),pintart_private.publication_month_label(text),pintart_private.publication_period_label(jsonb),pintart_private.publication_price_details(jsonb,jsonb),pintart_private.publication_descriptions(jsonb,jsonb) from public,anon,authenticated;

-- General availability has no customer context. Do not pass NULL to the per-customer booking gate.
create or replace function pintart_private.slot_has_availability(p jsonb, d date, t time without time zone)
returns boolean language sql stable set search_path='' as $$
 select p#>'{settings,publicOpen}'='true'::jsonb and coalesce(p#>'{settings,openMonths}','["2026-12"]'::jsonb) ? to_char(d,'YYYY-MM')
 and pintart_private.working_hours(p->'settings',d) is not null
 and exists(select 1 from pintart_core.services s where s.active and pintart_private.portal_category_visible(p,s.id)
 and coalesce(pintart_private.service_item(p,s.id)->'addonOnly','false'::jsonb)<>'true'::jsonb and pintart_private.portal_slot_available(p,d,t,s.duration_minutes)
 and not exists(select 1 from pintart_private.portal_requests r where r.status='Solicitado' and r.appointment_date=d and tsrange(d+r.start_time,d+r.start_time+r.duration_minutes*interval '1 minute','[)') && tsrange(d+t,d+t+s.duration_minutes*interval '1 minute','[)'))
 and not exists(select 1 from pintart_private.portal_waitlist w cross join lateral unnest(case when cardinality(w.offer_times)>0 then w.offer_times else array[to_char(w.offer_time,'HH24:MI')] end) ot
 where w.status='Ofertada' and w.expires_at>now() and coalesce(w.offer_date,w.desired_date)=d and tsrange(d+ot::time,d+ot::time+w.offer_duration*interval '1 minute','[)') && tsrange(d+t,d+t+s.duration_minutes*interval '1 minute','[)')))
$$;

create function pintart_private.slot_push_eligible(cid text) returns boolean language sql stable set search_path='' as $$
 select pintart_private.client_active_for_announcements(cid)
 and exists(select 1 from pintart_core.clients c join pintart_core.record_shape r on r.collection='clients' and r.row_id=c.id where c.id=cid
  and r.extras->'onlineBookingBlocked' is distinct from 'true'::jsonb
  and (case when r.extras->>'paymentFlag' in ('green','yellow','red') then r.extras->>'paymentFlag' when c.no_show_count>0 then 'red' else 'green' end)='green')
 and exists(select 1 from pintart_private.push_devices d where d.client_id=cid and d.audience='client' and 'waitlist'=any(d.categories) and pintart_private.push_device_valid(d))
$$;

-- Manual vacancy button: push only, never email/WhatsApp or create a booking.
create function pintart_private.slot_push(args jsonb) returns jsonb language plpgsql set search_path='' as $$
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
 -- Preserve the established FIFO offer process. Never broadcast a slot reserved for a waiting client.
 perform pintart_private.refresh_waitlist();
 select count(*) into waiting from pintart_private.portal_waitlist w where w.status='Ofertada' and w.expires_at>now() and coalesce(w.offer_date,w.desired_date)=d
 and (w.offer_time=t or to_char(t,'HH24:MI')=any(w.offer_times));
 if aud='waitlist' or waiting>0 then
  return jsonb_build_object('count',0,'waitlist_offers',waiting,'message',case when waiting>0 then 'Este horário está em oferta prioritária para a lista de espera. A cliente correspondente é avisada e a prioridade foi preservada.' else 'Não há oferta de lista de espera para esse horário.' end);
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
end $$;
revoke all on function pintart_private.slot_push_eligible(text),pintart_private.slot_push(jsonb) from public,anon,authenticated;

-- Both explicit science and legacy "read" are supported, but bulk read never silently acknowledges a notice.
create or replace function pintart_private.relationship_customer(token text, action text, args jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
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
  update pintart_private.portal_activity set read_at=coalesce(read_at,now()),acknowledged_at=coalesce(acknowledged_at,now()) where id=rid and client_id=s.client_id;
  update pintart_private.relationship_notices n set read_at=coalesce(n.read_at,now()),acknowledged_at=coalesce(n.acknowledged_at,now()) where n.id=rid and n.client_id=s.client_id and pintart_private.relationship_notice_valid(n);
 elsif action='read' then
  rid:=(args->>'id')::uuid;
  insert into pintart_private.publication_reads(publication_id,client_id) select p.id,s.client_id from pintart_private.publication_log p join pintart_private.publication_recipients rec on rec.publication_id=p.id and rec.client_id=s.client_id where p.id=rid and pintart_private.publication_current(p) on conflict do nothing;
  update pintart_private.portal_activity set read_at=coalesce(read_at,now()) where id=rid and client_id=s.client_id and not requires_ack;
  update pintart_private.relationship_notices n set read_at=coalesce(n.read_at,now()) where n.id=rid and n.client_id=s.client_id and not n.requires_ack and pintart_private.relationship_notice_valid(n);
 elsif action='read_all' then
  update pintart_private.portal_activity set read_at=coalesce(read_at,now()) where client_id=s.client_id and read_at is null and not requires_ack;
  update pintart_private.relationship_notices n set read_at=coalesce(n.read_at,now()) where n.client_id=s.client_id and n.read_at is null and not n.requires_ack and pintart_private.relationship_notice_valid(n);
 elsif action is distinct from 'list' then raise exception 'Operação inválida.' using errcode='22023';end if;
 select coalesce(jsonb_agg(x order by (x->>'created_at')::timestamptz desc),'[]'::jsonb) into rows
 from (select jsonb_build_object('id',n.id,'kind',n.kind,'created_at',n.created_at,'expires_at',n.expires_at,'read_at',n.read_at,'acknowledged_at',n.acknowledged_at,'requires_ack',n.requires_ack)||pintart_private.relationship_message(n) x
 from pintart_private.relationship_notices n where n.client_id=s.client_id and pintart_private.relationship_notice_valid(n)
 order by n.created_at desc limit 100) q;
 select coalesce(jsonb_agg(x order by x->>'created_at' desc),'[]'::jsonb) into rows from (select value x from jsonb_array_elements(rows) union all select jsonb_build_object('id',e.id,'kind',e.kind,'title',e.title,'message',e.message,'tab',case when e.kind='form_request' then 'forms' else 'booking' end,'created_at',e.created_at,'read_at',e.read_at,'acknowledged_at',e.acknowledged_at,'requires_ack',e.requires_ack) from pintart_private.portal_activity e where e.client_id=s.client_id order by 1 limit 250) z;
 select coalesce(jsonb_agg(x order by x->>'created_at' desc),'[]'::jsonb) into rows from
 (select value x from jsonb_array_elements(rows)
  union all select jsonb_build_object('id',p.id,'kind','publication_'||p.kind,'title',p.title,'message',p.message,'tab',case p.kind when 'agenda' then 'booking' when 'exception' then 'booking' when 'hours' then 'booking' when 'forms' then 'anamnesis' when 'rules' then 'rules' when 'products' then 'products' when 'prices' then 'services' when 'services' then 'services' when 'gallery' then 'inspirations' else 'overview' end,'created_at',p.starts_at,'read_at',r.read_at,'acknowledged_at',r.acknowledged_at,'requires_ack',true,'booking_date',case when p.kind='exception' then p.ref_id end)
  from pintart_private.publication_log p join pintart_private.publication_recipients rec on rec.publication_id=p.id and rec.client_id=s.client_id
  left join pintart_private.publication_reads r on r.publication_id=p.id and r.client_id=s.client_id where pintart_private.publication_current(p)) q;
 return jsonb_build_object('rows',rows,'unread',(select count(*) from pintart_private.publication_log p join pintart_private.publication_recipients rec on rec.publication_id=p.id and rec.client_id=s.client_id where pintart_private.publication_current(p) and not exists(select 1 from pintart_private.publication_reads r where r.publication_id=p.id and r.client_id=s.client_id and r.acknowledged_at is not null))+
  (select count(*) from pintart_private.relationship_notices n where n.client_id=s.client_id and (case when n.requires_ack then n.acknowledged_at is null else n.read_at is null end) and pintart_private.relationship_notice_valid(n))+
  (select count(*) from pintart_private.portal_activity e where e.client_id=s.client_id and (case when e.requires_ack then e.acknowledged_at is null else e.read_at is null end)));
end $$;

CREATE OR REPLACE FUNCTION pintart_private.publication_current(p pintart_private.publication_log)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select p.starts_at<=now() and p.ends_at>now() and
 case p.kind
 when 'forms' then exists(select 1 from pintart_private.form_templates t where t.id::text=p.ref_id and t.portal_published_at is not null and not t.archived and pintart_private.publication_form_fingerprint(t)=p.fingerprint)
 when 'news' then exists(select 1 from pintart_core.flex_records r where r.collection='notices' and r.row_id=p.ref_id and r.attributes->'active'='true'::jsonb and nullif(r.attributes->>'archivedAt','') is null and pintart_private.publication_notice_fingerprint(r.attributes)=p.fingerprint)
 when 'exception' then exists(select 1 from (select jsonb_object_agg(property,value) cfg from pintart_core.document_properties where section='settings') q
  where q.cfg->'publicOpen'='true'::jsonb and coalesce(q.cfg->'openMonths','["2026-12"]'::jsonb) ? left(p.ref_id,7)
  and encode(sha256(convert_to(coalesce(pintart_private.working_hours(q.cfg,p.ref_id::date),'null'::jsonb)::text,'UTF8')),'hex')=p.fingerprint)
 else true end
$function$
;

CREATE OR REPLACE FUNCTION pintart_private.publication_form_trigger()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare f text;
begin
 if new.portal_published_at is null or new.archived then return new;end if;
 if tg_op='UPDATE' and old.portal_published_at is not distinct from new.portal_published_at and old.revision=new.revision then return new;end if;
 f:=pintart_private.publication_form_fingerprint(new);
 perform pintart_private.publication_emit('forms','form:'||new.id::text||':'||f,case when tg_op='UPDATE' and old.portal_published_at is not null then 'Preencha a anamnese atualizada' else 'Preencha sua ficha de anamnese' end,'A Raquel disponibilizou a ficha de anamnese atualizada. Se estiver pendente, preencha antes de agendar. Consulte Minha anamnese no portal.',new.id::text,f);
 return new;
exception when others then raise warning 'Pintart: falha ao enfileirar publicação de ficha (SQLSTATE %)',SQLSTATE;return new;
end $function$
;

CREATE OR REPLACE FUNCTION pintart_private.push_studio_notice()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare j jsonb:=new.attributes; starts timestamptz; ends timestamptz; f text;
begin
 if new.collection<>'notices' or nullif(j->>'archivedAt','') is not null or j->'active' is distinct from 'true'::jsonb or not pintart_private.valid_date(j->>'start') or not pintart_private.valid_date(j->>'end') then return new;end if;
 f:=pintart_private.publication_notice_fingerprint(j);
 if tg_op='UPDATE' and old.attributes->'active'='true'::jsonb and nullif(old.attributes->>'archivedAt','') is null and pintart_private.publication_notice_fingerprint(old.attributes)=f then return new;end if;
 starts:=greatest(now(),(j->>'start')::date::timestamp at time zone 'America/Sao_Paulo');
 ends:=((j->>'end')::date+1)::timestamp at time zone 'America/Sao_Paulo';
 perform pintart_private.publication_emit('news','news:'||new.row_id||':'||txid_current()::text||':'||f,coalesce(nullif(left(j->>'name',120),''),'Comunicado da Pintart'),coalesce(nullif(j->>'text',''),'Leia o comunicado publicado pela Raquel.')||E'\nVigência: '||pintart_private.publication_date_label(j->>'start')||' a '||pintart_private.publication_date_label(j->>'end')||'.',new.row_id,f,starts,ends);
 return new;
exception when others then raise warning 'Pintart: falha ao enfileirar comunicado (SQLSTATE %)',SQLSTATE;return new;
end $function$
;

CREATE OR REPLACE FUNCTION pintart_private.push_enqueue(event_key text, audience text, client_id text, category text, title text, body text, source text, subject_id text, expected text, not_before timestamp with time zone, expires_at timestamp with time zone, target_device uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare f record;
begin
 if source='form_request' then
  select r.id,r.kind,r.title into f from pintart_private.form_records r where r.id::text=subject_id and r.client_id=push_enqueue.client_id and r.status='pending';
  if found then
   title:=case when f.kind='anamnesis' then 'Preencha sua ficha de anamnese' else 'Preencha a ficha solicitada pela Raquel' end;
   body:=case when f.kind='anamnesis' then 'Sua ficha de anamnese está pendente. Abra Minha anamnese e preencha.' else 'Uma ficha está disponível no portal. Abra Minhas fichas para preencher.' end;
   insert into pintart_private.portal_activity(id,client_id,kind,title,message)
    values(md5('form-request:'||f.id::text)::uuid,push_enqueue.client_id,'form_request','Preencha: '||left(f.title,150),'A Raquel enviou esta ficha para preenchimento. Abra Minhas fichas e responda.')
    on conflict(id) do nothing;
  end if;
 end if;
 if not exists(select 1 from pintart_private.push_config c where c.id=1 and c.enabled and c.public_key is not null) then return; end if;
 if expires_at<=now() or not_before>=expires_at then return;end if;
 insert into pintart_private.push_events(event_key,audience,client_id,category,title,body,source,subject_id,expected,not_before,expires_at,target_device)
 values(event_key,audience,client_id,category,title,body,source,subject_id,expected,not_before,expires_at,target_device)
 on conflict on constraint push_events_event_key_key do nothing;
end $function$
;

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
 body:=case when aud='admin' then 'Abra a Central de notificações para conferir.' when src='portal_waitlist' and st='Ofertada' then 'Vaga da lista de espera em '||pintart_private.publication_date_label(coalesce(j->>'offer_date',j->>'desired_date'))||', '||coalesce((select string_agg(x,', ' order by ord) from jsonb_array_elements_text(case when jsonb_typeof(j->'offer_times')='array' then j->'offer_times' else '[]'::jsonb end) with ordinality t(x,ord)),left(j->>'offer_time',5),'horário disponível')||'. Confirme em Meus agendamentos antes do prazo.' when src='portal_waitlist' then 'Abra Meus agendamentos para conferir e responder.' else 'Abra a Pintart para consultar os detalhes.' end;
 perform pintart_private.push_enqueue(src||':'||id||':'||coalesce(expected,'')||':'||gen_random_uuid(),aud,case when aud='client' then cid end,cat,title,body,src,id,expected,now(),
 case when src='portal_waitlist' and st='Ofertada' then least(coalesce((j->>'expires_at')::timestamptz,now()+interval '1 hour'),now()+interval '12 hours') else now()+interval '12 hours' end);
 return new;
exception when others then raise warning 'Pintart push: request event could not be queued';return new;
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
 when 'portal_waitlist' then return exists(select 1 from pintart_private.portal_waitlist r where r.id::text=e.subject_id and (r.status=e.expected or r.status||'|'||coalesce(to_jsonb(r)->>'expires_at','')||'|'||coalesce(to_jsonb(r)->>'offer_time','')||'|'||coalesce(to_jsonb(r)->>'offer_date','')=e.expected or r.status||'|'||coalesce(to_jsonb(r)->>'expires_at','')||'|'||coalesce(to_jsonb(r)->>'offer_time','')||'|'||coalesce(to_jsonb(r)->>'offer_date','')||'|'||coalesce((to_jsonb(r)->'offer_times')::text,'')=e.expected) and (e.client_id is null or r.client_id=e.client_id) and (r.status<>'Ofertada' or r.expires_at>now()));
 when 'special_schedule_requests' then return exists(select 1 from pintart_private.special_schedule_requests r where r.id::text=e.subject_id and (r.status=e.expected or r.status||'|'||coalesce(to_jsonb(r)->>'customer_decision','')=e.expected) and (e.client_id is null or r.client_id=e.client_id));
 when 'cashback_requests' then return exists(select 1 from pintart_private.cashback_requests r where r.id::text=e.subject_id and r.status=e.expected and (e.client_id is null or r.client_id=e.client_id));
 when 'studio' then return exists(select 1 from pintart_core.flex_records r where r.collection='notices' and r.row_id=e.subject_id and r.attributes->'active'='true'::jsonb and nullif(r.attributes->>'archivedAt','') is null and coalesce(r.attributes->>'pushNoticeToken','') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' and e.event_key='studio:'||r.row_id||':'||(r.attributes->>'pushNoticeToken') and encode(sha256(convert_to(r.attributes::text,'UTF8')),'hex')=e.expected);
 else return false;
 end case;
end $function$
;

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
 when 'slot_available' then cat:='waitlist';title:='Horário disponível';body:='Vaga em '||to_char(new.slot,'DD/MM/YYYY "às" HH24:MI')||'. Acesse a agenda e reserve enquanto estiver disponível.';
 when 'payment_due' then cat:='payments';title:='Aviso de pagamento';body:='Consulte Meus pagamentos na Pintart.';
 when 'maintenance_7d' then cat:='reminders';title:='Lembrete de manutenção';body:='Consulte seus próximos cuidados na Pintart.';
 when 'maintenance_due' then cat:='reminders';title:='Lembrete de manutenção';body:='Consulte seus próximos cuidados na Pintart.';
 when 'maintenance_3d' then cat:='reminders';title:='Lembrete de manutenção';body:='Consulte seus próximos cuidados na Pintart.';
 else return new;
 end case;
 perform pintart_private.push_enqueue('relationship:'||new.event_key,'client',new.client_id,cat,title,body,'relationship',new.id::text,null,now(),least(new.expires_at,now()+interval '24 hours'));
 return new;
exception when others then raise warning 'Pintart push: relationship event could not be queued';return new;
end $function$
;

CREATE OR REPLACE FUNCTION pintart_private.relationship_message(n pintart_private.relationship_notices)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare title text; msg text; time_label text:=to_char(n.slot,'DD/MM/YYYY "às" HH24:MI'); tab text:='booking';
begin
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
end $function$
;

CREATE OR REPLACE FUNCTION pintart_private.push_tick()
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
  ((e.audience='admin' and x.audience='admin') or (e.audience='client' and x.audience='client' and x.client_id=e.client_id) or (e.audience='all_clients' and x.audience='client' and pintart_private.client_active_for_announcements(x.client_id)))
  and (e.source<>'publication' or exists(select 1 from pintart_private.publication_recipients pr where pr.publication_id::text=e.subject_id and pr.client_id=x.client_id))
  and x.enabled_at<=greatest(e.created_at,e.not_before) and (e.target_device is null or e.target_device=x.id)
  and (e.category='test' or e.category=any(x.categories))
  left join pintart_private.push_deliveries z on z.event_id=e.id and z.device_id=x.id
  where e.expires_at>now() and e.not_before<=now() and pintart_private.push_event_valid(e) and pintart_private.push_device_valid(x)
  and (z.id is null or z.attempts<3 and z.next_attempt<=now() and (z.status='queued' or z.status='sending' and z.lease_until<now()))) then return;end if;
 token:=encode(extensions.gen_random_bytes(32),'hex');
 update pintart_private.push_config set challenge_hash=sha256(convert_to(token,'UTF8')),challenge_until=now()+interval '2 minutes',challenge_used_at=null where id=1;
 perform net.http_post(url:=cfg.dispatch_url,body:=jsonb_build_object('challenge',token),headers:='{"Content-Type":"application/json"}'::jsonb,timeout_milliseconds:=90000);
end $function$
;

CREATE OR REPLACE FUNCTION pintart_private.push_transport(action text, args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
   ((e.audience='admin' and x.audience='admin') or (e.audience='client' and x.audience='client' and x.client_id=e.client_id) or (e.audience='all_clients' and x.audience='client' and pintart_private.client_active_for_announcements(x.client_id)))
   and (e.source<>'publication' or exists(select 1 from pintart_private.publication_recipients pr where pr.publication_id::text=e.subject_id and pr.client_id=x.client_id))
  and x.enabled_at<=greatest(e.created_at,e.not_before) and (e.target_device is null or e.target_device=x.id)
   and (e.category='test' or e.category=any(x.categories))
  where e.not_before<=now() and e.expires_at>now() and pintart_private.push_event_valid(e)
  on conflict(event_id,device_id) do nothing;
  update pintart_private.push_deliveries z set status='expired',finished_at=now(),lease_id=null,lease_until=null
   from pintart_private.push_events e,pintart_private.push_devices x where e.id=z.event_id and x.id=z.device_id and z.status in ('queued','sending')
   and ((e.audience='all_clients' and not pintart_private.client_active_for_announcements(x.client_id)) or not pintart_private.push_event_valid(e) or (e.category<>'test' and not(e.category=any(x.categories))) or z.attempts>=3 and z.lease_until<=now());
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
  if outcome='sent' then
   update pintart_private.publication_recipients pr set push_accepted_at=coalesce(pr.push_accepted_at,now())
   from pintart_private.push_events e,pintart_private.push_devices x
   where e.id=d.event_id and x.id=d.device_id and e.source='publication' and pr.publication_id::text=e.subject_id and pr.client_id=x.client_id;
  end if;
  return jsonb_build_object('ok',true);
 end if;
 raise exception 'Operação inválida.' using errcode='22023';
end $function$
;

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
  return (case when n.event_key like 'slot_push:%' then pintart_private.slot_push_eligible(c.id) else pintart_private.slot_alert_eligible(c.id) end) and pintart_private.slot_has_availability(pintart_core.reconstruct_state(),n.slot::date,n.slot::time);
 elsif n.kind='payment_due' then
  return coalesce((pintart_private.customer_balance_summary(c.id)->>'overdue')::numeric,0)>0;
 end if;
 return false;
end $function$
;

CREATE OR REPLACE FUNCTION pintart_private.relationship_admin(action text, args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid:=auth.uid(); notice_row pintart_private.relationship_notices%rowtype; client_row pintart_core.clients%rowtype; rows jsonb; rid uuid; d date; cfg pintart_private.relationship_daily_config%rowtype; msg jsonb; template text; service_name text; history_from date; history_to date; history_offset integer:=0; history_total bigint; latest jsonb; snapshot jsonb;
begin
 if uid is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then raise exception 'Acesso administrativo com segundo fator obrigatório.' using errcode='42501';end if;
 if action='slot_alert' then return pintart_private.slot_alert(args);end if;
 if action='slot_push' then return pintart_private.slot_push(args);end if;
 if action='publication_list' then
  select coalesce(jsonb_agg(x order by x->>'created_at' desc),'[]'::jsonb) into rows from
   (select jsonb_build_object('id',p.id,'kind',p.kind,'title',p.title,'message',p.message,'created_at',p.created_at,'starts_at',p.starts_at,'ends_at',p.ends_at,'active',pintart_private.publication_current(p),
    'recipients',(select count(*) from pintart_private.publication_recipients r where r.publication_id=p.id),
    'confirmed',(select count(*) from pintart_private.publication_recipients r join pintart_private.publication_reads a on a.publication_id=r.publication_id and a.client_id=r.client_id where r.publication_id=p.id and a.acknowledged_at is not null),
    'push_accepted',(select count(*) from pintart_private.publication_recipients r where r.publication_id=p.id and r.push_accepted_at is not null)) x
    from pintart_private.publication_log p order by p.created_at desc limit 100) q;
  select coalesce(jsonb_agg(x order by x->>'created_at' desc),'[]'::jsonb) into snapshot from (select x from (
   select jsonb_build_object('id',n.id,'client',c.name,'kind',n.kind,'created_at',n.created_at,'acknowledged_at',n.acknowledged_at,'requires_ack',n.requires_ack)||pintart_private.relationship_message(n) x
    from pintart_private.relationship_notices n join pintart_core.clients c on c.id=n.client_id where n.kind in ('slot_available','wait_offer') and n.created_at>=now()-interval '90 days'
   union all select jsonb_build_object('id',e.id,'client',c.name,'kind',e.kind,'created_at',e.created_at,'acknowledged_at',e.acknowledged_at,'requires_ack',e.requires_ack,'title',e.title,'message',e.message)
    from pintart_private.portal_activity e join pintart_core.clients c on c.id=e.client_id where e.kind='form_request' and e.created_at>=now()-interval '90 days'
   ) combined order by x->>'created_at' desc limit 250) z;
  return jsonb_build_object('rows',rows,'individual_rows',snapshot);
 elsif action='publication_detail' then
  rid:=(args->>'id')::uuid;
  select jsonb_build_object('id',p.id,'title',p.title,'message',p.message,'created_at',p.created_at,'starts_at',p.starts_at,'ends_at',p.ends_at,'active',pintart_private.publication_current(p)) into latest from pintart_private.publication_log p where p.id=rid;
  if not found then raise exception 'Publicação não localizada.' using errcode='22023';end if;
  select coalesce(jsonb_agg(jsonb_build_object('client_id',r.client_id,'name',coalesce(c.name,'Cadastro não disponível'),'enrolled_devices',r.enrolled_devices,'push_accepted_at',r.push_accepted_at,'acknowledged_at',a.acknowledged_at,'included_at',r.included_at) order by c.name),'[]'::jsonb) into rows
   from pintart_private.publication_recipients r left join pintart_core.clients c on c.id=r.client_id left join pintart_private.publication_reads a on a.publication_id=r.publication_id and a.client_id=r.client_id where r.publication_id=rid;
  return jsonb_build_object('publication',latest,'rows',rows);
 end if;
 if action='refresh' then perform pintart_private.relationship_refresh();action:='list';end if;
 if action='list' then
  select coalesce(jsonb_agg(x order by (x->>'created_at')::timestamptz desc),'[]'::jsonb) into rows
   from (select jsonb_build_object('id',n.id,'kind',n.kind,'label',c.name,'created_at',n.created_at,'expires_at',n.expires_at,'read_at',n.read_at,'acknowledged_at',n.acknowledged_at,'requires_ack',n.requires_ack,'manual_sent_at',n.manual_sent_at,'manual_dismissed_at',n.manual_dismissed_at,
    'active',pintart_private.relationship_notice_valid(n),'whatsapp_allowed',n.kind not in ('birthday','post_application','retention') and c.consent and coalesce(c.phone,'')~'^\+55[0-9]{10,11}$')||pintart_private.relationship_message(n) x
    from pintart_private.relationship_notices n join pintart_core.clients c on c.id=n.client_id where n.created_at>=now()-interval '90 days'
    order by (n.manual_sent_at is null and n.manual_dismissed_at is null and pintart_private.relationship_notice_valid(n)) desc,n.created_at desc limit 250) z;
  return jsonb_build_object('rows',rows);
 elsif action in ('preview','sent','dismiss') then
  rid:=(args->>'id')::uuid;select * into notice_row from pintart_private.relationship_notices where id=rid for update;
  if not found or notice_row.manual_sent_at is not null or notice_row.manual_dismissed_at is not null then raise exception 'Contato já tratado ou indisponível.' using errcode='22023';end if;
  if action='dismiss' then update pintart_private.relationship_notices set manual_dismissed_at=now(),manual_dismissed_by=uid where id=rid;return jsonb_build_object('ok',true);end if;
  if notice_row.kind in ('birthday','post_application','retention') then raise exception 'Use a fila de pós-venda para esse contato.' using errcode='22023';end if;
  select * into client_row from pintart_core.clients where id=notice_row.client_id;
  if not found or not client_row.consent or coalesce(client_row.phone,'')!~'^\+55[0-9]{10,11}$' or not pintart_private.relationship_notice_valid(notice_row) then raise exception 'Contato não autorizado, expirado ou substituído.' using errcode='22023';end if;
  if notice_row.kind in ('maintenance_7d','maintenance_due','maintenance_3d','payment_due') and ((now() at time zone 'America/Sao_Paulo')::time<coalesce((select (value #>> '{}')::time from pintart_core.document_properties where section='settings' and property='careStart'),'09:00'::time) or (now() at time zone 'America/Sao_Paulo')::time>=coalesce((select (value #>> '{}')::time from pintart_core.document_properties where section='settings' and property='careEnd'),'18:00'::time)) then raise exception 'Contato fora da janela de relacionamento.' using errcode='22023';end if;
  if action='preview' then
    msg:=pintart_private.relationship_message(notice_row);
    if notice_row.kind in ('reminder_24h','reminder_2h','maintenance_7d','maintenance_due','maintenance_3d') then
      select left(attributes->>'text',2000) into template from pintart_core.flex_records where collection='rules' and row_id=case when notice_row.kind like 'reminder_%' then 'r1' else 'r2' end;
      select sv.name into service_name from pintart_core.appointments ap join pintart_core.services sv on sv.id=ap.service_id where ap.id=notice_row.subject_id;
      if coalesce(trim(template),'')<>'' then
        template:=replace(replace(replace(replace(template,'{{nome_cliente}}',split_part(client_row.name,' ',1)),'{{data}}',to_char(coalesce(notice_row.slot::date,notice_row.due_on),'DD/MM/YYYY')),'{{horario}}',coalesce(to_char(notice_row.slot,'HH24:MI'),'')),'{{procedimento}}',coalesce(service_name,'manutenção'));
        msg:=msg||jsonb_build_object('message',template||E'\n\n'||(msg->>'message'));
      end if;
    end if;
    return jsonb_build_object('phone',client_row.phone,'label',client_row.name)||msg;
  end if;
  if args->'confirmed' is distinct from 'true'::jsonb then raise exception 'Confirme somente após o envio manual.' using errcode='22023';end if;
  update pintart_private.relationship_notices set manual_sent_at=now(),manual_sent_by=uid where id=rid;return jsonb_build_object('ok',true);
 elsif action='daily_config' then
  if jsonb_typeof(args->'enabled') is distinct from 'boolean' then raise exception 'Configuração inválida.' using errcode='22023';end if;
  update pintart_private.relationship_daily_config set enabled=(args->>'enabled')::boolean,updated_at=now(),updated_by=uid where id=1;
  action:='daily_list';
 elsif action='daily_generate' then
  d:=(args->>'date')::date;perform pintart_private.relationship_report(d,false);action:='daily_list';
 end if;
 if action='daily_detail' then
  if coalesce(args->>'id','') !~ '^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}$' then raise exception 'Resumo inválido.' using errcode='22023';end if;
  rid:=(args->>'id')::uuid;
  select to_jsonb(r),pdf.snapshot into latest,snapshot from pintart_private.relationship_daily_reports r
   left join pintart_private.relationship_daily_pdf pdf on pdf.report_id=r.id where r.id=rid;
  if not found then raise exception 'Resumo não localizado.' using errcode='22023';end if;
  return jsonb_build_object('row',latest,'snapshot',snapshot);
 end if;
 if action='daily_list' then
  if coalesce(args->>'from','')<>'' then
   if args->>'from' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Data inicial inválida.' using errcode='22023';end if;
   history_from:=(args->>'from')::date;
  end if;
  if coalesce(args->>'to','')<>'' then
   if args->>'to' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Data final inválida.' using errcode='22023';end if;
   history_to:=(args->>'to')::date;
  end if;
  if history_from>history_to or history_from>(now() at time zone 'America/Sao_Paulo')::date
   or history_to>(now() at time zone 'America/Sao_Paulo')::date then raise exception 'Período inválido.' using errcode='22023';end if;
  if coalesce(args->>'offset','0') !~ '^[0-9]{1,7}$' then raise exception 'Página inválida.' using errcode='22023';end if;
  history_offset:=coalesce((args->>'offset')::int,0);
  if history_offset>1000000 then raise exception 'Página inválida.' using errcode='22023';end if;
  select * into strict cfg from pintart_private.relationship_daily_config where id=1;
  select count(*) into history_total from pintart_private.relationship_daily_reports r
   where (history_from is null or r.report_date>=history_from) and (history_to is null or r.report_date<=history_to);
  select coalesce(jsonb_agg(to_jsonb(r) order by r.report_date desc,r.generated_at desc,r.id desc),'[]'::jsonb) into rows
   from (select r.*,exists(select 1 from pintart_private.relationship_daily_pdf pdf where pdf.report_id=r.id) pdf_available
    from pintart_private.relationship_daily_reports r
    where (history_from is null or r.report_date>=history_from) and (history_to is null or r.report_date<=history_to)
    order by r.report_date desc,r.generated_at desc,r.id desc limit 30 offset history_offset) r;
  select to_jsonb(r) into latest from pintart_private.relationship_daily_reports r order by r.report_date desc,r.generated_at desc,r.id desc limit 1;
  return jsonb_build_object('enabled',cfg.enabled,'mode','after_last_appointment','time',to_char(cfg.report_at,'HH24:MI'),'rows',rows,'latest',latest,'history_total',history_total,'history_offset',history_offset,'history_limit',30,
  'today_pending',(select count(*) from pintart_core.appointments a where a.appointment_date=(now() at time zone 'America/Sao_Paulo')::date and a.status in ('Pendente','Confirmado')),
  'today_completed',(select count(*) from pintart_core.appointments a where a.completed_at=(now() at time zone 'America/Sao_Paulo')::date and a.status='Concluído'),
  'health',pintart_private.daily_report_health(),
  'today_generated',exists(select 1 from pintart_private.relationship_daily_reports r where r.report_date=(now() at time zone 'America/Sao_Paulo')::date and r.automatic),'email_enabled',cfg.email_enabled,'email_recipient',cfg.email_recipient,
  'email_test_recipients',coalesce((select jsonb_agg(distinct t.recipient) from pintart_private.email_test_outbox t where t.kind='test' and t.status='accepted' and t.recipient='pintartesmalteriaa@gmail.com' and t.completed_at>now()-interval '7 days'),'[]'::jsonb),
  'email_events',coalesce((select jsonb_agg(jsonb_build_object('report_id',t.report_id,'status',t.status,'created_at',t.created_at,'attempted_at',t.attempted_at,'completed_at',t.completed_at,'expires_at',t.expires_at) order by t.created_at desc) from (select e.* from pintart_private.email_test_outbox e where e.kind='daily_summary' and exists(select 1 from jsonb_array_elements(rows) x where (x->>'id')::uuid=e.report_id) order by e.created_at desc) t),'[]'::jsonb));
 end if;
 raise exception 'Operação inválida.' using errcode='22023';
end $function$
;
