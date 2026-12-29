-- Remove only cancelled, never-submitted, empty form records without attached photos.
-- Finalized records and any record with answers or photos are never deleted by this rule.
create function pintart_private.prune_empty_cancelled_form()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  delete from pintart_private.form_records r
  where r.id=new.id
    and r.status='cancelled'
    and r.submitted_at is null
    and r.submitted_by is null
    and r.answers='{}'::jsonb
    and not exists (select 1 from pintart_private.form_photos p where p.record_id=r.id);
  return null;
end;
$$;
revoke all on function pintart_private.prune_empty_cancelled_form() from public, anon, authenticated;

create trigger prune_empty_cancelled_form
after update of status on pintart_private.form_records
for each row when (old.status is distinct from new.status and new.status='cancelled')
execute function pintart_private.prune_empty_cancelled_form();

-- Exercise four isolated fixture records; deliberately roll back the fixture subtransaction.
do $test$
declare
  t pintart_private.form_templates%rowtype;
  cid text := 'prune-test-'||gen_random_uuid()::text;
  empty_id uuid; answer_id uuid; photo_id uuid; filled_id uuid;
begin
  begin
    select * into strict t from pintart_private.form_templates where kind='anamnesis' and not archived order by created_at limit 1;
    insert into pintart_private.form_records(client_id,kind,template_id,template_revision,title,fields)
    values(cid,'anamnesis',t.id,t.revision,'Teste temporário',t.fields) returning id into empty_id;
    update pintart_private.form_records set status='cancelled' where id=empty_id;
    if exists(select 1 from pintart_private.form_records where id=empty_id) then raise exception 'Empty cancellation not removed'; end if;
    insert into pintart_private.form_records(client_id,kind,template_id,template_revision,title,fields,answers)
    values(cid,'anamnesis',t.id,t.revision,'Teste temporário',t.fields,'{"test":"answer"}'::jsonb) returning id into answer_id;
    update pintart_private.form_records set status='cancelled' where id=answer_id;
    if not exists(select 1 from pintart_private.form_records where id=answer_id and answers='{"test":"answer"}'::jsonb) then raise exception 'Answered record lost'; end if;
    insert into pintart_private.form_records(client_id,kind,template_id,template_revision,title,fields)
    values(cid,'anamnesis',t.id,t.revision,'Teste temporário',t.fields) returning id into photo_id;
    insert into pintart_private.form_photos(record_id,field_id,caption,photo,ordinal)
    values(photo_id,'test','Foto de teste',decode('ffd8ffd9','hex'),1);
    update pintart_private.form_records set status='cancelled' where id=photo_id;
    if not exists(select 1 from pintart_private.form_records r join pintart_private.form_photos p on p.record_id=r.id where r.id=photo_id and r.status='cancelled') then raise exception 'Photo record lost'; end if;
    insert into pintart_private.form_records(client_id,kind,template_id,template_revision,title,fields,status,submitted_at,submitted_by)
    values(cid,'anamnesis',t.id,t.revision,'Teste temporário',t.fields,'submitted',now(),'client') returning id into filled_id;
    update pintart_private.form_records set status='cancelled' where id=filled_id;
    if not exists(select 1 from pintart_private.form_records where id=filled_id and submitted_at is not null and submitted_by='client') then raise exception 'Previously submitted record lost'; end if;
    raise exception using errcode='P0002',message='prune fixture passed; roll back';
  exception when sqlstate 'P0002' then
    if sqlerrm<>'prune fixture passed; roll back' then raise; end if;
  end;
end;
$test$;

-- Cleanup the existing qualifying records. The photo FK is non-cascading as additional protection.
delete from pintart_private.form_records r
where r.status='cancelled'
  and r.submitted_at is null
  and r.submitted_by is null
  and r.answers='{}'::jsonb
  and not exists (select 1 from pintart_private.form_photos p where p.record_id=r.id);
