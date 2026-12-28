-- Fichas personalizadas para a cliente: separadas das fichas técnicas e dos registros fotográficos internos.
alter table pintart_private.form_templates drop constraint form_templates_kind_check,
 add constraint form_templates_kind_check check(kind in ('anamnesis','customer_form','technical','photos'));
alter table pintart_private.form_records drop constraint form_records_kind_check,
 drop constraint form_records_check, drop constraint form_booking_requires_anamnesis,
 add constraint form_records_kind_check check(kind in ('anamnesis','customer_form','technical','photos')),
 add constraint form_records_appointment_required check(kind in ('anamnesis','customer_form') or appointment_id is not null),
 add constraint form_booking_requires_customer_form check(kind in ('anamnesis','customer_form') or not booking_required);
create unique index forms_one_pending_customer_template on pintart_private.form_records(client_id,template_id)
 where kind='customer_form' and status='pending';

create function pintart_private.forms_booking_required(cid text)
returns boolean language sql stable set search_path='' as $$
 select exists(select 1 from pintart_private.form_records r where r.client_id=cid and r.kind in ('anamnesis','customer_form') and r.status='pending' and r.booking_required);
$$;
revoke all on function pintart_private.forms_booking_required(text) from public,anon,authenticated;

CREATE OR REPLACE FUNCTION pintart_private.online_booking_blocked(p jsonb, cid text)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT pintart_private.forms_booking_required(cid) OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(p->'clients','[]'::jsonb)) c
   WHERE c->>'id'=cid
     AND c->'clientActive' IS DISTINCT FROM 'false'::jsonb
     AND nullif(c->>'archivedAt','') IS NULL
     AND c->'onlineBookingBlocked' IS DISTINCT FROM 'true'::jsonb
     AND (CASE WHEN c->>'paymentFlag' IN ('green','yellow','red') THEN c->>'paymentFlag'
               WHEN coalesce((c->>'noshow')::integer,0)>0 THEN 'red' ELSE 'green' END)='green');
$function$;

CREATE OR REPLACE FUNCTION pintart_private.forms_validate_template(k text, fields jsonb)
 RETURNS void
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare f jsonb; v jsonb; seen text[]='{}'; prior jsonb; maxn int;
begin
 if k not in ('anamnesis','customer_form','technical','photos') or jsonb_typeof(fields) is distinct from 'array' or jsonb_array_length(fields) not between 1 and 70 or octet_length(fields::text)>100000 then raise exception 'Modelo inválido: máximo de 70 campos.' using errcode='22023';end if;
 for f in select value from jsonb_array_elements(fields) loop
  if jsonb_typeof(f) is distinct from 'object' or coalesce(f->>'id','')!~'^[a-zA-Z0-9_-]{1,64}$' or f->>'id'=any(seen) or length(trim(coalesce(f->>'label',''))) not between 1 and 150 or length(trim(coalesce(f->>'section',''))) not between 1 and 100 or coalesce(f->>'type','') not in ('yesno','single','multi','text','product','photo') then raise exception 'Pergunta inválida ou duplicada.' using errcode='22023';end if;
  if k in ('anamnesis','customer_form') and f->>'type'='product' then raise exception 'Produtos só podem constar da ficha técnica.' using errcode='22023';end if;
  if exists(select 1 from jsonb_each(f) e where e.key not in ('id','label','section','type','required','photo','photo_required','photo_max','photo_label','options','category','product_ids','allow_none','reuse','client_visible','when')) then raise exception 'Configuração de pergunta inválida.' using errcode='22023';end if;
  if exists(select 1 from unnest(array['required','photo','photo_required','reuse','client_visible']) a where jsonb_typeof(f->a) is distinct from 'boolean') or (f ? 'allow_none' and jsonb_typeof(f->'allow_none') is distinct from 'boolean') then raise exception 'Configuração de pergunta inválida.' using errcode='22023';end if;
  if jsonb_typeof(f->'photo_max') is distinct from 'number' or (f->>'photo_max')!~'^[1-6]$' or length(coalesce(f->>'photo_label',''))>140 or (f->'photo_required'='true'::jsonb and f->'photo'<>'true'::jsonb and f->>'type'<>'photo') then raise exception 'Configuração de foto inválida.' using errcode='22023';end if;
  if jsonb_typeof(f->'options') is distinct from 'array' or jsonb_array_length(f->'options')>100 then raise exception 'Opções inválidas.' using errcode='22023';end if;
  if f->>'type' in ('single','multi') and jsonb_array_length(f->'options')=0 then raise exception 'Adicione opções à pergunta.' using errcode='22023';end if;
  if exists(select 1 from jsonb_array_elements(f->'options') o where jsonb_typeof(o)<>'string' or length(trim(o#>>'{}')) not between 1 and 150) or (select count(distinct o) from jsonb_array_elements(f->'options') o)<>jsonb_array_length(f->'options') then raise exception 'Opções vazias ou duplicadas.' using errcode='22023';end if;
  if length(coalesce(f->>'category',''))>120 or (f ? 'product_ids' and (jsonb_typeof(f->'product_ids') is distinct from 'array' or jsonb_array_length(f->'product_ids')>150)) then raise exception 'Vínculo de produtos inválido.' using errcode='22023';end if;
  if f ? 'product_ids' and exists(select 1 from jsonb_array_elements(f->'product_ids') j where jsonb_typeof(j)<>'string' or length(j#>>'{}') not between 1 and 100) then raise exception 'Produtos inválidos.' using errcode='22023';end if;
  if f ? 'when' then
   if jsonb_typeof(f->'when') is distinct from 'object' or not coalesce((f->'when'->>'field')=any(seen),false) or jsonb_typeof(f->'when'->'equals') is distinct from 'string' or length(f->'when'->>'equals')>150 then raise exception 'A condição deve usar uma pergunta anterior.' using errcode='22023';end if;
  end if;
  seen:=array_append(seen,f->>'id');
 end loop;
end $function$;

CREATE OR REPLACE FUNCTION pintart_private.forms_submit(rid uuid, cid text, actor text, a jsonb, photos jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare r pintart_private.form_records%rowtype; f jsonb; v jsonb; item jsonb; fieldid text; active_ids text[]='{}'; valid_photo_ids text[]='{}'; countn int; totaln int:=0; b bytea; cleaned jsonb:='{}'; p jsonb; cap text;
begin
 select * into r from pintart_private.form_records x where x.id=rid and x.client_id=cid and x.status='pending' for update;
 if not found or (actor='client' and r.kind not in ('anamnesis','customer_form')) or actor not in ('admin','client') then raise exception 'Ficha indisponível ou já enviada.' using errcode='22023';end if;
 if jsonb_typeof(a) is distinct from 'object' or octet_length(a::text)>150000 or jsonb_typeof(photos) is distinct from 'object' or octet_length(photos::text)>3600000 then raise exception 'Respostas ou fotos excedem o limite.' using errcode='22023';end if;
 for f in select value from jsonb_array_elements(r.fields) loop
  fieldid:=f->>'id';
  if not pintart_private.forms_visible(f,cleaned,active_ids) then continue;end if;
  active_ids:=array_append(active_ids,fieldid);v:=a->fieldid;
  if v='null'::jsonb or v='""'::jsonb or v='[]'::jsonb then v:=null;end if;
  if f->>'type'='photo' then v:=null;
  elsif v is null and f->'required'='true'::jsonb then raise exception 'Responda: %',f->>'label' using errcode='22023';
  elsif v is not null then
   case f->>'type'
    when 'text' then if jsonb_typeof(v)<>'string' or length(trim(v#>>'{}')) not between 1 and 3000 then raise exception 'Resposta de texto inválida.' using errcode='22023';end if;
    when 'yesno' then if v not in ('"Sim"'::jsonb,'"Não"'::jsonb) then raise exception 'Resposta inválida.' using errcode='22023';end if;
    when 'single' then if jsonb_typeof(v)<>'string' or not (f->'options' @> jsonb_build_array(v)) then raise exception 'Selecione uma opção válida.' using errcode='22023';end if;
    when 'multi' then if jsonb_typeof(v) is distinct from 'array' or not (f->'options' @> v) or (select count(distinct x) from jsonb_array_elements(v) x)<>jsonb_array_length(v) then raise exception 'Opções múltiplas inválidas.' using errcode='22023';end if;
    when 'product' then if jsonb_typeof(v)<>'string' or not exists(select 1 from jsonb_array_elements(f->'product_options') o where o->>'id'=v#>>'{}') then raise exception 'Produto indisponível na ficha.' using errcode='22023';end if;
    else raise exception 'Tipo inválido.' using errcode='22023';
   end case;
   cleaned:=cleaned||jsonb_build_object(fieldid,v);
  end if;
  if f->'photo'='true'::jsonb or f->>'type'='photo' then
   valid_photo_ids:=array_append(valid_photo_ids,fieldid);
   p:=coalesce(photos->fieldid,'[]'::jsonb);
   if jsonb_typeof(p) is distinct from 'array' then raise exception 'Fotos inválidas.' using errcode='22023';end if;
   countn:=jsonb_array_length(p); totaln:=totaln+countn;
   if countn>(f->>'photo_max')::int or totaln>10 then raise exception 'Máximo de fotos excedido.' using errcode='22023';end if;
   if countn=0 and (f->'photo_required'='true'::jsonb or (f->>'type'='photo' and f->'required'='true'::jsonb)) then raise exception 'Adicione a foto obrigatória: %',f->>'label' using errcode='22023';end if;
   countn:=0;
   for item in select value from jsonb_array_elements(p) loop
    if jsonb_typeof(item) is distinct from 'string' or length(item#>>'{}')>349528 or (item#>>'{}')!~'^[A-Za-z0-9+/]+={0,2}$' then raise exception 'Foto inválida.' using errcode='22023';end if;
    b:=decode(item#>>'{}','base64');
    if octet_length(b) not between 4 and 262144 or substring(b from 1 for 3)<>decode('ffd8ff','hex') or substring(b from octet_length(b)-1 for 2)<>decode('ffd9','hex') then raise exception 'Use uma foto JPEG válida de até 256 KB.' using errcode='22023';end if;
    countn:=countn+1;cap:=coalesce(nullif(trim(f->>'photo_label'),''),f->>'label');
    insert into pintart_private.form_photos(record_id,field_id,caption,photo,ordinal) values(r.id,fieldid,cap,b,countn);
   end loop;
  end if;
 end loop;
 if exists(select 1 from jsonb_object_keys(a) k where not(k=any(active_ids))) or exists(select 1 from jsonb_object_keys(photos) k where not(k=any(valid_photo_ids))) then raise exception 'A ficha contém campos não disponíveis.' using errcode='22023';end if;
 if r.kind='photos' and totaln=0 then raise exception 'Adicione pelo menos uma foto.' using errcode='22023';end if;
 update pintart_private.form_records set status='submitted',answers=cleaned,submitted_at=now(),submitted_by=actor where id=rid;
 return jsonb_build_object('ok',true,'id',rid);
end $function$;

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
  ||case when admin then jsonb_build_object('template_id',r.template_id,'template_revision',r.template_revision,'client_id',r.client_id,'submitted_by',r.submitted_by) else '{}'::jsonb end;
end $function$;

CREATE OR REPLACE FUNCTION pintart_private.forms_admin(action text, args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t pintart_private.form_templates%rowtype; r pintart_private.form_records%rowtype; ap pintart_core.appointments%rowtype; p pintart_private.form_photos%rowtype; cid text:=args->>'client_id'; rid uuid; tid uuid; rows jsonb; prev jsonb; f jsonb; v jsonb;
begin
 if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then raise exception 'Acesso administrativo com segundo fator obrigatório.' using errcode='42501';end if;
 if action in ('first_booking_setting','first_booking_setting_save') then
  return pintart_private.forms_first_booking_setting(action,args);
 elsif action='templates' then return coalesce((select jsonb_agg(to_jsonb(x) order by x.kind,x.title) from pintart_private.form_templates x where not x.archived),'[]'::jsonb);
 elsif action='template_save' then
  if length(trim(coalesce(args->>'title',''))) not between 1 and 100 then raise exception 'Informe o nome do modelo.' using errcode='22023';end if;
  perform pintart_private.forms_validate_template(args->>'kind',args->'fields');
  if nullif(args->>'service_id','') is not null and (args->>'kind'<>'technical' or not exists(select 1 from pintart_core.services s where s.id=args->>'service_id')) then raise exception 'Procedimento inválido.' using errcode='22023';end if;
  if nullif(args->>'id','') is null then
   insert into pintart_private.form_templates(kind,title,service_id,fields) values(args->>'kind',trim(args->>'title'),nullif(args->>'service_id',''),args->'fields') returning * into t;
  else
   update pintart_private.form_templates set title=trim(args->>'title'),service_id=nullif(args->>'service_id',''),fields=args->'fields',revision=revision+1,updated_at=now() where id=(args->>'id')::uuid and revision=(args->>'revision')::int and kind=args->>'kind' and not archived returning * into t;
   if not found then raise exception 'Modelo alterado em outro aparelho. Reabra para editar.' using errcode='22023';end if;
  end if;return to_jsonb(t);
 elsif action='template_archive' then
  -- Use the same scheduling lock as the policy save and registration.
  perform 1 from pintart_private.state_head where id=1 for update;
  if exists(select 1 from pintart_private.form_first_booking_setting s where s.id=1 and s.enabled and s.template_id=(args->>'id')::uuid) then
   raise exception 'Este modelo é usado na anamnese obrigatória para novas clientes. Escolha outro modelo ou desative a exigência antes de arquivá-lo.' using errcode='22023';
  end if;
  update pintart_private.form_templates set archived=true,updated_at=now() where id=(args->>'id')::uuid and revision=(args->>'revision')::int and not archived;
  if not found then raise exception 'Modelo indisponível.' using errcode='22023';end if;return jsonb_build_object('ok',true);
 elsif action='due' then return coalesce((select jsonb_agg(to_jsonb(d) order by d.due_on) from pintart_private.forms_due() d),'[]'::jsonb);
 elsif action='backup' then
  return jsonb_build_object('form_templates',coalesce((select jsonb_agg(to_jsonb(x)) from pintart_private.form_templates x),'[]'::jsonb),'form_records',coalesce((select jsonb_agg(to_jsonb(x)) from pintart_private.form_records x),'[]'::jsonb),'form_photos',coalesce((select jsonb_agg((to_jsonb(x)-'photo')||jsonb_build_object('photo_base64',replace(encode(x.photo,'base64'),E'\n',''))) from pintart_private.form_photos x),'[]'::jsonb));
 end if;
 if cid is null or not exists(select 1 from pintart_core.clients c where c.id=cid) then raise exception 'Cliente indisponível.' using errcode='22023';end if;
 if action='list' then return coalesce((select jsonb_agg(pintart_private.forms_record_view(x,true) order by x.created_at desc) from pintart_private.form_records x where x.client_id=cid),'[]'::jsonb);
 elsif action='create' then
  select * into t from pintart_private.form_templates where id=(args->>'template_id')::uuid and not archived;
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
 if action='submit' then return pintart_private.forms_submit(rid,cid,'admin',args->'answers',args->'photos');
 elsif action='cancel' then
  if r.status<>'pending' then raise exception 'Ficha já finalizada.' using errcode='22023';end if;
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
end $function$;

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
 if action='status' then return jsonb_build_object('pending',(select count(*) from pintart_private.form_records x where x.client_id=s.client_id and x.kind in ('anamnesis','customer_form') and x.status='pending'));
 elsif action='list' then
  return coalesce((select jsonb_agg(pintart_private.forms_record_view(x,false) order by x.created_at desc) from pintart_private.form_records x where x.client_id=s.client_id and ((x.kind in ('anamnesis','customer_form') and x.status in ('pending','submitted')) or (x.status='submitted' and (x.shared or x.photos_shared)))),'[]'::jsonb);
 end if;
 rid:=(args->>'id')::uuid;
 if action='submit' then return pintart_private.forms_submit(rid,s.client_id,'client',args->'answers',args->'photos');
 elsif action='photo' then
  select * into r from pintart_private.form_records x where x.id=rid and x.client_id=s.client_id and x.status='submitted' and (x.kind in ('anamnesis','customer_form') or x.photos_shared);
  if not found then raise exception 'Foto indisponível.' using errcode='22023';end if;
  select * into p from pintart_private.form_photos x where x.record_id=rid and x.id=(args->>'photo_id')::uuid;
  if not found then raise exception 'Foto indisponível.' using errcode='22023';end if;return jsonb_build_object('base64',replace(encode(p.photo,'base64'),E'\n',''));
 end if;raise exception 'Operação inválida.' using errcode='22023';
end $function$;

CREATE OR REPLACE FUNCTION pintart_private.forms_directory(action text, args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
 if action<>'directory' or coalesce(k,'') not in ('anamnesis','customer_form','technical','photos')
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
end $function$;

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
    if pintart_private.anamnesis_booking_required(cid) then raise exception 'Preencha a anamnese solicitada antes de agendar.' using errcode='22023';end if;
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
end $function$;

-- Maintain existing individual push notification semantics for the new customer-form category.
CREATE OR REPLACE FUNCTION pintart_private.push_event_valid(e pintart_private.push_events)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
begin
 if e.expires_at<=now() or e.not_before>now() then return false;end if;
 case e.source
 when 'test' then return true;
 when 'daily_admin' then return true;
 when 'form_request' then return e.audience='client' and e.category='reminders' and exists(select 1 from pintart_private.form_records r where r.id::text=e.subject_id and r.client_id=e.client_id and r.kind in ('anamnesis','customer_form') and r.status='pending');
 when 'form_renewal' then return e.audience='admin' and e.category='reminders' and exists(select 1 from pintart_private.forms_due() d where d.id::text=e.subject_id);
 when 'relationship' then return exists(select 1 from pintart_private.relationship_notices n where n.id::text=e.subject_id and n.client_id=e.client_id and n.read_at is null and pintart_private.relationship_notice_valid(n));
 when 'appointment' then return exists(select 1 from pintart_core.appointments a where a.id=e.subject_id and a.status||'|'||to_char(a.appointment_date+a.start_time,'YYYY-MM-DD HH24:MI')=e.expected);
 when 'portal_requests' then return exists(select 1 from pintart_private.portal_requests r where r.id::text=e.subject_id and r.status=e.expected and (e.client_id is null or r.client_id=e.client_id));
 when 'portal_changes' then return exists(select 1 from pintart_private.portal_changes r where r.id::text=e.subject_id and r.status=e.expected and (e.client_id is null or r.client_id=e.client_id));
 when 'portal_waitlist' then return exists(select 1 from pintart_private.portal_waitlist r where r.id::text=e.subject_id and (r.status=e.expected or r.status||'|'||coalesce(to_jsonb(r)->>'expires_at','')||'|'||coalesce(to_jsonb(r)->>'offer_time','')||'|'||coalesce(to_jsonb(r)->>'offer_date','')=e.expected) and (e.client_id is null or r.client_id=e.client_id) and (r.status<>'Ofertada' or r.expires_at>now()));
 when 'special_schedule_requests' then return exists(select 1 from pintart_private.special_schedule_requests r where r.id::text=e.subject_id and (r.status=e.expected or r.status||'|'||coalesce(to_jsonb(r)->>'customer_decision','')=e.expected) and (e.client_id is null or r.client_id=e.client_id));
 when 'cashback_requests' then return exists(select 1 from pintart_private.cashback_requests r where r.id::text=e.subject_id and r.status=e.expected and (e.client_id is null or r.client_id=e.client_id));
 when 'studio' then return exists(select 1 from pintart_core.flex_records r where r.collection='notices' and r.row_id=e.subject_id and r.attributes->'active'='true'::jsonb and nullif(r.attributes->>'archivedAt','') is null and coalesce(r.attributes->>'pushNoticeToken','') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' and e.event_key='studio:'||r.row_id||':'||(r.attributes->>'pushNoticeToken') and encode(sha256(convert_to(r.attributes::text,'UTF8')),'hex')=e.expected);
 else return false;
 end case;
end $function$;
