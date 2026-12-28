-- Run only in an empty homologation database, within a rollback transaction.
DO $test$
DECLARE r jsonb; test_id text:='directory-registration-test'; old_id text:='directory-registration-old-test';
BEGIN
 IF (SELECT version FROM public.pintart_state WHERE id=1)<>0 THEN RAISE EXCEPTION 'Test requires empty homologation'; END IF;
 INSERT INTO pintart_core.clients(id,name,email,cashback,no_show_count,consent)
 VALUES(test_id,'Cadastro fictício','directory-test@example.invalid',0,0,false),
       (old_id,'Cadastro antigo fictício','directory-old@example.invalid',0,0,false);
 -- A tracked creation just before local midnight is assigned to the correct month.
 INSERT INTO pintart_private.client_history_events(client_id,source,source_id,operation,occurred_at,after_data)
 VALUES (test_id,'clients',test_id,'insert','2020-02-01 02:30:00+00','{}'::jsonb),
        (old_id,'clients',old_id,'update','2020-01-01 00:00:00+00','{}'::jsonb);
 -- Earlier updates are NOT mistaken for a creation, even if a later insert exists.
 r:=pintart_private.client_registration_dates_rows();
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r) x WHERE x->>'client_id'=test_id AND x->>'registered_on'='2020-01-31')
 OR EXISTS(SELECT 1 FROM jsonb_array_elements(r) x WHERE x->>'client_id'=old_id)
 THEN RAISE EXCEPTION 'Registration date projection failed: %',r;END IF;
 IF has_function_privilege('anon','public.pintart_client_registration_dates()','EXECUTE')
 OR has_function_privilege('authenticated','pintart_private.client_registration_dates_rows()','EXECUTE')
 OR NOT has_function_privilege('authenticated','public.pintart_client_registration_dates()','EXECUTE')
 THEN RAISE EXCEPTION 'Registration dates permissions incorrect'; END IF;
 BEGIN
  PERFORM public.pintart_client_registration_dates();
  RAISE EXCEPTION 'Unauthenticated request unexpectedly accepted';
 EXCEPTION WHEN SQLSTATE '42501' THEN NULL; END;
END $test$;
