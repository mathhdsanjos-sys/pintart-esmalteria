-- Customer notifications are a single explicit subscription, not a category menu.
-- Validate rather than widening any prior partial consent; the management audience
-- is deliberately excluded. No subscriptions or customer records are created.
alter table pintart_private.push_devices
 add constraint push_devices_client_all_notifications
 check (
   audience <> 'client' or (
     categories @> array['agenda','reminders','waitlist','payments','announcements']::text[]
     and categories <@ array['agenda','reminders','waitlist','payments','announcements']::text[]
   )
 );
