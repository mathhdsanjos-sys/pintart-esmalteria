-- Quantities in the booking API remain billable counts; display counts represent nails.
-- Legacy services/appointments without billing metadata continue as per-unit.
-- New paired selections must explicitly identify pair mode; no reinterpretation of old reservations.
CREATE OR REPLACE FUNCTION pintart_private.addon_billing_mode(a jsonb)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$
 SELECT coalesce(a->>'billingMode','unit')
$$;
CREATE OR REPLACE FUNCTION pintart_private.addon_shared_nails(a jsonb)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$
 SELECT pintart_private.addon_billing_mode(a)<>'block' AND coalesce(a->'sharedNails','false'::jsonb)='true'::jsonb
$$;
CREATE OR REPLACE FUNCTION pintart_private.addon_nail_count(a jsonb,q int)
RETURNS int LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$
 SELECT CASE pintart_private.addon_billing_mode(a) WHEN 'pair' THEN 2*q WHEN 'block' THEN 10*q ELSE q END
$$;
CREATE OR REPLACE FUNCTION pintart_private.addon_max_bills(a jsonb)
RETURNS int LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$
 SELECT CASE pintart_private.addon_billing_mode(a) WHEN 'block' THEN 1
 WHEN 'pair' THEN least(10,coalesce((a->>'addonMax')::int,1))/2
 ELSE least(CASE WHEN pintart_private.addon_shared_nails(a) THEN 10 ELSE 20 END,coalesce((a->>'addonMax')::int,1)) END
$$;
CREATE OR REPLACE FUNCTION pintart_private.assert_addon_billing(a jsonb)
RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path TO '' AS $$
DECLARE m text:=pintart_private.addon_billing_mode(a); lim numeric:=coalesce((a->>'addonMax')::numeric,1);
BEGIN
 IF (a ? 'billingMode' AND (jsonb_typeof(a->'billingMode') IS DISTINCT FROM 'string' OR m NOT IN ('unit','pair','block')))
 OR (a ? 'sharedNails' AND jsonb_typeof(a->'sharedNails') IS DISTINCT FROM 'boolean')
 OR lim NOT BETWEEN 1 AND 20 OR lim<>trunc(lim)
 OR (m='pair' AND (lim NOT BETWEEN 2 AND 10 OR mod(lim,2)<>0))
 OR (pintart_private.addon_shared_nails(a) AND lim>10)
 OR (m='block' AND (lim<>1 OR a->'sharedNails'='true'::jsonb))
 THEN RAISE EXCEPTION 'Tipo de cobrança ou limite de adicional inválido.' USING errcode='23514'; END IF;
END $$;
-- Apply the current global billing mode and shared group to the linked price/limit.
CREATE OR REPLACE FUNCTION pintart_private.linked_addon(p jsonb, sid text, aid text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT a||coalesce((SELECT jsonb_object_agg(k,v) FROM jsonb_each(s#>array['addonRates',aid]) j(k,v) WHERE k IN ('name','price','duration','addonMax','active','applicationKind','rule')),'{}'::jsonb)
 FROM pintart_private.service_item(p,sid) s,pintart_private.service_item(p,aid) a
 WHERE a->'active'='true'::jsonb AND a->'addonOnly'='true'::jsonb AND NOT(a ? 'archivedAt')
 AND coalesce(s->'allowedAddons','[]'::jsonb)?aid AND coalesce(s#>array['addonRates',aid,'active'],'true'::jsonb)='true'::jsonb
$function$;
CREATE OR REPLACE FUNCTION pintart_private.booking_addon_lines(p jsonb, sid text, d date, chosen jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare item jsonb; a jsonb; s jsonb:=pintart_private.service_item(p,sid); lines jsonb:='[]'::jsonb; q integer; unit_price numeric; unit_duration integer; shared_count int:=0;
begin
 if s is null or s->'addonOnly'='true'::jsonb then raise exception 'Selecione um procedimento principal.' using errcode='22023';end if;
 chosen:=coalesce(chosen,'[]'::jsonb);
 if jsonb_typeof(chosen)<>'array' or jsonb_array_length(chosen)>30 then raise exception 'Lista de adicionais inválida.' using errcode='22023';end if;
 for item in select value from jsonb_array_elements(chosen) loop
  if jsonb_typeof(item)<>'object' or jsonb_typeof(item->'id') is distinct from 'string'
   or jsonb_typeof(item->'qty') is distinct from 'number' or (item->>'qty')::numeric<>trunc((item->>'qty')::numeric)
   or (item->>'qty')::numeric not between 1 and 20 then raise exception 'Quantidade de adicional inválida.' using errcode='22023';end if;
  q:=(item->>'qty')::int;
  a:=pintart_private.linked_addon(p,sid,item->>'id');
  if a is null or a->'active' is distinct from 'true'::jsonb or a->'addonOnly' is distinct from 'true'::jsonb or a ? 'archivedAt'
    or a->>'id'=sid or not (coalesce(s->'allowedAddons','[]'::jsonb) ? (a->>'id'))
    or q>pintart_private.addon_max_bills(a)
    or pintart_private.addon_billing_mode(item) IS DISTINCT FROM pintart_private.addon_billing_mode(a)
    or exists(select 1 from jsonb_array_elements(lines) z where z->>'id'=a->>'id') then
    raise exception 'Adicional incompatível, indisponível ou quantidade excedida.' using errcode='22023';
  end if;
  PERFORM pintart_private.assert_addon_billing(a);
  IF pintart_private.addon_shared_nails(a) THEN
   shared_count:=shared_count+pintart_private.addon_nail_count(a,q);
   IF shared_count>10 THEN RAISE EXCEPTION 'Você já escolheu serviço para as 10 unhas. Qual quer substituir?' USING errcode='22023'; END IF;
  END IF;
  select (r->>'price')::numeric into unit_price from jsonb_array_elements(p->'revisions') r where r->>'service'=a->>'id' and (r->>'date')::date<=d order by r->>'date' desc limit 1;
  unit_price:=round(coalesce(unit_price,(a->>'price')::numeric),2);unit_duration:=(a->>'duration')::int;
  lines:=lines||jsonb_build_array(jsonb_build_object('id',a->>'id','name',a->>'name','qty',q,'unitPrice',unit_price,'unitDuration',unit_duration,'recipe',coalesce(a->>'recipe',''),'kit',coalesce(a->>'kit',''))||CASE WHEN pintart_private.addon_billing_mode(a)<>'unit' OR pintart_private.addon_shared_nails(a) THEN jsonb_build_object('billingMode',pintart_private.addon_billing_mode(a),'sharedNails',pintart_private.addon_shared_nails(a),'nailsQty',pintart_private.addon_nail_count(a,q)) ELSE '{}'::jsonb END);
 end loop;
 return coalesce((select jsonb_agg(x order by x->>'id') from jsonb_array_elements(lines) x),'[]'::jsonb);
end $function$;
-- Public example photos tied only to compatible active secondary services.
CREATE OR REPLACE FUNCTION pintart_private.catalog_addon_config(p jsonb, sid text, d date)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT jsonb_build_object('subcategory',coalesce(s->>'subcat',''),'addon_only',s->'addonOnly'='true'::jsonb,
 'maintenance_days',coalesce((s->>'maintenance')::int,0),'maximum_days',coalesce((s->>'max')::int,0),'reminder',left(coalesce(s->>'addonReminder',''),500),
 'price_revisions',coalesce((select jsonb_agg(jsonb_build_object('date',r->>'date','price',(r->>'price')::numeric) order by r->>'date') from jsonb_array_elements(p->'revisions') r where r->>'service'=sid and (r->>'date')::date>d),'[]'::jsonb),
 'addons',coalesce((select jsonb_agg(jsonb_build_object('id',a->>'id','name',a->>'name',
 'price',coalesce((select (r->>'price')::numeric from jsonb_array_elements(p->'revisions') r where r->>'service'=a->>'id' and (r->>'date')::date<=d order by r->>'date' desc limit 1),(a->>'price')::numeric),
 'price_revisions',coalesce((select jsonb_agg(jsonb_build_object('date',r->>'date','price',(r->>'price')::numeric) order by r->>'date') from jsonb_array_elements(p->'revisions') r where r->>'service'=a->>'id' and (r->>'date')::date>d),'[]'::jsonb),
 'duration',(a->>'duration')::int,'max_qty',coalesce((a->>'addonMax')::int,1),'billing_mode',pintart_private.addon_billing_mode(a),'shared_nails',pintart_private.addon_shared_nails(a),'application_kind',a->>'applicationKind','rule',a->>'rule',
 'photos',coalesce((select jsonb_agg(f.item order by f.ordinal) from
 (select jsonb_build_object('id',g.row_id,'title',left(g.attributes->>'name',150),'caption',left(coalesce(nullif(g.attributes->>'desc',''),g.attributes->>'name'),150),'image',left(g.attributes->>'image',2000)) item,g.ordinal
 from pintart_core.flex_records g where g.collection='gallery' and g.attributes->>'serviceId'=a->>'id'
 and coalesce(g.attributes->>'galleryRole','')<>'inspiration' and g.attributes->'active'='true'::jsonb and nullif(g.attributes->>'deletedAt','') is null and nullif(g.attributes->>'archivedAt','') is null
 and g.attributes->>'image'~'^https://[^[:space:]]+$' order by g.ordinal limit 12) f),'[]'::jsonb)) order by a->>'name')
 from jsonb_array_elements_text(coalesce(s->'allowedAddons','[]'::jsonb)) aid cross join lateral pintart_private.linked_addon(p,sid,aid) a WHERE a is not null),'[]'::jsonb))
 FROM pintart_private.service_item(p,sid) s
$function$
;
CREATE OR REPLACE FUNCTION pintart_private.validate_release_config(p jsonb, prior jsonb)
 RETURNS void
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE s jsonb; base_a jsonb; c jsonb; g jsonb; old_g jsonb; l jsonb; a jsonb; k text; x jsonb; total int;
BEGIN
 FOR c IN SELECT value FROM jsonb_array_elements(p->'clients') WHERE value ? 'cancelNoticeHours' LOOP
 IF jsonb_typeof(c->'cancelNoticeHours')<>'number' OR (c->>'cancelNoticeHours')::numeric NOT BETWEEN 0 AND 8760 OR (c->>'cancelNoticeHours')::numeric<>trunc((c->>'cancelNoticeHours')::numeric) THEN RAISE EXCEPTION 'Prazo de cancelamento inválido.' USING errcode='23514'; END IF;
 END LOOP;
 FOR s IN SELECT value FROM jsonb_array_elements(p->'services') WHERE value->'addonOnly'='true'::jsonb LOOP
 PERFORM pintart_private.assert_addon_billing(s);
 END LOOP;
 FOR s IN SELECT value FROM jsonb_array_elements(p->'services') WHERE value ? 'addonRates' LOOP
 IF jsonb_typeof(s->'addonRates')<>'object' THEN RAISE EXCEPTION 'Configuração de adicionais inválida.' USING errcode='23514'; END IF;
 FOR k,a IN SELECT key,value FROM jsonb_each(s->'addonRates') LOOP
 IF jsonb_typeof(a)<>'object' OR length(coalesce(a->>'name','')) NOT BETWEEN 1 AND 150 OR jsonb_typeof(a->'price') IS DISTINCT FROM 'number' OR (a->>'price')::numeric<0 OR jsonb_typeof(a->'duration') IS DISTINCT FROM 'number' OR (a->>'duration')::numeric NOT BETWEEN 1 AND 1440 OR (a->>'duration')::numeric<>trunc((a->>'duration')::numeric) OR jsonb_typeof(a->'addonMax') IS DISTINCT FROM 'number' OR (a->>'addonMax')::numeric NOT BETWEEN 1 AND 20 OR (a->>'addonMax')::numeric<>trunc((a->>'addonMax')::numeric) OR coalesce(a->>'applicationKind','') NOT IN ('repair','decoration') OR jsonb_typeof(a->'active') IS DISTINCT FROM 'boolean' OR length(coalesce(a->>'rule',''))>500 THEN RAISE EXCEPTION 'Adicional individual inválido.' USING errcode='23514'; END IF;
 base_a:=pintart_private.service_item(p,k);
 IF base_a IS NOT NULL THEN PERFORM pintart_private.assert_addon_billing(base_a||jsonb_build_object('addonMax',a->'addonMax')); END IF;
 END LOOP;
 END LOOP;
 FOR g IN SELECT value FROM jsonb_array_elements(coalesce(p->'gallery','[]')) WHERE value ? 'inspirationLinks' LOOP
 SELECT value INTO old_g FROM jsonb_array_elements(coalesce(prior->'gallery','[]')) WHERE value->>'id'=g->>'id';
 IF old_g->'inspirationLinks' IS NOT DISTINCT FROM g->'inspirationLinks' THEN CONTINUE;END IF;
 IF jsonb_typeof(g->'inspirationLinks')<>'array' OR jsonb_array_length(g->'inspirationLinks')>100 OR g->>'galleryRole'<>'inspiration' OR (SELECT count(*) FROM jsonb_array_elements(g->'inspirationLinks'))<>(SELECT count(distinct value->>'serviceId') FROM jsonb_array_elements(g->'inspirationLinks')) THEN RAISE EXCEPTION 'Vínculos de inspiração inválidos.' USING errcode='23514';END IF;
 FOR l IN SELECT value FROM jsonb_array_elements(g->'inspirationLinks') LOOP
 IF old_g IS NOT NULL AND EXISTS(SELECT 1 FROM jsonb_array_elements(pintart_private.inspiration_links(old_g)) prior_link WHERE prior_link=l) THEN CONTINUE;END IF;
 s:=pintart_private.service_item(p,l->>'serviceId');
 IF s IS NULL OR s->'active' IS DISTINCT FROM 'true'::jsonb OR s->'addonOnly'='true'::jsonb OR jsonb_typeof(l->'addons') IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Serviço ou adicionais indisponíveis.' USING errcode='23514';END IF;
 x:=pintart_private.booking_addon_lines(p,l->>'serviceId',(now() at time zone 'America/Sao_Paulo')::date,l->'addons');
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(x) i WHERE pintart_private.is_repair_addon(pintart_private.linked_addon(p,l->>'serviceId',i->>'id'))) THEN RAISE EXCEPTION 'Reparos não devem ser incluídos na decoração.' USING errcode='23514';END IF;
 SELECT (s->>'duration')::int+coalesce(sum((v->>'unitDuration')::int*(v->>'qty')::int),0) INTO total FROM jsonb_array_elements(x) v;
 IF total>1440 THEN RAISE EXCEPTION 'Duração excede um dia.' USING errcode='23514';END IF;
 END LOOP;
 END LOOP;
END $function$;
CREATE OR REPLACE FUNCTION pintart_private.inspiration_link_for_service(p jsonb, g jsonb, sid text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE l jsonb; old_l jsonb; target jsonb:=pintart_private.service_item(p,sid); source jsonb; item jsonb; mapped jsonb; found_rows jsonb; aid text; matches int; result jsonb;
BEGIN
 SELECT value INTO l FROM jsonb_array_elements(pintart_private.inspiration_links(g)) WHERE value->>'serviceId'=sid;
 IF l IS NOT NULL THEN RETURN l;END IF;
 IF coalesce((target->>'max')::int,0)<=0 THEN RETURN NULL;END IF;
 FOR old_l IN SELECT value FROM jsonb_array_elements(pintart_private.inspiration_links(g)) LOOP
  source:=pintart_private.service_item(p,old_l->>'serviceId');
  IF coalesce((source->>'max')::int,0)<=0 OR (pintart_private.maintenance_replacement_id(p,source->>'id',(target->>'max')::int) IS DISTINCT FROM sid AND pintart_private.maintenance_replacement_id(p,sid,(source->>'max')::int) IS DISTINCT FROM source->>'id') THEN CONTINUE; END IF;
  mapped:='[]'::jsonb;
  FOR item IN SELECT value FROM jsonb_array_elements(coalesce(old_l->'addons','[]')) LOOP
   aid:=item->>'id';
   IF NOT coalesce(target->'allowedAddons','[]') ? aid THEN
     SELECT count(*),min(k) INTO matches,aid FROM jsonb_array_elements_text(coalesce(target->'allowedAddons','[]')) k
      WHERE lower(btrim(pintart_private.linked_addon(p,sid,k)->>'name'))=lower(btrim(pintart_private.linked_addon(p,source->>'id',item->>'id')->>'name'));
     IF matches<>1 THEN RETURN NULL; END IF;
   END IF;
   mapped:=mapped||jsonb_build_array(jsonb_build_object('id',aid,'qty',(item->>'qty')::int)||CASE WHEN item ? 'billingMode' THEN jsonb_build_object('billingMode',item->'billingMode') ELSE '{}'::jsonb END);
  END LOOP;
  BEGIN
   found_rows:=pintart_private.booking_addon_lines(p,sid,(now() at time zone 'America/Sao_Paulo')::date,mapped);
  EXCEPTION WHEN sqlstate '22023' THEN RETURN NULL;
  END;
  SELECT coalesce(jsonb_agg((jsonb_build_object('id',j->'id','qty',j->'qty')||CASE WHEN j ? 'billingMode' THEN jsonb_build_object('billingMode',j->'billingMode') ELSE '{}'::jsonb END) ORDER BY j->>'id'),'[]') INTO mapped FROM jsonb_array_elements(found_rows) j;
  IF result IS NOT NULL AND result->'addons' IS DISTINCT FROM mapped THEN RETURN NULL;END IF;
  result:=jsonb_build_object('serviceId',sid,'addons',mapped);
 END LOOP;
 RETURN result;
END $function$;
CREATE OR REPLACE FUNCTION pintart_private.reschedule_quote(p jsonb, cid text, ap jsonb, d date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE sid text:=ap->>'service'; target text; sv jsonb; cl pintart_core.clients%rowtype; row jsonb; aid text; candidate text; candidates int; chosen jsonb:='[]'; q jsonb; elapsed int; ref text:=nullif(ap->>'inspiration','');
BEGIN
 SELECT * INTO cl FROM pintart_core.clients WHERE id=cid;
 sv:=pintart_private.service_item(p,sid);
 IF coalesce((ap->>'extras')::int,0)>0 THEN RAISE EXCEPTION 'Este atendimento possui reparos antigos que exigem revisão pelo estúdio; nenhum item foi removido.' USING errcode='22023'; END IF;
 IF coalesce((sv->>'max')::int,0)>0 AND cl.last_visit IS NOT NULL THEN
  elapsed:=d-cl.last_visit;
  IF elapsed>(sv->>'max')::int THEN
   target:=pintart_private.maintenance_replacement_id(p,sid,elapsed);
   IF target IS NULL THEN RAISE EXCEPTION 'Não há manutenção compatível para esse intervalo. Escolha outra data ou fale com o estúdio.' USING errcode='22023'; END IF;
  ELSE
   SELECT j->>'id' INTO target FROM jsonb_array_elements(p->'services') j
    WHERE j->'active'='true'::jsonb AND coalesce((j->>'max')::int,0)>=elapsed AND coalesce((j->>'max')::int,0)>0 AND (j->>'max')::int<(sv->>'max')::int
      AND pintart_private.maintenance_replacement_id(p,j->>'id',(sv->>'max')::int)=sid AND pintart_private.portal_category_visible(p,j->>'id')
    ORDER BY (j->>'max')::int,j->>'id' LIMIT 1;
  END IF;
 END IF;
 target:=coalesce(target,sid);
 FOR row IN SELECT value FROM jsonb_array_elements(coalesce(ap->'addons','[]')) LOOP
  aid:=row->>'id';
  IF pintart_private.linked_addon(p,target,aid) IS NULL OR NOT coalesce(pintart_private.service_item(p,target)->'allowedAddons','[]') ? aid THEN
   SELECT count(*),min(k) INTO candidates,candidate FROM jsonb_array_elements_text(coalesce(pintart_private.service_item(p,target)->'allowedAddons','[]')) k
     WHERE lower(btrim(pintart_private.linked_addon(p,target,k)->>'name'))=lower(btrim(row->>'name'));
   IF candidates<>1 THEN RAISE EXCEPTION 'Adicional sem equivalente na nova manutenção. Nenhum item foi removido; fale com o estúdio.' USING errcode='22023'; END IF;
   aid:=candidate;
  END IF;
  IF pintart_private.addon_billing_mode(row) IS DISTINCT FROM pintart_private.addon_billing_mode(pintart_private.linked_addon(p,target,aid)) THEN
   RAISE EXCEPTION 'O tipo de cobrança de um adicional mudou. Peça ao estúdio para revisar o agendamento. Nenhum item foi removido.' USING errcode='22023';
  END IF;
  chosen:=chosen||jsonb_build_array(jsonb_build_object('id',aid,'qty',(row->>'qty')::int)||CASE WHEN row ? 'billingMode' THEN jsonb_build_object('billingMode',row->'billingMode') ELSE '{}'::jsonb END);
 END LOOP;
 IF ref IS NOT NULL THEN PERFORM pintart_private.require_inspiration_addons(p,jsonb_build_object('inspiration_id',ref,'service_id',target,'date',d,'addons',chosen)); END IF;
 q:=pintart_private.portal_quote_addons(p,cid,target,d,chosen);
 IF (q->>'price')::numeric<pintart_private.net_pix_advance(p,ap->>'id')+pintart_private.cashback_discount(ap) OR (q->>'price')::numeric<coalesce((ap->>'portalSignalRequired')::numeric,0) THEN RAISE EXCEPTION 'Valor novo incompatível com o pagamento já registrado. Fale com o estúdio.' USING errcode='22023'; END IF;
 RETURN q||jsonb_build_object('service_id',target);
END $function$;
CREATE OR REPLACE FUNCTION pintart_private.portal_loyalty_wait(action text, args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid:=(select auth.uid()); cid text; p jsonb; v integer; base jsonb; rows jsonb; rows2 jsonb;
 w pintart_private.portal_waitlist%rowtype; cr pintart_private.cashback_requests%rowtype;
 a pintart_core.appointments%rowtype; ap jsonb; q jsonb; d date; sid text; period text; wanted time; amt numeric; cap numeric;
 wanted_times text[]; options text[]; candidates text[]; choice text; op text; days date[]; day_choice date; ref text; memo text; primary_date date; 
 admin_action boolean:=action in ('admin_list','admin_decide','admin_waitlist','admin_wait_refresh');
 today date:=(now() at time zone 'America/Sao_Paulo')::date;
begin
 if action not in ('catalog','mine','wait_join','wait_accept','wait_withdraw','cashback_request','cashback_withdraw','admin_list','admin_decide','admin_waitlist','admin_wait_refresh') then
   return pintart_private.portal_workflow(action,args);
 end if;
 if uid is null then raise exception 'Entre na sua conta.' using errcode='42501'; end if;
 if admin_action then
   if not (select pintart_private.is_admin()) or (select auth.jwt()->>'aal') is distinct from 'aal2'
     then raise exception 'Acesso administrativo com segundo fator obrigatório.' using errcode='42501'; end if;
 else
   cid:=pintart_private.portal_identity();
   if cid is null then raise exception 'Conta não vinculada a uma cliente autorizada.' using errcode='42501'; end if;
 end if;
 if action in ('wait_join','wait_accept','wait_withdraw','cashback_request','cashback_withdraw','admin_decide','admin_wait_refresh','admin_waitlist') then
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
 if action='catalog' then
   return pintart_private.portal_workflow(action,args)||jsonb_build_object('wait_open',pintart_private.wait_enabled(p));
 elsif action='mine' then
   base:=pintart_private.portal_workflow(action,args);
   select coalesce(jsonb_agg(x||jsonb_build_object(
     'cashback_discount',pintart_private.cashback_discount(j),
     'cashback_max',case when p#>'{settings,loyalty}'='true'::jsonb and p#>'{settings,portalCashback}'='true'::jsonb
       and x->>'status' in ('Pendente','Confirmado') and (x->>'date')::date+(x->>'time')::time>now() at time zone 'America/Sao_Paulo'
       and not exists(select 1 from pintart_private.cashback_requests c where c.appointment_id=x->>'id' and c.status in ('Solicitado','Aprovado'))
       and not exists(select 1 from pintart_private.portal_changes c where c.appointment_id=x->>'id' and c.status='Solicitado' and c.kind='cancel')
       then pintart_private.cashback_cap(p,j,cid) else 0 end,
     'can_pix',coalesce((x->>'can_pix')::boolean,false) and (x->>'price')::numeric>pintart_private.cashback_discount(j)
   ) order by ord),'[]'::jsonb) into rows
   from jsonb_array_elements(base->'appointments') with ordinality as items(x,ord)
   join lateral (select a0 j from jsonb_array_elements(p->'appointments') a0 where a0->>'id'=x->>'id') z on true;
   base:=jsonb_set(base,'{appointments}',rows);
   select coalesce(jsonb_agg(x order by x->>'created_at' desc),'[]'::jsonb) into rows from (
     select jsonb_build_object('id',w0.id,'service',coalesce(s.name,'Serviço indisponível'),'date',w0.desired_date,'desired_dates',to_jsonb(case when cardinality(w0.desired_dates)>0 then w0.desired_dates else array[w0.desired_date] end),'note',w0.note,'offer_date',coalesce(w0.offer_date,w0.desired_date),'period',w0.period,'desired_time',to_char(w0.desired_time,'HH24:MI'),
       'status',case when w0.status='Ofertada' and (w0.expires_at<=now() or pintart_private.online_booking_blocked(p,cid) or not pintart_private.wait_enabled(p)) then 'Expirada' else w0.status end,
       'addons',w0.addons,'desired_times',to_jsonb(w0.desired_times),'offer_times',case when pintart_private.online_booking_blocked(p,cid) and w0.status='Ofertada' then '[]'::jsonb else to_jsonb(w0.offer_times) end,'manual',w0.offered_by is not null,'request_id',w0.request_id,'offer_time',case when pintart_private.online_booking_blocked(p,cid) and w0.status='Ofertada' then null else to_char(w0.offer_time,'HH24:MI') end,'offer_price',w0.offer_price,'expires_at',w0.expires_at,'created_at',w0.created_at) x
     from pintart_private.portal_waitlist w0 left join pintart_core.services s on s.id=w0.service_id
     where w0.client_id=cid order by w0.created_at desc limit 100
   ) z;
   select coalesce(jsonb_agg(x order by x->>'created_at' desc),'[]'::jsonb) into rows2 from (
     select jsonb_build_object('id',c.id,'appointment_id',c.appointment_id,'service',s.name,'date',a0.appointment_date,
       'amount',c.amount,'status',case when c.status='Aprovado' and a0.status='Concluído' then 'Resgatado'
         when c.status='Aprovado' and a0.status in ('Cancelado','No show') then 'Restituído' else c.status end,'created_at',c.created_at) x
     from pintart_private.cashback_requests c join pintart_core.appointments a0 on a0.id=c.appointment_id
       join pintart_core.services s on s.id=a0.service_id
     where c.client_id=cid and a0.client_id=cid order by c.created_at desc limit 100
   ) z;
   return base||jsonb_build_object('waitlist',rows,'cashback_requests',rows2);
 elsif action in ('admin_waitlist','admin_wait_refresh') then
   perform pintart_private.refresh_waitlist();
   op:=coalesce(args->>'operation','list');
   if op not in ('list','options','offer','decline') then raise exception 'Operação inválida.' using errcode='22023';end if;
   if op<>'list' then
     select * into w from pintart_private.portal_waitlist where id=(args->>'id')::uuid and status in ('Aguardando','Ofertada') for update;
     if not found then raise exception 'Inscrição indisponível. Atualize a fila.' using errcode='22023';end if;
     if op='decline' then
       update pintart_private.portal_waitlist set status='Retirada' where id=w.id;
       perform pintart_private.refresh_waitlist();
       return jsonb_build_object('status','Retirada');
     end if;
     if not pintart_private.wait_enabled(p) then raise exception 'Lista de espera fechada.' using errcode='22023';end if;
     if not pintart_private.portal_owner_ok(w.client_id,w.owner_uid) then raise exception 'Cadastro da cliente indisponível.' using errcode='22023';end if;
     d:=coalesce(nullif(args->>'date','')::date,w.offer_date,w.desired_date);
     q:=pintart_private.portal_quote_addons(p,w.client_id,w.service_id,d,w.addons);
     -- Explicit alternative offers can differ from the customer's preference.
     w.desired_date:=d; w.desired_time:=null; w.desired_times:='{}';w.period:='any';
     candidates:=pintart_private.manual_wait_candidates(p,w,(q->>'duration')::integer);
     if op='options' then return jsonb_build_object('times',to_jsonb(candidates),'duration',q->'duration','price',q->'price');end if;
     options:=pintart_private.wait_time_array(args->'times');
     if cardinality(options)<1 or not options <@ candidates then raise exception 'Selecione apenas horários disponíveis. Atualize as opções.' using errcode='22023';end if;
     -- Master-approved proposals apply only to these named times, price and duration.
     update pintart_private.portal_waitlist set status='Ofertada',offer_date=d,offer_times=options,offer_time=options[1]::time,
       offer_duration=(q->>'duration')::int,offer_price=(q->>'price')::numeric,offered_by=uid,
       expires_at=least(now()+make_interval(mins=>least(1440,greatest(5,coalesce((p#>>'{settings,waitMinutes}')::integer,45)))),
         (w.desired_date+options[1]::time) at time zone 'America/Sao_Paulo') where id=w.id;
     return jsonb_build_object('status','Ofertada');
   end if;
   select coalesce(jsonb_agg(x order by x->>'created_at'),'[]'::jsonb) into rows from (
     select jsonb_build_object('id',w0.id,'client',coalesce(c.name,'Cadastro indisponível'),'service',coalesce(s.name,'Serviço indisponível'),
       'date',w0.desired_date,'desired_dates',to_jsonb(case when cardinality(w0.desired_dates)>0 then w0.desired_dates else array[w0.desired_date] end),'note',w0.note,'offer_date',coalesce(w0.offer_date,w0.desired_date),'period',w0.period,'desired_time',to_char(w0.desired_time,'HH24:MI'),'status',w0.status,
       'segment',case when pintart_private.client_recurring(w0.client_id,today+1) then 'recurring' else 'new' end,'offer_time',to_char(w0.offer_time,'HH24:MI'),
       'addons',w0.addons,'desired_times',to_jsonb(w0.desired_times),'offer_times',to_jsonb(w0.offer_times),'manual',w0.offered_by is not null,'request_id',w0.request_id,
       'expires_at',w0.expires_at,'created_at',w0.created_at) x
     from pintart_private.portal_waitlist w0 left join pintart_core.clients c on c.id=w0.client_id
       left join pintart_core.services s on s.id=w0.service_id
     where w0.status in ('Aguardando','Ofertada') or w0.created_at>now()-interval '30 days' order by case when w0.status in ('Aguardando','Ofertada') then 0 else 1 end,w0.created_at desc limit 300
   ) z;
   return jsonb_build_object('waitlist',rows);
 elsif action='admin_list' then
   base:=pintart_private.portal_workflow(action,args);
   select coalesce(jsonb_agg(x order by x->>'created_at'),'[]'::jsonb) into rows from (
     select jsonb_build_object('id',c.id,'kind','cashback','client',cl.name,'service',s.name,'date',a0.appointment_date,
       'time',to_char(a0.start_time,'HH24:MI'),'duration',a0.duration_minutes,'price',a0.price,'amount',c.amount,
       'status',c.status,'appointment_id',a0.id,'created_at',c.created_at) x
     from pintart_private.cashback_requests c join pintart_core.appointments a0 on a0.id=c.appointment_id
     join pintart_core.clients cl on cl.id=a0.client_id join pintart_core.services s on s.id=a0.service_id
     where c.status='Solicitado' order by c.created_at limit 100
   ) z;
   return rows||base;
 elsif action='admin_decide' then
   select * into cr from pintart_private.cashback_requests where id=(args->>'id')::uuid for update;
   if not found then return pintart_private.portal_workflow(action,args); end if;
   if cr.status<>'Solicitado' then raise exception 'Solicitação já finalizada.' using errcode='22023'; end if;
   if args->>'decision'='reject' then
     update pintart_private.cashback_requests set status='Recusado',decided_at=now(),decided_by=uid where id=cr.id;
     return jsonb_build_object('status','Recusado','kind','cashback');
   end if;
   if coalesce(args->>'decision','')<>'approve' then raise exception 'Decisão inválida.' using errcode='22023'; end if;
   if args->>'version' is null or (args->>'version')::integer<>v then raise exception 'Painel desatualizado. Recarregue.' using errcode='40001'; end if;
   if not coalesce(p#>'{settings,loyalty}'='true'::jsonb,false) or not coalesce(p#>'{settings,portalCashback}'='true'::jsonb,false)
     then raise exception 'Resgate de cashback desativado.' using errcode='22023'; end if;
   if not pintart_private.portal_owner_ok(cr.client_id,cr.owner_uid) then raise exception 'Conta da cliente não está mais autorizada.' using errcode='22023'; end if;
   select * into a from pintart_core.appointments where id=cr.appointment_id and client_id=cr.client_id;
   select j into ap from jsonb_array_elements(p->'appointments') j where j->>'id'=a.id;
   if a.id is null or a.status not in ('Pendente','Confirmado') or a.appointment_date+a.start_time<=now() at time zone 'America/Sao_Paulo'
     or ap ? 'cashbackDiscount' or cr.amount>pintart_private.cashback_cap(p,ap,cr.client_id)
     or exists(select 1 from pintart_private.portal_changes c where c.appointment_id=a.id and c.status='Solicitado' and c.kind='cancel')
     then raise exception 'Saldo, sinal ou atendimento mudou. Recuse o resgate e solicite novamente.' using errcode='22023'; end if;
   p:=jsonb_set(p,'{appointments}',(select jsonb_agg(case when j->>'id'=a.id then j||jsonb_build_object('cashbackDiscount',cr.amount) else j end order by ord) from jsonb_array_elements(p->'appointments') with ordinality as items(j,ord)));
   p:=jsonb_set(p,'{clients}',(select jsonb_agg(case when j->>'id'=cr.client_id then j||jsonb_build_object('cashback',round((j->>'cashback')::numeric-cr.amount,2)) else j end order by ord) from jsonb_array_elements(p->'clients') with ordinality as items(j,ord)));
   update pintart_private.cashback_requests set status='Aprovado',decided_at=now(),decided_by=uid,applied_version=v+1 where id=cr.id;
   update public.pintart_state set payload=p,version=v+1 where id=1 and version=v;
   if not found then raise exception 'Painel desatualizado.' using errcode='40001'; end if;
   return jsonb_build_object('status','Aprovado','kind','cashback','appointment_id',a.id);
 elsif action='cashback_withdraw' then
   update pintart_private.cashback_requests set status='Retirado',decided_at=now(),decided_by=uid
     where id=(args->>'id')::uuid and client_id=cid and status='Solicitado';
   if not found then raise exception 'Solicitação indisponível.' using errcode='22023'; end if;
   return jsonb_build_object('status','Retirado');
 elsif action='cashback_request' then
   if not coalesce(p#>'{settings,loyalty}'='true'::jsonb,false) or not coalesce(p#>'{settings,portalCashback}'='true'::jsonb,false)
     then raise exception 'Resgate de cashback desativado.' using errcode='22023'; end if;
   select * into a from pintart_core.appointments where id=args->>'appointment_id' and client_id=cid;
   select j into ap from jsonb_array_elements(p->'appointments') j where j->>'id'=a.id;
   if a.id is null or a.status not in ('Pendente','Confirmado') or a.appointment_date+a.start_time<=now() at time zone 'America/Sao_Paulo'
     or ap ? 'cashbackDiscount' or exists(select 1 from pintart_private.cashback_requests c where c.appointment_id=a.id and c.status in ('Solicitado','Aprovado'))
     or exists(select 1 from pintart_private.portal_changes c where c.appointment_id=a.id and c.status='Solicitado' and c.kind='cancel')
     then raise exception 'Atendimento indisponível para resgate.' using errcode='22023'; end if;
   if coalesce(args->>'amount','') !~ '^[0-9]+(\.[0-9]{1,2})?$' then raise exception 'Valor de cashback inválido.' using errcode='22023'; end if;
   amt:=(args->>'amount')::numeric; cap:=pintart_private.cashback_cap(p,ap,cid);
   if amt<=0 or amt>cap then raise exception 'Valor excede o cashback disponível ou o saldo do atendimento.' using errcode='22023'; end if;
   if (select count(*) from pintart_private.cashback_requests where client_id=cid and status='Solicitado')>=3
     or (select count(*) from pintart_private.cashback_requests where client_id=cid and created_at>now()-interval '24 hours')>=10
     then raise exception 'Limite de solicitações atingido.' using errcode='22023'; end if;
   insert into pintart_private.cashback_requests(owner_uid,client_id,appointment_id,amount) values(uid,cid,a.id,amt) returning * into cr;
   return jsonb_build_object('id',cr.id,'status',cr.status);
 elsif action='wait_withdraw' then
   update pintart_private.portal_waitlist set status='Retirada' where id=(args->>'id')::uuid and client_id=cid and status in ('Aguardando','Ofertada');
   if not found then raise exception 'Inscrição indisponível.' using errcode='22023'; end if;
   perform pintart_private.refresh_waitlist();
   return jsonb_build_object('status','Retirada');
 elsif action='wait_join' then
   if not pintart_private.wait_enabled(p) then raise exception 'Lista de espera fechada.' using errcode='22023'; end if;
   sid:=args->>'service_id'; d:=(args->>'date')::date; period:=args->>'period';
   if coalesce(period,'') not in ('morning','afternoon','any') then raise exception 'Período inválido.' using errcode='22023'; end if;
   primary_date:=d;
   memo:=trim(coalesce(args->>'note',''));if length(memo)>500 then raise exception 'Observação de até 500 caracteres.' using errcode='22023';end if;
   ref:=nullif(args->>'inspiration_id','');
   if ref is not null and pintart_private.portal_inspiration(sid,ref,cid) is null then raise exception 'Inspiração indisponível para este serviço.' using errcode='22023';end if;
   if args ? 'desired_dates' then
     if jsonb_typeof(args->'desired_dates') is distinct from 'array' or jsonb_array_length(args->'desired_dates')>6 then raise exception 'Selecione até seis datas.' using errcode='22023';end if;
     if exists(select 1 from jsonb_array_elements_text(args->'desired_dates') x where x is null or x !~ '^\d{4}-\d{2}-\d{2}$') then raise exception 'Data inválida.' using errcode='22023';end if;
     select array_agg(distinct dd order by dd) into days from (select primary_date dd union all select x::date from jsonb_array_elements_text(args->'desired_dates') x) z;
   else days:=array[primary_date];end if;
   if cardinality(days)>6 then raise exception 'Selecione até seis datas.' using errcode='22023';end if;
   foreach day_choice in array days loop
     d:=day_choice;
     q:=pintart_private.portal_quote_addons(p,cid,sid,d,args->'addons');
   wanted_times:=pintart_private.wait_time_array(coalesce(args->'desired_times','[]'::jsonb));
   if cardinality(wanted_times)>0 and period<>'any' then raise exception 'Selecione horários específicos ou um período.' using errcode='22023';end if;
   if cardinality(wanted_times)>0 and nullif(args->>'desired_time','') is not null then raise exception 'Escolha um formato de horário.' using errcode='22023';end if;
   foreach choice in array wanted_times loop
     if d+choice::time<=now() at time zone 'America/Sao_Paulo' or not pintart_private.slot_fits_work_period(p,d,choice::time,(q->>'duration')::int,true)
     then raise exception 'Escolha horários futuros dentro do expediente, em intervalos de 30 minutos.' using errcode='22023';end if;
   end loop;
   if nullif(args->>'desired_time','') is not null then
    if period<>'any' or (args->>'desired_time')!~'^([01][0-9]|2[0-3]):[0-5][0-9]$' then raise exception 'Horário desejado inválido.' using errcode='22023';end if;
    wanted:=(args->>'desired_time')::time;
    if d+wanted<=now() at time zone 'America/Sao_Paulo' or not pintart_private.slot_fits_work_period(p,d,wanted,(q->>'duration')::int,true) then raise exception 'Escolha um horário futuro de atendimento, em intervalos de 30 minutos.' using errcode='22023';end if;
   end if;
   end loop;
   d:=primary_date;
   q:=pintart_private.portal_quote_addons(p,cid,sid,d,args->'addons');
   w.client_id:=cid;w.desired_date:=d;w.desired_times:=wanted_times;w.desired_time:=wanted;w.period:=period;
   if pintart_private.priority_allows_new(p,cid,d) and cardinality(pintart_private.manual_wait_candidates(p,w,(q->>'duration')::int))>0 then
    raise exception 'Ainda há horário disponível nesta data. Agende diretamente na agenda.' using errcode='22023';
   end if;
   if (select count(*) from pintart_private.portal_waitlist where status in ('Aguardando','Ofertada'))>=200
     or (select count(*) from pintart_private.portal_waitlist where client_id=cid and status in ('Aguardando','Ofertada'))>=3
     or (select count(*) from pintart_private.portal_waitlist where client_id=cid and created_at>now()-interval '24 hours')>=10
     then raise exception 'Limite de inscrições atingido. Aguarde as ofertas.' using errcode='22023'; end if;
   perform pintart_private.refresh_waitlist();
   select * into w from pintart_private.portal_waitlist where client_id=cid and service_id=sid and desired_date=d and status in ('Aguardando','Ofertada') for update;
   if found then
     if w.status='Ofertada' then raise exception 'Já existe uma oferta para esta data. Responda ou retire a inscrição.' using errcode='22023';end if;
     update pintart_private.portal_waitlist set period=args->>'period',desired_time=wanted,desired_times=wanted_times,desired_dates=days,note=memo,inspiration_id=ref,addons=coalesce((select jsonb_agg((jsonb_build_object('id',j->>'id','qty',j->'qty')||CASE WHEN j ? 'billingMode' THEN jsonb_build_object('billingMode',j->'billingMode') ELSE '{}'::jsonb END) order by j->>'id') from jsonb_array_elements(coalesce(args->'addons','[]'::jsonb)) j),'[]'::jsonb),reminder_text=pintart_private.portal_reminder(p,sid,args->'reminder_ack') where id=w.id;
   else
     insert into pintart_private.portal_waitlist(owner_uid,client_id,service_id,desired_date,period,desired_time,desired_times,desired_dates,note,inspiration_id,addons,reminder_text) values(uid,cid,sid,d,period,wanted,wanted_times,days,memo,ref,coalesce((select jsonb_agg((jsonb_build_object('id',j->>'id','qty',j->'qty')||CASE WHEN j ? 'billingMode' THEN jsonb_build_object('billingMode',j->'billingMode') ELSE '{}'::jsonb END) order by j->>'id') from jsonb_array_elements(coalesce(args->'addons','[]'::jsonb)) j),'[]'::jsonb),pintart_private.portal_reminder(p,sid,args->'reminder_ack')) returning * into w;
   end if;
   perform pintart_private.refresh_waitlist();
   select * into w from pintart_private.portal_waitlist where id=w.id;
   return jsonb_build_object('id',w.id,'status',w.status);
 elsif action='wait_accept' then
   if pintart_private.online_booking_blocked(p,cid) then raise exception 'Oferta indisponível ou expirada.' using errcode='22023';end if;
   if not pintart_private.wait_enabled(p) then raise exception 'Lista de espera fechada.' using errcode='22023'; end if;
   select * into w from pintart_private.portal_waitlist where id=(args->>'id')::uuid and client_id=cid for update;
   if w.id is null or w.status<>'Ofertada' or w.expires_at<=now() then raise exception 'Oferta indisponível ou expirada.' using errcode='22023'; end if;
   d:=coalesce(w.offer_date,w.desired_date);
   if (args ? 'offer_date' and (args->>'offer_date')::date is distinct from d) or (not(args ? 'offer_date') and d<>w.desired_date)
   then raise exception 'A data da oferta mudou. Atualize a lista antes de confirmar.' using errcode='22023';end if;
   q:=pintart_private.portal_quote_addons(p,cid,w.service_id,d,w.addons);
   w.desired_date:=d;
   choice:=coalesce(nullif(args->>'time',''),to_char(w.offer_time,'HH24:MI'));
   if choice is null or choice !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or not choice=any(case when cardinality(w.offer_times)>0 then w.offer_times else array[to_char(w.offer_time,'HH24:MI')] end) then raise exception 'Escolha um horário oferecido.' using errcode='22023';end if;
   if w.offered_by is not null then
     if not exists(select 1 from pintart_private.admins where user_id=w.offered_by) then raise exception 'Oferta precisa de nova avaliação.' using errcode='22023';end if;
     w.desired_time:=null;w.desired_times:='{}';w.period:='any';
     if not choice=any(pintart_private.manual_wait_candidates(p,w,(q->>'duration')::int)) then raise exception 'Este horário não está mais disponível. Solicite nova oferta.' using errcode='22023';end if;
   end if;
   w.offer_time:=choice::time;
   if (q->>'price')::numeric<>w.offer_price or (q->>'duration')::integer<>w.offer_duration
     or not coalesce(pintart_private.portal_slot_available(p,w.desired_date,w.offer_time,w.offer_duration),false)
     or exists(select 1 from pintart_private.portal_requests r where r.status='Solicitado' and r.appointment_date=w.desired_date
       and tsrange(r.appointment_date+r.start_time,r.appointment_date+r.start_time+r.duration_minutes*interval '1 minute','[)')
        && tsrange(w.desired_date+w.offer_time,w.desired_date+w.offer_time+w.offer_duration*interval '1 minute','[)'))
     then raise exception 'Vaga ou preço mudou. Atualize a lista de espera.' using errcode='22023'; end if;
   if coalesce(args->>'confirmed_price','') !~ '^[0-9]+([.][0-9]{1,2})?$' then raise exception 'Confirme o valor exibido na oferta.' using errcode='22023';end if;
   if (args->>'confirmed_price')::numeric is distinct from w.offer_price then raise exception 'O valor da oferta mudou. Atualize a lista antes de confirmar.' using errcode='22023';end if;
   -- Recheck price acknowledgment; this uses the normal customer gate for scheduled price changes.
   if pintart_private.portal_price_item(w.service_id,w.desired_date) is not null and not exists(
     select 1 from pintart_private.portal_acknowledgments ack where ack.client_id=cid and ack.kind='price'
       and ack.subject_id=pintart_private.portal_price_item(w.service_id,w.desired_date)->>'id'
       and ack.version=pintart_private.portal_price_item(w.service_id,w.desired_date)->>'version') then
     if args->>'price_ack' is distinct from (pintart_private.portal_price_item(w.service_id,w.desired_date)->>'version') then
       -- Explicit acceptance of the displayed exact price is required in the updated portal.
       if coalesce(args->>'confirmed_price','') !~ '^[0-9]+([.][0-9]{1,2})?$' or (args->>'confirmed_price')::numeric is distinct from w.offer_price then raise exception 'Confirme o valor exibido na oferta.' using errcode='22023';end if;
     end if;
     insert into pintart_private.portal_acknowledgments(client_id,kind,subject_id,version,content)
     values(cid,'price',pintart_private.portal_price_item(w.service_id,w.desired_date)->>'id',pintart_private.portal_price_item(w.service_id,w.desired_date)->>'version',pintart_private.portal_price_item(w.service_id,w.desired_date))
     on conflict(client_id,kind,subject_id,version) do nothing;
   end if;
   update pintart_private.portal_waitlist set offer_time=w.offer_time where id=w.id;
   base:=pintart_private.portal_dispatch('request',jsonb_build_object('service_id',w.service_id,'date',w.desired_date,'time',to_char(w.offer_time,'HH24:MI'),'price',w.offer_price,'duration',w.offer_duration,'addons',w.addons,'reminder_ack',w.reminder_text=coalesce(pintart_private.service_item(p,w.service_id)->>'addonReminder',''),'inspiration_id',case when pintart_private.portal_inspiration(w.service_id,w.inspiration_id,cid) is not null then w.inspiration_id else null end));
   update pintart_private.portal_waitlist set status='Aceita',request_id=(base->>'id')::uuid where id=w.id;
   return jsonb_build_object('status','Aceita','request_id',base->>'id','confirmed',coalesce((base->>'confirmed')::boolean,false),'awaiting_signal',coalesce((base->>'awaiting_signal')::boolean,false))||(base-array['id','status','confirmed','awaiting_signal']);
 end if;
 raise exception 'Operação inválida.' using errcode='22023';
end $function$;
CREATE OR REPLACE FUNCTION pintart_private.customer_repair_projection(p jsonb, a jsonb, chosen jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare old_lines jsonb:=coalesce(a->'addons','[]'); new_lines jsonb; canon jsonb; x jsonb; prev jsonb; old_price numeric; old_duration int; new_price numeric; new_duration int; total numeric; duration int; shared_count integer;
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
  IF prev IS NOT NULL AND pintart_private.addon_billing_mode(prev) IS DISTINCT FROM pintart_private.addon_billing_mode(x) THEN RAISE EXCEPTION 'O tipo de cobrança mudou. Peça ao estúdio para ajustar sem perder informações.' USING errcode='22023'; END IF;
  new_lines:=new_lines||jsonb_build_array(coalesce(prev,x));
 end loop;
 SELECT coalesce(sum(CASE WHEN coalesce((j->>'sharedNails')::boolean,pintart_private.addon_shared_nails(pintart_private.linked_addon(p,a->>'service',j->>'id')),false) AND pintart_private.addon_billing_mode(j)<>'block' THEN coalesce((j->>'nailsQty')::integer,pintart_private.addon_nail_count(j,(j->>'qty')::integer)) ELSE 0 END),0) INTO shared_count FROM jsonb_array_elements(new_lines) j;
 IF shared_count>10 THEN RAISE EXCEPTION 'Você já escolheu serviço para as 10 unhas. Qual quer substituir? Fale com o estúdio para alterar a decoração reservada.' USING errcode='22023'; END IF;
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
$function$;
CREATE OR REPLACE FUNCTION pintart_private.customer_repair_action(action text, args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
    when exists(select 1 from jsonb_array_elements(current_lines) j where not exists(select 1 from jsonb_array_elements(choices) opt where opt->>'id'=j->>'id' AND coalesce(opt->>'billing_mode','unit')=pintart_private.addon_billing_mode(j) AND (j->>'qty')::int <= CASE opt->>'billing_mode' WHEN 'pair' THEN (opt->>'max_qty')::int/2 WHEN 'block' THEN 1 ELSE (opt->>'max_qty')::int END)) then 'Algum reparo anterior não está mais disponível. Fale com o estúdio para ajustar sem perder informações.'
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
$function$;
REVOKE ALL ON FUNCTION pintart_private.addon_billing_mode(jsonb),pintart_private.addon_shared_nails(jsonb),pintart_private.addon_nail_count(jsonb,int),pintart_private.addon_max_bills(jsonb),pintart_private.assert_addon_billing(jsonb) FROM PUBLIC,anon,authenticated;
