-- Read-only registration dates: use only an actual first client creation event.
-- No historical dates are invented and no customer rows are changed.
CREATE OR REPLACE FUNCTION pintart_private.client_registration_dates_rows()
RETURNS jsonb LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'client_id', h.client_id,
   'registered_on', (h.occurred_at AT TIME ZONE 'America/Sao_Paulo')::date
 ) ORDER BY h.client_id),'[]'::jsonb)
 FROM (
   SELECT DISTINCT ON (e.client_id) e.client_id,e.operation,e.occurred_at
   FROM pintart_private.client_history_events e
   JOIN pintart_core.clients c ON c.id=e.client_id
   WHERE e.source='clients' AND e.source_id=e.client_id
   ORDER BY e.client_id,e.occurred_at,e.id
 ) h
 WHERE h.operation='insert'
$$;
REVOKE ALL ON FUNCTION pintart_private.client_registration_dates_rows() FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION pintart_private.admin_client_registration_dates()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF auth.uid() IS NULL OR NOT pintart_private.is_admin() OR auth.jwt()->>'aal' IS DISTINCT FROM 'aal2' THEN
   RAISE EXCEPTION 'Acesso administrativo com segundo fator obrigatório.' USING errcode='42501';
 END IF;
 RETURN pintart_private.client_registration_dates_rows();
END $$;
REVOKE ALL ON FUNCTION pintart_private.admin_client_registration_dates() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION pintart_private.admin_client_registration_dates() TO authenticated;

CREATE OR REPLACE FUNCTION public.pintart_client_registration_dates()
RETURNS jsonb LANGUAGE sql STABLE SET search_path TO '' AS $$
 SELECT pintart_private.admin_client_registration_dates()
$$;
REVOKE ALL ON FUNCTION public.pintart_client_registration_dates() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.pintart_client_registration_dates() TO authenticated;
