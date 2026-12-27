-- Preserve the new extension payment rule when the studio renames or combines categories.
-- The existing new-extension name and maintenance interval checks remain authoritative.
-- No records are changed.
DO $patch$
DECLARE definition text;
 anchor constant text := $a$(lower(trim(sv.category))='alongamento' or coalesce((p#>'{settings,newExtensionDepositServiceIds}') ? sid,false)) and sv.maximum_days=0 and lower(trim(sv.name)) ~ '^alongamento([[:space:]]|$)'$a$;
 replacement constant text := $a$sv.maximum_days=0 and lower(trim(sv.name)) ~ '^alongamento([[:space:]]|$)'$a$;
BEGIN
 SELECT pg_get_functiondef('pintart_private.booking_payment_policy(jsonb,text,text)'::regprocedure) INTO STRICT definition;
 IF strpos(definition,anchor)=0 AND strpos(definition,replacement)>0 THEN RETURN; END IF;
 IF (length(definition)-length(replace(definition,anchor,'')))/length(anchor)<>1 THEN
  RAISE EXCEPTION 'A política de Pix mudou. Revise esta atualização.';
 END IF;
 EXECUTE replace(definition,anchor,replacement);
END $patch$;
