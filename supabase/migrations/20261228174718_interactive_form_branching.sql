-- Branching questionnaires: preserve exact legacy equality; explicit inclusion for multiple choice.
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
   if jsonb_typeof(f->'when') is distinct from 'object' or not coalesce((f->'when'->>'field')=any(seen),false) or jsonb_typeof(f->'when'->'equals') is distinct from 'string' or length(f->'when'->>'equals') not between 1 and 150 or exists(select 1 from jsonb_each(f->'when') e where e.key not in ('field','equals','operator')) then raise exception 'A ramificação deve usar uma pergunta anterior e uma resposta válida.' using errcode='22023';end if;
   select value into prior from jsonb_array_elements(fields) where value->>'id'=f->'when'->>'field';
   if prior->>'type'='photo' or (prior->>'type'='yesno' and f->'when'->>'equals' not in ('Sim','Não')) or (prior->>'type' in ('single','multi') and not (prior->'options' @> jsonb_build_array(f->'when'->'equals'))) then raise exception 'A resposta da ramificação não é uma opção da pergunta anterior.' using errcode='22023';end if;
   if (prior->>'type'='multi' and f->'when'->>'operator' is distinct from 'includes') or (prior->>'type'<>'multi' and f->'when' ? 'operator') then raise exception 'Operador de ramificação inválido.' using errcode='22023';end if;
  end if;
  seen:=array_append(seen,f->>'id');
 end loop;
end $function$
;

CREATE OR REPLACE FUNCTION pintart_private.forms_visible(f jsonb, answers jsonb, active_ids text[])
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
 select not(f ? 'when') or coalesce((f->'when'->>'field')=any(active_ids) and case when f->'when'->>'operator'='includes' then jsonb_typeof(answers->(f->'when'->>'field'))='array' and (answers->(f->'when'->>'field')) @> jsonb_build_array(f->'when'->'equals') else answers->(f->'when'->>'field')=f->'when'->'equals' end,false)
$function$
;

-- Validate existing models and exercise synthetic paths without creating/updating any client record.
do $test$
declare f jsonb; fields jsonb; b jsonb:='{"required":true,"photo":false,"photo_required":false,"photo_max":1,"photo_label":"","options":[],"reuse":false,"client_visible":false}'; m record;
begin
 for m in select t.kind,t.fields from pintart_private.form_templates t loop
  perform pintart_private.forms_validate_template(m.kind,m.fields);
 end loop;
 fields:=jsonb_build_array(
   b||'{"id":"qroot","label":"Já fez alongamento?","section":"Início","type":"yesno"}',
   b||'{"id":"qyes","label":"Qual técnica?","section":"Experiência","type":"single","options":["Gel","Fibra"],"when":{"field":"qroot","equals":"Sim"}}',
   b||'{"id":"qmulti","label":"Reações","section":"Experiência","type":"multi","options":["Coceira","Dor"],"when":{"field":"qyes","equals":"Gel"}}',
   b||'{"id":"qdetail","label":"Detalhe","section":"Experiência","type":"text","when":{"field":"qmulti","equals":"Coceira","operator":"includes"}}',
   b||'{"id":"qno","label":"Expectativa","section":"Primeiro alongamento","type":"text","when":{"field":"qroot","equals":"Não"}}'
 );
 perform pintart_private.forms_validate_template('anamnesis',fields);
 if not pintart_private.forms_visible(fields->1,'{"qroot":"Sim"}',array['qroot']) or pintart_private.forms_visible(fields->4,'{"qroot":"Sim"}',array['qroot']) then raise exception 'Sim branch failed';end if;
 if not pintart_private.forms_visible(fields->4,'{"qroot":"Não"}',array['qroot']) or pintart_private.forms_visible(fields->1,'{"qroot":"Não"}',array['qroot']) then raise exception 'Não branch failed';end if;
 if not pintart_private.forms_visible(fields->3,'{"qmulti":["Dor","Coceira"]}',array['qmulti']) or pintart_private.forms_visible(fields->3,'{"qmulti":["Dor"]}',array['qmulti']) or pintart_private.forms_visible(fields->3,'{"qmulti":["Coceira"]}',array[]::text[]) then raise exception 'Nested multiselect branch failed';end if;
 begin
   perform pintart_private.forms_validate_template('anamnesis',jsonb_set(fields,'{1,when,equals}','"Talvez"'));
   raise exception 'Invalid choice accepted';
 exception when sqlstate '22023' then null;end;
 begin
   perform pintart_private.forms_validate_template('anamnesis',jsonb_set(fields,'{1,when,field}','"qno"'));
   raise exception 'Forward dependency accepted';
 exception when sqlstate '22023' then null;end;
end $test$;
