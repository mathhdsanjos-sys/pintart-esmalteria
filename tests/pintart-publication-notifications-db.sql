-- Run after the automatic publication migration, with push configured; rolls back all synthetic events.
BEGIN;

do $test$
declare p jsonb:='{"settings":{"publicOpen":true,"openMonths":["2027-01"],"shop":true,"portalRules":"old"},"services":[{"id":"s","price":100,"active":true}],"products":[{"id":"p","name":"Produto","active":true,"clicks":1}],"gallery":[],"courses":[],"revisions":[]}'::jsonb; q jsonb; actual text[]; pid uuid;
begin
 if pintart_private.publication_state_kinds(p,p) <> '{}'::text[] then raise exception 'unchanged';end if;
 q:=jsonb_set(p,'{products,0,clicks}','2');if pintart_private.publication_state_kinds(q,p)<>'{}'::text[] then raise exception 'click';end if;
 q:=jsonb_set(p,'{settings,openMonths}','["2027-01","2027-02"]');if pintart_private.publication_state_kinds(q,p)<>array['agenda'] then raise exception 'agenda';end if;
 q:=jsonb_set(p,'{settings,portalRules}','"new"');if pintart_private.publication_state_kinds(q,p)<>array['rules'] then raise exception 'rules';end if;
 q:=jsonb_set(p,'{services,0,price}','120');if pintart_private.publication_state_kinds(q,p)<>array['prices'] then raise exception 'price';end if;
 q:=jsonb_set(p,'{revisions}','[{"id":"r","service":"s","price":130,"date":"2027-01-01"}]');if pintart_private.publication_state_kinds(q,p)<>array['prices'] then raise exception 'scheduled price';end if;
 q:=jsonb_set(p,'{products,0,price}','25');if pintart_private.publication_state_kinds(q,p)<>array['products'] then raise exception 'product';end if;
 q:=jsonb_set(p,'{gallery}','[{"id":"g","active":false}]');if pintart_private.publication_state_kinds(q,p)<>'{}'::text[] then raise exception 'draft';end if;
 q:=jsonb_set(p,'{gallery}','[{"id":"g","active":true}]');if pintart_private.publication_state_kinds(q,p)<>array['gallery'] then raise exception 'gallery';end if;
 perform pintart_private.publication_emit('agenda','test-only-publication','Teste','Teste');
 perform pintart_private.publication_emit('agenda','test-only-publication','Teste','Teste');
 select id into pid from pintart_private.publication_log where event_key='test-only-publication';
 if pid is null or (select count(*) from pintart_private.publication_log where event_key='test-only-publication')<>1 then raise exception 'dedup log';end if;
 if (select count(*) from pintart_private.push_events where event_key='publication:test-only-publication' and pintart_private.push_event_valid(push_events))<>1 then raise exception 'dedup push/valid';end if;
end $test$;
select 'all publication classifier and queue assertions passed' result;

ROLLBACK;
