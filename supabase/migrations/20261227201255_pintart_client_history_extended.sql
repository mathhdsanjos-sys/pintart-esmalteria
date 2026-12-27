
create or replace function pintart_private.capture_client_history_extended()
returns trigger language plpgsql security definer set search_path='' as $$
declare o jsonb; n jsonb; j jsonb; cid text; rid text; typ text:=TG_TABLE_NAME; col text; lid text; a_id text;
begin
 if TG_OP<>'INSERT' then o:=to_jsonb(OLD); end if;
 if TG_OP<>'DELETE' then n:=to_jsonb(NEW); end if;
 if o is not distinct from n then return null; end if;
 j:=coalesce(n,o); cid:=j->>'client_id'; rid:=coalesce(j->>'id',cid);
 if typ='record_shape' then
   col:=j->>'collection'; rid:=j->>'row_id';
   if col='clients' then cid:=rid; typ:='client_details';
   elsif col='appointments' then select client_id into cid from pintart_core.appointments where id=rid; typ:='appointment_details';
   else return null; end if;
   -- Never duplicate file payloads, authentication data, contact identifiers or internal representation.
   o:=(o->'extras')-array['photo','photos','cpf','email','phone','birth','emergencyPhone','emergencyName','token','nailsMap','careRecord'];
   n:=(n->'extras')-array['photo','photos','cpf','email','phone','birth','emergencyPhone','emergencyName','token','nailsMap','careRecord'];
   -- Keep a technical visit record change marker without copying private images.
   if (j->'extras') ? 'careRecord' then n:=coalesce(n,'{}'::jsonb)||jsonb_build_object('technical_record_changed',true);end if;
 elsif typ='finance_evidence' then
   lid:=j->>'ledger_id';
   select coalesce(r.extras->>'clientId',r.extras->>'expenseClientId',a.client_id) into cid from pintart_core.ledger_entries l left join pintart_core.record_shape r on r.collection='ledger' and r.row_id=l.id left join pintart_core.appointments a on a.id=coalesce(l.appointment_id,r.extras->>'pixAdvanceFor') where l.id=lid;
   o:=o-array['object_key','sha256','ledger_snapshot']; n:=n-array['object_key','sha256','ledger_snapshot'];
 elsif typ='customer_details' then
   o:=case when o is null then null else jsonb_build_object('pending_profile',o->'pending' is not null,'emergency_contact_present',o->>'emergency_name' is not null,'updated_at',o->'updated_at') end;
   n:=case when n is null then null else jsonb_build_object('pending_profile',n->'pending' is not null,'emergency_contact_present',n->>'emergency_name' is not null,'updated_at',n->'updated_at','details_changed',true) end;
 elsif typ='customer_inspiration_uploads' then o:=o-'photo'; n:=n-'photo';
 elsif typ='customer_access_events' then o:=o-'user_id'; n:=n-'user_id';
 elsif typ='portal_requests' or typ='portal_changes' or typ='portal_waitlist' or typ='cashback_requests' then o:=o-'owner_uid'; n:=n-'owner_uid';
 end if;
 if cid is null or rid is null or o is not distinct from n then return null;end if;
 insert into pintart_private.client_history_events(client_id,source,source_id,operation,actor,before_data,after_data) values(cid,typ,rid,lower(TG_OP),auth.uid(),o,n);
 return null;
end $$;
revoke all on function pintart_private.capture_client_history_extended() from public,anon,authenticated;
do $$
declare t text;
begin
 foreach t in array array['finance_evidence','customer_details','customer_access_events','portal_acknowledgments','portal_requests','portal_changes','portal_waitlist','cashback_requests','portal_activity','special_schedule_requests','customer_inspiration_uploads','inspiration_quotes','academy_sales','academy_enrollments'] loop
  -- Quotes have not yet been enabled on every environment. Do not prevent the other history triggers from being installed.
  if to_regclass(format('pintart_private.%I',t)) is not null then
  execute format('create trigger pintart_client_history_extended after insert or update or delete on pintart_private.%I for each row execute function pintart_private.capture_client_history_extended()',t);
  elsif t <> 'inspiration_quotes' then raise exception 'Expected table missing: %',t;
  end if;
 end loop;
 create trigger pintart_client_history_extended after insert or update or delete on pintart_core.record_shape for each row execute function pintart_private.capture_client_history_extended();
end $$;
create or replace function pintart_private.register_client_contact_dispatch(args jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare cid text:=nullif(args->>'client_id',''); ch text:=args->>'channel'; result text:=args->>'result'; message text:=trim(coalesce(args->>'note','')); event_id bigint;
begin
 if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then raise exception 'Acesso administrativo com segundo fator obrigatório.' using errcode='42501';end if;
 if cid is null or not exists(select 1 from pintart_core.clients where id=cid) or ch is null or ch not in ('WhatsApp','Telefone','E-mail','Presencial','Outro') or result is null or result not in ('tentativa','enviado','respondido','sem_resposta') or length(message)>2000 then raise exception 'Contato inválido.' using errcode='22023';end if;
 insert into pintart_private.client_history_events(client_id,source,source_id,operation,actor,after_data)
 values(cid,'manual_contact',gen_random_uuid()::text,case when result in ('enviado','respondido') then 'contact_confirmed' else 'contact_attempt' end,auth.uid(),jsonb_build_object('channel',ch,'result',result,'note',message)) returning id into event_id;
 return jsonb_build_object('id',event_id);
end $$;
revoke all on function pintart_private.register_client_contact_dispatch(jsonb) from public,anon;
grant execute on function pintart_private.register_client_contact_dispatch(jsonb) to authenticated;

create or replace function public.pintart_register_client_contact(args jsonb)
returns jsonb language sql security invoker set search_path='' as $$select pintart_private.register_client_contact_dispatch(args)$$;
revoke all on function public.pintart_register_client_contact(jsonb) from public,anon;
grant execute on function public.pintart_register_client_contact(jsonb) to authenticated;
