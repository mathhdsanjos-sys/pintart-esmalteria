-- Align the legacy first-booking automation with the mandatory publication workflow.
-- Do not activate or publish an existing model and retain the old settings for backup compatibility.
create or replace function pintart_private.forms_first_booking_create(cid text)
returns void language plpgsql set search_path to '' as $$
begin
 perform pintart_private.ensure_published_anamnesis(cid);
end $$;

create or replace function pintart_private.forms_first_booking_setting(action text,args jsonb)
returns jsonb language plpgsql set search_path to '' as $$
declare selected uuid;
begin
 if auth.uid() is null or not pintart_private.is_admin() or auth.jwt()->>'aal' is distinct from 'aal2' then
  raise exception 'Acesso administrativo com segundo fator obrigatório.' using errcode='42501';
 end if;
 if action='first_booking_setting_save' then
  raise exception 'A anamnese é obrigatória para agendar. Publique o modelo na área Modelos de fichas.' using errcode='22023';
 elsif action<>'first_booking_setting' then
  raise exception 'Operação inválida.' using errcode='22023';
 end if;
 select id into selected from pintart_private.form_templates where kind='anamnesis' and portal_published_at is not null and not archived;
 return jsonb_build_object('enabled',true,'template_id',selected);
end $$;
