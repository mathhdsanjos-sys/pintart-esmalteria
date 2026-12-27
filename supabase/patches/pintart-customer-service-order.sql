-- Keep the catalogue's existing category order and use the administrator's
-- serviceDisplayOrder for principal procedures. Unranked services retain their
-- order in the shared snapshot, just like orderedServiceRows in the admin.
-- No records, visibility rules, album tabs, prices, or booking rules are changed.
DO $patch$
DECLARE
 definition text;
 anchor constant text := $old$order by pintart_private.portal_category_order(p,s.id),s.category,s.name)$old$;
 replacement constant text := $new$order by pintart_private.portal_category_order(p,s.id),s.category,
          coalesce((select min(ord) from jsonb_array_elements_text(case when jsonb_typeof(p#>'{settings,serviceDisplayOrder}')='array' then p#>'{settings,serviceDisplayOrder}' else '[]'::jsonb end) with ordinality as ranked(id,ord) where ranked.id=s.id),9223372036854775807::bigint),
          coalesce((select min(ord) from jsonb_array_elements(p->'services') with ordinality as listed(item,ord) where listed.item->>'id'=s.id),9223372036854775807::bigint),
          s.name,s.id)$new$;
BEGIN
 SELECT pg_get_functiondef('pintart_private.portal_dispatch(text,jsonb)'::regprocedure) INTO STRICT definition;
 IF strpos(definition,replacement)>0 THEN RETURN; END IF;
 IF (length(definition)-length(replace(definition,anchor,'')))/length(anchor)<>1 THEN
  RAISE EXCEPTION 'A ordenação do catálogo mudou; revise a atualização.';
 END IF;
 EXECUTE replace(definition,anchor,replacement);
END $patch$;
