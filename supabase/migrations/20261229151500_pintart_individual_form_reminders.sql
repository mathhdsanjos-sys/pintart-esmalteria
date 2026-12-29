-- Targeted form reminders; existing records, bookings and notification permissions are unchanged.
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
 elsif action='remind' then
  if r.status<>'pending' or r.kind not in ('anamnesis','customer_form') then raise exception 'Somente fichas pendentes da cliente podem receber lembretes.' using errcode='22023';end if;
  if exists(select 1 from pintart_private.portal_activity a where a.id=md5('form-reminder:'||r.id::text)::uuid and a.client_id=cid and a.created_at>now()-interval '5 minutes') then
   raise exception 'Lembrete enviado recentemente. Aguarde cinco minutos para reenviar.' using errcode='22023';
  end if;
  insert into pintart_private.portal_activity(id,client_id,kind,title,message,requires_ack,created_at)
  values(md5('form-reminder:'||r.id::text)::uuid,cid,'form_request','Preencha: '||left(r.title,150),'A Raquel pediu que você preencha esta ficha pendente. Abra Minhas fichas para responder.',false,now())
  on conflict(id) do update set title=excluded.title,message=excluded.message,created_at=excluded.created_at,read_at=null,acknowledged_at=null,requires_ack=false
  where pintart_private.portal_activity.client_id=excluded.client_id;
  if not found then raise exception 'Não foi possível registrar o lembrete.' using errcode='22023';end if;
  perform pintart_private.push_enqueue('form_reminder:'||r.id::text||':'||gen_random_uuid()::text,'client',cid,'reminders','Pintart','Há uma ficha pendente no seu portal.','form_request',r.id::text,'pending',now(),now()+interval '24 hours');
  return jsonb_build_object('ok',true,'sent_at',now());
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
CREATE OR REPLACE FUNCTION pintart_private.push_enqueue(event_key text, audience text, client_id text, category text, title text, body text, source text, subject_id text, expected text, not_before timestamp with time zone, expires_at timestamp with time zone, target_device uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare f record;
begin
 if source='form_request' then
  select r.id,r.kind,r.title into f from pintart_private.form_records r where r.id::text=subject_id and r.client_id=push_enqueue.client_id and r.status='pending';
  if found then
   title:=case when f.kind='anamnesis' then 'Preencha sua ficha de anamnese' else 'Preencha a ficha solicitada pela Raquel' end;
   body:=case when f.kind='anamnesis' then 'Sua ficha de anamnese está pendente. Abra Minha anamnese e preencha.' else 'Uma ficha está disponível no portal. Abra Minhas fichas para preencher.' end;
   if event_key not like 'form_reminder:%' then
   insert into pintart_private.portal_activity(id,client_id,kind,title,message)
    values(md5('form-request:'||f.id::text)::uuid,push_enqueue.client_id,'form_request','Preencha: '||left(f.title,150),'A Raquel enviou esta ficha para preenchimento. Abra Minhas fichas e responda.')
    on conflict(id) do nothing;
   end if;
  end if;
 end if;
 if not exists(select 1 from pintart_private.push_config c where c.id=1 and c.enabled and c.public_key is not null) then return; end if;
 if expires_at<=now() or not_before>=expires_at then return;end if;
 insert into pintart_private.push_events(event_key,audience,client_id,category,title,body,source,subject_id,expected,not_before,expires_at,target_device)
 values(event_key,audience,client_id,category,title,body,source,subject_id,expected,not_before,expires_at,target_device)
 on conflict on constraint push_events_event_key_key do nothing;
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
   x.created_at,x.submitted_at,(select a.created_at from pintart_private.portal_activity a where a.id=md5('form-reminder:'||x.id::text)::uuid and a.client_id=x.client_id) last_reminder_at,x.template_revision,x.shared,x.photos_shared,(x.publication_at is not null and x.publication_at=t.portal_published_at) as portal_publication,s.name service_name,a.appointment_date,t.category_id,fc.title category_title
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

