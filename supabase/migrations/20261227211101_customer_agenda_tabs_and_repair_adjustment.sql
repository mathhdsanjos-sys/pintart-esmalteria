-- Customer agenda navigation and safe repair changes on existing reservations.
-- No new public table, no data migration. Existing appointment state, audit and availability locks are retained.
create or replace function pintart_private.customer_repair_kind(a jsonb)
returns boolean language sql immutable set search_path to '' as $f$
 select coalesce(a->>'applicationKind'='repair',false) or (a->>'applicationKind' is null and coalesce(a->>'name','')~*'(repar|reposi|quebrad|canto|descolad|ro[ií]d)')
$f$;

create or replace function pintart_private.customer_repair_line(p jsonb, a jsonb)
returns boolean language sql stable set search_path to '' as $f$
 select pintart_private.customer_repair_kind(coalesce(pintart_private.service_item(p,a->>'id'),a))
$f$;

create or replace function pintart_private.customer_repair_projection(p jsonb, a jsonb, chosen jsonb)
returns jsonb language plpgsql stable set search_path to '' as $f$
declare old_lines jsonb:=coalesce(a->'addons','[]'); new_lines jsonb; canon jsonb; x jsonb; prev jsonb; old_price numeric; old_duration int; new_price numeric; new_duration int; total numeric; duration int;
begin
 if coalesce((a->>'extras')::int,0)>0 then raise exception 'Este atendimento possui reparos antigos. Peça ao estúdio para atualizá-los.' using errcode='22023';end if;
 if jsonb_typeof(chosen) is distinct from 'array' then raise exception 'Seleção de reparos inválida.' using errcode='22023';end if;
 canon:=pintart_private.booking_addon_lines(p,a->>'service',(a->>'date')::date,chosen);
 if exists(select 1 from jsonb_array_elements(canon) j where not pintart_private.customer_repair_line(p,j)) then
  raise exception 'Somente reposições e reparos podem ser alterados aqui.' using errcode='22023';
 end if;
 -- Preserve every already-booked non-repair line, including price, duration and decoration.
 select coalesce(jsonb_agg(j order by j->>'id'),'[]'::jsonb) into new_lines
 from jsonb_array_elements(old_lines) j where not pintart_private.customer_repair_line(p,j);
 for x in select value from jsonb_array_elements(canon) loop
  select value into prev from jsonb_array_elements(old_lines) where value->>'id'=x->>'id' and value->'qty'=x->'qty' limit 1;
  new_lines:=new_lines||jsonb_build_array(coalesce(prev,x));
 end loop;
 select coalesce(jsonb_agg(j order by j->>'id'),'[]'::jsonb) into new_lines from jsonb_array_elements(new_lines) j;
 select coalesce(sum((j->>'qty')::int*(j->>'unitPrice')::numeric),0), coalesce(sum((j->>'qty')::int*(j->>'unitDuration')::int),0)
 into old_price,old_duration from jsonb_array_elements(old_lines) j;
 select coalesce(sum((j->>'qty')::int*(j->>'unitPrice')::numeric),0), coalesce(sum((j->>'qty')::int*(j->>'unitDuration')::int),0)
 into new_price,new_duration from jsonb_array_elements(new_lines) j;
 total:=round((a->>'price')::numeric-old_price+new_price,2);
 duration:=(a->>'duration')::int-old_duration+new_duration;
 if total<greatest(pintart_private.net_pix_advance(p,a->>'id')+pintart_private.cashback_discount(a),coalesce((a->>'portalSignalRequired')::numeric,0)+pintart_private.cashback_discount(a),0)
 or duration not between 5 and 1440 or extract(hour from (a->>'time')::time)*60+extract(minute from (a->>'time')::time)+duration>1440 then
  raise exception 'O novo valor ou duração não é compatível com esta reserva. Fale com o estúdio.' using errcode='22023';
 end if;
 return a||jsonb_build_object('addons',new_lines,'price',total,'duration',duration);
end
$f$;

create or replace function pintart_private.customer_repair_block(p jsonb, cid text, a jsonb, revised jsonb)
returns text language plpgsql stable set search_path to '' as $f$
declare notice_hours int;
begin
 if a->>'client' is distinct from cid or a->>'status' not in ('Pendente','Confirmado') or (a->>'date')::date+(a->>'time')::time<=now() at time zone 'America/Sao_Paulo' then return 'Atendimento indisponível para alteração.';end if;
 select coalesce((select (j->>'cancelNoticeHours')::int from jsonb_array_elements(p->'clients') j where j->>'id'=cid),case when coalesce(p#>>'{settings,cancelNoticeHours}','')~'^[0-9]{1,4}$' then least(8760,(p#>>'{settings,cancelNoticeHours}')::int) else 24 end) into notice_hours;
 if (a->>'date')::date+(a->>'time')::time<(now() at time zone 'America/Sao_Paulo')+make_interval(hours=>notice_hours) then return 'O prazo para alterar este atendimento passou. Fale com a Raquel para informar o reparo.';end if;
 if exists(select 1 from pintart_private.portal_changes where appointment_id=a->>'id' and status='Solicitado') then return 'Há uma alteração pendente. Aguarde a decisão do estúdio.';end if;
 if not coalesce(pintart_private.portal_change_slot(p,a->>'id',(a->>'date')::date,(a->>'time')::time,(revised->>'duration')::int),false) then
  return 'A duração ajustada não cabe neste horário. A reserva original foi mantida; fale com o estúdio ou escolha outro horário.';
 end if;
 return '';
end
$f$;

-- Narrow, owner-scoped extension of the existing immutability validator.
create or replace function pintart_private.customer_repair_adjustment_ok(p jsonb, old_a jsonb, new_a jsonb)
returns boolean language plpgsql stable set search_path to '' as $f$
declare cid text:=pintart_private.portal_identity(); chosen jsonb; expected jsonb;
begin
 if cid is null or auth.uid() is null or old_a->>'client' is distinct from cid
 or (old_a-array['addons','price','duration']) is distinct from (new_a-array['addons','price','duration'])
 or coalesce(old_a->'addons','[]')=coalesce(new_a->'addons','[]') then return false;end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',j->>'id','qty',j->'qty') order by j->>'id'),'[]') into chosen
 from jsonb_array_elements(coalesce(new_a->'addons','[]')) j where pintart_private.customer_repair_line(p,j);
 expected:=pintart_private.customer_repair_projection(p,old_a,chosen);
 return expected=new_a and pintart_private.customer_repair_block(p,cid,old_a,new_a)='';
exception when others then return false;
end
$f$;

create or replace function pintart_private.customer_repair_public_lines(p jsonb, a jsonb)
returns jsonb language sql stable set search_path to '' as $f$
 select coalesce(jsonb_agg(j-array['recipe','kit'] order by j->>'id'),'[]'::jsonb)
 from jsonb_array_elements(coalesce(a->'addons','[]')) j where pintart_private.customer_repair_line(p,j)
$f$;

create or replace function pintart_private.customer_repair_action(action text, args jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare cid text:=pintart_private.portal_identity();uid uuid:=auth.uid();aid text:=args->>'appointment_id';
 prior jsonb;p jsonb;a jsonb;revised jsonb;v int;choices jsonb;current_lines jsonb;reason text;token text;res jsonb;description text;
begin
 if cid is null or uid is null or not pintart_private.portal_owner_ok(cid,uid) then raise exception 'Acesso negado.' using errcode='42501';end if;
 if action not in ('repair_options','repair_quote','repair_apply') or coalesce(aid,'')='' or length(aid)>200 then raise exception 'Operação inválida.' using errcode='22023';end if;
 perform pintart_private.expire_payment_reservations();
 if action='repair_apply' then perform 1 from pintart_private.state_head where id=1 for update;else perform 1 from pintart_private.state_head where id=1 for share;end if;
 select payload,version into strict prior,v from public.pintart_state where id=1;
 select value into a from jsonb_array_elements(prior->'appointments') where value->>'id'=aid and value->>'client'=cid;
 if a is null or a->>'status' not in ('Pendente','Confirmado') or (a->>'date')::date+(a->>'time')::time<=now() at time zone 'America/Sao_Paulo' then raise exception 'Atendimento indisponível.' using errcode='22023';end if;
 if jsonb_array_length(pintart_private.portal_requirements(cid))>0 then raise exception 'Confirme os termos atualizados antes de alterar o atendimento.' using errcode='22023';end if;
 current_lines:=pintart_private.customer_repair_public_lines(prior,a);
 if action='repair_options' then
  select coalesce(jsonb_agg(j order by j->>'name'),'[]') into choices
  from jsonb_array_elements(coalesce(pintart_private.catalog_addon_config(prior,a->>'service',(a->>'date')::date)->'addons','[]')) j
  where pintart_private.customer_repair_kind(pintart_private.service_item(prior,j->>'id'));
  reason:=case when coalesce((a->>'extras')::int,0)>0 then 'Este atendimento possui reparos antigos. Fale com o estúdio.'
    when exists(select 1 from jsonb_array_elements(current_lines) j where not exists(select 1 from jsonb_array_elements(choices) opt where opt->>'id'=j->>'id')) then 'Algum reparo anterior não está mais disponível. Fale com o estúdio para ajustar sem perder informações.'
    when jsonb_array_length(choices)=0 then 'Nenhum reparo está vinculado a este serviço. Fale com a Raquel.'
    else '' end;
  return jsonb_build_object('options',choices,'current',current_lines,'price',a->'price','duration',a->'duration','date',a->>'date','time',a->>'time','reason',reason);
 end if;
 revised:=pintart_private.customer_repair_projection(prior,a,args->'addons');
 if (a-array['addons','price','duration']) is distinct from (revised-array['addons','price','duration']) then raise exception 'Alteração inválida.' using errcode='22023';end if;
 if coalesce(a->'addons','[]')=coalesce(revised->'addons','[]') and a->'price'=revised->'price' and a->'duration'=revised->'duration' then
   return jsonb_build_object('unchanged',true,'available',true,'price',a->'price','duration',a->'duration');
 end if;
 reason:=pintart_private.customer_repair_block(prior,cid,a,revised);
 token:=encode(sha256(convert_to(jsonb_build_object('before',a,'after',revised)::text,'UTF8')),'hex');
 res:=jsonb_build_object('available',reason='','reason',reason,'quote_token',token,'price',revised->'price','duration',revised->'duration','current_price',a->'price','current_duration',a->'duration','repairs',pintart_private.customer_repair_public_lines(prior,revised));
 if action='repair_quote' then return res;end if;
 if reason<>'' then raise exception '%',reason using errcode='22023';end if;
 if args->>'quote_token' is distinct from token then raise exception 'O valor, duração ou atendimento mudou. Consulte novamente.' using errcode='22023';end if;
 if not pintart_core.snapshot_integrity() or (select source_version from pintart_core.sync_cursor where id=1) is distinct from v then raise exception 'Agenda desatualizada.' using errcode='40001';end if;
 p:=jsonb_set(prior,'{appointments}',(select jsonb_agg(case when j->>'id'=aid then revised else j end order by ord) from jsonb_array_elements(prior->'appointments') with ordinality items(j,ord)));
 perform pintart_private.validate_payload(p,prior);perform pintart_private.validate_care_payload(p,prior);perform pintart_private.validate_phone_format(p,prior);perform pintart_private.validate_recurring_metadata(p,prior);perform pintart_private.validate_finance_transition(p,prior);perform pintart_private.validate_fiscal(p);perform pintart_private.validate_directory(p,prior);perform pintart_private.validate_stock_packages(p,prior);-- Admin-only signal and cashback transition checks are not called by customer RPCs.
 -- The projection enforces the paid amount, required signal and cashback discount; all payment and customer fields remain unchanged.
 insert into pintart_private.state_backup(id,version,payload,original_updated_at,original_updated_by,captured_at) select 1,v,prior,updated_at,updated_by,now() from pintart_private.state_head where id=1 on conflict(id) do update set version=excluded.version,payload=excluded.payload,original_updated_at=excluded.original_updated_at,original_updated_by=excluded.original_updated_by,captured_at=excluded.captured_at;
 perform pintart_core.sync_state(p,v+1);perform pintart_core.sync_document_metadata(p);perform pintart_private.enqueue_care(p,prior);
 if not pintart_core.snapshot_integrity() or pintart_core.reconstruct_state() is distinct from p then raise exception 'Falha de integridade relacional.' using errcode='23514';end if;
 update pintart_private.state_head set version=v+1,updated_at=now(),updated_by=(select id from auth.users where id=uid) where id=1 and version=v;
 if not found then raise exception 'Agenda desatualizada.' using errcode='40001';end if;
 insert into pintart_private.audit(version,actor) values(v+1,uid);
 select coalesce(string_agg((j->>'qty')||'x '||(j->>'name'),', ' order by j->>'id'),'Nenhum reparo') into description from jsonb_array_elements(pintart_private.customer_repair_public_lines(p,revised)) j;
 insert into pintart_private.portal_activity(client_id,kind,title,message) values(cid,'repair','Reparos atualizados pela cliente',to_char((a->>'date')::date,'DD/MM/YYYY')||' às '||(a->>'time')||' · '||description||' · duração '||(revised->>'duration')||' min.');
 perform pintart_private.refresh_waitlist();
 return res||jsonb_build_object('applied',true);
end
$f$;

-- These functions belong to the private schema and must not be executable by public roles.
revoke all on function pintart_private.customer_repair_kind(jsonb),pintart_private.customer_repair_line(jsonb,jsonb),pintart_private.customer_repair_projection(jsonb,jsonb,jsonb),pintart_private.customer_repair_block(jsonb,text,jsonb,jsonb),pintart_private.customer_repair_adjustment_ok(jsonb,jsonb,jsonb),pintart_private.customer_repair_public_lines(jsonb,jsonb),pintart_private.customer_repair_action(text,jsonb) from public,anon,authenticated;

-- Extend the existing functions in place, retaining their existing privileges and security guards.
do $migration$
declare old_def text; new_def text;
begin
 old_def:=pg_get_functiondef('pintart_private.admin_addon_adjustment_ok(jsonb,jsonb,jsonb)'::regprocedure);
 new_def:=replace(old_def,'if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>''aal'' is distinct from ''aal2'' then return false;end if;',
 'if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>''aal'' is distinct from ''aal2'' then return pintart_private.customer_repair_adjustment_ok(p,old_a,new_a);end if;');
 if old_def=new_def then raise exception 'Validator base inesperado';end if;execute new_def;
 old_def:=pg_get_functiondef('pintart_private.pintart_phone_portal(text,text,jsonb)'::regprocedure);
 new_def:=replace(old_def,'''cashback_withdraw'')','''cashback_withdraw'',''repair_options'',''repair_quote'',''repair_apply'')');
 if old_def=new_def then raise exception 'Portal CPF base inesperado';end if;execute new_def;
 old_def:=pg_get_functiondef('pintart_private.portal_content()'::regprocedure);
 new_def:=replace(old_def,'return content;', $body$return content||jsonb_build_object('tab_order',coalesce((select jsonb_agg(k order by ord) from jsonb_array_elements_text(case when jsonb_typeof(cfg->'portalTabOrder')='array' then cfg->'portalTabOrder' else '[]'::jsonb end) with ordinality q(k,ord) where k in ('overview','notifications','services','booking','appointments','finance','inspirations','academy','products','profile','rules','about')),'[]'::jsonb));$body$);
 if old_def=new_def then raise exception 'Conteúdo público base inesperado';end if;execute new_def;
 old_def:=pg_get_functiondef('pintart_private.portal_dispatch(text,jsonb)'::regprocedure);
 new_def:=replace(old_def,'order by a.appointment_date desc,a.start_time desc limit 100) q)', $body$and (a.appointment_date >= (now() at time zone 'America/Sao_Paulo')::date or a.id in (select h.id from pintart_core.appointments h where h.client_id=cid and h.appointment_date<(now() at time zone 'America/Sao_Paulo')::date order by h.appointment_date desc,h.start_time desc limit 100)) order by a.appointment_date desc,a.start_time desc) q)$body$);
 if old_def=new_def then raise exception 'Histórico do portal base inesperado';end if;execute new_def;
 old_def:=pg_get_functiondef('pintart_private.portal_gateway(text,jsonb)'::regprocedure);
 new_def:=replace(old_def, ' if action in (''catalog'',''mine'',''slots'',''request'',''wait_join''', $body$ if action in ('repair_options','repair_quote','repair_apply') then return pintart_private.customer_repair_action(action,args);end if;
 if action in ('catalog','mine','slots','request','wait_join'$body$);
 if old_def=new_def then raise exception 'Gateway base inesperado';end if;
 new_def:=replace(new_def,' result:=pintart_private.portal_loyalty_wait(action,args);', $body$ result:=pintart_private.portal_loyalty_wait(action,args);
 if action='mine' then
  select payload into p from public.pintart_state where id=1;
  select coalesce(jsonb_agg(x||jsonb_build_object('duration',ap->'duration','repair_addons',pintart_private.customer_repair_public_lines(p,ap),'can_repair',coalesce(x->'can_change'='true'::jsonb,false)) order by ord),'[]') into t
   from jsonb_array_elements(coalesce(result->'appointments','[]')) with ordinality items(x,ord)
   join lateral (select j ap from jsonb_array_elements(p->'appointments') j where j->>'id'=x->>'id' and j->>'client'=pintart_private.portal_identity()) a on true;
  result:=jsonb_set(result,'{appointments}',t);
 end if;$body$);
 if position('customer_repair_public_lines(p,ap)' in new_def)=0 then raise exception 'Gateway histórico base inesperado';end if;execute new_def;
end
$migration$;
