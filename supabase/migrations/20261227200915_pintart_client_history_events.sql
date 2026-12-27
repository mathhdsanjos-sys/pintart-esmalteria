
create table if not exists pintart_private.client_history_events (
 id bigint generated always as identity primary key,
 client_id text not null,
 source text not null,
 source_id text not null,
 operation text not null check (operation in ('insert','update','delete','contact_attempt','contact_confirmed')),
 occurred_at timestamptz not null default clock_timestamp(),
 actor uuid,
 before_data jsonb,
 after_data jsonb
);
alter table pintart_private.client_history_events enable row level security;
revoke all on pintart_private.client_history_events from public, anon, authenticated;
create index if not exists client_history_by_client_date on pintart_private.client_history_events(client_id,occurred_at desc,id desc);
create index if not exists client_history_by_date on pintart_private.client_history_events(occurred_at desc,id desc);
create index if not exists client_history_by_source on pintart_private.client_history_events(source,source_id,id desc);

create or replace function pintart_private.capture_client_history()
returns trigger language plpgsql security definer set search_path='' as $$
declare o jsonb; n jsonb; j jsonb; cid text; prior_cid text; rid text; typ text:=TG_TABLE_NAME; extras jsonb; a_name text;
begin
 if TG_OP<>'INSERT' then o:=to_jsonb(OLD); end if;
 if TG_OP<>'DELETE' then n:=to_jsonb(NEW); end if;
 if o is not distinct from n then return null; end if;
 j:=coalesce(n,o); rid:=j->>'id'; cid:=j->>'client_id';
 if typ='clients' then
   cid:=rid;
   if o is not null and n is not null then n:=n||jsonb_build_object('email_changed',o->'email' is distinct from n->'email','phone_changed',o->'phone' is distinct from n->'phone','birth_date_changed',o->'birth_date' is distinct from n->'birth_date'); o:=o||jsonb_build_object('email_changed',false,'phone_changed',false,'birth_date_changed',false);end if;
   if o is not null then o:=o - array['email','phone','birth_date'];end if;
   if n is not null then n:=n - array['email','phone','birth_date'];end if;
 elsif typ='appointments' then
   if o is not null then o:=(o-'slot')||jsonb_build_object('service_name',(select name from pintart_core.services where id=o->>'service_id'));end if;
   if n is not null then n:=(n-'slot')||jsonb_build_object('service_name',(select name from pintart_core.services where id=n->>'service_id'));end if;
   prior_cid:=o->>'client_id';
 elsif typ='ledger_entries' then
   select r.extras into extras from pintart_core.record_shape r where collection='ledger' and row_id=rid;
   cid:=coalesce((select a.client_id from pintart_core.appointments a where a.id=coalesce(j->>'appointment_id',extras->>'pixAdvanceFor')),extras->>'clientId',extras->>'expenseClientId');
   if cid is null then return null; end if;
 elsif typ='record_shape' then
   if j->>'collection'<>'ledger' then return null;end if;
   rid:=j->>'row_id'; typ:='ledger_details';
   extras:=j->'extras';
   cid:=coalesce(extras->>'clientId',extras->>'expenseClientId',(select a.client_id from pintart_core.ledger_entries l join pintart_core.appointments a on a.id=coalesce(l.appointment_id,extras->>'pixAdvanceFor') where l.id=rid));
   prior_cid:=coalesce(o#>>'{extras,clientId}',o#>>'{extras,expenseClientId}');
   select to_jsonb(l) into j from pintart_core.ledger_entries l where l.id=rid;
   if cid is null then return null;end if;
   select jsonb_build_object('clientId',o#>'{extras,clientId}','expenseClientId',o#>'{extras,expenseClientId}','payments',o#>'{extras,payments}','cardKind',o#>'{extras,cardKind}','pixAdvanceFor',o#>'{extras,pixAdvanceFor}','pixRefundFor',o#>'{extras,pixRefundFor}','manualChargeId',o#>'{extras,manualChargeId}') into o where o is not null;
   select jsonb_build_object('clientId',n#>'{extras,clientId}','expenseClientId',n#>'{extras,expenseClientId}','payments',n#>'{extras,payments}','cardKind',n#>'{extras,cardKind}','pixAdvanceFor',n#>'{extras,pixAdvanceFor}','pixRefundFor',n#>'{extras,pixRefundFor}','manualChargeId',n#>'{extras,manualChargeId}','ledger',j) into n where n is not null;
 elsif typ='automation_alerts' then
   if j->>'kind' not in ('post_application','retention','birthday') then return null;end if;
   cid:=case when j->>'kind'='birthday' then j->>'subject_id' else j#>>'{details,client_id}' end;
   if o is not null then o:=o-array['last_seen','resolved_by'];end if;
   if n is not null then n:=n-array['last_seen','resolved_by'];end if;
 elsif typ='email_outbox' then
   if o is not null then o:=o-array['recipient_hash','request_id'];end if;
   if n is not null then n:=n-array['recipient_hash','request_id'];end if;
 elsif typ='receipts' then
   if o is not null then o:=o-array['issuer_document'];end if;
   if n is not null then n:=n-array['issuer_document'];end if;
 end if;
 if cid is null or rid is null or o is not distinct from n then return null; end if;
 insert into pintart_private.client_history_events(client_id,source,source_id,operation,actor,before_data,after_data)
 values(cid,typ,rid,lower(TG_OP),auth.uid(),o,n);
 if prior_cid is not null and prior_cid<>cid then
  insert into pintart_private.client_history_events(client_id,source,source_id,operation,actor,before_data)
  values(prior_cid,typ,rid,'delete',auth.uid(),o);
 end if;
 return null;
end $$;
revoke all on function pintart_private.capture_client_history() from public, anon, authenticated;

do $$
declare t text; sch text;
begin
 foreach t in array array['clients','appointments','ledger_entries','record_shape','relationship_notices','email_outbox','automation_alerts','customer_balance_events','receipts'] loop
  sch:=case when t in ('clients','appointments','ledger_entries','record_shape') then 'pintart_core' else 'pintart_private' end;
  execute format('create trigger pintart_client_history_capture after insert or update or delete on %I.%I for each row execute function pintart_private.capture_client_history()',sch,t);
 end loop;
end $$;

create or replace function pintart_private.client_history_dispatch(args jsonb)
returns jsonb language plpgsql security definer stable set search_path='' as $$
declare cid text:=nullif(args->>'client_id',''); from_day date:=nullif(args->>'from','')::date; to_day date:=nullif(args->>'to','')::date; page_offset integer:=greatest(0,coalesce((args->>'offset')::integer,0)); rows jsonb; total bigint;
begin
 if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then raise exception 'Acesso administrativo com segundo fator obrigatório.' using errcode='42501';end if;
 if from_day>to_day then raise exception 'Período inválido.' using errcode='22023';end if;
 select count(*) into total from pintart_private.client_history_events h
 where (cid is null or h.client_id=cid) and (from_day is null or h.occurred_at>=from_day::timestamp at time zone 'America/Sao_Paulo') and (to_day is null or h.occurred_at<(to_day+1)::timestamp at time zone 'America/Sao_Paulo');
 select coalesce(jsonb_agg(to_jsonb(q) order by q.occurred_at desc,q.id desc),'[]'::jsonb) into rows
 from (select h.*,coalesce(c.name,'Cadastro arquivado') client_name from pintart_private.client_history_events h left join pintart_core.clients c on c.id=h.client_id
 where (cid is null or h.client_id=cid) and (from_day is null or h.occurred_at>=from_day::timestamp at time zone 'America/Sao_Paulo') and (to_day is null or h.occurred_at<(to_day+1)::timestamp at time zone 'America/Sao_Paulo')
 order by h.occurred_at desc,h.id desc limit 50 offset page_offset) q;
 return jsonb_build_object('rows',rows,'total',total,'offset',page_offset,'limit',50);
end $$;
revoke all on function pintart_private.client_history_dispatch(jsonb) from public,anon;
grant execute on function pintart_private.client_history_dispatch(jsonb) to authenticated;
create or replace function public.pintart_client_history(args jsonb default '{}'::jsonb)
returns jsonb language sql stable security invoker set search_path='' as $$ select pintart_private.client_history_dispatch(args) $$;
revoke all on function public.pintart_client_history(jsonb) from public,anon;
grant execute on function public.pintart_client_history(jsonb) to authenticated;
