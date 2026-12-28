-- Draft: keep persisted maximums in nail counts and billable quantities in reservations.
-- Infer the shared decoration limit automatically, without changing stored rows or snapshots.
CREATE OR REPLACE FUNCTION pintart_private.addon_normalized_name(a jsonb)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$
 SELECT translate(lower(coalesce(a->>'name','')),'áàâãäéèêëíìîïóòôõöúùûüç','aaaaaeeeeiiiiooooouuuuc')
$$;
CREATE OR REPLACE FUNCTION pintart_private.addon_shared_nails(a jsonb)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$
 SELECT CASE
 WHEN a IS NULL OR pintart_private.addon_billing_mode(a)='block' THEN false
 WHEN a->>'applicationKind'='repair' THEN false
 WHEN a->>'applicationKind'='decoration' THEN true
 WHEN pintart_private.addon_normalized_name(a) ~ '\m(reposi\w*|repar\w*|quebrad\w*|cantos?|cantinhos?|descolad\w*|roid\w*)\M' THEN false
 ELSE coalesce(a->>'billingMode' IS NOT NULL OR pintart_private.addon_normalized_name(a) ~ '(decor|francesinha|nail art)' OR a->'sharedNails'='true'::jsonb,false) END
$$;
CREATE OR REPLACE FUNCTION pintart_private.addon_max_bills(a jsonb)
RETURNS int LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$
 SELECT CASE pintart_private.addon_billing_mode(a) WHEN 'block' THEN 1
 WHEN 'pair' THEN least(10,coalesce((a->>'addonMax')::int,1))/2
 ELSE least(CASE WHEN pintart_private.addon_shared_nails(a) OR (pintart_private.addon_normalized_name(a) ~ '\mreposi\w*' AND pintart_private.addon_normalized_name(a) !~ '\m(cantos?|cantinhos?)\M') THEN 10 ELSE 20 END,coalesce((a->>'addonMax')::int,1)) END
$$;
-- Old unflagged unit configurations may have up to 20 stored. Do not rewrite or
-- invalidate those records; the effective booking cap above still enforces 10.
CREATE OR REPLACE FUNCTION pintart_private.assert_addon_billing(a jsonb)
RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path TO '' AS $$
DECLARE m text:=pintart_private.addon_billing_mode(a); lim numeric:=coalesce((a->>'addonMax')::numeric,1);
BEGIN
 IF (a ? 'billingMode' AND (jsonb_typeof(a->'billingMode') IS DISTINCT FROM 'string' OR m NOT IN ('unit','pair','block')))
 OR (a ? 'sharedNails' AND jsonb_typeof(a->'sharedNails') IS DISTINCT FROM 'boolean')
 OR lim NOT BETWEEN 1 AND 20 OR lim<>trunc(lim)
 OR (m='pair' AND (lim NOT BETWEEN 2 AND 10 OR mod(lim,2)<>0))
 OR (a->'sharedNails'='true'::jsonb AND pintart_private.addon_shared_nails(a) AND lim>10)
 OR (m='block' AND (lim<>1 OR a->'sharedNails'='true'::jsonb))
 THEN RAISE EXCEPTION 'Tipo de cobrança ou limite de adicional inválido.' USING errcode='23514'; END IF;
END $$;
CREATE OR REPLACE FUNCTION pintart_private.validate_release_config(p jsonb, prior jsonb)
 RETURNS void
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE s jsonb; base_a jsonb; effective_a jsonb; previous_a jsonb; previous_primary jsonb; c jsonb; g jsonb; old_g jsonb; l jsonb; a jsonb; k text; x jsonb; total int;
BEGIN
 FOR c IN SELECT value FROM jsonb_array_elements(p->'clients') WHERE value ? 'cancelNoticeHours' LOOP
 IF jsonb_typeof(c->'cancelNoticeHours')<>'number' OR (c->>'cancelNoticeHours')::numeric NOT BETWEEN 0 AND 8760 OR (c->>'cancelNoticeHours')::numeric<>trunc((c->>'cancelNoticeHours')::numeric) THEN RAISE EXCEPTION 'Prazo de cancelamento inválido.' USING errcode='23514'; END IF;
 END LOOP;
 FOR s IN SELECT value FROM jsonb_array_elements(p->'services') WHERE value->'addonOnly'='true'::jsonb LOOP
 PERFORM pintart_private.assert_addon_billing(s);
 previous_a:=CASE WHEN prior IS NULL THEN NULL ELSE pintart_private.service_item(prior,s->>'id') END;
 IF pintart_private.addon_billing_mode(s)='unit' AND coalesce((s->>'addonMax')::int,1)>pintart_private.addon_max_bills(s)
 AND (previous_a IS NULL OR (s->'addonMax',s->'billingMode',s->'name',s->'applicationKind') IS DISTINCT FROM (previous_a->'addonMax',previous_a->'billingMode',previous_a->'name',previous_a->'applicationKind'))
 THEN RAISE EXCEPTION 'Quantidade máxima do adicional excedida.' USING errcode='23514'; END IF;
 END LOOP;
 FOR s IN SELECT value FROM jsonb_array_elements(p->'services') WHERE value ? 'addonRates' LOOP
 IF jsonb_typeof(s->'addonRates')<>'object' THEN RAISE EXCEPTION 'Configuração de adicionais inválida.' USING errcode='23514'; END IF;
 FOR k,a IN SELECT key,value FROM jsonb_each(s->'addonRates') LOOP
 IF jsonb_typeof(a)<>'object' OR length(coalesce(a->>'name','')) NOT BETWEEN 1 AND 150 OR jsonb_typeof(a->'price') IS DISTINCT FROM 'number' OR (a->>'price')::numeric<0 OR jsonb_typeof(a->'duration') IS DISTINCT FROM 'number' OR (a->>'duration')::numeric NOT BETWEEN 1 AND 1440 OR (a->>'duration')::numeric<>trunc((a->>'duration')::numeric) OR jsonb_typeof(a->'addonMax') IS DISTINCT FROM 'number' OR (a->>'addonMax')::numeric NOT BETWEEN 1 AND 20 OR (a->>'addonMax')::numeric<>trunc((a->>'addonMax')::numeric) OR coalesce(a->>'applicationKind','') NOT IN ('repair','decoration') OR jsonb_typeof(a->'active') IS DISTINCT FROM 'boolean' OR length(coalesce(a->>'rule',''))>500 THEN RAISE EXCEPTION 'Adicional individual inválido.' USING errcode='23514'; END IF;
 base_a:=pintart_private.service_item(p,k);
 IF base_a IS NOT NULL THEN
 effective_a:=base_a||jsonb_build_object('addonMax',a->'addonMax','name',a->'name','applicationKind',a->'applicationKind');
 PERFORM pintart_private.assert_addon_billing(effective_a);
 previous_primary:=CASE WHEN prior IS NULL THEN NULL ELSE pintart_private.service_item(prior,s->>'id') END;
 previous_a:=previous_primary#>array['addonRates',k];
 IF pintart_private.addon_billing_mode(effective_a)='unit' AND (effective_a->>'addonMax')::int>pintart_private.addon_max_bills(effective_a)
 AND (previous_a IS NULL OR (a->'addonMax',a->'name',a->'applicationKind') IS DISTINCT FROM (previous_a->'addonMax',previous_a->'name',previous_a->'applicationKind'))
 THEN RAISE EXCEPTION 'Quantidade máxima do adicional vinculado excedida.' USING errcode='23514'; END IF;
 END IF;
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
 SELECT coalesce(sum(CASE WHEN NOT pintart_private.customer_repair_line(p,j) AND coalesce((j->>'sharedNails')::boolean,pintart_private.addon_shared_nails(pintart_private.linked_addon(p,a->>'service',j->>'id')),false) AND pintart_private.addon_billing_mode(j)<>'block' THEN coalesce((j->>'nailsQty')::integer,pintart_private.addon_nail_count(j,(j->>'qty')::integer)) ELSE 0 END),0) INTO shared_count FROM jsonb_array_elements(new_lines) j;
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

REVOKE ALL ON FUNCTION pintart_private.addon_normalized_name(jsonb) FROM PUBLIC,anon,authenticated;
