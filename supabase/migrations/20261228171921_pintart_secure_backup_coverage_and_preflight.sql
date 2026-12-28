-- Protect existing customer access; expand the dedicated encrypted backup reader only.
-- Recovery preserves password hashes and passkey public credentials, not transient reset codes or challenges.
DO $backup$
DECLARE t text;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='pintart_backup_reader') THEN
  RAISE NOTICE 'Dedicated backup role absent; production-specific coverage not configured here.';
  RETURN;
 END IF;
 FOREACH t IN ARRAY ARRAY['customer_passwords','form_categories','form_first_booking_setting','publication_log','publication_reads','publication_recipients','passkey_credentials'] LOOP
   EXECUTE format('GRANT SELECT ON TABLE pintart_private.%I TO pintart_backup_reader',t);
   EXECUTE format('CREATE POLICY pintart_backup_read ON pintart_private.%I FOR SELECT TO pintart_backup_reader USING (true)',t);
 END LOOP;
 -- Existing restrictive deny policy remains in force for every other role and for all writes.
 ALTER POLICY passkey_credentials_deny_direct_access ON pintart_private.passkey_credentials
  USING (current_user = 'pintart_backup_reader'::name) WITH CHECK (false);
 GRANT SELECT ON TABLE pintart_private.customer_password_codes,pintart_private.passkey_challenges TO pintart_backup_reader;
 CREATE POLICY pintart_backup_ephemeral_deny ON pintart_private.customer_password_codes AS RESTRICTIVE FOR SELECT TO pintart_backup_reader USING (false);
 CREATE POLICY pintart_backup_ephemeral_deny ON pintart_private.passkey_challenges AS RESTRICTIVE FOR SELECT TO pintart_backup_reader USING (false);
 -- Counts and catalog grants only; no personal fields, no application writes.
 EXECUTE $view$CREATE OR REPLACE VIEW pintart_backup.coverage WITH (security_invoker=true) AS
 WITH app AS MATERIALIZED (
  SELECT n.nspname,c.relname,c.oid,c.relkind,c.relrowsecurity,
   (n.nspname='pintart_private' AND c.relname IN ('customer_password_codes','passkey_challenges')) AS ephemeral
  FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
  WHERE n.nspname IN ('public','pintart_core','pintart_private') AND c.relkind IN ('r','p','S')
 ), role_id AS (SELECT oid FROM pg_catalog.pg_roles WHERE rolname='pintart_backup_reader'),
 checks AS (
  SELECT a.*,
   CASE WHEN a.relkind IN ('r','p') THEN
    pg_catalog.has_table_privilege('pintart_backup_reader',a.oid,'SELECT') AND
    (CASE WHEN a.ephemeral THEN a.relrowsecurity AND EXISTS (
     SELECT 1 FROM pg_catalog.pg_policy p WHERE p.polrelid=a.oid AND NOT p.polpermissive AND p.polcmd='r' AND (SELECT oid FROM role_id)=ANY(p.polroles) AND pg_catalog.pg_get_expr(p.polqual,p.polrelid)='false')
     WHEN NOT a.relrowsecurity THEN true
     ELSE EXISTS (
     SELECT 1 FROM pg_catalog.pg_policy p WHERE p.polrelid=a.oid AND p.polpermissive AND p.polcmd IN ('r','*') AND (SELECT oid FROM role_id)=ANY(p.polroles) AND pg_catalog.pg_get_expr(p.polqual,p.polrelid)='true')
     AND NOT EXISTS (
     SELECT 1 FROM pg_catalog.pg_policy p WHERE p.polrelid=a.oid AND NOT p.polpermissive AND p.polcmd IN ('r','*') AND (0=ANY(p.polroles) OR (SELECT oid FROM role_id)=ANY(p.polroles))
     AND NOT (a.nspname='pintart_private' AND a.relname='passkey_credentials' AND p.polname='passkey_credentials_deny_direct_access' AND pg_catalog.pg_get_expr(p.polqual,p.polrelid)='(CURRENT_USER = ''pintart_backup_reader''::name)'))
     END)
    WHEN a.relkind='S' THEN pg_catalog.has_sequence_privilege('pintart_backup_reader',a.oid,'SELECT')
    ELSE false END AS covered,
    CASE WHEN a.relkind IN ('r','p') THEN
     pg_catalog.has_table_privilege('pintart_backup_reader',a.oid,'INSERT') OR pg_catalog.has_table_privilege('pintart_backup_reader',a.oid,'UPDATE') OR pg_catalog.has_table_privilege('pintart_backup_reader',a.oid,'DELETE') OR pg_catalog.has_table_privilege('pintart_backup_reader',a.oid,'TRUNCATE') OR pg_catalog.has_table_privilege('pintart_backup_reader',a.oid,'TRIGGER')
     WHEN a.relkind='S' THEN pg_catalog.has_sequence_privilege('pintart_backup_reader',a.oid,'UPDATE') OR pg_catalog.has_sequence_privilege('pintart_backup_reader',a.oid,'USAGE') ELSE false END AS can_write
  FROM app a
 )
 SELECT count(*) FILTER (WHERE relkind IN ('r','p'))::integer AS table_count,
  count(*) FILTER (WHERE relkind IN ('r','p') AND NOT ephemeral AND covered)::integer AS durable_covered,
  count(*) FILTER (WHERE relkind IN ('r','p') AND ephemeral AND covered)::integer AS ephemeral_schema_only,
  count(*) FILTER (WHERE NOT covered)::integer AS missing_count,
  count(*) FILTER (WHERE can_write)::integer AS write_count,
  coalesce(array_agg(nspname||'.'||relname ORDER BY nspname,relname) FILTER (WHERE NOT covered),'{}'::text[]) AS missing_objects
 FROM checks$view$;
 REVOKE ALL ON pintart_backup.coverage FROM PUBLIC,anon,authenticated;
 GRANT SELECT ON pintart_backup.coverage TO pintart_backup_reader;
END $backup$;
