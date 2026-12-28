-- Permit permanent removal only of an unused, unpublished model. No records are deleted by this migration.
create or replace function pintart_private.forms_template_management(action text,args jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare t pintart_private.form_templates%rowtype;
begin
 if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then
  raise exception 'Acesso administrativo com segundo fator obrigatório.' using errcode='42501';
 end if;
 if action='templates' then
  return coalesce((select jsonb_agg(to_jsonb(x)||jsonb_build_object('can_delete',
   x.portal_published_at is null
   and not exists(select 1 from pintart_private.form_records r where r.template_id=x.id)
   and not exists(select 1 from pintart_private.form_first_booking_setting s where s.template_id=x.id))
   order by x.kind,x.title) from pintart_private.form_templates x where not x.archived),'[]'::jsonb);
 end if;
 if action<>'template_delete' then raise exception 'Ação inválida.' using errcode='22023';end if;
 -- The restrictive foreign keys protect all linked history even if another request races this operation.
 select * into t from pintart_private.form_templates where id=(args->>'id')::uuid for update;
 if not found or t.revision is distinct from (args->>'revision')::int or t.archived then
  raise exception 'Modelo alterado ou indisponível. Atualize a lista.' using errcode='22023';
 end if;
 if t.portal_published_at is not null or exists(select 1 from pintart_private.form_records r where r.template_id=t.id)
 or exists(select 1 from pintart_private.form_first_booking_setting s where s.template_id=t.id) then
  raise exception 'Este modelo tem vínculos ou está publicado. Arquive-o para preservar o histórico.' using errcode='22023';
 end if;
 delete from pintart_private.form_templates where id=t.id;
 return jsonb_build_object('ok',true);
exception when foreign_key_violation then
 raise exception 'Este modelo tem vínculos. Arquive-o para preservar o histórico.' using errcode='22023';
end $$;
revoke all on function pintart_private.forms_template_management(text,jsonb) from public,anon,authenticated;
grant execute on function pintart_private.forms_template_management(text,jsonb) to authenticated;
create or replace function public.pintart_forms_admin(action text,args jsonb default '{}'::jsonb)
returns jsonb language sql security invoker set search_path='' 
return case when action in ('directory','directory_record') then pintart_private.forms_directory(action,args)
 when action in ('templates','template_delete') then pintart_private.forms_template_management(action,args)
 else pintart_private.forms_admin(action,args) end;
