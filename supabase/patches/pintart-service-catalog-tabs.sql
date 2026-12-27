-- Independent presentation settings only; no changes to the stored data or permissions.
DO $patch$
DECLARE definition text; anchor constant text:=$a$'album_categories',pintart_core.reconstruct_state()#>'{settings,inspirationAlbumTabs}',$a$;
BEGIN
 SELECT pg_get_functiondef('pintart_private.customer_workspace(text,text,jsonb)'::regprocedure) INTO STRICT definition;
 IF strpos(definition,'''service_catalog_categories''')>0 THEN RETURN; END IF;
 IF (length(definition)-length(replace(definition,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'A resposta do catálogo mudou; revise a migração.'; END IF;
 definition:=replace(definition,anchor,anchor||E'\n    ''service_catalog_categories'',pintart_core.reconstruct_state()#>''{settings,servicePhotoCatalogTabs}'',');
 EXECUTE definition;
END $patch$;
