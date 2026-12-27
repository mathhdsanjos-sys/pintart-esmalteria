-- Photo deletion is a catalogue tombstone, never a storage purge.
-- The same state-write lock used by bookings protects against races.
CREATE OR REPLACE FUNCTION pintart_private.validate_gallery_lifecycle(p jsonb,prior jsonb)
RETURNS void LANGUAGE plpgsql STABLE SET search_path TO '' AS $fn$
DECLARE old_g jsonb; new_g jsonb; gid text; removing boolean; archiving boolean;
BEGIN
 IF prior IS NULL THEN RETURN; END IF;
 FOR old_g IN SELECT value FROM jsonb_array_elements(coalesce(prior->'gallery','[]')) LOOP
  gid:=old_g->>'id';
  SELECT value INTO new_g FROM jsonb_array_elements(coalesce(p->'gallery','[]')) WHERE value->>'id'=gid;
  IF new_g IS NULL THEN RAISE EXCEPTION 'Exclua a foto pelo catálogo, preservando o registro histórico.' USING ERRCODE='23514'; END IF;
  IF nullif(old_g->>'deletedAt','') IS NOT NULL THEN
   IF new_g IS DISTINCT FROM old_g THEN RAISE EXCEPTION 'Foto excluída não pode ser restaurada ou modificada.' USING ERRCODE='23514'; END IF;
   CONTINUE;
  END IF;
  removing:=nullif(new_g->>'deletedAt','') IS NOT NULL;
  archiving:=nullif(old_g->>'archivedAt','') IS NULL AND nullif(new_g->>'archivedAt','') IS NOT NULL;
  IF NOT(removing OR archiving) THEN CONTINUE; END IF;
  IF new_g->'active' IS DISTINCT FROM 'false'::jsonb OR nullif(new_g->>'archivedAt','') IS NULL
  THEN RAISE EXCEPTION 'Uma foto arquivada ou excluída não pode ficar publicada.' USING ERRCODE='23514'; END IF;
  IF removing THEN
    IF (new_g-ARRAY['active','archivedAt','archivedWasActive','deletedAt']) IS DISTINCT FROM (old_g-ARRAY['active','archivedAt','archivedWasActive','deletedAt'])
    THEN RAISE EXCEPTION 'A exclusão do catálogo deve preservar os dados originais da foto.' USING ERRCODE='23514'; END IF;
    IF EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(prior->'appointments','[]')||coalesce(p->'appointments','[]')) a
      WHERE a->>'inspiration'=gid AND a->>'status' NOT IN ('Concluído','Cancelado','No show','Falta'))
      OR EXISTS(SELECT 1 FROM pintart_private.portal_requests r WHERE r.inspiration_id=gid AND r.status='Solicitado' AND (r.payment_expires_at IS NULL OR r.payment_expires_at>now()))
      OR EXISTS(SELECT 1 FROM pintart_private.portal_waitlist w WHERE w.inspiration_id=gid AND w.status='Ofertada' AND w.expires_at>now())
    THEN RAISE EXCEPTION 'Existem atendimentos ou reservas em aberto vinculados à foto. Arquive agora e exclua somente após concluí-los ou cancelá-los.' USING ERRCODE='23514'; END IF;
  END IF;
  IF NOT coalesce(pintart_private.is_admin() AND auth.jwt()->>'aal'='aal2',false)
  THEN RAISE EXCEPTION 'Acesso administrativo com segundo fator obrigatório.' USING ERRCODE='42501'; END IF;
 END LOOP;
END $fn$;
REVOKE ALL ON FUNCTION pintart_private.validate_gallery_lifecycle(jsonb,jsonb) FROM PUBLIC,anon,authenticated;
DO $patch$
DECLARE definition text; anchor constant text:='perform pintart_private.validate_service_lifecycle(p,prior);';
BEGIN
 SELECT pg_get_functiondef('pintart_private.validate_payload(jsonb,jsonb)'::regprocedure) INTO STRICT definition;
 IF strpos(definition,'perform pintart_private.validate_gallery_lifecycle(p,prior);')=0 THEN
  IF (length(definition)-length(replace(definition,anchor,'')))/length(anchor)<>1 THEN RAISE EXCEPTION 'O validador mudou, revise antes da publicação.'; END IF;
  EXECUTE replace(definition,anchor,anchor||E'\n  perform pintart_private.validate_gallery_lifecycle(p,prior);');
 END IF;
END $patch$;
