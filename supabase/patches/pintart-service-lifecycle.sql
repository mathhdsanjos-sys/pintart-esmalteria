-- Staged only: apply under the existing release procedure after approval.
-- No table deletion, data migration or new public endpoint.
begin;
create or replace function pintart_private.validate_service_lifecycle(p jsonb, prior jsonb)
returns void
language plpgsql
stable
set search_path to ''
as $$
declare
  old_s jsonb;
  new_s jsonb;
  a jsonb;
  old_a jsonb;
  sid text;
  new_deleted boolean;
  archiving boolean;
begin
  if prior is null then return; end if;

  -- Keep original service IDs so old appointment/price/financial foreign
  -- keys and historical labels can never be lost via the catalogue.
  for old_s in select value from jsonb_array_elements(coalesce(prior->'services','[]')) loop
    sid:=old_s->>'id';
    select value into new_s from jsonb_array_elements(p->'services') where value->>'id'=sid;
    if new_s is null then
      raise exception 'Exclua pelo catálogo, sem remover o registro histórico do procedimento.' using errcode='23514';
    end if;
    if nullif(old_s->>'deletedAt','') is not null then
      if new_s->>'deletedAt' is distinct from old_s->>'deletedAt' or new_s->'active' is distinct from 'false'::jsonb
        or nullif(new_s->>'archivedAt','') is null then
        raise exception 'Cadastro excluído não pode ser restaurado.' using errcode='23514';
      end if;
      continue;
    end if;
    new_deleted:=nullif(new_s->>'deletedAt','') is not null;
    archiving:=nullif(old_s->>'archivedAt','') is null and nullif(new_s->>'archivedAt','') is not null;
    if not (new_deleted or archiving) then continue; end if;
    if not coalesce(pintart_private.is_admin() and auth.jwt()->>'aal'='aal2',false) then
      raise exception 'Acesso administrativo com segundo fator obrigatório.' using errcode='42501';
    end if;
    if new_s->'active' is distinct from 'false'::jsonb or nullif(new_s->>'archivedAt','') is null then
      raise exception 'Cadastro arquivado ou excluído não pode ficar ativo.' using errcode='23514';
    end if;
    if new_deleted and exists (
      select 1 from jsonb_array_elements(coalesce(prior->'appointments','[]')||coalesce(p->'appointments','[]')) x
      where x->>'status' not in ('Concluído','Cancelado','No show','Falta')
        and (x->>'service'=sid or exists(select 1 from jsonb_array_elements(coalesce(x->'addons','[]')) ad where ad->>'id'=sid))
    ) then
      raise exception 'Existem atendimentos em aberto. Arquive o procedimento e aguarde a conclusão ou cancelamento antes de excluir.' using errcode='23514';
    end if;
    -- The state-write RPC already holds the same state_head lock used by
    -- portal reservations. Check real requests, not just the limited UI list.
    if exists(select 1 from pintart_private.portal_requests r
      where r.status='Solicitado' and (r.payment_expires_at is null or r.payment_expires_at>now())
        and (r.service_id=sid or exists(select 1 from jsonb_array_elements(coalesce(r.addons,'[]')) ad where ad->>'id'=sid)))
      or exists(select 1 from pintart_private.portal_waitlist w
      where w.status='Ofertada' and w.expires_at>now()
        and (w.service_id=sid or exists(select 1 from jsonb_array_elements(coalesce(w.addons,'[]')) ad where ad->>'id'=sid))) then
      raise exception 'Há solicitações de reserva ou horários oferecidos relacionados ao serviço. Trate-os antes de arquivar ou excluir.' using errcode='23514';
    end if;
  end loop;

  -- A changed or new procedure cannot bypass the active catalogue by sending
  -- JSON directly. An existing appointment can remain and be completed.
  for a in select value from jsonb_array_elements(p->'appointments') loop
    select value into old_a from jsonb_array_elements(coalesce(prior->'appointments','[]')) where value->>'id'=a->>'id';
    if old_a is not null and old_a->>'service'=a->>'service' then continue; end if;
    if exists(select 1 from jsonb_array_elements(p->'services') s where s->>'id'=a->>'service'
      and (s->'active' is distinct from 'true'::jsonb or nullif(s->>'archivedAt','') is not null or nullif(s->>'deletedAt','') is not null)) then
      raise exception 'Procedimento arquivado ou excluído não está disponível para um novo atendimento.' using errcode='23514';
    end if;
  end loop;
end;
$$;
revoke all on function pintart_private.validate_service_lifecycle(jsonb,jsonb) from public,anon,authenticated;

-- Keep the existing, audited payload validator intact except for the new call.
-- Abort on an unexpected live definition rather than overwriting unrelated changes.
do $patch$
declare d text; anchor constant text:='perform pintart_private.validate_attendance_payload(p);';
begin
  select pg_get_functiondef('pintart_private.validate_payload(jsonb,jsonb)'::regprocedure) into strict d;
  if strpos(d,'perform pintart_private.validate_service_lifecycle(p,prior);')=0 then
    if (length(d)-length(replace(d,anchor,'')))/length(anchor)<>1 then
      raise exception 'Validator changed; review service lifecycle patch before applying.';
    end if;
    execute replace(d,anchor,anchor||E'\n  perform pintart_private.validate_service_lifecycle(p,prior);');
  end if;
end $patch$;

-- Existing gallery compositions may be unavailable temporarily. Preserve
-- exact old links while continuing to validate new or modified combinations.
do $patch$
declare d text; anchor constant text:='FOR l IN SELECT value FROM jsonb_array_elements(g->''inspirationLinks'') LOOP';
  extra constant text:='IF old_g IS NOT NULL AND EXISTS(SELECT 1 FROM jsonb_array_elements(pintart_private.inspiration_links(old_g)) prior_link WHERE prior_link=l) THEN CONTINUE;END IF;';
begin
  select pg_get_functiondef('pintart_private.validate_release_config(jsonb,jsonb)'::regprocedure) into strict d;
  if strpos(d,extra)=0 then
    if (length(d)-length(replace(d,anchor,'')))/length(anchor)<>1 then
      raise exception 'Inspiration validator changed; review patch before applying.';
    end if;
    execute replace(d,anchor,anchor||E'\n '||extra);
  end if;
end $patch$;
commit;
