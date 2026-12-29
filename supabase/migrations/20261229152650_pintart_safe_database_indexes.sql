-- Add a surrogate primary key without changing existing rate-limit values or uniqueness semantics.
set local lock_timeout = '3s';
alter table pintart_private.first_limits add column id bigint generated always as identity primary key;
-- Index foreign-key lookups; keep all existing indexes and records.
create index if not exists academy_comments_enrollment_fk_idx on pintart_private.academy_comments(enrollment_id);
create index if not exists academy_enrollments_last_lesson_fk_idx on pintart_private.academy_enrollments(last_lesson);
create index if not exists academy_payment_adjustments_replacement_fk_idx on pintart_private.academy_payment_adjustments(replacement_payment_id);
create index if not exists academy_progress_lesson_fk_idx on pintart_private.academy_progress(lesson_id);
create index if not exists form_first_booking_setting_template_fk_idx on pintart_private.form_first_booking_setting(template_id);
create index if not exists form_records_template_fk_idx on pintart_private.form_records(template_id);
create index if not exists legacy_state_archive_updated_by_fk_idx on pintart_private.legacy_state_archive(updated_by);
create index if not exists phone_portal_session_client_fk_idx on pintart_private.phone_portal_session(client_id);
create index if not exists push_deliveries_device_fk_idx on pintart_private.push_deliveries(device_id);
create index if not exists state_head_updated_by_fk_idx on pintart_private.state_head(updated_by);

