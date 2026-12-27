-- PostgREST roles deliberately have no USAGE on pintart_private.
-- The existing inner entrypoints validate the studio JWT, portal session,
-- device capability, or worker JWT and one-time scheduling challenge.
-- Keep the private schema inaccessible; only delegate via these named wrappers.
ALTER FUNCTION public.pintart_push_admin(text,jsonb) SECURITY DEFINER;
ALTER FUNCTION public.pintart_push_customer(text,text,jsonb) SECURITY DEFINER;
ALTER FUNCTION public.pintart_push_revoke(text) SECURITY DEFINER;
ALTER FUNCTION public.pintart_push_transport(text,jsonb) SECURITY DEFINER;
ALTER FUNCTION public.pintart_push_vapid_key(text,jsonb) SECURITY DEFINER;
REVOKE ALL ON FUNCTION public.pintart_push_admin(text,jsonb),public.pintart_push_customer(text,text,jsonb),public.pintart_push_revoke(text),public.pintart_push_transport(text,jsonb),public.pintart_push_vapid_key(text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.pintart_push_admin(text,jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.pintart_push_customer(text,text,jsonb),public.pintart_push_revoke(text) TO anon,authenticated;
GRANT EXECUTE ON FUNCTION public.pintart_push_transport(text,jsonb),public.pintart_push_vapid_key(text,jsonb) TO service_role;
