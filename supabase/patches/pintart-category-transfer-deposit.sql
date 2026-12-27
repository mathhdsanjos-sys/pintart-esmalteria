-- A new-extension deposit must survive an administrative category transfer.
-- The previously eligible services are recorded by ID, not by name/category alone.
-- No data migration or update is performed.
DO $patch$
DECLARE definition text;
 anchor constant text := $a$lower(trim(sv.category))='alongamento' and sv.maximum_days=0$a$;
 replacement constant text := $a$(lower(trim(sv.category))='alongamento' or coalesce((p#>'{settings,newExtensionDepositServiceIds}') ? sid,false)) and sv.maximum_days=0$a$;
BEGIN
 SELECT pg_get_functiondef('pintart_private.booking_payment_policy(jsonb,text,text)'::regprocedure) INTO STRICT definition;
 IF strpos(definition,'newExtensionDepositServiceIds')>0 THEN RETURN; END IF;
 IF (length(definition)-length(replace(definition,anchor,'')))/length(anchor)<>1 THEN
  RAISE EXCEPTION 'A política de Pix mudou. Revise esta atualização.';
 END IF;
 EXECUTE replace(definition,anchor,replacement);
END $patch$;
