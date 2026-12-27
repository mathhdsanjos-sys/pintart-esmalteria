-- Expose only the independent album presentation configuration and photo tab IDs.
-- Existing service categories, service links, and booking/financial data remain unchanged.
DO $patch$
DECLARE definition text; section_anchor constant text:=$a$elsif action='inspirations' then
  return jsonb_build_object($a$;
 photo_anchor constant text:=$a$'category',left(attributes->>'cat',60),'service_id'$a$;
BEGIN
 SELECT pg_get_functiondef('pintart_private.customer_workspace(text,text,jsonb)'::regprocedure) INTO STRICT definition;
 IF strpos(definition,'''album_categories''')>0 THEN RETURN; END IF;
 IF (length(definition)-length(replace(definition,section_anchor,'')))/length(section_anchor)<>1 OR (length(definition)-length(replace(definition,photo_anchor,'')))/length(photo_anchor)<>1 THEN RAISE EXCEPTION 'O catálogo de inspirações mudou. Revise a migração.'; END IF;
 definition:=replace(definition,section_anchor,section_anchor||E'\n    ''album_categories'',pintart_core.reconstruct_state()#>''{settings,inspirationAlbumTabs}'',');
 definition:=replace(definition,photo_anchor,$a$'category',left(attributes->>'cat',60),'album_tab_ids',case when jsonb_typeof(attributes->'albumTabIds')='array' then attributes->'albumTabIds' else null end,'service_id'$a$);
 EXECUTE definition;
END $patch$;
