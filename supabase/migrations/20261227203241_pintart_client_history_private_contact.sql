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
