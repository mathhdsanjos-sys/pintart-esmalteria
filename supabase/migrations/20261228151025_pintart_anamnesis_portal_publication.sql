-- Controlled publication of anamnesis, revision safety and mandatory completion for online bookings.
-- Existing submitted records remain immutable; other required forms retain their previous behavior.
alter table pintart_private.form_templates add column portal_published_at timestamptz;
alter table pintart_private.form_templates add constraint forms_publication_kind check (portal_published_at is null or (kind='anamnesis' and not archived));
create unique index forms_single_published_anamnesis on pintart_private.form_templates ((kind)) where portal_published_at is not null;
alter table pintart_private.form_records add column publication_at timestamptz;
alter table pintart_private.form_records add column revision_synced boolean not null default false;
alter table pintart_private.form_records add constraint forms_publication_record_kind check (publication_at is null or kind='anamnesis');

-- Materialize only for eligible clients without a completed or pending anamnesis.
-- Existing per-client uniqueness also resolves races with an individual request.
create or replace function pintart_private.ensure_published_anamnesis(cid text)
returns void language plpgsql set search_path to '' as $$
declare t pintart_private.form_templates%rowtype;
begin
 select * into t from pintart_private.form_templates where kind='anamnesis' and portal_published_at is not null and not archived for share;
 if not found then return;end if;
 insert into pintart_private.form_records(client_id,kind,template_id,template_revision,title,fields,booking_required,publication_at)
 select c.id,'anamnesis',t.id,t.revision,t.title,pintart_private.forms_snapshot(t.fields),true,t.portal_published_at
 from pintart_core.clients c
 where (cid is null or c.id=cid) and pintart_private.phone_identity_enabled(c.id)
 and not exists(select 1 from pintart_private.form_records r where r.client_id=c.id and r.kind='anamnesis' and r.status in ('pending','submitted'))
 on conflict do nothing;
end $$;

create or replace function pintart_private.forms_publish_anamnesis(args jsonb)
returns jsonb language plpgsql set search_path to '' as $$
declare t pintart_private.form_templates%rowtype; publish boolean;
begin
 if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then
  raise exception 'Acesso administrativo com segundo fator obrigatório.' using errcode='42501';end if;
 if jsonb_typeof(args->'published') is distinct from 'boolean' then raise exception 'Publicação inválida.' using errcode='22023';end if;
 publish:=(args->>'published')::boolean;
 perform pg_advisory_xact_lock(hashtextextended('pintart-anamnesis-publication',0));
 select * into t from pintart_private.form_templates where id=(args->>'id')::uuid and revision=(args->>'revision')::int and kind='anamnesis' and not archived for update;
 if not found then raise exception 'Modelo alterado ou indisponível. Atualize os modelos.' using errcode='22023';end if;
 if publish then
  if exists(select 1 from pintart_private.form_templates x where x.portal_published_at is not null and x.id<>t.id) then raise exception 'Já existe uma anamnese publicada. Retire a publicação anterior primeiro.' using errcode='22023';end if;
  update pintart_private.form_templates set portal_published_at=coalesce(portal_published_at,now()) where id=t.id returning * into t;
  -- Bring previously issued, unanswered copies of this model to the published revision.
  update pintart_private.form_records set template_revision=t.revision,title=t.title,fields=pintart_private.forms_snapshot(t.fields),revision_synced=true
   where template_id=t.id and kind='anamnesis' and status='pending' and template_revision<>t.revision;
  -- Populate the management directory immediately for existing profiles.
  perform pintart_private.ensure_published_anamnesis(null);
 else
  update pintart_private.form_records set status='cancelled' where template_id=t.id and publication_at=t.portal_published_at and status='pending';
  update pintart_private.form_templates set portal_published_at=null where id=t.id returning * into t;
 end if;
 return to_jsonb(t);
end $$;

create or replace function pintart_private.forms_sync_pending_anamnesis()
returns trigger language plpgsql set search_path to '' as $$
begin
 if new.kind='anamnesis' and new.revision<>old.revision then
  update pintart_private.form_records set template_revision=new.revision,title=new.title,fields=pintart_private.forms_snapshot(new.fields),revision_synced=true
  where template_id=new.id and kind='anamnesis' and status='pending' and template_revision<>new.revision;
 end if;
 return new;
end $$;
create trigger forms_sync_pending_anamnesis after update of revision on pintart_private.form_templates
 for each row execute function pintart_private.forms_sync_pending_anamnesis();

-- A form opened before a model edit cannot submit stale questions; the row is already locked by the caller.
create or replace function pintart_private.forms_assert_revision(r pintart_private.form_records,args jsonb)
returns void language plpgsql set search_path to '' as $$
begin
 if r.kind='anamnesis' and (r.publication_at is not null or r.revision_synced or args?'template_revision')
  and args->>'template_revision' is distinct from r.template_revision::text then
  raise exception 'A anamnese foi atualizada. Reabra a ficha para revisar as perguntas antes de enviar.' using errcode='22023';
 end if;
end $$;

-- The owner confirmed booking must remain blocked even before a model is published.
create or replace function pintart_private.anamnesis_booking_required(cid text)
returns boolean language sql stable set search_path to '' as $$
 select not exists(select 1 from pintart_private.form_records r where r.client_id=cid and r.kind='anamnesis' and r.status='submitted')
 or exists(select 1 from pintart_private.form_records r where r.client_id=cid and r.kind='anamnesis' and r.status='pending' and r.booking_required);
$$;
create or replace function pintart_private.forms_booking_required(cid text)
returns boolean language sql stable set search_path to '' as $$
 select pintart_private.anamnesis_booking_required(cid)
 or exists(select 1 from pintart_private.form_records r where r.client_id=cid and r.kind='customer_form' and r.status='pending' and r.booking_required);
$$;

revoke all on function pintart_private.ensure_published_anamnesis(text) from public,anon,authenticated;
revoke all on function pintart_private.forms_publish_anamnesis(jsonb) from public,anon,authenticated;
revoke all on function pintart_private.forms_sync_pending_anamnesis() from public,anon,authenticated;
revoke all on function pintart_private.forms_assert_revision(pintart_private.form_records,jsonb) from public,anon,authenticated;

CREATE OR REPLACE FUNCTION pintart_private.forms_record_view(r pintart_private.form_records, admin boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare f jsonb; fields jsonb:='[]'; a jsonb:='{}'; pics jsonb; val jsonb; opts jsonb;
begin
 for f in select value from jsonb_array_elements(r.fields) loop
  if admin or r.kind in ('anamnesis','customer_form') or (r.kind='technical' and r.shared and f->'client_visible'='true'::jsonb and f->>'type' in ('yesno','single','multi','product')) then
   fields:=fields||jsonb_build_array(case when admin then f else f-'reuse'-'product_ids'-'category' end);
   if r.answers ? (f->>'id') then a:=a||jsonb_build_object(f->>'id',r.answers->(f->>'id'));end if;
  end if;
 end loop;
 select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'caption',p.caption,'field_id',p.field_id,'created_at',p.created_at) order by p.field_id,p.ordinal),'[]'::jsonb) into pics
 from pintart_private.form_photos p where p.record_id=r.id and (admin or r.status='submitted' and (r.kind in ('anamnesis','customer_form') or r.photos_shared));
 return jsonb_build_object('id',r.id,'kind',r.kind,'title',case when admin or r.kind in ('anamnesis','customer_form') or r.shared then r.title else 'Registro fotográfico' end,'status',r.status,'appointment_id',case when admin or r.shared then r.appointment_id end,'service_id',case when admin or r.shared then r.service_id end,'created_at',r.created_at,'submitted_at',r.submitted_at,'fields',fields,'answers',a,'photos',pics,'shared',r.shared,'photos_shared',r.photos_shared)
  ||case when r.kind='anamnesis' then jsonb_build_object('template_revision',r.template_revision) else '{}'::jsonb end
  ||case when admin then jsonb_build_object('template_id',r.template_id,'template_revision',r.template_revision,'client_id',r.client_id,'submitted_by',r.submitted_by,'portal_publication',r.publication_at is not null) else '{}'::jsonb end;
end $function$
;

CREATE OR REPLACE FUNCTION pintart_private.forms_admin(action text, args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t pintart_private.form_templates%rowtype; r pintart_private.form_records%rowtype; ap pintart_core.appointments%rowtype; p pintart_private.form_photos%rowtype; cid text:=args->>'client_id'; rid uuid; tid uuid; rows jsonb; prev jsonb; f jsonb; v jsonb; cat uuid;
begin
 if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then raise exception 'Acesso administrativo com segundo fator obrigatório.' using errcode='42501';end if;
 if action='categories' then
  return coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'title',x.title) order by x.title,x.id) from pintart_private.form_categories x),'[]'::jsonb);
 elsif action='category_create' then
  if length(trim(coalesce(args->>'title',''))) not between 1 and 80 then raise exception 'Informe o nome da categoria (até 80 caracteres).' using errcode='22023';end if;
  insert into pintart_private.form_categories(title) values(trim(args->>'title')) on conflict do nothing returning id into cat;
  if cat is null then raise exception 'Já existe uma categoria com esse nome.' using errcode='22023';end if;
  return jsonb_build_object('id',cat,'title',trim(args->>'title'));
 elsif action in ('first_booking_setting','first_booking_setting_save') then
  return pintart_private.forms_first_booking_setting(action,args);
 elsif action='templates' then return coalesce((select jsonb_agg(to_jsonb(x) order by x.kind,x.title) from pintart_private.form_templates x where not x.archived),'[]'::jsonb);
 elsif action='template_publish' then
  return pintart_private.forms_publish_anamnesis(args);
 elsif action='template_save' then
  if length(trim(coalesce(args->>'title',''))) not between 1 and 100 then raise exception 'Informe o nome do modelo.' using errcode='22023';end if;
  perform pintart_private.forms_validate_template(args->>'kind',args->'fields');
  cat:=nullif(args->>'category_id','')::uuid;
  if cat is not null and not exists(select 1 from pintart_private.form_categories x where x.id=cat) then raise exception 'Categoria indisponível.' using errcode='22023';end if;
  if nullif(args->>'service_id','') is not null and (args->>'kind'<>'technical' or not exists(select 1 from pintart_core.services s where s.id=args->>'service_id')) then raise exception 'Procedimento inválido.' using errcode='22023';end if;
  if nullif(args->>'id','') is null then
   insert into pintart_private.form_templates(kind,title,service_id,fields,category_id) values(args->>'kind',trim(args->>'title'),nullif(args->>'service_id',''),args->'fields',cat) returning * into t;
  else
   update pintart_private.form_templates set title=trim(args->>'title'),service_id=nullif(args->>'service_id',''),fields=args->'fields',category_id=case when args?'category_id' then cat else category_id end,revision=revision+1,updated_at=now() where id=(args->>'id')::uuid and revision=(args->>'revision')::int and kind=args->>'kind' and not archived returning * into t;
   if not found then raise exception 'Modelo alterado em outro aparelho. Reabra para editar.' using errcode='22023';end if;
  end if;return to_jsonb(t);
 elsif action='template_archive' then
  -- Use the same scheduling lock as the policy save and registration.
  perform 1 from pintart_private.state_head where id=1 for update;
  if exists(select 1 from pintart_private.form_first_booking_setting s where s.id=1 and s.enabled and s.template_id=(args->>'id')::uuid) then
   raise exception 'Este modelo é usado na anamnese obrigatória para novas clientes. Escolha outro modelo ou desative a exigência antes de arquivá-lo.' using errcode='22023';
  end if;
  if exists(select 1 from pintart_private.form_templates where id=(args->>'id')::uuid and portal_published_at is not null) then
   raise exception 'Retire a anamnese do portal antes de arquivar o modelo.' using errcode='22023';
  end if;
  update pintart_private.form_templates set archived=true,updated_at=now() where id=(args->>'id')::uuid and revision=(args->>'revision')::int and not archived and portal_published_at is null;
  if not found then raise exception 'Modelo indisponível.' using errcode='22023';end if;return jsonb_build_object('ok',true);
 elsif action='due' then return coalesce((select jsonb_agg(to_jsonb(d) order by d.due_on) from pintart_private.forms_due() d),'[]'::jsonb);
 elsif action='backup' then
  return jsonb_build_object('form_categories',coalesce((select jsonb_agg(to_jsonb(x) order by x.id) from pintart_private.form_categories x),'[]'::jsonb),'form_first_booking_setting',coalesce((select jsonb_agg(to_jsonb(x)||jsonb_build_object('id',x.id::text)) from pintart_private.form_first_booking_setting x),'[]'::jsonb),'form_templates',coalesce((select jsonb_agg(to_jsonb(x)) from pintart_private.form_templates x),'[]'::jsonb),'form_records',coalesce((select jsonb_agg(to_jsonb(x)) from pintart_private.form_records x),'[]'::jsonb),'form_photos',coalesce((select jsonb_agg((to_jsonb(x)-'photo')||jsonb_build_object('photo_base64',replace(encode(x.photo,'base64'),E'\n',''))) from pintart_private.form_photos x),'[]'::jsonb));
 end if;
 if cid is null or not exists(select 1 from pintart_core.clients c where c.id=cid) then raise exception 'Cliente indisponível.' using errcode='22023';end if;
 if action='list' then
  perform pintart_private.ensure_published_anamnesis(cid);
  return coalesce((select jsonb_agg(pintart_private.forms_record_view(x,true) order by x.created_at desc) from pintart_private.form_records x where x.client_id=cid),'[]'::jsonb);
 elsif action='create' then
  if args->'require_before_booking'='true'::jsonb then perform 1 from pintart_private.state_head where id=1 for update;end if;
  select * into t from pintart_private.form_templates where id=(args->>'template_id')::uuid and not archived for share;
  if not found then raise exception 'Modelo indisponível.' using errcode='22023';end if;
  if args ? 'require_before_booking' and jsonb_typeof(args->'require_before_booking') is distinct from 'boolean' then raise exception 'Opção de bloqueio inválida.' using errcode='22023';end if;
  if args->'require_before_booking'='true'::jsonb then
   if t.kind not in ('anamnesis','customer_form') then raise exception 'Bloqueio disponível somente para fichas preenchidas pela cliente.' using errcode='22023';end if;
   -- Serialize activation with the existing customer scheduling transactions.
   perform 1 from pintart_private.state_head where id=1 for update;
  end if;
  if t.kind not in ('anamnesis','customer_form') then
   select * into ap from pintart_core.appointments x where x.id=args->>'appointment_id' and x.client_id=cid and x.status in ('Confirmado','Concluído');
   if not found or (t.service_id is not null and t.service_id<>ap.service_id) then raise exception 'Atendimento incompatível.' using errcode='22023';end if;
  end if;
  if t.kind in ('anamnesis','customer_form') and exists(select 1 from pintart_private.form_records x where x.client_id=cid and x.kind=t.kind and x.status='pending' and (t.kind='anamnesis' or x.template_id=t.id)) then raise exception 'Já existe uma ficha aguardando preenchimento.' using errcode='22023';end if;
  insert into pintart_private.form_records(client_id,appointment_id,service_id,kind,template_id,template_revision,title,fields,booking_required)
  values(cid,ap.id,ap.service_id,t.kind,t.id,t.revision,t.title,pintart_private.forms_snapshot(t.fields),coalesce(args->'require_before_booking'='true'::jsonb,false)) returning * into r;
  if t.kind in ('anamnesis','customer_form') then
   perform pintart_private.push_enqueue('form_request:'||r.id,'client',cid,'reminders','Pintart','Há uma nova ficha para preencher. Acesse o seu portal.','form_request',r.id::text,'pending',now(),now()+interval '24 hours');
  end if;
  return pintart_private.forms_record_view(r,true);
 end if;
 rid:=(args->>'id')::uuid;
 select * into r from pintart_private.form_records x where x.id=rid and x.client_id=cid for update;
 if not found then raise exception 'Ficha indisponível.' using errcode='22023';end if;
 if action='submit' then
  perform pintart_private.forms_assert_revision(r,args);
  return pintart_private.forms_submit(rid,cid,'admin',args->'answers',args->'photos');
 elsif action='cancel' then
  if r.status<>'pending' then raise exception 'Ficha já finalizada.' using errcode='22023';end if;
  if r.publication_at is not null and exists(select 1 from pintart_private.form_templates t where t.id=r.template_id and t.portal_published_at=r.publication_at) then
   raise exception 'Esta anamnese está publicada para todas as clientes. Retire a publicação no modelo para cancelá-la.' using errcode='22023';
  end if;
  update pintart_private.form_records set status='cancelled' where id=rid;return jsonb_build_object('ok',true);
 elsif action='visibility' then
  if r.kind in ('anamnesis','customer_form') or r.status<>'submitted' or jsonb_typeof(args->'shared') is distinct from 'boolean' or jsonb_typeof(args->'photos_shared') is distinct from 'boolean' then raise exception 'Permissão inválida.' using errcode='22023';end if;
  update pintart_private.form_records set shared=(kind='technical' and (args->>'shared')::boolean),photos_shared=(args->>'photos_shared')::boolean where id=rid;
  return jsonb_build_object('ok',true);
 elsif action='reuse' then
  if r.kind<>'technical' or r.status<>'pending' then raise exception 'Ficha indisponível.' using errcode='22023';end if;
  select x.answers into prev from pintart_private.form_records x where x.client_id=cid and x.kind='technical' and x.status='submitted' and x.service_id=r.service_id and x.id<>r.id order by x.submitted_at desc limit 1;
  rows:='{}';
  for f in select value from jsonb_array_elements(r.fields) loop
   v:=prev->(f->>'id');
   if v is not null and f->'reuse'='true'::jsonb and f->>'type' in ('yesno','single','multi','product') and
     (case f->>'type' when 'product' then exists(select 1 from jsonb_array_elements(f->'product_options') o where o->>'id'=v#>>'{}') when 'single' then f->'options' @> jsonb_build_array(v) when 'multi' then f->'options' @> v else v in ('"Sim"'::jsonb,'"Não"'::jsonb) end)
   then rows:=rows||jsonb_build_object(f->>'id',v);end if;
  end loop;return rows;
 elsif action='photo' then
  select * into p from pintart_private.form_photos x where x.record_id=rid and x.id=(args->>'photo_id')::uuid;
  if not found then raise exception 'Foto indisponível.' using errcode='22023';end if;return jsonb_build_object('base64',replace(encode(p.photo,'base64'),E'\n',''));
 end if;raise exception 'Operação inválida.' using errcode='22023';
end $function$
;

CREATE OR REPLACE FUNCTION pintart_private.forms_customer(token text, action text, args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s pintart_private.phone_portal_session%rowtype; r pintart_private.form_records%rowtype; p pintart_private.form_photos%rowtype; rid uuid;
begin
 if coalesce(token,'')!~'^[a-f0-9]{64}$' then return jsonb_build_object('session_expired',true);end if;
 select * into s from pintart_private.phone_portal_session where token_hash=sha256(convert_to(token,'UTF8')) for update;
 if not found or s.expires_at<=now() or s.last_used<=now()-interval '30 minutes' or not pintart_private.phone_portal_link_ok(s.client_id,s.user_id,s.revision,s.identity_hash) then return jsonb_build_object('session_expired',true);end if;
 update pintart_private.phone_portal_session set last_used=now() where token_hash=s.token_hash;
 if action in ('status','list') then perform pintart_private.ensure_published_anamnesis(s.client_id);end if;
 if action='status' then return jsonb_build_object('pending',(select count(*) from pintart_private.form_records x where x.client_id=s.client_id and x.kind in ('anamnesis','customer_form') and x.status='pending'),
  'anamnesis_pending',(select count(*) from pintart_private.form_records x where x.client_id=s.client_id and x.kind='anamnesis' and x.status='pending'),
  'anamnesis_required',pintart_private.anamnesis_booking_required(s.client_id));
 elsif action='list' then
  return coalesce((select jsonb_agg(pintart_private.forms_record_view(x,false) order by x.created_at desc) from pintart_private.form_records x where x.client_id=s.client_id and ((x.kind in ('anamnesis','customer_form') and x.status in ('pending','submitted')) or (x.status='submitted' and (x.shared or x.photos_shared)))),'[]'::jsonb);
 end if;
 rid:=(args->>'id')::uuid;
 if action='record_revision' then
  select * into r from pintart_private.form_records x where x.id=rid and x.client_id=s.client_id and x.kind='anamnesis';
  if not found then raise exception 'Ficha indisponível.' using errcode='22023';end if;
  return jsonb_build_object('status',r.status,'template_revision',r.template_revision);
 elsif action='submit' then
  select * into r from pintart_private.form_records x where x.id=rid and x.client_id=s.client_id and x.status='pending' for update;
  if not found then raise exception 'Ficha indisponível ou já enviada.' using errcode='22023';end if;
  perform pintart_private.forms_assert_revision(r,args);
  return pintart_private.forms_submit(rid,s.client_id,'client',args->'answers',args->'photos');
 elsif action='photo' then
  select * into r from pintart_private.form_records x where x.id=rid and x.client_id=s.client_id and x.status='submitted' and (x.kind in ('anamnesis','customer_form') or x.photos_shared);
  if not found then raise exception 'Foto indisponível.' using errcode='22023';end if;
  select * into p from pintart_private.form_photos x where x.record_id=rid and x.id=(args->>'photo_id')::uuid;
  if not found then raise exception 'Foto indisponível.' using errcode='22023';end if;return jsonb_build_object('base64',replace(encode(p.photo,'base64'),E'\n',''));
 end if;raise exception 'Operação inválida.' using errcode='22023';
end $function$
;

CREATE OR REPLACE FUNCTION pintart_private.portal_gateway(action text, args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cid text; result jsonb; p jsonb; d date; sid text; reqs jsonb; revised jsonb; t jsonb; alt text; deadline jsonb; sv pintart_core.services%rowtype; cl pintart_core.clients%rowtype;
begin
 if jsonb_typeof(args) is distinct from 'object' or octet_length(args::text)>12000 then raise exception 'Dados inválidos.' using errcode='22023';end if;
 if action in ('repair_options','repair_quote','repair_apply') then return pintart_private.customer_repair_action(action,args);end if;
 if action in ('catalog','mine','slots','request','wait_join','wait_accept','admin_list','admin_decide','admin_waitlist','admin_wait_refresh','deposit_details','deposit_claim','cancel','change_slots','change_request') then
  -- Authenticate before the expiry writer and use the same scheduling lock.
  if action like 'admin_%' then
   if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then raise exception 'Acesso administrativo obrigatório.' using errcode='42501';end if;
  elsif pintart_private.portal_identity() is null then raise exception 'Acesso negado.' using errcode='42501';end if;
  perform pintart_private.expire_payment_reservations();
 end if;
 if action='admin_events' then
 if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then raise exception 'Segundo fator administrativo obrigatório.' using errcode='42501';end if;
 return coalesce((select jsonb_agg(x order by x->>'created_at' desc) from (select jsonb_build_object('id',e.id,'client',coalesce(c.name,'Cliente'),'client_id',e.client_id,'title',e.title,'kind',e.kind,'message',e.message,'created_at',e.created_at) x from pintart_private.portal_activity e left join pintart_core.clients c on c.id=e.client_id order by e.created_at desc limit 250) z),'[]'::jsonb);
 end if;
 if action='admin_product_metrics' then return pintart_private.portal_product_report(args);end if;
 if action='product_event' then return pintart_private.portal_record_product(pintart_private.portal_identity(),args);end if;
 if action='admin_acceptances' then
  if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then raise exception 'Segundo fator administrativo obrigatório.' using errcode='42501';end if;
  return coalesce((select jsonb_agg(q.item order by q.item->>'accepted_at' desc) from
    (select jsonb_build_object('name',c.name,'kind',a.kind,'content',a.content,'accepted_at',a.accepted_at) item from pintart_private.portal_acknowledgments a join pintart_core.clients c on c.id=a.client_id where (args->>'client_id' is null or c.id=args->>'client_id') order by a.accepted_at desc limit 250) q),'[]'::jsonb);
 end if;
 if action in ('requirements','accept_requirements','slots','request','wait_join','wait_accept','change_slots','change_request') then
  cid:=pintart_private.portal_identity();
  if cid is null then raise exception 'Acesso negado.' using errcode='42501';end if;
  if action in ('slots','request','wait_join','wait_accept','change_request') then perform 1 from pintart_private.state_head where id=1 for update;else perform 1 from pintart_private.state_head where id=1 for share;end if;
  if action in ('slots','wait_join','change_slots','request','wait_accept','change_request') and (action<>'change_request' or args->>'kind'='reschedule') then
   select payload into strict p from public.pintart_state where id=1;
   if pintart_private.forms_booking_required(cid) then
    if pintart_private.anamnesis_booking_required(cid) then
     if not exists(select 1 from pintart_private.form_records r where r.client_id=cid and r.kind='anamnesis' and r.status='pending') and not exists(select 1 from pintart_private.form_templates t where t.kind='anamnesis' and t.portal_published_at is not null and not t.archived) then
      raise exception 'Sua anamnese aguarda publicação da Raquel. Você poderá agendar após preencher a ficha.' using errcode='22023';
     end if;
     raise exception 'Preencha sua anamnese antes de agendar.' using errcode='22023';
    end if;
    raise exception 'Preencha a ficha solicitada antes de agendar.' using errcode='22023';
   end if;
   if pintart_private.online_booking_blocked(p,cid) then
    if action='wait_accept' then raise exception 'Oferta indisponível ou expirada.' using errcode='22023';end if;
    if action='change_request' then raise exception 'Novo horário indisponível.' using errcode='22023';end if;
    raise exception 'Agendamento online indisponível no momento. Fale com a Raquel para marcar seu horário.' using errcode='22023';
   end if;
  end if;
  reqs:=pintart_private.portal_requirements(cid);
  if action='requirements' then return reqs;end if;
  if action='accept_requirements' then
   perform pintart_private.portal_accept_items(cid,reqs,args->'accepted');return jsonb_build_object('ok',true);
  end if;
  if jsonb_array_length(reqs)>0 then raise exception 'Leia e confirme os termos e comunicados atualizados antes de agendar.' using errcode='22023';end if;
 end if;
 if action in ('slots','request','wait_join') and nullif(args->>'inspiration_id','') is not null then select payload into p from public.pintart_state where id=1;perform pintart_private.require_inspiration_addons(p,args);end if;
 if action in ('slots','request','wait_accept') then perform pintart_private.refresh_waitlist();end if;
 if action in ('slots','request') then
  d:=(args->>'date')::date;sid:=args->>'service_id';
  select payload into p from public.pintart_state where id=1;
  -- Return a deadline decision before a quote can fail on a shorter maintenance tier.
  if action='slots' then
   select * into sv from pintart_core.services where id=sid and active and pintart_private.portal_category_visible(p,sid);
   select * into cl from pintart_core.clients where id=cid;
   if sv.id is not null and cl.id is not null and pintart_private.service_item(p,sid)->'addonOnly' is distinct from 'true'::jsonb
      and sv.maximum_days>0 and cl.last_visit is not null and d>cl.last_visit+sv.maximum_days then
    deadline:=jsonb_build_object('elapsed_days',d-cl.last_visit,'maximum_days',sv.maximum_days,'last_valid_date',cl.last_visit+sv.maximum_days);
    alt:=pintart_private.maintenance_replacement_id(p,sid,d-cl.last_visit);
    if alt is not null and exists(select 1 from pintart_core.services a where a.id=alt and a.active and a.maximum_days>=d-cl.last_visit and pintart_private.portal_category_visible(p,a.id)) then
     begin
      t:=pintart_private.portal_quote(p,cid,alt,d);
      deadline:=deadline||jsonb_build_object('replacement',jsonb_build_object('id',alt,'name',t->>'name','price',t->'price','duration',t->'duration'));
     exception when sqlstate '22023' then
      -- The candidate must also satisfy the existing online booking rules.
      null;
     end;
    end if;
    return jsonb_build_object('maintenance_deadline',deadline,'replacement',deadline->'replacement','slots','[]'::jsonb);
   end if;
  end if;
  revised:=pintart_private.portal_price_item(sid,d);
  if action='request' and revised is not null and not exists(select 1 from pintart_private.portal_acknowledgments a where a.client_id=cid and a.kind='price' and a.subject_id=revised->>'id' and a.version=revised->>'version') then
   if args->>'price_ack' is distinct from revised->>'version' then raise exception 'Confirme a ciência do reajuste programado antes de solicitar o horário.' using errcode='22023';end if;
   insert into pintart_private.portal_acknowledgments(client_id,kind,subject_id,version,content) values(cid,'price',revised->>'id',revised->>'version',revised) on conflict(client_id,kind,subject_id,version) do nothing;
  end if;
 end if;
 if action='catalog' then perform pintart_private.ensure_published_anamnesis(pintart_private.portal_identity());end if;
 result:=pintart_private.portal_loyalty_wait(action,args);
 if action='mine' then
  select payload into p from public.pintart_state where id=1;
  select coalesce(jsonb_agg(x||jsonb_build_object('tracking',pintart_private.appointment_public_tracking(pintart_private.portal_identity(),x->>'id'),'timeline',pintart_private.appointment_public_timeline(pintart_private.portal_identity(),x->>'id'),'duration',ap->'duration','repair_addons',pintart_private.customer_repair_public_lines(p,ap),'can_repair',coalesce(x->'can_change'='true'::jsonb,false)) order by ord),'[]') into t
   from jsonb_array_elements(coalesce(result->'appointments','[]')) with ordinality items(x,ord)
   join lateral (select j ap from jsonb_array_elements(p->'appointments') j where j->>'id'=x->>'id' and j->>'client'=pintart_private.portal_identity()) a on true;
  result:=jsonb_set(result,'{appointments}',t);
 end if;
 if action='catalog' then
  select payload into p from public.pintart_state where id=1;
  result:=result||jsonb_build_object('content',pintart_private.portal_content(),'open_months',coalesce(p#>'{settings,openMonths}','["2026-12"]'::jsonb),
    'studio_open',result->'open','self_booking_allowed',not pintart_private.online_booking_blocked(p,pintart_private.portal_identity()),
    'anamnesis_required',pintart_private.anamnesis_booking_required(pintart_private.portal_identity()),
    'anamnesis_available',exists(select 1 from pintart_private.form_records r where r.client_id=pintart_private.portal_identity() and r.kind='anamnesis' and r.status='pending'),
    'booking_form_required',pintart_private.forms_booking_required(pintart_private.portal_identity()));
  if pintart_private.online_booking_blocked(p,pintart_private.portal_identity()) then result:=result||jsonb_build_object('open',false,'wait_open',false);end if;
  return result;
 end if;
 if action='slots' then
  if revised is not null and not exists(select 1 from pintart_private.portal_acknowledgments a where a.client_id=cid and a.kind='price' and a.subject_id=revised->>'id' and a.version=revised->>'version') then result:=result||jsonb_build_object('price_ack',revised);end if;
  if p#>'{settings,group}'='true'::jsonb and jsonb_array_length(coalesce(result->'slots','[]'::jsonb))>0 then
   select coalesce(jsonb_agg(x.time order by x.time),'[]'::jsonb) into t from jsonb_array_elements_text(result->'slots') x(time) where exists(
     select 1 from pintart_core.appointments a where a.appointment_date=d and a.status in ('Pendente','Confirmado')
      and (a.start_time+a.duration_minutes*interval '1 minute'=x.time::time or x.time::time+(result->>'duration')::int*interval '1 minute'=a.start_time));
   if jsonb_array_length(t)=0 then t:=jsonb_build_array(result->'slots'->0);end if;
   result:=result||jsonb_build_object('recommended',t);
  end if;
 end if;
 return result;
end $function$
;

CREATE OR REPLACE FUNCTION pintart_private.customer_workspace(token text, action text, args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare s pintart_private.phone_portal_session%rowtype; c pintart_core.clients%rowtype; d pintart_private.customer_details%rowtype;
 u pintart_private.customer_inspiration_uploads%rowtype; cid text; admin boolean:=false; out jsonb; ident jsonb; proposed jsonb;
 nm text; ph text; dob date; em text; cpfval text; en text; ep text; delta numeric; why text; raw bytea; ref_kind text; sid text;
 p jsonb; v integer; vals jsonb; keyid uuid; expected numeric; offer_data jsonb; base_amount numeric; surcharge numeric; mode text;
begin
 if jsonb_typeof(args) is distinct from 'object' or octet_length(args::text)>220000 then raise exception 'Dados inválidos.' using errcode='22023';end if;
 if left(coalesce(action,''),6)='admin_' then
  if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then raise exception 'Segundo fator administrativo obrigatório.' using errcode='42501';end if;
  admin:=true; cid:=args->>'client_id';
 else
  if coalesce(token,'')!~'^[a-f0-9]{64}$' then return jsonb_build_object('session_expired',true);end if;
  select * into s from pintart_private.phone_portal_session where token_hash=sha256(convert_to(token,'UTF8')) for update;
  if not found or s.expires_at<=now() or s.last_used<=now()-interval '30 minutes' or not pintart_private.phone_portal_link_ok(s.client_id,s.user_id,s.revision,s.identity_hash)
  then return jsonb_build_object('session_expired',true);end if;
  cid:=s.client_id;
  update pintart_private.phone_portal_session set last_used=now() where token_hash=s.token_hash;
 end if;
 if cid is not null then select * into c from pintart_core.clients where id=cid;if not found then raise exception 'Cadastro indisponível.' using errcode='22023';end if;end if;
 if action='financial_history' and not admin then
  if args ? 'client_id' or (args ? 'offset' and coalesce(args->>'offset','') !~ '^[0-9]{1,6}$') then raise exception 'Consulta inválida.' using errcode='22023';end if;
  return pintart_private.customer_financial_history(cid,coalesce((args->>'offset')::integer,0));
 end if;
 if action='special_list' and not admin then
  return coalesce((select jsonb_agg(to_jsonb(r)-'client_id' order by r.created_at desc) from pintart_private.special_schedule_requests r where r.client_id=cid),'[]'::jsonb);
 elsif action='special_submit' and not admin then
  if pintart_private.forms_booking_required(cid) then raise exception 'Preencha a anamnese e demais fichas obrigatórias antes de solicitar um horário.' using errcode='22023';end if;
  if coalesce(args->>'date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or coalesce(args->>'time','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or length(trim(coalesce(args->>'message',''))) not between 3 and 500 then raise exception 'Informe data, horário e motivo do pedido.' using errcode='22023';end if;
  if (args->>'date')::date+(args->>'time')::time <= (now() at time zone 'America/Sao_Paulo') or (args->>'date')::date > (now() at time zone 'America/Sao_Paulo')::date+730 then raise exception 'Escolha um horário futuro nos próximos 24 meses.' using errcode='22023';end if;
  if (select count(*) from pintart_private.special_schedule_requests r where r.client_id=cid and r.status='Pendente')>=10 then raise exception 'Aguarde a resposta aos seus pedidos pendentes.' using errcode='22023';end if;
  insert into pintart_private.special_schedule_requests(client_id,desired_date,desired_time,message) values(cid,(args->>'date')::date,(args->>'time')::time,trim(args->>'message')) on conflict (client_id,desired_date,desired_time) where status='Pendente' do nothing;
  if not found then raise exception 'Já existe um pedido pendente para este horário.' using errcode='22023';end if;
  return jsonb_build_object('ok',true);
 elsif action='admin_special_list' and admin then
  return coalesce((select jsonb_agg(to_jsonb(r)||jsonb_build_object('client',cl.name,'phone',cl.phone) order by (r.status='Pendente') desc,r.created_at desc) from pintart_private.special_schedule_requests r join pintart_core.clients cl on cl.id=r.client_id),'[]'::jsonb);
 elsif action='admin_special_reply' and admin then
  if coalesce(args->>'status','') not in ('Aprovado','Recusado','Respondido') or length(trim(coalesce(args->>'reply',''))) not between 2 and 1000 then raise exception 'Informe uma resposta válida.' using errcode='22023';end if;
  IF args->>'status'='Aprovado' THEN
   base_amount:=(args->>'base_amount')::numeric; surcharge:=(args->>'surcharge')::numeric; mode:=args->>'surcharge_kind';
   IF base_amount IS NULL OR base_amount<=0 OR base_amount>100000 OR surcharge IS NULL OR surcharge<0 OR surcharge>100000 OR coalesce(mode,'') NOT IN ('percent','fixed') OR (mode='percent' AND surcharge>1000) THEN RAISE EXCEPTION 'Informe valor e acréscimo válidos.' USING errcode='22023'; END IF;
   offer_data:=jsonb_build_object('base_amount',base_amount,'surcharge',surcharge,'kind',mode,'total',round(base_amount+case when mode='percent' then base_amount*surcharge/100 else surcharge end,2));
  END IF;
  update pintart_private.special_schedule_requests set status=args->>'status',reply=trim(args->>'reply'),responded_at=now(),offer=offer_data where id=(args->>'id')::uuid and status='Pendente';
  if not found then raise exception 'Pedido já respondido ou não encontrado.' using errcode='22023';end if;
  return jsonb_build_object('ok',true);
 elsif action='special_decision' and not admin then
  if args->>'decision'='Aceita' and pintart_private.forms_booking_required(cid) then raise exception 'Preencha a anamnese e demais fichas obrigatórias antes de aceitar o horário.' using errcode='22023';end if;
  IF coalesce(args->>'decision','') NOT IN ('Aceita','Recusada') THEN RAISE EXCEPTION 'Decisão inválida.' USING errcode='22023'; END IF;
  UPDATE pintart_private.special_schedule_requests SET customer_decision=args->>'decision' WHERE id=(args->>'id')::uuid AND client_id=cid AND offer IS NOT NULL AND status='Aprovado' AND customer_decision IS NULL AND desired_date+desired_time>now() at time zone 'America/Sao_Paulo';
  IF NOT FOUND THEN RAISE EXCEPTION 'Proposta indisponível ou já respondida.' USING errcode='22023'; END IF;
  INSERT INTO pintart_private.portal_activity(client_id,kind,title,message) VALUES(cid,'special_schedule_requests','Proposta de horário especial','Proposta '||(args->>'decision'));
  return jsonb_build_object('ok',true);
 elsif admin and action='admin_balances' then
  return coalesce((select jsonb_agg(jsonb_build_object('id',cl.id,'name',cl.name)||pintart_private.customer_balance_summary(cl.id) order by cl.name) from pintart_core.clients cl),'[]'::jsonb);
 elsif admin and action='admin_pending' then
  return coalesce((select jsonb_agg(jsonb_build_object('id',cl.id,'name',cl.name,'requested_at',det.updated_at) order by det.updated_at) from pintart_private.customer_details det join pintart_core.clients cl on cl.id=det.client_id where det.pending is not null),'[]'::jsonb);
 elsif action in ('profile','admin_profile') then
  if cid is null then raise exception 'Selecione a cliente.' using errcode='22023';end if;
  select * into d from pintart_private.customer_details where client_id=cid;
  return pintart_private.customer_identity_fields(c)||jsonb_build_object('cpf',case when admin then d.cpf when d.cpf is not null then '***.***.***-'||right(d.cpf,2) else null end,
  'emergency_name',coalesce(d.emergency_name,''),'emergency_phone',coalesce(d.emergency_phone,''),'pending',case when admin then d.pending else d.pending->'new' end,
  'financial',pintart_private.customer_balance_summary(cid));
 elsif action in ('profile_save','admin_details_save') then
  if cid is null then raise exception 'Selecione a cliente.' using errcode='22023';end if;
  select * into c from pintart_core.clients where id=cid for update;
  select * into d from pintart_private.customer_details where client_id=cid for update;
  cpfval:=nullif(regexp_replace(coalesce(args->>'cpf',''),'[^0-9]','','g'),'');
  if cpfval is not null and not pintart_private.valid_profile_cpf(cpfval) then raise exception 'CPF inválido.' using errcode='22023';end if;
  if args->>'cpf' is not null and cpfval is null and trim(args->>'cpf')<>'' then raise exception 'CPF inválido.' using errcode='22023';end if;
  en:=trim(coalesce(args->>'emergency_name',''));ep:=trim(coalesce(args->>'emergency_phone',''));
  if ep<>'' then ep:=pintart_private.phone_login_normalize(ep);end if;
  if length(en)>120 or ep is null or ((en='')<>(ep='')) then raise exception 'Informe nome e telefone válidos do contato de emergência (ou deixe ambos vazios).' using errcode='22023';end if;
  if not admin then
   nm:=trim(coalesce(args->>'name',''));ph:=pintart_private.phone_login_normalize(args->>'phone');
   em:=lower(trim(coalesce(args->>'email','')));
   if length(nm) not between 3 and 120 or ph is null or coalesce(args->>'birth','')!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
    or length(em)>254 or (em<>'' and (em!~'^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' or em like '%.invalid')) then raise exception 'Confira nome, telefone, nascimento e e-mail.' using errcode='22023';end if;
   begin dob:=(args->>'birth')::date;exception when others then raise exception 'Data de nascimento inválida.' using errcode='22023';end;
   if dob<date '1900-01-01' or dob>(now() at time zone 'America/Sao_Paulo')::date then raise exception 'Data de nascimento inválida.' using errcode='22023';end if;
   ident:=pintart_private.customer_identity_fields(c);
   proposed:=jsonb_build_object('name',nm,'phone',ph,'birth',dob,'email',em);
   if ident is distinct from proposed then
    if exists(select 1 from pintart_core.clients cl where cl.id<>cid and (cl.phone=ph or (em<>'' and cl.email=em) or (lower(trim(cl.name))=lower(nm) and cl.birth_date=dob)))
     then raise exception 'Não foi possível solicitar os dados. Verifique com o estúdio.' using errcode='22023';end if;
    vals:=jsonb_build_object('base',ident,'new',proposed,'request_id',gen_random_uuid());
   else vals:=null;end if;
  else vals:=d.pending;end if;
  -- A blank CPF on the customer form means retain the masked document. Master may explicitly clear.
  if not admin and cpfval is null then cpfval:=d.cpf;end if;
  begin
   insert into pintart_private.customer_details(client_id,cpf,emergency_name,emergency_phone,pending)
   values(cid,cpfval,en,ep,vals)
   on conflict(client_id) do update set cpf=excluded.cpf,emergency_name=excluded.emergency_name,emergency_phone=excluded.emergency_phone,pending=excluded.pending,updated_at=now();
  exception when unique_violation then raise exception 'Não foi possível salvar o CPF. Verifique com o estúdio.' using errcode='22023';end;
  return jsonb_build_object('ok',true,'pending',vals is not null);
 elsif admin and action in ('admin_approve_profile','admin_reject_profile') then
  if cid is null then raise exception 'Selecione a cliente.' using errcode='22023';end if;
  perform 1 from pintart_private.state_head where id=1 for update;
  select * into c from pintart_core.clients where id=cid;
  select * into d from pintart_private.customer_details where client_id=cid for update;
  if d.pending is null or d.pending->>'request_id' is distinct from args->>'request_id' then raise exception 'Pedido atualizado. Consulte novamente.' using errcode='22023';end if;
  if action='admin_approve_profile' then
   if pintart_private.customer_identity_fields(c) is distinct from d.pending->'base' then raise exception 'Cadastro alterado desde o pedido. Recuse e solicite novo envio.' using errcode='22023';end if;
   proposed:=d.pending->'new';ph:=proposed->>'phone';em:=proposed->>'email';dob:=(proposed->>'birth')::date;nm:=proposed->>'name';
   if exists(select 1 from pintart_core.clients cl where cl.id<>cid and (cl.phone=ph or (em<>'' and cl.email=em) or (lower(trim(cl.name))=lower(nm) and cl.birth_date=dob)))
    or exists(select 1 from auth.users au join pintart_private.admins ad on ad.user_id=au.id where lower(au.email)=em) then raise exception 'Conflito de cadastro. Verifique os dados.' using errcode='22023';end if;
   if em='' then em:=case when c.email like '%@pintart.invalid' then c.email else 'portal-'||cid||'@pintart.invalid' end;end if;
   select payload,version into p,v from public.pintart_state where id=1;
   select jsonb_agg(case when j->>'id'=cid then
    j||jsonb_build_object('name',nm,'phone',ph,'birth',dob,'email',em)
    ||case when c.email is distinct from em then '{"emailNotifications":false,"maintenanceEmailConsent":false}'::jsonb else '{}'::jsonb end
    ||case when c.phone is distinct from ph then '{"consent":false}'::jsonb else '{}'::jsonb end
    else j end order by ord) into vals from jsonb_array_elements(p->'clients') with ordinality x(j,ord);
   out:=pintart_private.admin_state_dispatch('save',jsonb_build_object('version',v,'patch',jsonb_build_object('clients',vals),'remove','[]'::jsonb));
   -- A changed phone/birth invalidates existing sessions via the existing identity fingerprint.
   -- Legacy email links cannot authenticate when their bound email no longer matches the client.
  else out:=jsonb_build_object('ok',true);end if;
  update pintart_private.customer_details set pending=null,updated_at=now() where client_id=cid;
  return out;
 elsif action='overview' then
  return pintart_private.customer_balance_summary(cid)||jsonb_build_object('cashback',c.cashback,'appointments',coalesce((
    select jsonb_agg(jsonb_build_object('id',a.id,'service',sv.name,'date',a.appointment_date,'time',to_char(a.start_time,'HH24:MI'),'price',a.price,'status',a.status) order by a.appointment_date,a.start_time)
    from (select * from pintart_core.appointments where client_id=cid and status in ('Pendente','Confirmado') and appointment_date+start_time>=now() at time zone 'America/Sao_Paulo' order by appointment_date,start_time limit 30) a
    join pintart_core.services sv on sv.id=a.service_id),'[]'::jsonb));
 elsif admin and action in ('admin_balance','admin_balance_add') then
  if cid is null then raise exception 'Selecione a cliente.' using errcode='22023';end if;
  if action='admin_balance_add' then
   perform pg_advisory_xact_lock(hashtextextended('pintart_balance:'||cid,0));
   if coalesce(args->>'amount','')!~'^-?[0-9]{1,8}(\.[0-9]{1,2})?$' then raise exception 'Valor inválido.' using errcode='22023';end if;
   delta:=(args->>'amount')::numeric;why:=trim(coalesce(args->>'reason',''));
   if delta=0 or length(why) not between 1 and 300 then raise exception 'Informe um valor e motivo.' using errcode='22023';end if;
   keyid:=(args->>'event_id')::uuid;
   if exists(select 1 from pintart_private.customer_balance_events ev where ev.id=keyid and (ev.client_id<>cid or ev.amount<>delta or ev.reason<>why)) then raise exception 'Evento inválido.' using errcode='22023';end if;
   if not exists(select 1 from pintart_private.customer_balance_events where id=keyid) then
    expected:=(args->>'expected_balance')::numeric;
    if expected is distinct from (pintart_private.customer_balance_summary(cid)->>'balance')::numeric then raise exception 'Saldo alterado. Atualize antes de registrar.' using errcode='22023';end if;
    insert into pintart_private.customer_balance_events(id,client_id,amount,reason,actor) values(keyid,cid,delta,why,auth.uid());
   end if;
  end if;
  return pintart_private.customer_balance_summary(cid)||jsonb_build_object('events',coalesce((select jsonb_agg(jsonb_build_object('id',z.id,'amount',z.amount,'reason',z.reason,'created_at',z.created_at) order by z.created_at desc) from (select * from pintart_private.customer_balance_events where client_id=cid order by created_at desc limit 100) z),'[]'::jsonb));
 elsif action='inspirations' then
  return jsonb_build_object(
    'album_categories',pintart_core.reconstruct_state()#>'{settings,inspirationAlbumTabs}',
    'hidden_catalog_categories',case when jsonb_typeof(pintart_core.reconstruct_state()#>'{settings,hiddenServicePhotoCategories}')='array' then pintart_core.reconstruct_state()#>'{settings,hiddenServicePhotoCategories}' else null end,
    'studio',coalesce((select jsonb_agg(jsonb_build_object('id',row_id,'kind','studio','title',left(attributes->>'name',150),'caption',left(attributes->>'desc',2000),'category',left(attributes->>'cat',60),'album_tab_ids',case when jsonb_typeof(attributes->'albumTabIds')='array' then attributes->'albumTabIds' else null end,'service_id',case when exists(select 1 from pintart_core.services sv where sv.id=attributes->>'serviceId' and sv.active) then attributes->>'serviceId' else null end,'service_example',nullif(attributes->>'serviceId','') is not null and coalesce(attributes->>'galleryRole','')<>'inspiration','service_linked',nullif(attributes->>'serviceId','') is not null or attributes ? 'inspirationLinks','inspiration_links',case when attributes ? 'inspirationLinks' then attributes->'inspirationLinks' else null end,'inspiration_addons',coalesce(attributes->'inspirationAddons','[]'::jsonb),'image',case when attributes->>'image'~'^https://[^[:space:]]+$' then left(attributes->>'image',2000) else '' end) order by ordinal) from pintart_core.flex_records where collection='gallery' and attributes->'active'='true'::jsonb),'[]'::jsonb),
    'shared',coalesce((select jsonb_agg(jsonb_build_object('id',id,'kind','shared','title',title,'caption',caption) order by created_at desc) from (select * from pintart_private.customer_inspiration_uploads where published order by created_at desc limit 100) z),'[]'::jsonb),
    'uploads',coalesce((select jsonb_agg(jsonb_build_object('id',id,'kind','upload','title',title,'caption',caption,'published',published,'allow_publish',allow_publish) order by created_at desc) from pintart_private.customer_inspiration_uploads where client_id=cid),'[]'::jsonb),
    'favorites',coalesce((select jsonb_agg(jsonb_build_object('id',f.source_id,'kind',f.kind) order by f.created_at desc) from pintart_private.customer_inspiration_favorites f where f.client_id=cid),'[]'::jsonb));
 elsif action='favorite' then
  ref_kind:=args->>'kind';sid:=args->>'id';
  if coalesce(ref_kind,'') not in ('studio','shared') or sid is null or length(sid)>150 then raise exception 'Referência inválida.' using errcode='22023';end if;
  if args->'save'='false'::jsonb then delete from pintart_private.customer_inspiration_favorites f where f.client_id=cid and f.kind=ref_kind and f.source_id=sid;
  else
   if not ((ref_kind='studio' and exists(select 1 from pintart_core.flex_records where collection='gallery' and row_id=sid and attributes->'active'='true'::jsonb))
    or (ref_kind='shared' and exists(select 1 from pintart_private.customer_inspiration_uploads where id::text=sid and published))) then raise exception 'Referência indisponível.' using errcode='22023';end if;
   if (select count(*) from pintart_private.customer_inspiration_favorites where client_id=cid)>=100 then raise exception 'Limite de 100 referências salvas.' using errcode='22023';end if;
   insert into pintart_private.customer_inspiration_favorites(client_id,kind,source_id) values(cid,ref_kind,sid) on conflict do nothing;
  end if;
  return jsonb_build_object('ok',true);
 elsif action='upload' then
  nm:=trim(coalesce(args->>'title',''));why:=trim(coalesce(args->>'caption',''));
  if length(nm) not between 1 and 120 or length(why)>500 or coalesce(args->>'photo','')!~'^[A-Za-z0-9+/=]+$' then raise exception 'Foto ou descrição inválida.' using errcode='22023';end if;
  begin raw:=decode(args->>'photo','base64');exception when others then raise exception 'Foto inválida.' using errcode='22023';end;
  if octet_length(raw) not between 4 and 150000 or substring(raw from 1 for 3)<>decode('ffd8ff','hex') or substring(raw from octet_length(raw)-1 for 2)<>decode('ffd9','hex') then raise exception 'Envie uma imagem JPEG de até 150 KB.' using errcode='22023';end if;
  perform pg_advisory_xact_lock(hashtextextended('pintart_private_inspiration_quota',0));
  if (select count(*) from pintart_private.customer_inspiration_uploads where client_id=cid)>=12 or (select coalesce(sum(octet_length(photo)),0) from pintart_private.customer_inspiration_uploads)+octet_length(raw)>40000000
  then raise exception 'Limite de fotos atingido. Exclua uma foto antes de continuar.' using errcode='22023';end if;
  insert into pintart_private.customer_inspiration_uploads(client_id,title,caption,photo,allow_publish) values(cid,nm,why,raw,coalesce(args->'allow_publish'='true'::jsonb,false));
  return jsonb_build_object('ok',true);
 elsif action in ('image','admin_image') then
  select * into u from pintart_private.customer_inspiration_uploads where id::text=args->>'id' and (admin or client_id=cid or published);
  if not found then raise exception 'Imagem indisponível.' using errcode='22023';end if;
  return jsonb_build_object('photo',replace(encode(u.photo,'base64'),E'\n',''));
 elsif action='delete_upload' then
  delete from pintart_private.customer_inspiration_favorites where kind='shared' and source_id=args->>'id' and exists(select 1 from pintart_private.customer_inspiration_uploads where id::text=args->>'id' and client_id=cid);
  delete from pintart_private.customer_inspiration_uploads where id::text=args->>'id' and client_id=cid;
  if not found then raise exception 'Imagem indisponível.' using errcode='22023';end if;return jsonb_build_object('ok',true);
 elsif admin and action='admin_inspirations' then
  return coalesce((select jsonb_agg(jsonb_build_object('id',u0.id,'client',cl.name,'title',u0.title,'caption',u0.caption,'allow_publish',u0.allow_publish,'published',u0.published,'created_at',u0.created_at) order by u0.created_at desc)
   from (select * from pintart_private.customer_inspiration_uploads where cid is null or client_id=cid order by created_at desc limit 200) u0 join pintart_core.clients cl on cl.id=u0.client_id),'[]'::jsonb);
 elsif admin and action='admin_publish' then
  select * into u from pintart_private.customer_inspiration_uploads where id::text=args->>'id' for update;
  if not found or (args->'publish'='true'::jsonb and not u.allow_publish) then raise exception 'Imagem indisponível ou sem autorização para publicar.' using errcode='22023';end if;
  update pintart_private.customer_inspiration_uploads set published=coalesce(args->'publish'='true'::jsonb,false) where id=u.id;
  return jsonb_build_object('ok',true);
 end if;
 raise exception 'Operação inválida.' using errcode='22023';
end $function$
;

CREATE OR REPLACE FUNCTION pintart_private.forms_directory(action text, args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare k text:=args->>'kind'; st text:=coalesce(args->>'status',''); q text:=lower(trim(coalesce(args->>'search',''))); cat text:=coalesce(args->>'category_id','');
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
 if action<>'directory' or coalesce(k,'') not in ('anamnesis','customer_form','technical','photos')
 or st not in ('','pending','submitted','cancelled') or length(q)>120
 or (cat not in ('','uncategorized') and cat !~ '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$')
 or coalesce(args->>'offset','0') !~ '^[0-9]{1,6}$' then
  raise exception 'Filtro inválido.' using errcode='22023';end if;
 pos:=coalesce((args->>'offset')::int,0);
 -- List only metadata. Answers, photographs and internal notes are retrieved on explicit record open.
 with filtered as (
  select x.id,x.client_id,coalesce(c.name,'Cliente arquivada') client_name,x.title,x.kind,x.status,
   x.created_at,x.submitted_at,x.template_revision,x.shared,x.photos_shared,(x.publication_at is not null and x.publication_at=t.portal_published_at) as portal_publication,s.name service_name,a.appointment_date,t.category_id,fc.title category_title
  from pintart_private.form_records x
  join pintart_private.form_templates t on t.id=x.template_id
  left join pintart_private.form_categories fc on fc.id=t.category_id
  left join pintart_core.clients c on c.id=x.client_id
  left join pintart_core.services s on s.id=x.service_id
  left join pintart_core.appointments a on a.id=x.appointment_id and a.client_id=x.client_id
  where x.kind=k and (st='' or x.status=st)
  and (cat='' or (cat='uncategorized' and t.category_id is null) or t.category_id::text=cat)
  and (q='' or strpos(lower(concat_ws(' ',c.name,x.title,s.name)),q)>0)
 ), paged as (
  select * from filtered order by created_at desc,id desc limit lim offset pos
 )
 select (select count(*) from filtered),coalesce((select jsonb_agg(to_jsonb(p) order by p.created_at desc,p.id desc) from paged p),'[]'::jsonb)
 into total,result;
 return jsonb_build_object('records',result,'total',total,'offset',pos,'limit',lim);
end $function$
;
