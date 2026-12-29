-- Preserve read-only backup coverage for the new identity sequence.
grant select on sequence pintart_private.first_limits_id_seq to pintart_backup_reader;

