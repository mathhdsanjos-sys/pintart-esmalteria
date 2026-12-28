-- Public endpoints keep their existing API and caller privileges, but no longer
-- elevate privileges. SQL-standard bodies bind the private function by OID at
-- definition time; anon does not need USAGE on pintart_private. The existing
-- private handlers validate the admin AAL2, opaque customer session or
-- revocation capability and alone perform the permitted operation.
create or replace function public.pintart_push_admin(action text,args jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path=''
return pintart_private.push_admin(action,args);
create or replace function public.pintart_push_customer(token text,action text,args jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path=''
return pintart_private.push_customer(token,action,args);
create or replace function public.pintart_push_revoke(device_token text)
returns boolean language sql security invoker set search_path=''
return pintart_private.push_revoke(device_token);
revoke all on function public.pintart_push_admin(text,jsonb),public.pintart_push_customer(text,text,jsonb),public.pintart_push_revoke(text) from public,anon,authenticated;
grant execute on function public.pintart_push_admin(text,jsonb) to authenticated;
grant execute on function public.pintart_push_customer(text,text,jsonb),public.pintart_push_revoke(text) to anon,authenticated;

-- The passkey store intentionally has no direct client access. Keep existing
-- table revocations and make default-deny explicit, including defense in depth
-- if a table grant is accidentally introduced in the future. Only existing
-- trusted owner-owned functions perform validated operations.
create policy passkey_credentials_deny_direct_access
on pintart_private.passkey_credentials as restrictive for all to public
using (false) with check (false);
create policy passkey_challenges_deny_direct_access
on pintart_private.passkey_challenges as restrictive for all to public
using (false) with check (false);
