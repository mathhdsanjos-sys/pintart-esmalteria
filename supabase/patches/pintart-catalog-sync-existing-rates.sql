-- One-time correction of verified legacy copies. Apply only with release
-- authorization. Any concurrent change to the reviewed pairs aborts, rather
-- than overwriting unreviewed procedure-specific prices. No schema changes.
DO $catalog_sync$
DECLARE
  apply_changes constant boolean := true;
  prior jsonb; next_state jsonb; old_service jsonb;
  new_service jsonb; addon jsonb; entry record; spec record;
  matched integer; total integer:=0; v integer;
BEGIN
  PERFORM 1 FROM pintart_private.state_head WHERE id=1 FOR UPDATE;
  SELECT version INTO STRICT v FROM pintart_private.state_head WHERE id=1;
  IF NOT pintart_core.snapshot_integrity()
    OR (SELECT source_version FROM pintart_core.sync_cursor WHERE id=1) IS DISTINCT FROM v
  THEN RAISE EXCEPTION 'Agenda inconsistente'; END IF;
  prior:=pintart_core.reconstruct_state();
  next_state:=prior;
  -- Names, base price and duration, old copied name/price/duration, expected
  -- number of active compatible links: verified in production prior to release.
  FOR spec IN SELECT * FROM (VALUES
    ('Decoração difíceis feitas a mão',10::numeric,10,'Decoração Nail Art',10::numeric,10,7),
    ('Decorações simples feitas a mão',3,3,'Decoração Simples',5,5,11),
    ('Francesinha OU Inglesinha',40,35,'Francesinha OU Inglesinha',35,35,9),
    ('Francesinha ou Inglesinha TC',15,30,'Francesinha ou Inglesinha',20,30,1),
    ('Pó Cromado + Cascata de Glitter TC',20,30,'Pó Cromado + Cascata de Glitter',30,30,1),
    ('Pó Cromado + Degradê TC',20,30,'Pó Cromado + Degradê',30,30,1),
    ('Pó Cromado + Francesa TC',20,30,'Pó Cromado + Francesa',30,30,1),
    ('Pó Cromo + Francesa',15,20,'Pó Cromo + Francesa',25,20,1),
    ('Reparo de Canto na Manutenção',1,2,'Reparo de Canto na Manutenção',1.5,5,8)
  ) t(base_name,base_price,base_duration,old_name,old_price,old_duration,expected)
  LOOP
    SELECT value INTO STRICT addon FROM jsonb_array_elements(prior->'services')
     WHERE btrim(value->>'name')=spec.base_name AND value->'active'='true'::jsonb
       AND value->'addonOnly'='true'::jsonb AND NOT(value ? 'archivedAt')
       AND (value->>'price')::numeric=spec.base_price AND (value->>'duration')::int=spec.base_duration;
    matched:=0;
    FOR entry IN SELECT value AS service, ord FROM jsonb_array_elements(next_state->'services') WITH ORDINALITY t(value,ord)
      WHERE value->'active'='true'::jsonb AND NOT(value ? 'archivedAt')
        AND value->'addonOnly' IS DISTINCT FROM 'true'::jsonb
        AND coalesce(value->'allowedAddons','[]') ? (addon->>'id')
        AND coalesce(value#>array['addonRates',addon->>'id','active'],'true')='true'
        AND btrim(value#>>array['addonRates',addon->>'id','name'])=spec.old_name
        AND (value#>>array['addonRates',addon->>'id','price'])::numeric=spec.old_price
        AND (value#>>array['addonRates',addon->>'id','duration'])::int=spec.old_duration
    LOOP
      old_service:=entry.service;
      new_service:=jsonb_set(old_service,array['addonRates',addon->>'id'],
        (old_service#>array['addonRates',addon->>'id']) ||
          jsonb_build_object('name',addon->>'name','price',addon->'price','duration',addon->'duration'));
      next_state:=jsonb_set(next_state,array['services',(entry.ord-1)::text],new_service);
      matched:=matched+1;
      IF (pintart_private.booking_addon_lines(next_state,new_service->>'id',current_date,jsonb_build_array(jsonb_build_object('id',addon->>'id','qty',1)))#>>'{0,unitPrice}')::numeric IS DISTINCT FROM spec.base_price
        OR (pintart_private.booking_addon_lines(next_state,new_service->>'id',current_date,jsonb_build_array(jsonb_build_object('id',addon->>'id','qty',1)))#>>'{0,unitDuration}')::int IS DISTINCT FROM spec.base_duration
      THEN RAISE EXCEPTION 'Cálculo de agenda diverge do cadastro revisado'; END IF;
    END LOOP;
    IF matched<>spec.expected THEN RAISE EXCEPTION 'Vínculos de % mudaram: esperados %, encontrados %. Revise antes de aplicar.',spec.base_name,spec.expected,matched; END IF;
    total:=total+matched;
  END LOOP;
  IF total<>40 OR (next_state-'services') IS DISTINCT FROM (prior-'services') THEN RAISE EXCEPTION 'Alteração inesperada dos dados'; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(prior->'services') o JOIN jsonb_array_elements(next_state->'services') n ON n->>'id'=o->>'id' WHERE (o-'addonRates') IS DISTINCT FROM (n-'addonRates'))
  THEN RAISE EXCEPTION 'Alteração inesperada de serviço'; END IF;
  PERFORM pintart_private.validate_payload(next_state,prior);
  IF NOT apply_changes THEN RETURN; END IF;
  INSERT INTO pintart_private.state_backup(id,version,payload,original_updated_at,original_updated_by,captured_at)
    SELECT 1,v,prior,updated_at,updated_by,now() FROM pintart_private.state_head WHERE id=1
    ON CONFLICT(id) DO UPDATE SET version=excluded.version,payload=excluded.payload,original_updated_at=excluded.original_updated_at,original_updated_by=excluded.original_updated_by,captured_at=excluded.captured_at;
  PERFORM pintart_core.sync_state(next_state,v+1);
  PERFORM pintart_core.sync_document_metadata(next_state);
  IF NOT pintart_core.snapshot_integrity() OR pintart_core.reconstruct_state() IS DISTINCT FROM next_state THEN RAISE EXCEPTION 'Reconstrução relacional inconsistente'; END IF;
  UPDATE pintart_private.state_head SET version=v+1,updated_at=now() WHERE id=1 AND version=v;
  IF NOT FOUND THEN RAISE EXCEPTION 'Alteração concorrente'; END IF;
  INSERT INTO pintart_private.audit(version,actor) VALUES(v+1,NULL);
END $catalog_sync$;
