-- New isolated private records. Existing client, technical, agenda and accounting records are untouched.
create table pintart_private.form_templates(
 id uuid primary key default gen_random_uuid(), kind text not null check(kind in ('anamnesis','technical','photos')),
 title text not null check(length(title) between 1 and 100), service_id text,
 revision int not null default 1 check(revision>0), fields jsonb not null, archived boolean not null default false,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table pintart_private.form_records(
 id uuid primary key default gen_random_uuid(), client_id text not null, appointment_id text, service_id text,
 kind text not null check(kind in ('anamnesis','technical','photos')), template_id uuid not null references pintart_private.form_templates(id),
 template_revision int not null, title text not null, fields jsonb not null,
 status text not null default 'pending' check(status in ('pending','submitted','cancelled')),
 answers jsonb not null default '{}'::jsonb, shared boolean not null default false, photos_shared boolean not null default false,
 created_at timestamptz not null default now(), submitted_at timestamptz, submitted_by text check(submitted_by in ('admin','client')),
 renewal_notified_at timestamptz, check(kind='anamnesis' or appointment_id is not null)
);
create unique index forms_one_pending_anamnesis on pintart_private.form_records(client_id) where kind='anamnesis' and status='pending';
create index forms_client_idx on pintart_private.form_records(client_id,created_at desc);
create index forms_appointment_idx on pintart_private.form_records(appointment_id,created_at desc);
create table pintart_private.form_photos(
 id uuid primary key default gen_random_uuid(), record_id uuid not null references pintart_private.form_records(id),
 field_id text not null, caption text not null check(length(caption) between 1 and 160),
 photo bytea not null check(octet_length(photo) between 4 and 262144), ordinal int not null check(ordinal between 1 and 6),
 created_at timestamptz not null default now(), unique(record_id,field_id,ordinal)
);
alter table pintart_private.form_templates enable row level security;
alter table pintart_private.form_records enable row level security;
alter table pintart_private.form_photos enable row level security;
revoke all on pintart_private.form_templates,pintart_private.form_records,pintart_private.form_photos from public,anon,authenticated;

create function pintart_private.forms_validate_template(k text, fields jsonb) returns void language plpgsql immutable set search_path='' as $$
declare f jsonb; v jsonb; seen text[]='{}'; prior jsonb; maxn int;
begin
 if k not in ('anamnesis','technical','photos') or jsonb_typeof(fields) is distinct from 'array' or jsonb_array_length(fields) not between 1 and 70 or octet_length(fields::text)>100000 then raise exception 'Modelo inválido: máximo de 70 campos.' using errcode='22023';end if;
 for f in select value from jsonb_array_elements(fields) loop
  if jsonb_typeof(f) is distinct from 'object' or coalesce(f->>'id','')!~'^[a-zA-Z0-9_-]{1,64}$' or f->>'id'=any(seen) or length(trim(coalesce(f->>'label',''))) not between 1 and 150 or length(trim(coalesce(f->>'section',''))) not between 1 and 100 or coalesce(f->>'type','') not in ('yesno','single','multi','text','product','photo') then raise exception 'Pergunta inválida ou duplicada.' using errcode='22023';end if;
  if k='anamnesis' and f->>'type'='product' then raise exception 'Produtos só podem constar da ficha técnica.' using errcode='22023';end if;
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
end $$;

-- Resolve product choices into the immutable record snapshot from the existing stock, without prices/costs.
create function pintart_private.forms_snapshot(fields jsonb) returns jsonb language plpgsql stable set search_path='' as $$
declare f jsonb; opts jsonb; out_fields jsonb:='[]'; p jsonb:=pintart_core.reconstruct_state();
begin
 for f in select value from jsonb_array_elements(fields) loop
  if f->>'type'='product' then
   select coalesce(jsonb_agg(jsonb_build_object('id',s->>'id','label',left(concat_ws(' · ',nullif(s->>'name',''),nullif(s->>'brand','')),250)) order by s->>'name',s->>'brand'),'[]'::jsonb)
   into opts from jsonb_array_elements(coalesce(p->'stock','[]'::jsonb)) s
   where nullif(s->>'archivedAt','') is null and nullif(s->>'deletedAt','') is null
     and (case when jsonb_array_length(coalesce(f->'product_ids','[]'))>0 then f->'product_ids' ? (s->>'id')
       when coalesce(f->>'category','')<>'' then lower(coalesce(s->>'cat',''))=lower(f->>'category') else true end);
   if f->'allow_none'='true'::jsonb then opts:=jsonb_build_array(jsonb_build_object('id','__none__','label','Nenhum'))||opts;end if;
   f:=f||jsonb_build_object('product_options',opts);
  end if;
  out_fields:=out_fields||jsonb_build_array(f);
 end loop;
 return out_fields;
end $$;
create function pintart_private.forms_visible(f jsonb,answers jsonb,active_ids text[]) returns boolean language sql immutable set search_path='' as $$
 select not(f ? 'when') or coalesce((f->'when'->>'field')=any(active_ids) and answers->(f->'when'->>'field')=f->'when'->'equals',false)
$$;
create function pintart_private.forms_due() returns table(id uuid,client_id text,client_name text,due_on date) language sql stable set search_path='' as $$
 select t.id,t.client_id,c.name,((t.submitted_at at time zone 'America/Sao_Paulo')::date+interval '6 months')::date
 from (select distinct on (r.client_id) r.id,r.client_id,r.submitted_at from pintart_private.form_records r where r.kind='anamnesis' and r.status='submitted' order by r.client_id,r.submitted_at desc,r.id desc) t
 join pintart_core.clients c on c.id=t.client_id
 where not exists(select 1 from pintart_core.record_shape rs where rs.collection='clients' and rs.row_id=t.client_id and (rs.extras->'clientActive'='false'::jsonb or nullif(rs.extras->>'archivedAt','') is not null)) and ((t.submitted_at at time zone 'America/Sao_Paulo')::date+interval '6 months')::date <= (now() at time zone 'America/Sao_Paulo')::date
 and not exists(select 1 from pintart_private.form_records p where p.client_id=t.client_id and p.kind='anamnesis' and p.status='pending')
$$;

-- One transactional submission: all answers and required photographs checked on the server.
create function pintart_private.forms_submit(rid uuid,cid text,actor text,a jsonb,photos jsonb) returns jsonb language plpgsql set search_path='' as $$
declare r pintart_private.form_records%rowtype; f jsonb; v jsonb; item jsonb; fieldid text; active_ids text[]='{}'; valid_photo_ids text[]='{}'; countn int; totaln int:=0; b bytea; cleaned jsonb:='{}'; p jsonb; cap text;
begin
 select * into r from pintart_private.form_records x where x.id=rid and x.client_id=cid and x.status='pending' for update;
 if not found or (actor='client' and r.kind<>'anamnesis') or actor not in ('admin','client') then raise exception 'Ficha indisponível ou já enviada.' using errcode='22023';end if;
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
end $$;

-- Projection deliberately omits internal text and all administrative metadata from a shared technical record.
create function pintart_private.forms_record_view(r pintart_private.form_records,admin boolean) returns jsonb language plpgsql stable set search_path='' as $$
declare f jsonb; fields jsonb:='[]'; a jsonb:='{}'; pics jsonb; val jsonb; opts jsonb;
begin
 for f in select value from jsonb_array_elements(r.fields) loop
  if admin or r.kind='anamnesis' or (r.kind='technical' and r.shared and f->'client_visible'='true'::jsonb and f->>'type' in ('yesno','single','multi','product')) then
   fields:=fields||jsonb_build_array(case when admin then f else f-'reuse'-'product_ids'-'category' end);
   if r.answers ? (f->>'id') then a:=a||jsonb_build_object(f->>'id',r.answers->(f->>'id'));end if;
  end if;
 end loop;
 select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'caption',p.caption,'field_id',p.field_id,'created_at',p.created_at) order by p.field_id,p.ordinal),'[]'::jsonb) into pics
 from pintart_private.form_photos p where p.record_id=r.id and (admin or r.status='submitted' and (r.kind='anamnesis' or r.photos_shared));
 return jsonb_build_object('id',r.id,'kind',r.kind,'title',case when admin or r.kind='anamnesis' or r.shared then r.title else 'Registro fotográfico' end,'status',r.status,'appointment_id',case when admin or r.shared then r.appointment_id end,'service_id',case when admin or r.shared then r.service_id end,'created_at',r.created_at,'submitted_at',r.submitted_at,'fields',fields,'answers',a,'photos',pics,'shared',r.shared,'photos_shared',r.photos_shared)
  ||case when admin then jsonb_build_object('template_id',r.template_id,'template_revision',r.template_revision,'client_id',r.client_id,'submitted_by',r.submitted_by) else '{}'::jsonb end;
end $$;

create function pintart_private.forms_admin(action text,args jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare t pintart_private.form_templates%rowtype; r pintart_private.form_records%rowtype; ap pintart_core.appointments%rowtype; p pintart_private.form_photos%rowtype; cid text:=args->>'client_id'; rid uuid; tid uuid; rows jsonb; prev jsonb; f jsonb; v jsonb;
begin
 if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then raise exception 'Acesso administrativo com segundo fator obrigatório.' using errcode='42501';end if;
 if action='templates' then return coalesce((select jsonb_agg(to_jsonb(x) order by x.kind,x.title) from pintart_private.form_templates x where not x.archived),'[]'::jsonb);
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
  if t.kind<>'anamnesis' then
   select * into ap from pintart_core.appointments x where x.id=args->>'appointment_id' and x.client_id=cid and x.status in ('Confirmado','Concluído');
   if not found or (t.service_id is not null and t.service_id<>ap.service_id) then raise exception 'Atendimento incompatível.' using errcode='22023';end if;
  end if;
  if t.kind='anamnesis' and exists(select 1 from pintart_private.form_records x where x.client_id=cid and x.kind='anamnesis' and x.status='pending') then raise exception 'Já existe uma ficha aguardando preenchimento.' using errcode='22023';end if;
  insert into pintart_private.form_records(client_id,appointment_id,service_id,kind,template_id,template_revision,title,fields)
  values(cid,ap.id,ap.service_id,t.kind,t.id,t.revision,t.title,pintart_private.forms_snapshot(t.fields)) returning * into r;
  if t.kind='anamnesis' then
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
  if r.kind='anamnesis' or r.status<>'submitted' or jsonb_typeof(args->'shared') is distinct from 'boolean' or jsonb_typeof(args->'photos_shared') is distinct from 'boolean' then raise exception 'Permissão inválida.' using errcode='22023';end if;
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
end $$;

create function pintart_private.forms_customer(token text,action text,args jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare s pintart_private.phone_portal_session%rowtype; r pintart_private.form_records%rowtype; p pintart_private.form_photos%rowtype; rid uuid;
begin
 if coalesce(token,'')!~'^[a-f0-9]{64}$' then return jsonb_build_object('session_expired',true);end if;
 select * into s from pintart_private.phone_portal_session where token_hash=sha256(convert_to(token,'UTF8')) for update;
 if not found or s.expires_at<=now() or s.last_used<=now()-interval '30 minutes' or not pintart_private.phone_portal_link_ok(s.client_id,s.user_id,s.revision,s.identity_hash) then return jsonb_build_object('session_expired',true);end if;
 update pintart_private.phone_portal_session set last_used=now() where token_hash=s.token_hash;
 if action='status' then return jsonb_build_object('pending',(select count(*) from pintart_private.form_records x where x.client_id=s.client_id and x.kind='anamnesis' and x.status='pending'));
 elsif action='list' then
  return coalesce((select jsonb_agg(pintart_private.forms_record_view(x,false) order by x.created_at desc) from pintart_private.form_records x where x.client_id=s.client_id and ((x.kind='anamnesis' and x.status in ('pending','submitted')) or (x.status='submitted' and (x.shared or x.photos_shared)))),'[]'::jsonb);
 end if;
 rid:=(args->>'id')::uuid;
 if action='submit' then return pintart_private.forms_submit(rid,s.client_id,'client',args->'answers',args->'photos');
 elsif action='photo' then
  select * into r from pintart_private.form_records x where x.id=rid and x.client_id=s.client_id and x.status='submitted' and (x.kind='anamnesis' or x.photos_shared);
  if not found then raise exception 'Foto indisponível.' using errcode='22023';end if;
  select * into p from pintart_private.form_photos x where x.record_id=rid and x.id=(args->>'photo_id')::uuid;
  if not found then raise exception 'Foto indisponível.' using errcode='22023';end if;return jsonb_build_object('base64',replace(encode(p.photo,'base64'),E'\n',''));
 end if;raise exception 'Operação inválida.' using errcode='22023';
end $$;

create function public.pintart_forms_admin(action text,args jsonb default '{}'::jsonb) returns jsonb language sql set search_path='' as $$select pintart_private.forms_admin(action,args)$$;
create function public.pintart_forms_customer(token text,action text,args jsonb default '{}'::jsonb) returns jsonb language sql set search_path='' as $$select pintart_private.forms_customer(token,action,args)$$;
revoke all on function pintart_private.forms_validate_template(text,jsonb),pintart_private.forms_snapshot(jsonb),pintart_private.forms_visible(jsonb,jsonb,text[]),pintart_private.forms_due(),pintart_private.forms_submit(uuid,text,text,jsonb,jsonb),pintart_private.forms_record_view(pintart_private.form_records,boolean),pintart_private.forms_admin(text,jsonb),pintart_private.forms_customer(text,text,jsonb),public.pintart_forms_admin(text,jsonb),public.pintart_forms_customer(text,text,jsonb) from public,anon,authenticated;
grant execute on function pintart_private.forms_admin(text,jsonb),public.pintart_forms_admin(text,jsonb) to authenticated;
grant execute on function pintart_private.forms_customer(text,text,jsonb),public.pintart_forms_customer(text,text,jsonb) to anon,authenticated;
insert into pintart_private.form_templates(kind,title,fields) values ('anamnesis','Anamnese',$seed$[{"id":"cuticle","label":"Costuma retirar a cutícula?","type":"yesno","section":"Hábitos","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":false,"client_visible":true,"options":[]},{"id":"sport","label":"Pratica esportes de impacto?","type":"yesno","section":"Hábitos","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":false,"client_visible":true,"options":[]},{"id":"water","label":"Frequenta piscina ou mar?","type":"yesno","section":"Hábitos","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":false,"client_visible":true,"options":[]},{"id":"allergy","label":"Tem alergia a esmaltes, cosméticos ou outras substâncias?","type":"yesno","section":"Informações relevantes","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":false,"client_visible":true,"options":[]},{"id":"allergy_details","label":"Se desejar, informe quais alergias.","type":"text","section":"Informações relevantes","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":false,"client_visible":true,"options":[]},{"id":"fungus","label":"Já teve micose ou outro problema nas unhas?","type":"yesno","section":"Informações relevantes","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":false,"client_visible":true,"options":[]},{"id":"diabetes","label":"Tem diabetes?","type":"single","section":"Informações relevantes","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":false,"client_visible":true,"options":["Sim","Não","Prefiro não informar"]},{"id":"pregnancy","label":"Está grávida?","type":"single","section":"Informações relevantes","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":false,"client_visible":true,"options":["Sim","Não","Prefiro não informar"]},{"id":"treatment","label":"Está em tratamento médico?","type":"single","section":"Informações relevantes","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":false,"client_visible":true,"options":["Sim","Não","Prefiro não informar"]},{"id":"medication","label":"Usa alguma medicação? Se desejar, informe qual.","type":"text","section":"Informações relevantes","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":false,"client_visible":true,"options":[]},{"id":"nails","label":"Alterações percebidas nas unhas","type":"multi","section":"Unhas","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":false,"client_visible":true,"options":["Descamação","Descolamento","Estrias","Manchas","Quebras","Sensibilidade","Nenhuma"]},{"id":"other","label":"Outras informações que deseja comunicar","type":"text","section":"Unhas","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":false,"client_visible":true,"options":[]},{"id":"left","label":"Mão esquerda","type":"photo","section":"Fotos","required":false,"photo":true,"photo_required":false,"photo_max":1,"photo_label":"Mão esquerda","reuse":false,"client_visible":true,"options":[]},{"id":"right","label":"Mão direita","type":"photo","section":"Fotos","required":false,"photo":true,"photo_required":false,"photo_max":1,"photo_label":"Mão direita","reuse":false,"client_visible":true,"options":[]}]$seed$::jsonb);
insert into pintart_private.form_templates(kind,title,fields) values ('technical','Ficha técnica',$seed$[{"id":"hygiene","label":"Higiene das mãos","type":"yesno","section":"Preparação","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":true,"client_visible":true,"options":[]},{"id":"removal","label":"Retirada de produto","type":"single","section":"Preparação","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":true,"client_visible":true,"options":["10%","20%","30%","40%","50%","60%","70%","80%","90%","100%"]},{"id":"prep","label":"Preparação da cutícula","type":"single","section":"Preparação","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":true,"client_visible":true,"options":["Preparação a seco","Outra"]},{"id":"bits","label":"Broca para cutícula","type":"multi","section":"Preparação","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":true,"client_visible":true,"options":["Outra"]},{"id":"clean","label":"Limpeza","type":"single","section":"Preparação","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":true,"client_visible":true,"options":["Limpeza a seco","Outra"]},{"id":"dehydrator","label":"Desidratador","type":"product","section":"Preparação","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":true,"client_visible":true,"options":[],"category":"Desidratador","allow_none":true},{"id":"adhesive","label":"Adesivador","type":"product","section":"Preparação","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":true,"client_visible":true,"options":[],"category":"Adesivador","allow_none":true},{"id":"base","label":"Capa base","type":"product","section":"Preparação","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":true,"client_visible":true,"options":[],"category":"Capa base","allow_none":false},{"id":"gel","label":"Gel de estrutura","type":"product","section":"Estrutura","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":true,"client_visible":true,"options":[],"category":"Gel","allow_none":false},{"id":"cuticle_when","label":"Retirada da cutícula","type":"single","section":"Estrutura","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":true,"client_visible":true,"options":["Antes da estrutura","Depois da estrutura","Não realizada"]},{"id":"file_clean","label":"Limpeza após lixamento","type":"yesno","section":"Estrutura","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":true,"client_visible":true,"options":[]},{"id":"shape","label":"Formato","type":"single","section":"Estrutura","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":true,"client_visible":true,"options":["Amendoada","Quadrada","Oval","Redonda","Bailarina","Coffin","Stiletto","Squoval","Outro"]},{"id":"length","label":"Comprimento","type":"single","section":"Estrutura","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":true,"client_visible":true,"options":["Curto","Médio","Longo"]},{"id":"paint","label":"Realizou pintura ou decoração?","type":"yesno","section":"Finalização","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":true,"client_visible":true,"options":[]},{"id":"decoration","label":"Decoração utilizada","type":"text","section":"Finalização","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":false,"client_visible":false,"options":[],"when":{"field":"paint","equals":"Sim"}},{"id":"top_upper","label":"Top coat superior","type":"product","section":"Finalização","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":true,"client_visible":true,"options":[],"category":"Top coat","allow_none":false},{"id":"top_lower","label":"Top coat inferior","type":"product","section":"Finalização","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":true,"client_visible":true,"options":[],"category":"Top coat","allow_none":true},{"id":"oil","label":"Óleo de cutícula","type":"product","section":"Finalização","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":true,"client_visible":true,"options":[],"category":"Óleo","allow_none":true},{"id":"cream","label":"Creme para as mãos","type":"product","section":"Finalização","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":true,"client_visible":true,"options":[],"category":"Creme","allow_none":true},{"id":"incident","label":"Contratempos","type":"text","section":"Anotações","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":false,"client_visible":false,"options":[]},{"id":"notes","label":"Observações internas","type":"text","section":"Anotações","required":false,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","reuse":false,"client_visible":false,"options":[]},{"id":"before","label":"Antes do atendimento","type":"photo","section":"Fotos","required":false,"photo":true,"photo_required":false,"photo_max":2,"photo_label":"Antes","reuse":false,"client_visible":false,"options":[]},{"id":"after","label":"Depois do atendimento","type":"photo","section":"Fotos","required":false,"photo":true,"photo_required":false,"photo_max":2,"photo_label":"Depois","reuse":false,"client_visible":false,"options":[]}]$seed$::jsonb);
insert into pintart_private.form_templates(kind,title,fields) values ('photos','Registro fotográfico',$seed$[{"id":"before","label":"Antes do atendimento","type":"photo","section":"Fotos","required":false,"photo":true,"photo_required":false,"photo_max":2,"photo_label":"Antes","reuse":false,"client_visible":false,"options":[]},{"id":"after","label":"Depois do atendimento","type":"photo","section":"Fotos","required":false,"photo":true,"photo_required":false,"photo_max":2,"photo_label":"Depois","reuse":false,"client_visible":false,"options":[]},{"id":"other","label":"Registro adicional","type":"photo","section":"Fotos","required":false,"photo":true,"photo_required":false,"photo_max":2,"photo_label":"Registro","reuse":false,"client_visible":false,"options":[]}]$seed$::jsonb);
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
 when 'form_request' then return e.audience='client' and e.category='reminders' and exists(select 1 from pintart_private.form_records r where r.id::text=e.subject_id and r.client_id=e.client_id and r.kind='anamnesis' and r.status='pending');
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
end $function$

;
create function pintart_private.forms_renewal_tick() returns void language plpgsql set search_path='' as $$
declare d record;
begin
 if not exists(select 1 from pintart_private.push_config c where c.id=1 and c.enabled and c.public_key is not null) or not exists(select 1 from pintart_private.push_devices p where p.audience='admin' and 'reminders'=any(p.categories) and pintart_private.push_device_valid(p)) then return;end if;
 for d in select due.* from pintart_private.forms_due() due join pintart_private.form_records r on r.id=due.id where r.renewal_notified_at is null loop
  perform pintart_private.push_enqueue('form_renewal:'||d.id,'admin',null,'reminders','Pintart','Há uma ficha de anamnese para renovar. Confira na gestão.','form_renewal',d.id::text,null,now(),now()+interval '48 hours');
  update pintart_private.form_records set renewal_notified_at=now() where id=d.id and renewal_notified_at is null;
 end loop;
end $$;
revoke all on function pintart_private.forms_renewal_tick() from public,anon,authenticated;
-- Schedule a single daily check at 09:00 in the studio's time zone (UTC-3).
select cron.schedule('pintart-forms-renewal','0 12 * * *','select pintart_private.forms_renewal_tick()');
-- Extend the existing encrypted operational backup without altering the legacy snapshot.
-- Private records are included only after the existing administrative AAL2 check.
create function pintart_private.operational_backup_with_forms() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb; forms jsonb; combined jsonb;
begin
 result:=pintart_private.operational_backup();
 forms:=pintart_private.forms_admin('backup','{}'::jsonb);
 combined:=(result->'records')||forms;
 result:=result||jsonb_build_object('schemaVersion',12,'baseSchemaVersion',result->'schemaVersion','records',combined,'counts',(select jsonb_object_agg(k,jsonb_array_length(v)) from jsonb_each(combined) e(k,v)));
 if octet_length(result::text)>60000000 then raise exception 'Cópia operacional muito grande. Solicite exportação administrativa do banco.' using errcode='54000';end if;
 return result;
end $$;
revoke all on function pintart_private.operational_backup_with_forms() from public,anon,authenticated;
grant execute on function pintart_private.operational_backup_with_forms() to authenticated;
create or replace function public.pintart_operational_backup() returns jsonb language sql stable set search_path='' as $$select pintart_private.operational_backup_with_forms()$$;
revoke all on function public.pintart_operational_backup() from public,anon;
grant execute on function public.pintart_operational_backup() to authenticated;
