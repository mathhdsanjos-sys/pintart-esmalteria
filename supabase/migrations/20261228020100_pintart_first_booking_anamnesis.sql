-- Configuração opcional para novas clientes, sem alterar clientes já cadastradas.
create table pintart_private.form_first_booking_setting (
 id smallint primary key check(id=1),
 enabled boolean not null default false,
 template_id uuid references pintart_private.form_templates(id),
 updated_at timestamptz not null default now(),
 check(not enabled or template_id is not null)
);
alter table pintart_private.form_first_booking_setting enable row level security;
revoke all on pintart_private.form_first_booking_setting from public,anon,authenticated;
insert into pintart_private.form_first_booking_setting(id) values(1);

-- Private admin-only actions are routed through the existing authenticated AAL2 forms gateway.
create function pintart_private.forms_first_booking_setting(action text,args jsonb)
returns jsonb language plpgsql set search_path='' as $$
declare selected uuid; onoff boolean; cfg pintart_private.form_first_booking_setting%rowtype;
begin
 if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then
  raise exception 'Acesso administrativo com segundo fator obrigatório.' using errcode='42501';
 end if;
 if action='first_booking_setting_save' then
  if jsonb_typeof(args->'enabled') is distinct from 'boolean' then raise exception 'Configuração inválida.' using errcode='22023';end if;
  onoff:=(args->>'enabled')::boolean;
  selected:=nullif(args->>'template_id','')::uuid;
  perform 1 from pintart_private.state_head where id=1 for update;
  if (onoff and selected is null) or (selected is not null and not exists(select 1 from pintart_private.form_templates t where t.id=selected and t.kind='anamnesis' and not t.archived)) then
   raise exception 'Selecione um modelo de anamnese ativo.' using errcode='22023';
  end if;
  update pintart_private.form_first_booking_setting set enabled=onoff,template_id=selected,updated_at=now() where id=1;
 elsif action<>'first_booking_setting' then
  raise exception 'Operação inválida.' using errcode='22023';
 end if;
 select * into strict cfg from pintart_private.form_first_booking_setting where id=1;
 return jsonb_build_object('enabled',cfg.enabled,'template_id',cfg.template_id);
end $$;
revoke all on function pintart_private.forms_first_booking_setting(text,jsonb) from public,anon,authenticated;

-- Invoked only by the verified signup transaction (never by an existing client's login).
-- The existing booking gate applies as soon as the pending record is committed.
create function pintart_private.forms_first_booking_create(cid text)
returns void language plpgsql set search_path='' as $$
declare cfg pintart_private.form_first_booking_setting%rowtype; t pintart_private.form_templates%rowtype;
begin
 select * into strict cfg from pintart_private.form_first_booking_setting where id=1;
 if not cfg.enabled then return;end if;
 select * into strict t from pintart_private.form_templates where id=cfg.template_id and kind='anamnesis' and not archived for share;
 insert into pintart_private.form_records(client_id,kind,template_id,template_revision,title,fields,booking_required)
 values(cid,t.kind,t.id,t.revision,t.title,pintart_private.forms_snapshot(t.fields),true);
end $$;
revoke all on function pintart_private.forms_first_booking_create(text) from public,anon,authenticated;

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
   if t.kind<>'anamnesis' then raise exception 'Bloqueio disponível somente para anamnese.' using errcode='22023';end if;
   -- Serialize activation with the existing customer scheduling transactions.
   perform 1 from pintart_private.state_head where id=1 for update;
  end if;
  if t.kind<>'anamnesis' then
   select * into ap from pintart_core.appointments x where x.id=args->>'appointment_id' and x.client_id=cid and x.status in ('Confirmado','Concluído');
   if not found or (t.service_id is not null and t.service_id<>ap.service_id) then raise exception 'Atendimento incompatível.' using errcode='22023';end if;
  end if;
  if t.kind='anamnesis' and exists(select 1 from pintart_private.form_records x where x.client_id=cid and x.kind='anamnesis' and x.status='pending') then raise exception 'Já existe uma ficha aguardando preenchimento.' using errcode='22023';end if;
  insert into pintart_private.form_records(client_id,appointment_id,service_id,kind,template_id,template_revision,title,fields,booking_required)
  values(cid,ap.id,ap.service_id,t.kind,t.id,t.revision,t.title,pintart_private.forms_snapshot(t.fields),coalesce(args->'require_before_booking'='true'::jsonb,false)) returning * into r;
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
end $function$;

CREATE OR REPLACE FUNCTION pintart_private.phone_signup(args jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare ph text; dob date; nm text; em text; phash bytea; cid text; p jsonb; prior jsonb; h pintart_private.state_head%rowtype;
 terms jsonb; generic jsonb:=jsonb_build_object('ok',false,'message','Não foi possível criar o cadastro. Se já possui cadastro, use Entrar; caso contrário, confira os dados ou fale com o estúdio.');
begin
 if jsonb_typeof(args) is distinct from 'object' or octet_length(args::text)>3000 then return generic;end if;
 ph:=pintart_private.phone_login_normalize(args->>'phone');
 phash:=pintart_private.phone_login_digest(coalesce(ph,'invalid-signup'));
 -- Bound storage and abuse from unauthenticated signup. Separate from login attempts.
 perform pg_advisory_xact_lock(hashtextextended('pintart_phone_signup',0));
 delete from pintart_private.phone_signup_attempt where created_at<now()-interval '24 hours';
 if (select count(*) from pintart_private.phone_signup_attempt where created_at>now()-interval '1 hour')>=30
 or (select count(*) from pintart_private.phone_signup_attempt where phone_hash=phash and created_at>now()-interval '1 hour')>=3
 or (select count(*) from pintart_private.phone_signup_attempt where phone_hash=phash)>=8 then return generic;end if;
 insert into pintart_private.phone_signup_attempt(phone_hash) values(phash);
 nm:=trim(regexp_replace(coalesce(args->>'name',''),'[[:space:]]+',' ','g'));
 em:=lower(trim(coalesce(args->>'email','')));
 if ph is null or char_length(nm) not between 3 and 120 or nm!~ '[[:alpha:]]' or coalesce(args->>'birth','')!~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
 or (em<>'' and (char_length(em)>254 or em !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' or em like '%.invalid'))
 or args->'accept' is distinct from 'true'::jsonb then return generic;end if;
 begin dob:=(args->>'birth')::date;exception when datetime_field_overflow or invalid_datetime_format then return generic;end;
 if dob<date '1900-01-01' or dob>(now() at time zone 'America/Sao_Paulo')::date then return generic;end if;
 select * into strict h from pintart_private.state_head where id=1 for update;
 terms:=pintart_private.portal_term_items();
 if jsonb_array_length(terms)>0 and (jsonb_typeof(args->'terms') is distinct from 'array' or jsonb_array_length(args->'terms')<>jsonb_array_length(terms)
 or exists(select 1 from jsonb_array_elements(terms) x where not args->'terms' @> jsonb_build_array(jsonb_build_object('kind',x->>'kind','id',x->>'id','version',x->>'version')))) then return generic;end if;
 if exists(select 1 from pintart_core.clients c where pintart_private.phone_login_normalize(c.phone)=ph or (em<>'' and c.email=em) or (c.birth_date=dob and lower(trim(regexp_replace(c.name,'[[:space:]]+',' ','g')))=lower(nm))) then return generic;end if;
 prior:=pintart_core.reconstruct_state();
 if not pintart_core.snapshot_integrity() or (select source_version from pintart_core.sync_cursor where id=1) is distinct from h.version then raise exception 'Dados indisponíveis. Consulte o estúdio.' using errcode='23514';end if;
 cid:=gen_random_uuid()::text;
 if em='' then em:='portal-'||cid||'@pintart.invalid';end if;
 p:=jsonb_set(prior,'{clients}',(prior->'clients')||jsonb_build_array(jsonb_build_object(
 'id',cid,'name',nm,'phone',ph,'birth',dob::text,'email',em,'last','','cashback',0,'noshow',0,'notes','','consent',false,
 'emailNotifications',false,'maintenanceEmailConsent',false,'signupSource','portal','registeredAt',now())));
 perform pintart_private.validate_payload(p,prior);
 perform pintart_private.validate_finance_transition(p,prior);
 perform pintart_private.validate_fiscal(p);
 perform pintart_private.validate_directory(p,prior);
 perform pintart_private.validate_stock_packages(p,prior);
 -- Only an appended client; administrative financial transitions are unchanged.
 insert into pintart_private.state_backup(id,version,payload,original_updated_at,original_updated_by,captured_at)
 values(1,h.version,prior,h.updated_at,h.updated_by,now()) on conflict(id) do update set version=excluded.version,payload=excluded.payload,original_updated_at=excluded.original_updated_at,original_updated_by=excluded.original_updated_by,captured_at=excluded.captured_at;
 perform pintart_core.sync_state(p,h.version+1);
 -- PIX projection is unchanged: the ledger was not touched.
 perform pintart_core.sync_document_metadata(p);
 if not pintart_core.snapshot_integrity() or pintart_core.reconstruct_state() is distinct from p then raise exception 'Falha de integridade.' using errcode='23514';end if;
 update pintart_private.state_head set version=h.version+1,updated_at=now(),updated_by=null where id=1;
 insert into pintart_private.audit(version,actor) values(h.version+1,null);
 insert into pintart_private.phone_identities(client_id) values(cid);
 -- A verified new registration receives its private form in the same transaction.
 perform pintart_private.forms_first_booking_create(cid);
 if jsonb_array_length(terms)>0 then perform pintart_private.portal_accept_items(cid,terms,args->'terms');end if;
 return jsonb_build_object('ok',true);
exception when unique_violation then return generic;
end $function$;
