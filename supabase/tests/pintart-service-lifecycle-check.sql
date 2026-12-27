-- Run after the authorized patch, read-only. No customer record changes.
select
  strpos(pg_get_functiondef('pintart_private.validate_payload(jsonb,jsonb)'::regprocedure),
    'perform pintart_private.validate_service_lifecycle(p,prior);')>0 as lifecycle_validator_installed,
  not has_function_privilege('anon','pintart_private.validate_service_lifecycle(jsonb,jsonb)','EXECUTE') as not_public_anon,
  not has_function_privilege('authenticated','pintart_private.validate_service_lifecycle(jsonb,jsonb)','EXECUTE') as not_public_authenticated,
  strpos(pg_get_functiondef('pintart_private.validate_release_config(jsonb,jsonb)'::regprocedure),'prior_link=l')>0 as preserves_unchanged_inspirations;
