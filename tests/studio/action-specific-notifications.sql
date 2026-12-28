-- Synthetic regression tests; run in a transaction; no dispatches.
BEGIN;

do $test$
declare p jsonb:='{"settings":{"publicOpen":true,"openMonths":["2027-01"],"shop":true,"portalRules":"Regra inicial","weeklyHours":{"0":{"enabled":false},"1":{"enabled":true,"start":"09:00","end":"17:00","periods":[{"start":"09:00","end":"17:00"}]}}},"services":[{"id":"s","name":"Manutenção teste","price":100,"duration":60,"active":true,"addonRates":{}}],"products":[{"id":"p","name":"Produto exemplo","active":true,"clicks":1}],"revisions":[]}'::jsonb; q jsonb; rec record; pid uuid; result jsonb; before_count int;
begin
 if exists(select 1 from pintart_private.publication_descriptions(p,p)) then raise exception 'no change';end if;
 q:=jsonb_set(p,'{products,0,clicks}','2');if exists(select 1 from pintart_private.publication_descriptions(q,p)) then raise exception 'click';end if;
 q:=jsonb_set(p,'{settings,openMonths}','["2027-01","2027-02"]');select * into rec from pintart_private.publication_descriptions(q,p) where kind='agenda';if rec.title not like '%fevereiro/2027%' then raise exception 'agenda detail: %',rec;end if;
 q:=jsonb_set(p,'{settings,agendaExceptions}','[{"date":"2027-01-03","enabled":true,"start":"14:00","end":"17:00","periods":[{"start":"14:00","end":"17:00"}]}]');
 select * into rec from pintart_private.publication_descriptions(q,p) where kind='exception';if rec.title not like '%03/01/2027%' or rec.message not like '%14:00 às 17:00%' then raise exception 'exception: %',rec;end if;
 q:=jsonb_set(p,'{settings,agendaExceptions}','[{"date":"2027-03-07","enabled":true,"start":"14:00","end":"17:00","periods":[{"start":"14:00","end":"17:00"}]}]');
 if exists(select 1 from pintart_private.publication_descriptions(q,p) where kind='exception') then raise exception 'closed month exception';end if;
 q:=jsonb_set(p,'{settings,weeklyHours,1}','{"enabled":true,"start":"10:00","end":"17:00","periods":[{"start":"10:00","end":"17:00"}]}');
 select * into rec from pintart_private.publication_descriptions(q,p) where kind='hours';if rec.message not like '%10:00 às 17:00%' then raise exception 'weekly hours: %',rec;end if;
 q:=jsonb_set(p,'{settings,portalRules}','"Nova regra teste"');select * into rec from pintart_private.publication_descriptions(q,p) where kind='rules';if rec.message not like '%Nova regra teste%' then raise exception 'rules: %',rec;end if;
 q:=jsonb_set(p,'{services,0,price}','120');select * into rec from pintart_private.publication_descriptions(q,p) where kind='prices';if rec.message not like '%Manutenção teste%R$ 120,00%R$ 100,00%' then raise exception 'price: %',rec;end if;
 q:=jsonb_set(p,'{services,0,addonRates}','{"x":{"name":"Decoração","price":12}}');select * into rec from pintart_private.publication_descriptions(q,p) where kind='prices';if rec.message not like '%Decoração%R$ 12,00%' then raise exception 'addon price: %',rec;end if;
 q:=jsonb_set(p,'{revisions}','[{"id":"r","service":"s","price":130,"date":"2027-01-05"}]');select * into rec from pintart_private.publication_descriptions(q,p) where kind='prices';if rec.message not like '%05/01/2027%Manutenção teste%R$ 130,00%' then raise exception 'scheduled price: %',rec;end if;
 q:=jsonb_set(p,'{services,0,duration}','75');select * into rec from pintart_private.publication_descriptions(q,p) where kind='services';if rec.message not like '%75 min%' then raise exception 'procedure: %',rec;end if;
 q:=jsonb_set(p,'{products,0,price}','29.9');select * into rec from pintart_private.publication_descriptions(q,p) where kind='products';if rec.message not like '%Produto exemplo%R$ 29,90%' then raise exception 'product: %',rec;end if;
 perform pintart_private.publication_emit('prices','synthetic:detail-test','Reajuste teste','A partir de 05/01/2027, Manutenção teste terá o novo valor de R$ 130,00.');
 perform pintart_private.publication_emit('prices','synthetic:detail-test','Reajuste teste','Duplicação');
 select id into pid from pintart_private.publication_log where event_key='synthetic:detail-test';
 if pid is null or (select count(*) from pintart_private.push_events where source='publication' and subject_id=pid::text)<>1 then raise exception 'dedup';end if;
 if (select count(*) from pintart_private.publication_recipients where publication_id=pid)<>(select count(*) from pintart_core.clients where pintart_private.client_active_for_announcements(id)) then raise exception 'recipient snapshot';end if;
 if pintart_private.relationship_customer('invalid','ack','{}'::jsonb) is distinct from '{"session_expired":true}'::jsonb then raise exception 'invalid customer session';end if;
 begin perform pintart_private.slot_push('{"date":"2027-01-05","time":"14:00","audience":"all","confirmed":true}'::jsonb);raise exception 'unexpected unauthenticated push';
 exception when insufficient_privilege then null;end;
end $test$;
select 'detailed publications, schedule, recipients, dedupe and authentication assertions passed' as result;


do $test$
declare a text:='qa-pub-a-'||gen_random_uuid()::text; b text:='qa-pub-b-'||gen_random_uuid()::text; au uuid:=gen_random_uuid(); bu uuid:=gen_random_uuid(); atok text:=encode(sha256(convert_to(gen_random_uuid()::text,'UTF8')),'hex'); btok text:=encode(sha256(convert_to(gen_random_uuid()::text,'UTF8')),'hex'); ap text; bp text; rid uuid; pid uuid; q jsonb; stamp timestamptz; p jsonb; d date:=(now() at time zone 'America/Sao_Paulo')::date+100; n int;
begin
 select max(ordinal)+100 into n from pintart_core.record_shape where collection='clients';
 select '+554799'||x::text into ap from generate_series(9000001,9000100) x where not exists(select 1 from pintart_core.clients c where c.phone='+554799'||x::text) limit 1;
 select '+554798'||x::text into bp from generate_series(9000001,9000100) x where not exists(select 1 from pintart_core.clients c where c.phone='+554798'||x::text) limit 1;
 insert into pintart_core.clients(id,name,email,phone,birth_date,cashback,no_show_count,consent) values(a,'QA A',a||'@example.invalid',ap,'2000-01-01',0,0,false),(b,'QA B',b||'@example.invalid',bp,'2000-01-01',0,0,false);
 insert into pintart_core.record_shape(collection,row_id,ordinal,extras,representation,absent) values('clients',a,coalesce(n,100),'{"clientActive":true}','{}','{}'),('clients',b,coalesce(n,100)+1,'{"clientActive":true}','{}','{}');
 insert into pintart_private.phone_identities(client_id,owner_uid,enabled,revision) values(a,au,true,1),(b,bu,true,1);
 insert into pintart_private.phone_portal_session(token_hash,client_id,user_id,revision,identity_hash) values(sha256(convert_to(atok,'UTF8')),a,au,1,pintart_private.phone_login_digest(ap||'|2000-01-01')),(sha256(convert_to(btok,'UTF8')),b,bu,1,pintart_private.phone_login_digest(bp||'|2000-01-01'));
 perform pintart_private.publication_emit('rules','synthetic:ack-test','Regras teste','Confirme que leu a regra de teste.');
 select id into strict pid from pintart_private.publication_log where event_key='synthetic:ack-test';
 insert into pintart_private.portal_activity(client_id,kind,title,message) values(a,'form_request','Ficha teste','Preencha') returning id into rid;
 q:=public.pintart_relationship_customer(atok,'list','{}');
 if not exists(select 1 from jsonb_array_elements(q->'rows') x where x->>'id'=pid::text and x->>'requires_ack'='true' and x->>'acknowledged_at' is null) then raise exception 'publication not visible';end if;
 perform public.pintart_relationship_customer(atok,'read_all','{}');
 if exists(select 1 from pintart_private.publication_reads where publication_id=pid and client_id=a and acknowledged_at is not null) or (select acknowledged_at from pintart_private.portal_activity where id=rid) is not null then raise exception 'bulk acknowledgment';end if;
 begin perform public.pintart_relationship_customer(atok,'ack',jsonb_build_object('id',pid,'confirmed',false));raise exception 'without confirmation';exception when invalid_parameter_value then null;end;
 perform public.pintart_relationship_customer(btok,'ack',jsonb_build_object('id',rid,'confirmed',true));
 if (select acknowledged_at from pintart_private.portal_activity where id=rid) is not null then raise exception 'cross-client confirmation';end if;
 q:=public.pintart_relationship_customer(atok,'ack',jsonb_build_object('id',pid,'confirmed',true));
 select acknowledged_at into stamp from pintart_private.publication_reads where publication_id=pid and client_id=a;
 if stamp is null or (select acknowledged_at from pintart_private.publication_reads where publication_id=pid and client_id=b) is not null then raise exception 'confirmation not isolated';end if;
 perform public.pintart_relationship_customer(atok,'ack',jsonb_build_object('id',pid,'confirmed',true));
 if (select acknowledged_at from pintart_private.publication_reads where publication_id=pid and client_id=a) is distinct from stamp then raise exception 'confirmation timestamp changed';end if;
 perform public.pintart_relationship_customer(atok,'ack',jsonb_build_object('id',rid,'confirmed',true));
 if (select acknowledged_at from pintart_private.portal_activity where id=rid) is null then raise exception 'individual confirmation missing';end if;
 p:=pintart_core.reconstruct_state();
 p:=jsonb_set(p,'{settings}',(p->'settings')||jsonb_build_object('publicOpen',true,'openMonths',jsonb_build_array(to_char(d,'YYYY-MM')),'agendaExceptions',jsonb_build_array(jsonb_build_object('date',d,'enabled',true,'start','08:00','end','20:00','periods',jsonb_build_array(jsonb_build_object('start','08:00','end','20:00'))))));
 if not pintart_private.slot_has_availability(p,d,time '08:00') then raise exception 'general vacancy incorrectly blocked by null client gate';end if;
 if pintart_private.slot_has_availability(jsonb_set(p,'{settings,openMonths}','[]'),d,time '08:00') then raise exception 'closed month vacancy';end if;
end $test$;
select 'authenticated individual acknowledgment and general vacancy assertions passed' result;

do $test$ declare actor uuid; sid uuid; r jsonb; pid text; begin
select s.user_id,s.id into actor,sid from auth.sessions s join pintart_private.admins a on a.user_id=s.user_id where s.aal='aal2' order by s.updated_at desc limit 1;
if actor is null then raise notice 'No AAL2 admin session available';return; end if;
perform set_config('request.jwt.claims',jsonb_build_object('sub',actor,'role','authenticated','aal','aal2','session_id',sid,'amr',jsonb_build_array(jsonb_build_object('method','totp','timestamp',floor(extract(epoch from now())))))::text,true);
r:=public.pintart_relationship_admin('publication_list','{}');if jsonb_typeof(r->'rows') is distinct from 'array' or jsonb_typeof(r->'individual_rows') is distinct from 'array' then raise exception 'Bad history';end if;
pid:=r#>>'{rows,0,id}';if pid is not null then r:=public.pintart_relationship_admin('publication_detail',jsonb_build_object('id',pid)); if r is null then raise exception 'Bad detail';end if;end if;
begin perform public.pintart_relationship_admin('slot_push','{"date":"2000-01-01","time":"14:00","audience":"all","confirmed":true}'); raise exception 'Past-slot send accepted';exception when invalid_parameter_value then null; end;
perform set_config('request.jwt.claims','{}',true);
end $test$;select 'admin history, detail, and past-slot rejection passed' result;
ROLLBACK;
