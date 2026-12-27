-- Small authenticated, read-only ordering probe. Existing data and save logic
-- stay unchanged; a complete snapshot is loaded only when order differs.
DO $patch$
DECLARE
 definition text;
 anchor constant text := $old$ if action in ('finance_list','finance_report','finance_close','finance_reopen') then$old$;
 replacement constant text := $new$ if action='order_version' then
   if (select auth.jwt()->>'aal') is distinct from 'aal2' then raise exception 'Segundo fator obrigatório.' using errcode='42501';end if;
   select payload,version into strict p,v from public.pintart_state where id=1;
   return jsonb_build_object('version',v,'payload',jsonb_build_object('settings',jsonb_build_object(
     'serviceDisplayOrder',coalesce(p#>'{settings,serviceDisplayOrder}','[]'::jsonb),
     'portalCategoryConfig',coalesce(p#>'{settings,portalCategoryConfig}','[]'::jsonb)
   )));
 end if;
 if action in ('finance_list','finance_report','finance_close','finance_reopen') then$new$;
BEGIN
 SELECT pg_get_functiondef('pintart_private.admin_state_dispatch(text,jsonb)'::regprocedure) INTO STRICT definition;
 IF strpos(definition,replacement)>0 THEN RETURN; END IF;
 IF (length(definition)-length(replace(definition,anchor,'')))/length(anchor)<>1 THEN
  RAISE EXCEPTION 'A função administrativa mudou; revise a atualização.'; 
 END IF;
 EXECUTE replace(definition,anchor,replacement);
END $patch$;
