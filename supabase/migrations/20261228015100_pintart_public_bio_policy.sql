-- Preserve the exact published/admin visibility rule while avoiding two
-- permissive SELECT checks for the authenticated role. The write and backup
-- policies remain untouched.
alter policy bio_admin_read on public.pintart_public_bio
 to authenticated using (published or (select pintart_private.is_admin()));
alter policy bio_public_read on public.pintart_public_bio
 to anon using (published);
