-- Reuse the existing private payment classification for authorization.
-- Missing activity means active (legacy records); missing flag follows the prior no-show policy.
CREATE OR REPLACE FUNCTION pintart_private.online_booking_blocked(p jsonb,cid text)
RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT NOT EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(p->'clients','[]'::jsonb)) c
   WHERE c->>'id'=cid
     AND c->'clientActive' IS DISTINCT FROM 'false'::jsonb
     AND nullif(c->>'archivedAt','') IS NULL
     AND c->'onlineBookingBlocked' IS DISTINCT FROM 'true'::jsonb
     AND (CASE WHEN c->>'paymentFlag' IN ('green','yellow','red') THEN c->>'paymentFlag'
               WHEN coalesce((c->>'noshow')::integer,0)>0 THEN 'red' ELSE 'green' END)='green');
$$;

-- Inactivity restricts broadcasts but does not unsubscribe the device or suppress
-- a personal notice about any existing appointment or payment.
CREATE FUNCTION pintart_private.client_active_for_announcements(cid text)
RETURNS boolean LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT EXISTS(SELECT 1 FROM pintart_core.clients c JOIN pintart_core.record_shape r
 ON r.collection='clients' AND r.row_id=c.id
 WHERE c.id=cid AND r.extras->'clientActive' IS DISTINCT FROM 'false'::jsonb
 AND nullif(r.extras->>'archivedAt','') IS NULL);
$$;
REVOKE ALL ON FUNCTION pintart_private.client_active_for_announcements(text) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION pintart_private.validate_payment_flags(p jsonb, prior jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare c jsonb; o jsonb; flag text; pct text;
begin
 for c in select j from jsonb_array_elements(p->'clients') j loop
  o:=null;select j into o from jsonb_array_elements(prior->'clients') j where j->>'id'=c->>'id';
  if c ? 'clientActive' and jsonb_typeof(c->'clientActive') is distinct from 'boolean' then raise exception 'Situação da cliente inválida.' using errcode='23514'; end if;
  flag:=c->>'paymentFlag';pct:=c->>'paymentAdvancePercent';
  if c ? 'paymentFlag' or c ? 'paymentAdvancePercent' then
   if coalesce(flag,'') not in ('green','yellow','red') or jsonb_typeof(c->'paymentAdvancePercent') is distinct from 'number' or coalesce(pct,'') !~ '^[0-9]{1,3}$' then raise exception 'Classificação de pagamento inválida.' using errcode='23514';end if;
   if (flag='green' and pct::int<>0) or (flag<>'green' and pct::int not between 1 and 100) then raise exception 'Percentual de pagamento inválido.' using errcode='23514';end if;
  end if;
  if o is not null and (c->>'noshow')::int>coalesce((o->>'noshow')::int,0)
     and (c ? 'paymentFlag' or o ? 'paymentFlag') and (flag is distinct from 'red' or pct is distinct from '100') then
   raise exception 'Uma nova falta exige Red flag e pagamento de 100%%. Atualize o painel.' using errcode='23514';
  end if;
 end loop;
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
  perform pintart_private.expire_payment_reservations();
 end if;
 if action='admin_events' then
 if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then raise exception 'Segundo fator administrativo obrigatório.' using errcode='42501';end if;
 return coalesce((select jsonb_agg(x order by x->>'created_at' desc) from (select jsonb_build_object('id',e.id,'client',coalesce(c.name,'Cliente'),'client_id',e.client_id,'title',e.title,'kind',e.kind,'message',e.message,'created_at',e.created_at) x from pintart_private.portal_activity e left join pintart_core.clients c on c.id=e.client_id order by e.created_at desc limit 250) z),'[]'::jsonb);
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
    'studio_open',result->'open','self_booking_allowed',not pintart_private.online_booking_blocked(p,pintart_private.portal_identity()));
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

CREATE OR REPLACE FUNCTION pintart_private.slot_alert_eligible(cid text)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select exists(select 1 from pintart_core.clients c join pintart_core.record_shape r on r.collection='clients' and r.row_id=c.id
 where c.id=cid and r.extras->'slotAlerts'='true'::jsonb and r.extras->'onlineBookingBlocked' is distinct from 'true'::jsonb and not pintart_private.online_booking_blocked((select payload from public.pintart_state where id=1),cid) and not (r.extras ? 'archivedAt'))
$function$;

CREATE OR REPLACE FUNCTION pintart_private.push_admin(action text, args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then raise exception 'Segundo fator obrigatório.' using errcode='42501';end if;
 if action='client_statuses' then
  return coalesce((select jsonb_agg(jsonb_build_object('client_id',q.client_id,'devices',q.devices))
    from (select d.client_id,count(*) devices from pintart_private.push_devices d
    where d.audience='client' and pintart_private.push_device_valid(d) group by d.client_id) q),'[]'::jsonb);
 end if;
 return pintart_private.push_device_action('admin',auth.uid(),null,null,null,action,args);
end $function$;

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
  return jsonb_build_object('ok',true);
 end if;
 raise exception 'Operação inválida.' using errcode='22023';
end $function$;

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
  and x.enabled_at<=greatest(e.created_at,e.not_before) and (e.target_device is null or e.target_device=x.id)
  and (e.category='test' or e.category=any(x.categories))
  left join pintart_private.push_deliveries z on z.event_id=e.id and z.device_id=x.id
  where e.expires_at>now() and e.not_before<=now() and pintart_private.push_event_valid(e) and pintart_private.push_device_valid(x)
  and (z.id is null or z.attempts<3 and z.next_attempt<=now() and (z.status='queued' or z.status='sending' and z.lease_until<now()))) then return;end if;
 token:=encode(extensions.gen_random_bytes(32),'hex');
 update pintart_private.push_config set challenge_hash=sha256(convert_to(token,'UTF8')),challenge_until=now()+interval '2 minutes',challenge_used_at=null where id=1;
 perform net.http_post(url:=cfg.dispatch_url,body:=jsonb_build_object('challenge',token),headers:='{"Content-Type":"application/json"}'::jsonb,timeout_milliseconds:=90000);
end $function$;


