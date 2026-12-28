-- Use only an isolated homologation database; migrations + these checks in one rollback transaction.
DO $test$
DECLARE
 p jsonb := '{"services":[
 {"id":"test-addon-main","name":"Manutenção","active":true,"price":100,"duration":60,"allowedAddons":["test-addon-pair","test-addon-unit","test-addon-corner","test-addon-block","test-addon-legacy"]},
 {"id":"test-addon-pair","name":"Decoração artesanal","active":true,"addonOnly":true,"price":12,"duration":8,"addonMax":10,"billingMode":"pair","sharedNails":false},
 {"id":"test-addon-unit","name":"Decoração simples","active":true,"addonOnly":true,"price":7,"duration":4,"addonMax":10,"billingMode":"unit","sharedNails":false},
 {"id":"test-addon-corner","name":"Reparo de canto","active":true,"addonOnly":true,"price":3,"duration":2,"addonMax":20,"billingMode":"unit","sharedNails":false,"applicationKind":"repair"},
 {"id":"test-addon-block","name":"Pó cromado","active":true,"addonOnly":true,"price":15,"duration":10,"addonMax":1,"billingMode":"block","sharedNails":false},
 {"id":"test-addon-legacy","name":"Legacy","active":true,"addonOnly":true,"price":5,"duration":3,"addonMax":10}
 ],"revisions":[],"clients":[],"gallery":[]}'::jsonb;
 selected jsonb := '[{"id":"test-addon-pair","qty":2,"billingMode":"pair"},{"id":"test-addon-unit","qty":6,"billingMode":"unit"},{"id":"test-addon-corner","qty":20,"billingMode":"unit"},{"id":"test-addon-block","qty":1,"billingMode":"block"}]'::jsonb;
 lines jsonb; price numeric; mins integer; cat jsonb; ap jsonb; mode_row jsonb; quote_result jsonb; quote_date date:=(now() at time zone 'America/Sao_Paulo')::date+14;
BEGIN
 IF (SELECT version FROM public.pintart_state WHERE id=1)<>0 THEN RAISE EXCEPTION 'Test requires empty homologation project'; END IF;
 PERFORM pintart_private.validate_release_config(p,NULL);
 lines:=pintart_private.booking_addon_lines(p,'test-addon-main','2027-01-08',selected);
 SELECT 100+SUM((l->>'qty')::int*(l->>'unitPrice')::numeric),60+SUM((l->>'qty')::int*(l->>'unitDuration')::int) INTO price,mins FROM jsonb_array_elements(lines) l;
 IF price<>241 OR mins<>150 THEN RAISE EXCEPTION 'Wrong price/duration: %, %',price,mins; END IF;
 -- Exercise the actual portal quote function against fictitious core rows.
 INSERT INTO pintart_core.services(id,name,category,base_price,duration_minutes,maintenance_days,maximum_days,active,secondary)
 VALUES('test-addon-main','Manutenção teste','Teste',100,60,0,0,true,false);
 INSERT INTO pintart_core.clients(id,name,email,cashback,no_show_count,consent)
 VALUES('test-addon-client','Cliente fictícia','teste-adicional@example.invalid',0,0,true);
 p:=p||jsonb_build_object('clients',jsonb_build_array(jsonb_build_object('id','test-addon-client','notes','')),'settings',jsonb_build_object('publicOpen',true,'openMonths',jsonb_build_array(to_char(quote_date,'YYYY-MM')),'agendaExceptions',jsonb_build_array(jsonb_build_object('date',quote_date::text,'enabled',true,'start','08:00','end','20:00'))));
 quote_result:=pintart_private.portal_quote_addons(p,'test-addon-client','test-addon-main',quote_date,selected);
 IF (quote_result->>'price')::numeric<>241 OR (quote_result->>'duration')::int<>150 THEN RAISE EXCEPTION 'Portal quote mismatch: %',quote_result;END IF;

 SELECT value INTO mode_row FROM jsonb_array_elements(lines) WHERE value->>'id'='test-addon-pair';
 IF mode_row->>'nailsQty'<>'4' OR mode_row->>'billingMode'<>'pair' THEN RAISE EXCEPTION 'Bad pair snapshot';END IF;
 BEGIN
  PERFORM pintart_private.booking_addon_lines(p,'test-addon-main','2027-01-08',jsonb_set(selected,'{1,qty}','7'));
  RAISE EXCEPTION 'Overflow accepted';
 EXCEPTION WHEN SQLSTATE '22023' THEN IF SQLERRM NOT LIKE '%10 unhas%' THEN RAISE; END IF; END;
 BEGIN
  PERFORM pintart_private.booking_addon_lines(p,'test-addon-main','2027-01-08','[{"id":"test-addon-pair","qty":6,"billingMode":"pair"}]');
  RAISE EXCEPTION 'Pair excess accepted';
 EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
 BEGIN
  PERFORM pintart_private.booking_addon_lines(p,'test-addon-main','2027-01-08','[{"id":"test-addon-pair","qty":2}]');
  RAISE EXCEPTION 'Legacy/stale selection reinterpreted';
 EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
 BEGIN
  PERFORM pintart_private.booking_addon_lines(p,'test-addon-main','2027-01-08','[{"id":"test-addon-block","qty":2,"billingMode":"block"}]');
  RAISE EXCEPTION 'Block excess accepted';
 EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
 BEGIN
  PERFORM pintart_private.booking_addon_lines(p,'test-addon-main','2027-01-08','[{"id":"test-addon-corner","qty":21}]');
  RAISE EXCEPTION 'Corner excess accepted';
 EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
 BEGIN
  PERFORM pintart_private.validate_release_config(jsonb_set(p,'{services,1,addonMax}','9'),NULL);
  RAISE EXCEPTION 'Odd pair limit accepted';
 EXCEPTION WHEN SQLSTATE '23514' THEN NULL; END;
 -- Existing unit snapshots stay byte-compatible.
 IF pintart_private.booking_addon_lines(p,'test-addon-main','2027-01-08','[{"id":"test-addon-legacy","qty":2}]') IS DISTINCT FROM '[{"id":"test-addon-legacy","name":"Legacy","qty":2,"unitPrice":5,"unitDuration":3,"recipe":"","kit":""}]'::jsonb THEN RAISE EXCEPTION 'Legacy line was changed'; END IF;
 -- Five pairs are ten nails and charge exactly five times the pair price.
 IF pintart_private.addon_max_bills(p#>'{services,1}')<>5 OR NOT pintart_private.addon_shared_nails(p#>'{services,1}') THEN RAISE EXCEPTION 'Incorrect pair limit'; END IF;
 lines:=pintart_private.booking_addon_lines(p,'test-addon-main','2027-01-08','[{"id":"test-addon-pair","qty":5,"billingMode":"pair"}]');
 IF lines#>>'{0,nailsQty}'<>'10' OR lines#>>'{0,qty}'<>'5' OR (lines#>>'{0,unitPrice}')::numeric*5<>60 THEN RAISE EXCEPTION 'Incorrect five-pair quote'; END IF;
 -- Later corner repairs remain independent of booked decoration.
 ap:=jsonb_build_object('id','test-synthetic-ap','service','test-addon-main','date','2027-01-08','time','10:00','addons',lines,'price',160,'duration',100,'extras',0);
 quote_result:=pintart_private.customer_repair_projection(p,ap,'[{"id":"test-addon-corner","qty":20,"billingMode":"unit"}]');
 IF (quote_result->>'price')::numeric<>220 OR (quote_result->>'duration')::int<>140 THEN RAISE EXCEPTION 'Independent repairs failed: %',quote_result; END IF;
 INSERT INTO pintart_core.flex_records(collection,row_id,ordinal,attributes) VALUES
 ('gallery','test-addon-image-a',10101,'{"serviceId":"test-addon-pair","galleryRole":"service_example","active":true,"name":"A","desc":"4 unhas decoradas","image":"https://example.com/test-a.webp"}'),
 ('gallery','test-addon-image-b',10100,'{"serviceId":"test-addon-pair","galleryRole":"service_example","active":true,"name":"B","desc":"2 unhas decoradas","image":"https://example.com/test-b.webp"}'),
 ('gallery','test-addon-image-hidden',10102,'{"serviceId":"test-addon-pair","galleryRole":"service_example","active":false,"name":"Hidden","image":"https://example.com/test-hidden.webp"}');
 cat:=pintart_private.catalog_addon_config(p,'test-addon-main','2027-01-08');
 SELECT value INTO mode_row FROM jsonb_array_elements(cat->'addons') WHERE value->>'id'='test-addon-pair';
 IF mode_row->>'billing_mode'<>'pair' OR mode_row->>'shared_nails'<>'true' OR jsonb_array_length(mode_row->'photos')<>2 OR mode_row#>>'{photos,0,caption}'<>'2 unhas decoradas' OR mode_row#>>'{photos,1,caption}'<>'4 unhas decoradas' THEN RAISE EXCEPTION 'Photo order/caption/config failure: %',mode_row; END IF;
END $test$;
