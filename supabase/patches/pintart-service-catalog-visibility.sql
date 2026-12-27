-- Only expose the independent service catalogue presentation setting.
-- No booking, album, service, photo or financial data is modified.
DO $patch$
DECLARE definition text;
 anchor constant text := $a$'album_categories',pintart_core.reconstruct_state()#>'{settings,inspirationAlbumTabs}',$a$;
BEGIN
 SELECT pg_get_functiondef('pintart_private.customer_workspace(text,text,jsonb)'::regprocedure) INTO STRICT definition;
 IF strpos(definition,'''hidden_catalog_categories''')>0 THEN RETURN; END IF;
 IF (length(definition)-length(replace(definition,anchor,'')))/length(anchor)<>1 THEN
   RAISE EXCEPTION 'A função do catálogo mudou. Revise a atualização.';
 END IF;
 definition:=replace(definition,anchor,anchor||E'\n    ''hidden_catalog_categories'',case when jsonb_typeof(pintart_core.reconstruct_state()#>''{settings,hiddenServicePhotoCategories}'')=''array'' then pintart_core.reconstruct_state()#>''{settings,hiddenServicePhotoCategories}'' else null end,');
 EXECUTE definition;
END $patch$;
