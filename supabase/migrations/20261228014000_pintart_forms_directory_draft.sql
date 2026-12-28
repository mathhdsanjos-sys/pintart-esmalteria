-- Dedicated administrative forms workspace. Additive: never rewrite existing records or templates.
create index if not exists forms_directory_kind_date on pintart_private.form_records(kind,created_at desc,id desc);
create function pintart_private.forms_directory(action text,args jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare k text:=args->>'kind'; st text:=coalesce(args->>'status',''); q text:=lower(trim(coalesce(args->>'search','')));
 pos int:=0; lim constant int:=30; total int; result jsonb; r pintart_private.form_records%rowtype; metadata jsonb;
begin
 if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then
  raise exception 'Acesso administrativo com segundo fator obrigatório.' using errcode='42501';
 end if;
 if action='directory_record' then
  select * into r from pintart_private.form_records x where x.id=(args->>'id')::uuid and x.client_id=args->>'client_id';
  if not found then raise exception 'Ficha indisponível.' using errcode='22023';end if;
  select jsonb_build_object('client_name',coalesce(c.name,'Cliente arquivada'),'service_name',s.name,'appointment_date',a.appointment_date)
   into metadata from (select 1) dummy left join pintart_core.clients c on c.id=r.client_id
   left join pintart_core.services s on s.id=r.service_id
   left join pintart_core.appointments a on a.id=r.appointment_id and a.client_id=r.client_id;
  return pintart_private.forms_record_view(r,true)||metadata;
 end if;
 if action<>'directory' or coalesce(k,'') not in ('anamnesis','technical','photos')
 or st not in ('','pending','submitted','cancelled') or length(q)>120
 or coalesce(args->>'offset','0') !~ '^[0-9]{1,6}$' then
  raise exception 'Filtro inválido.' using errcode='22023';end if;
 pos:=coalesce((args->>'offset')::int,0);
 -- List only metadata. Answers, photographs and internal notes are retrieved on explicit record open.
 with filtered as (
  select x.id,x.client_id,coalesce(c.name,'Cliente arquivada') client_name,x.title,x.kind,x.status,
   x.created_at,x.submitted_at,x.template_revision,x.shared,x.photos_shared,s.name service_name,a.appointment_date
  from pintart_private.form_records x
  left join pintart_core.clients c on c.id=x.client_id
  left join pintart_core.services s on s.id=x.service_id
  left join pintart_core.appointments a on a.id=x.appointment_id and a.client_id=x.client_id
  where x.kind=k and (st='' or x.status=st)
  and (q='' or strpos(lower(concat_ws(' ',c.name,x.title,s.name)),q)>0)
 ), paged as (
  select * from filtered order by created_at desc,id desc limit lim offset pos
 )
 select (select count(*) from filtered),coalesce((select jsonb_agg(to_jsonb(p) order by p.created_at desc,p.id desc) from paged p),'[]'::jsonb)
 into total,result;
 return jsonb_build_object('records',result,'total',total,'offset',pos,'limit',lim);
end $$;
revoke all on function pintart_private.forms_directory(text,jsonb) from public,anon,authenticated;
grant execute on function pintart_private.forms_directory(text,jsonb) to authenticated;
-- Reuse the same authenticated MFA-gated gateway and retain all prior actions.
create or replace function public.pintart_forms_admin(action text,args jsonb default '{}'::jsonb)
returns jsonb language sql set search_path=''
return case when action in ('directory','directory_record') then pintart_private.forms_directory(action,args)
 else pintart_private.forms_admin(action,args) end;
revoke all on function public.pintart_forms_admin(text,jsonb) from public,anon;
grant execute on function public.pintart_forms_admin(text,jsonb) to authenticated;
