BEGIN;

do $test$
declare p jsonb:='{"settings":{"publicOpen":true,"openMonths":["2027-01"],"shop":true},"services":[{"id":"s","name":"Servico","price":100,"duration":60,"active":true,"allowedAddons":["x","y"],"addonRates":{}}],"revisions":[{"id":"r","service":"s","price":130,"date":"2027-01-02"}]}'::jsonb; q jsonb;
begin
 if pintart_private.publication_state_kinds(p,p)<>'{}'::text[] then raise exception 'unchanged';end if;
 q:=jsonb_set(p,'{services,0,duration}','75');if pintart_private.publication_state_kinds(q,p)<>array['services'] then raise exception 'duration';end if;
 q:=jsonb_set(p,'{services,0,price}','120');if pintart_private.publication_state_kinds(q,p)<>array['prices'] then raise exception 'base price';end if;
 q:=jsonb_set(p,'{services,0,addonRates}','{"x":12}');if pintart_private.publication_state_kinds(q,p)<>array['prices'] then raise exception 'addon rate';end if;
 q:=jsonb_set(p,'{services,0,allowedAddons}','["y","x"]');if pintart_private.publication_state_kinds(q,p)<>'{}'::text[] then raise exception 'reorder';end if;
 q:=jsonb_set(p,'{services,0,allowedAddons}','["y"]');if pintart_private.publication_state_kinds(q,p)<>array['services'] then raise exception 'compatibility';end if;
 q:=jsonb_set(p,'{revisions,0,date}','"2027-01-03"');if pintart_private.publication_state_kinds(q,p)<>array['prices'] then raise exception 'scheduled date';end if;
 q:=jsonb_set(p,'{revisions}','[]');if pintart_private.publication_state_kinds(q,p)<>array['prices'] then raise exception 'cancelled revision';end if;
end $test$;
select 'procedure value, schedule and public-field assertions passed' as result;

ROLLBACK;
