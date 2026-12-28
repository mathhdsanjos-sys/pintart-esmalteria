-- Optional per-request anamnesis prerequisite; existing forms and flags remain unchanged.
alter table pintart_private.form_records add column booking_required boolean not null default false,
  add constraint form_booking_requires_anamnesis check (kind='anamnesis' or not booking_required);

-- The existing unique partial index forms_one_pending_anamnesis covers this lookup.
create function pintart_private.anamnesis_booking_required(cid text)
returns boolean language sql stable set search_path='' as $$
  select exists(select 1 from pintart_private.form_records r
    where r.client_id=cid and r.kind='anamnesis' and r.status='pending' and r.booking_required);
$$;
revoke all on function pintart_private.anamnesis_booking_required(text) from public,anon,authenticated;

CREATE OR REPLACE FUNCTION pintart_private.online_booking_blocked(p jsonb, cid text)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT pintart_private.anamnesis_booking_required(cid) OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(p->'clients','[]'::jsonb)) c
   WHERE c->>'id'=cid
     AND c->'clientActive' IS DISTINCT FROM 'false'::jsonb
     AND nullif(c->>'archivedAt','') IS NULL
     AND c->'onlineBookingBlocked' IS DISTINCT FROM 'true'::jsonb
     AND (CASE WHEN c->>'paymentFlag' IN ('green','yellow','red') THEN c->>'paymentFlag'
               WHEN coalesce((c->>'noshow')::integer,0)>0 THEN 'red' ELSE 'green' END)='green');
$function$;
CREATE OR REPLACE FUNCTION pintart_private.forms_admin(action text, args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t pintart_private.form_templates%rowtype; r pintart_private.form_records%rowtype; ap pintart_core.appointments%rowtype; p pintart_private.form_photos%rowtype; cid text:=args->>'client_id'; rid uuid; tid uuid; rows jsonb; prev jsonb; f jsonb; v jsonb;
begin
 if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then raise exception 'Acesso administrativo com segundo fator obrigatório.' using errcode='42501';end if;
 if action='templates' then return coalesce((select jsonb_agg(to_jsonb(x) order by x.kind,x.title) from pintart_private.form_templates x where not x.archived),'[]'::jsonb);
 elsif action='template_save' then
  if length(trim(coalesce(args->>'title',''))) not between 1 and 100 then raise exception 'Informe o nome do modelo.' using errcode='22023';end if;
  perform pintart_private.forms_validate_template(args->>'kind',args->'fields');
  if nullif(args->>'service_id','') is not null and (args->>'kind'<>'technical' or not exists(select 1 from pintart_core.services s where s.id=args->>'service_id')) then raise exception 'Procedimento inválido.' using errcode='22023';end if;
  if nullif(args->>'id','') is null then
   insert into pintart_private.form_templates(kind,title,service_id,fields) values(args->>'kind',trim(args->>'title'),nullif(args->>'service_id',''),args->'fields') returning * into t;
  else
   update pintart_private.form_templates set title=trim(args->>'title'),service_id=nullif(args->>'service_id',''),fields=args->'fields',revision=revision+1,updated_at=now() where id=(args->>'id')::uuid and revision=(args->>'revision')::int and kind=args->>'kind' and not archived returning * into t;
   if not found then raise exception 'Modelo alterado em outro aparelho. Reabra para editar.' using errcode='22023';end if;
  end if;return to_jsonb(t);
 elsif action='template_archive' then
  update pintart_private.form_templates set archived=true,updated_at=now() where id=(args->>'id')::uuid and revision=(args->>'revision')::int and not archived;
  if not found then raise exception 'Modelo indisponível.' using errcode='22023';end if;return jsonb_build_object('ok',true);
 elsif action='due' then return coalesce((select jsonb_agg(to_jsonb(d) order by d.due_on) from pintart_private.forms_due() d),'[]'::jsonb);
 elsif action='backup' then
  return jsonb_build_object('form_templates',coalesce((select jsonb_agg(to_jsonb(x)) from pintart_private.form_templates x),'[]'::jsonb),'form_records',coalesce((select jsonb_agg(to_jsonb(x)) from pintart_private.form_records x),'[]'::jsonb),'form_photos',coalesce((select jsonb_agg((to_jsonb(x)-'photo')||jsonb_build_object('photo_base64',replace(encode(x.photo,'base64'),E'\n',''))) from pintart_private.form_photos x),'[]'::jsonb));
 end if;
 if cid is null or not exists(select 1 from pintart_core.clients c where c.id=cid) then raise exception 'Cliente indisponível.' using errcode='22023';end if;
 if action='list' then return coalesce((select jsonb_agg(pintart_private.forms_record_view(x,true) order by x.created_at desc) from pintart_private.form_records x where x.client_id=cid),'[]'::jsonb);
 elsif action='create' then
  select * into t from pintart_private.form_templates where id=(args->>'template_id')::uuid and not archived;
  if not found then raise exception 'Modelo indisponível.' using errcode='22023';end if;
  if args ? 'require_before_booking' and jsonb_typeof(args->'require_before_booking') is distinct from 'boolean' then raise exception 'Opção de bloqueio inválida.' using errcode='22023';end if;
  if args->'require_before_booking'='true'::jsonb then
   if t.kind<>'anamnesis' then raise exception 'Bloqueio disponível somente para anamnese.' using errcode='22023';end if;
   -- Serialize activation with the existing customer scheduling transactions.
   perform 1 from pintart_private.state_head where id=1 for update;
  end if;
  if t.kind<>'anamnesis' then
   select * into ap from pintart_core.appointments x where x.id=args->>'appointment_id' and x.client_id=cid and x.status in ('Confirmado','Concluído');
   if not found or (t.service_id is not null and t.service_id<>ap.service_id) then raise exception 'Atendimento incompatível.' using errcode='22023';end if;
  end if;
  if t.kind='anamnesis' and exists(select 1 from pintart_private.form_records x where x.client_id=cid and x.kind='anamnesis' and x.status='pending') then raise exception 'Já existe uma ficha aguardando preenchimento.' using errcode='22023';end if;
  insert into pintart_private.form_records(client_id,appointment_id,service_id,kind,template_id,template_revision,title,fields,booking_required)
  values(cid,ap.id,ap.service_id,t.kind,t.id,t.revision,t.title,pintart_private.forms_snapshot(t.fields),coalesce(args->'require_before_booking'='true'::jsonb,false)) returning * into r;
  if t.kind='anamnesis' then
   perform pintart_private.push_enqueue('form_request:'||r.id,'client',cid,'reminders','Pintart','Há uma nova ficha para preencher. Acesse o seu portal.','form_request',r.id::text,'pending',now(),now()+interval '24 hours');
  end if;
  return pintart_private.forms_record_view(r,true);
 end if;
 rid:=(args->>'id')::uuid;
 select * into r from pintart_private.form_records x where x.id=rid and x.client_id=cid for update;
 if not found then raise exception 'Ficha indisponível.' using errcode='22023';end if;
 if action='submit' then return pintart_private.forms_submit(rid,cid,'admin',args->'answers',args->'photos');
 elsif action='cancel' then
  if r.status<>'pending' then raise exception 'Ficha já finalizada.' using errcode='22023';end if;
  update pintart_private.form_records set status='cancelled' where id=rid;return jsonb_build_object('ok',true);
 elsif action='visibility' then
  if r.kind='anamnesis' or r.status<>'submitted' or jsonb_typeof(args->'shared') is distinct from 'boolean' or jsonb_typeof(args->'photos_shared') is distinct from 'boolean' then raise exception 'Permissão inválida.' using errcode='22023';end if;
  update pintart_private.form_records set shared=(kind='technical' and (args->>'shared')::boolean),photos_shared=(args->>'photos_shared')::boolean where id=rid;
  return jsonb_build_object('ok',true);
 elsif action='reuse' then
  if r.kind<>'technical' or r.status<>'pending' then raise exception 'Ficha indisponível.' using errcode='22023';end if;
  select x.answers into prev from pintart_private.form_records x where x.client_id=cid and x.kind='technical' and x.status='submitted' and x.service_id=r.service_id and x.id<>r.id order by x.submitted_at desc limit 1;
  rows:='{}';
  for f in select value from jsonb_array_elements(r.fields) loop
   v:=prev->(f->>'id');
   if v is not null and f->'reuse'='true'::jsonb and f->>'type' in ('yesno','single','multi','product') and
     (case f->>'type' when 'product' then exists(select 1 from jsonb_array_elements(f->'product_options') o where o->>'id'=v#>>'{}') when 'single' then f->'options' @> jsonb_build_array(v) when 'multi' then f->'options' @> v else v in ('"Sim"'::jsonb,'"Não"'::jsonb) end)
   then rows:=rows||jsonb_build_object(f->>'id',v);end if;
  end loop;return rows;
 elsif action='photo' then
  select * into p from pintart_private.form_photos x where x.record_id=rid and x.id=(args->>'photo_id')::uuid;
  if not found then raise exception 'Foto indisponível.' using errcode='22023';end if;return jsonb_build_object('base64',replace(encode(p.photo,'base64'),E'\n',''));
 end if;raise exception 'Operação inválida.' using errcode='22023';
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
   if pintart_private.anamnesis_booking_required(cid) then raise exception 'Preencha a anamnese solicitada antes de agendar.' using errcode='22023';end if;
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
    'studio_open',result->'open','self_booking_allowed',not pintart_private.online_booking_blocked(p,pintart_private.portal_identity()),
    'anamnesis_required',pintart_private.anamnesis_booking_required(pintart_private.portal_identity()));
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
