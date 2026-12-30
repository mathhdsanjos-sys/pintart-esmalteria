-- Keep accepted waitlist rows linked to their actual reserved time; dedupe repeated manual date alerts.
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
      update pintart_private.portal_waitlist set status='Aceita',request_id=req.id,offer_date=d,offer_time=t,offer_times=array[to_char(t,'HH24:MI')],offer_duration=duration,offer_price=price where id=(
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
  sent_count:=pintart_private.notify_waitlist_date(p,d,'manual:'||to_char(t,'HH24:MI'));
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
  count_sent:=pintart_private.notify_waitlist_date(p,d,'manual:'||to_char(t,'HH24:MI'));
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
