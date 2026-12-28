begin;
-- Old birth-date and passkey gateways are no longer allowed to issue sessions.
-- The new service-only password RPC invokes the old signup workflow as its owner.
revoke execute on function public.pintart_first_access(jsonb) from service_role;
do $$ begin
 if to_regprocedure('public.pintart_passkey_edge(text,jsonb)') is not null then
  execute 'revoke execute on function public.pintart_passkey_edge(text,jsonb) from service_role';
 end if;
end $$;
commit;
