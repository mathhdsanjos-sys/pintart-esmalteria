
-- Extend the forward-only client log to technical records and related transactions.
-- No existing rows are copied into the history.
create or replace function pintart_private.history_client_for_appointment(aid text)
returns text language sql stable security definer set search_path='' as $$
 select coalesce(
  (select a.client_id from pintart_core.appointments a where a.id=aid),
  (select h.client_id from pintart_private.client_history_events h where h.source='appointments' and h.source_id=aid order by h.id desc limit 1)
 )
$$;
revoke all on function pintart_private.history_client_for_appointment(text) from public,anon,authenticated;
create or replace function pintart_private.capture_client_history_related()
returns trigger language plpgsql security definer set search_path='' as $$
declare o jsonb; n jsonb; j jsonb; cid text; rid text; typ text:=TG_TABLE_NAME; aid text; eid text; enrollment text; sale text; pay text;
begin
 if TG_OP<>'INSERT' then o:=to_jsonb(OLD); end if;
 if TG_OP<>'DELETE' then n:=to_jsonb(NEW); end if;
 j:=coalesce(n,o); cid:=j->>'client_id'; rid:=coalesce(j->>'id',cid);
 if typ='flex_records' then
   if j->>'collection'<>'exam' then return null;end if;
   rid:=j->>'row_id'; typ:='technical_records'; aid:=j#>>'{attributes,appointment}';
   cid:=pintart_private.history_client_for_appointment(aid);
   -- Retain clinical-style notes, technique, individual nail status and material usage;
   -- never duplicate photo bytes or authentication/identity fields into the history.
   o:=o->'attributes'; n:=n->'attributes';
 elsif typ='stock_movements' or typ='pix_movements' then
   cid:=pintart_private.history_client_for_appointment(j->>'appointment_id');
   if typ='pix_movements' then rid:=j->>'ledger_id';o:=o-'bank_reference';n:=n-'bank_reference';end if;
   if typ='stock_movements' then
     if o is not null then o:=o||jsonb_build_object('product_name',(select name from pintart_core.stock_items where id=o->>'stock_item_id'));end if;
     if n is not null then n:=n||jsonb_build_object('product_name',(select name from pintart_core.stock_items where id=n->>'stock_item_id'));end if;
   end if;
 elsif typ='customer_inspiration_favorites' then
   rid:=concat(j->>'client_id',':',j->>'kind',':',j->>'source_id');
 elsif typ='academy_installments' then
   sale:=j->>'sale_id';select s.client_id into cid from pintart_private.academy_sales s where s.id::text=sale;
 elsif typ='academy_payments' then
   eid:=j->>'installment_id';
   select s.client_id into cid from pintart_private.academy_installments i join pintart_private.academy_sales s on s.id=i.sale_id where i.id::text=eid;
   o:=o-'proof_ref';n:=n-'proof_ref';
 elsif typ='academy_payment_adjustments' then
   pay:=j->>'payment_id';
   select s.client_id into cid from pintart_private.academy_payments p join pintart_private.academy_installments i on i.id=p.installment_id join pintart_private.academy_sales s on s.id=i.sale_id where p.id::text=pay;
   o:=o-'proof_ref';n:=n-'proof_ref';
 elsif typ in ('academy_progress','academy_comments','academy_certificates') then
   enrollment:=j->>'enrollment_id';
   select en.client_id into cid from pintart_private.academy_enrollments en where en.id::text=enrollment;
   if typ='academy_certificates' then o:=o-'code';n:=n-'code';end if;
 end if;
 if cid is null or rid is null then return null;end if;
 if o is not null then o:=o-array['photo','photos','cpf','email','phone','birth','token','token_hash'];end if;
 if n is not null then n:=n-array['photo','photos','cpf','email','phone','birth','token','token_hash'];end if;
 if o is not null and o?'nailsMap' and jsonb_typeof(o->'nailsMap')='object' then
  o:=o||jsonb_build_object('nailsMap',(select coalesce(jsonb_object_agg(key,value-'photo'),'{}'::jsonb) from jsonb_each(o->'nailsMap')));
 end if;
 if n is not null and n?'nailsMap' and jsonb_typeof(n->'nailsMap')='object' then
  n:=n||jsonb_build_object('nailsMap',(select coalesce(jsonb_object_agg(key,value-'photo'),'{}'::jsonb) from jsonb_each(n->'nailsMap')));
 end if;
 if o is not distinct from n then return null;end if;
 insert into pintart_private.client_history_events(client_id,source,source_id,operation,actor,before_data,after_data)
 values(cid,typ,rid,lower(TG_OP),auth.uid(),o,n);
 return null;
end $$;
revoke all on function pintart_private.capture_client_history_related() from public,anon,authenticated;
do $$
declare t text;sch text;
begin
 foreach t in array array['flex_records','stock_movements','pix_movements','first_access','customer_inspiration_favorites','portal_product_events','academy_installments','academy_payments','academy_payment_adjustments','academy_progress','academy_comments','academy_certificates'] loop
  sch:=case when t in ('flex_records','stock_movements','pix_movements') then 'pintart_core' else 'pintart_private' end;
  execute format('create trigger pintart_client_history_related after insert or update or delete on %I.%I for each row execute function pintart_private.capture_client_history_related()',sch,t);
 end loop;
end $$;
-- Keep events after archival, including the last known name if a record is absent.
create or replace function pintart_private.client_history_dispatch(args jsonb)
returns jsonb language plpgsql security definer stable set search_path='' as $$
declare cid text:=nullif(args->>'client_id',''); from_day date:=nullif(args->>'from','')::date; to_day date:=nullif(args->>'to','')::date; page_offset integer:=greatest(0,coalesce((args->>'offset')::integer,0)); rows jsonb; total bigint;
begin
 if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then raise exception 'Acesso administrativo com segundo fator obrigatório.' using errcode='42501';end if;
 if from_day>to_day then raise exception 'Período inválido.' using errcode='22023';end if;
 select count(*) into total from pintart_private.client_history_events h
 where (cid is null or h.client_id=cid) and (from_day is null or h.occurred_at>=from_day::timestamp at time zone 'America/Sao_Paulo') and (to_day is null or h.occurred_at<(to_day+1)::timestamp at time zone 'America/Sao_Paulo');
 select coalesce(jsonb_agg(to_jsonb(q) order by q.occurred_at desc,q.id desc),'[]'::jsonb) into rows
 from (select h.*,coalesce(c.name,(select coalesce(t.after_data->>'name',t.before_data->>'name') from pintart_private.client_history_events t where t.client_id=h.client_id and t.source='clients' order by t.id desc limit 1),'Cadastro arquivado') client_name from pintart_private.client_history_events h left join pintart_core.clients c on c.id=h.client_id
 where (cid is null or h.client_id=cid) and (from_day is null or h.occurred_at>=from_day::timestamp at time zone 'America/Sao_Paulo') and (to_day is null or h.occurred_at<(to_day+1)::timestamp at time zone 'America/Sao_Paulo')
 order by h.occurred_at desc,h.id desc limit 50 offset page_offset) q;
 return jsonb_build_object('rows',rows,'total',total,'offset',page_offset,'limit',50);
end $$;
revoke all on function pintart_private.client_history_dispatch(jsonb) from public,anon;
grant execute on function pintart_private.client_history_dispatch(jsonb) to authenticated;
