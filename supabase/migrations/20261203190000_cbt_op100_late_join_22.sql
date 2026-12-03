-- Founder decision (3 Dec 2026): joining at or after 22:00 Lagos starts the race the next day (was 18:00).
alter table cbt.op100_config alter column late_join_hour set default 22;
update cbt.op100_config set late_join_hour = 22 where id;
