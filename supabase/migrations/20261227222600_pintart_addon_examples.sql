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
 'duration',(a->>'duration')::int,'max_qty',coalesce((a->>'addonMax')::int,1),'application_kind',a->>'applicationKind','rule',a->>'rule',
 'photos',coalesce((select jsonb_agg(f.item order by f.ordinal) from
 (select jsonb_build_object('id',g.row_id,'title',left(g.attributes->>'name',150),'image',left(g.attributes->>'image',2000)) item,g.ordinal
 from pintart_core.flex_records g where g.collection='gallery' and g.attributes->>'serviceId'=a->>'id'
 and coalesce(g.attributes->>'galleryRole','')<>'inspiration' and g.attributes->'active'='true'::jsonb
 and g.attributes->>'image'~'^https://[^[:space:]]+$' order by g.ordinal limit 12) f),'[]'::jsonb)) order by a->>'name')
 from jsonb_array_elements_text(coalesce(s->'allowedAddons','[]'::jsonb)) aid cross join lateral pintart_private.linked_addon(p,sid,aid) a WHERE a is not null),'[]'::jsonb))
 FROM pintart_private.service_item(p,sid) s
$function$
;
