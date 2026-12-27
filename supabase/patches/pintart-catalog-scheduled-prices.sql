-- Public catalogue exposes only future effective dates and prices of compatible services.
-- Keep the server booking quote and preview on the same revision precedence.
CREATE OR REPLACE FUNCTION pintart_private.booking_addon_lines(p jsonb, sid text, d date, chosen jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare item jsonb; a jsonb; s jsonb:=pintart_private.service_item(p,sid); lines jsonb:='[]'::jsonb; q integer; unit_price numeric; unit_duration integer;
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
    or q>coalesce((a->>'addonMax')::int,1)
    or exists(select 1 from jsonb_array_elements(lines) z where z->>'id'=a->>'id') then
    raise exception 'Adicional incompatível, indisponível ou quantidade excedida.' using errcode='22023';
  end if;
  select (r->>'price')::numeric into unit_price from jsonb_array_elements(p->'revisions') r where r->>'service'=a->>'id' and (r->>'date')::date<=d order by r->>'date' desc limit 1;
  unit_price:=round(coalesce(unit_price,(a->>'price')::numeric),2);unit_duration:=(a->>'duration')::int;
  lines:=lines||jsonb_build_array(jsonb_build_object('id',a->>'id','name',a->>'name','qty',q,'unitPrice',unit_price,'unitDuration',unit_duration,'recipe',coalesce(a->>'recipe',''),'kit',coalesce(a->>'kit','')));
 end loop;
 return coalesce((select jsonb_agg(x order by x->>'id') from jsonb_array_elements(lines) x),'[]'::jsonb);
end $function$
;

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
 'duration',(a->>'duration')::int,'max_qty',coalesce((a->>'addonMax')::int,1),'application_kind',a->>'applicationKind','rule',a->>'rule') order by a->>'name')
 from jsonb_array_elements_text(coalesce(s->'allowedAddons','[]'::jsonb)) aid cross join lateral pintart_private.linked_addon(p,sid,aid) a WHERE a is not null),'[]'::jsonb))
 FROM pintart_private.service_item(p,sid) s
$function$
;
REVOKE ALL ON FUNCTION pintart_private.booking_addon_lines(jsonb,text,date,jsonb) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION pintart_private.catalog_addon_config(jsonb,text,date) FROM PUBLIC,anon,authenticated;
DO $test$
DECLARE p jsonb:='{"services":[{"id":"p","name":"Manutencao","active":true,"price":65,"duration":60,"allowedAddons":["a"],"addonRates":{"a":{"name":"Decoracao","price":5,"duration":10,"addonMax":2,"active":true,"applicationKind":"decoration"}}},{"id":"a","name":"Decoracao","active":true,"addonOnly":true,"price":8,"duration":10,"addonMax":2}],"revisions":[{"service":"p","date":"2027-03-01","price":115},{"service":"a","date":"2027-03-01","price":12}]}'::jsonb;
BEGIN
 IF (pintart_private.catalog_addon_config(p,'p','2027-02-28')#>>'{price_revisions,0,price}')::numeric IS DISTINCT FROM 115::numeric
 OR (pintart_private.catalog_addon_config(p,'p','2027-02-28')#>>'{addons,0,price}')::numeric IS DISTINCT FROM 5::numeric
 OR (pintart_private.catalog_addon_config(p,'p','2027-02-28')#>>'{addons,0,price_revisions,0,price}')::numeric IS DISTINCT FROM 12::numeric
 OR (pintart_private.catalog_addon_config(p,'p','2027-03-01')#>>'{addons,0,price}')::numeric IS DISTINCT FROM 12::numeric
 OR (pintart_private.booking_addon_lines(p,'p','2027-02-28','[{"id":"a","qty":2}]')#>>'{0,unitPrice}')::numeric IS DISTINCT FROM 5::numeric
 OR (pintart_private.booking_addon_lines(p,'p','2027-03-01','[{"id":"a","qty":2}]')#>>'{0,unitPrice}')::numeric IS DISTINCT FROM 12::numeric
 THEN RAISE EXCEPTION 'Divergência entre catálogo e reserva em reajuste programado'; END IF;
END $test$;

