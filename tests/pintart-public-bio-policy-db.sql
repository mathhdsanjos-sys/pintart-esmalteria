-- Synthetic fixture for empty homologation where the public bio table is absent.
-- Run in a rollback transaction. It reproduces the original visibility policies
-- and tests published and unpublished rows, not just a published production row.
create table public.pintart_public_bio(id integer primary key,published boolean not null);
alter table public.pintart_public_bio enable row level security;
grant select on public.pintart_public_bio to anon,authenticated;
grant update on public.pintart_public_bio to authenticated;
create policy bio_admin_read on public.pintart_public_bio for select to authenticated using ((select pintart_private.is_admin()));
create policy bio_public_read on public.pintart_public_bio for select to anon,authenticated using (published);
create policy bio_admin_write on public.pintart_public_bio for update to authenticated using ((select pintart_private.is_admin())) with check ((select pintart_private.is_admin()));
insert into public.pintart_public_bio values(1,true),(2,false);
-- Apply migration 20261228015100 here before running the assertions below.
