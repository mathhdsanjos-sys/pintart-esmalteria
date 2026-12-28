create or replace function pintart_private.publication_state_kinds(p jsonb, prior jsonb) returns text[]
language plpgsql stable set search_path='' as $$
declare kinds text[]:='{}'; k text; s jsonb:=coalesce(p->'settings','{}'); old_s jsonb:=coalesce(prior->'settings','{}');
begin
 if s->'publicOpen'='true'::jsonb and (
   old_s->'publicOpen' is distinct from 'true'::jsonb
   or exists(select 1 from jsonb_array_elements_text(coalesce(s->'openMonths','["2026-12"]'::jsonb)) m
     where m>=to_char(now() at time zone 'America/Sao_Paulo','YYYY-MM') and not (coalesce(old_s->'openMonths','["2026-12"]'::jsonb) ? m))
 ) then kinds:=array_append(kinds,'agenda');end if;
 if coalesce(s->>'portalRules','') is distinct from coalesce(old_s->>'portalRules','')
 or coalesce(s->'cancelNoticeHours','24'::jsonb) is distinct from coalesce(old_s->'cancelNoticeHours','24'::jsonb)
 then kinds:=array_append(kinds,'rules');end if;
 if exists(select 1 from jsonb_array_elements(coalesce(p->'services','[]')) a
  join jsonb_array_elements(coalesce(prior->'services','[]')) b on b->>'id'=a->>'id'
  where pintart_private.portal_category_visible(p,a->>'id') and (a->'price' is distinct from b->'price' or coalesce(a->'addonRates','{}'::jsonb) is distinct from coalesce(b->'addonRates','{}'::jsonb)))
 or exists(select 1 from jsonb_array_elements(coalesce(p->'revisions','[]')) a
  where pintart_private.portal_category_visible(p,a->>'service')
  and not exists(select 1 from jsonb_array_elements(coalesce(prior->'revisions','[]')) b
  where b->>'id'=a->>'id' and b->'price' is not distinct from a->'price' and b->'date' is not distinct from a->'date' and b->'service' is not distinct from a->'service'))
 or exists(select 1 from jsonb_array_elements(coalesce(prior->'revisions','[]')) b
  where pintart_private.portal_category_visible(p,b->>'service') and b->>'date'>=(now() at time zone 'America/Sao_Paulo')::date::text
  and not exists(select 1 from jsonb_array_elements(coalesce(p->'revisions','[]')) a where a->>'id'=b->>'id'))
 then kinds:=array_append(kinds,'prices');end if;
 if exists(select 1 from jsonb_array_elements(coalesce(p->'services','[]')) a
  where pintart_private.portal_category_visible(p,a->>'id')
  and (not pintart_private.portal_category_visible(prior,a->>'id') or exists(select 1 from jsonb_array_elements(coalesce(prior->'services','[]')) b where b->>'id'=a->>'id' and (
     exists(select 1 from unnest(array['name','cat','description','duration','maintenance','max','application','secondary','addonOnly','addonMax','billingMode','sharedNails','addonReminder','approvalMode','reviewMode']) key where a->key is distinct from b->key)
     or not (coalesce(a->'allowedAddons','[]'::jsonb) @> coalesce(b->'allowedAddons','[]'::jsonb) and coalesce(b->'allowedAddons','[]'::jsonb) @> coalesce(a->'allowedAddons','[]'::jsonb))
   ))))
 then kinds:=array_append(kinds,'services');end if;
 foreach k in array array['products','gallery','courses'] loop
  if k='products' and s->'shop' is distinct from 'true'::jsonb then continue;end if;
  if exists(select 1 from jsonb_array_elements(coalesce(p->k,'[]')) a
    where a->'active'='true'::jsonb and nullif(a->>'archivedAt','') is null and nullif(a->>'deletedAt','') is null
    and (
      (k='products' and old_s->'shop' is distinct from 'true'::jsonb)
      or not exists(select 1 from jsonb_array_elements(coalesce(prior->k,'[]')) b
       where b->>'id'=a->>'id' and b->'active'='true'::jsonb and nullif(b->>'archivedAt','') is null and nullif(b->>'deletedAt','') is null
       and (a-array['clicks','views','updatedAt','createdAt','order','ordinal','archivedWasActive'])=(b-array['clicks','views','updatedAt','createdAt','order','ordinal','archivedWasActive']))
    )) then kinds:=array_append(kinds,k);end if;
 end loop;
 if exists(select 1 from unnest(array['portalTitle','portalSubtitle','portalAbout','portalAddress','portalAdditional']) v
 where coalesce(s->>v,'') is distinct from coalesce(old_s->>v,'')) then kinds:=array_append(kinds,'studio');end if;
 return kinds;
end $$;

create or replace function pintart_private.publication_state_changes(p jsonb, prior jsonb) returns void
language plpgsql set search_path='' as $$
declare k text; ttl text; msg text;
begin
 foreach k in array pintart_private.publication_state_kinds(p,prior) loop
  case k
   when 'agenda' then ttl:='Agenda liberada';msg:='Novos períodos estão disponíveis para agendamento. Confira na Pintart.';
   when 'rules' then ttl:='Regras do estúdio atualizadas';msg:='Consulte as novas orientações no portal da Pintart.';
   when 'prices' then ttl:='Tabela de preços atualizada';msg:='Há novos valores ou reajustes programados. Confira os serviços no portal.';
   when 'services' then ttl:='Procedimentos atualizados';msg:='Confira os serviços e condições de atendimento atualizados na Pintart.';
   when 'products' then ttl:='Novidades na vitrine';msg:='Há novos produtos ou informações atualizadas. Confira na loja da Pintart.';
   when 'gallery' then ttl:='Novas inspirações';msg:='Confira as novidades no álbum da Pintart.';
   when 'courses' then ttl:='Novidades do estúdio';msg:='Confira os cursos e novidades publicados na Pintart.';
   when 'studio' then ttl:='Informações do estúdio atualizadas';msg:='Confira as novidades no portal da Pintart.';
   else continue;
  end case;
  perform pintart_private.publication_emit(k,'state:'||txid_current()::text||':'||k,ttl,msg);
 end loop;
end $$;

