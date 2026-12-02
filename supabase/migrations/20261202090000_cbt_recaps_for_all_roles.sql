-- Recaps for everyone who practises, not only role 'student'. Admins, editors and tutors who answer questions on KAIRO
-- (the founder testing the app, tutors practising) were skipped, so their /recap page stayed empty. Guests (anonymous
-- sessions) and accounts that never started a session are still left out.
create or replace function cbt.build_recaps(p_kind text, p_from date, p_to date)
returns integer language plpgsql security definer set search_path = cbt, pg_temp as $$
declare n int;
begin
  insert into cbt.recaps (user_id, kind, period_start, period_end, data)
  select p.id, p_kind, p_from, p_to, cbt._recap(p.id, p_from, p_to)
  from cbt.profiles p join auth.users u on u.id = p.id
  where not coalesce(u.is_anonymous, false)
    and exists (select 1 from cbt.attempts t where t.user_id = p.id and t.started_at < ((p_to + 1)::timestamp) at time zone 'Africa/Lagos')
  on conflict (user_id, kind, period_start) do nothing;
  get diagnostics n = row_count;
  return n;
end $$;
