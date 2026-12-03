-- Operation 100: tell a student the moment the rules remove them (push + email), once each.
-- Only the two automatic removals that the "send an excuse" route can still undo get a notice:
--   missed_3_days_in_a_week, unfinished_set_at_sunday_deadline.
-- Nothing is dropped. The Edge Function op100-notify reads cbt.op100_notice_queue() every 5 minutes, sends, then calls
-- cbt.op100_notice_done(). A notice never goes out twice, and is skipped if the student was reinstated or re-entered.

create table if not exists cbt.op100_notices (
  id bigint generated always as identity primary key,
  user_id uuid not null references cbt.op100_enrolments (user_id),
  removed_on date not null,
  reason text not null,
  created_at timestamptz not null default now(),
  push_at timestamptz,
  email_at timestamptz,
  unique (user_id, removed_on)
);
alter table cbt.op100_notices enable row level security;     -- no policy: the service role only
revoke all on cbt.op100_notices from public, anon, authenticated;

create or replace function cbt._op100_remove(p_user uuid, p_reason text, p_status text default 'removed')
returns void language plpgsql security definer set search_path = cbt, pg_temp as $$
begin
  update cbt.op100_enrolments set status = p_status, removed_on = cbt._op100_today(), removal_reason = p_reason, updated_at = now()
  where user_id = p_user and status = 'active';
  if found then
    insert into cbt.audit_log (action, entity, entity_id, diff)
    values ('op100_' || p_status, 'op100_enrolment', p_user::text, jsonb_build_object('reason', p_reason));
    if p_status = 'removed' and p_reason in ('missed_3_days_in_a_week', 'unfinished_set_at_sunday_deadline') then
      insert into cbt.op100_notices (user_id, removed_on, reason) values (p_user, cbt._op100_today(), p_reason)
      on conflict (user_id, removed_on) do nothing;
    end if;
  end if;
end $$;
revoke execute on function cbt._op100_remove(uuid, text, text) from public, anon, authenticated;

-- Who still needs which message. Email respects "unsubscribe from all"; a missing or unconfirmed address is skipped.
create or replace function cbt.op100_notice_queue(p_limit int default 200)
returns jsonb language sql stable security definer set search_path = cbt, pg_temp as $$
  select coalesce(jsonb_agg(x.j order by x.id), '[]'::jsonb) from (
    select n.id, jsonb_build_object(
      'id', n.id, 'user_id', n.user_id, 'reason', n.reason, 'removed_on', n.removed_on,
      'first_name', nullif(split_part(btrim(coalesce(p.full_name, u.raw_user_meta_data ->> 'full_name', u.raw_user_meta_data ->> 'name', '')), ' ', 1), ''),
      'email', lower(u.email),
      'unsub_all', cbt._unsub_token(n.user_id, 'all'),
      'subjects', cardinality(e.subjects),
      'reentry_price', cardinality(e.subjects) * coalesce(((select c.prices from cbt.op100_config c limit 1) ->> 'reentry_per_subject')::int, 1000),
      'excuse_open', n.removed_on >= cbt._op100_today(),            -- the excuse is allowed until midnight on the day of removal
      'push_due', n.push_at is null,
      'email_due', n.email_at is null and u.email is not null and u.email_confirmed_at is not null and cbt._email_ok(n.user_id, 'op100')) j
    from cbt.op100_notices n
    join cbt.op100_enrolments e on e.user_id = n.user_id and e.status = 'removed' and e.removed_on = n.removed_on
    join auth.users u on u.id = n.user_id
    left join cbt.profiles p on p.id = n.user_id
    where n.created_at > now() - interval '2 days'
      and (n.push_at is null or (n.email_at is null and u.email is not null and u.email_confirmed_at is not null and cbt._email_ok(n.user_id, 'op100')))
    order by n.id limit greatest(least(coalesce(p_limit, 200), 500), 1)) x $$;

create or replace function cbt.op100_notice_done(p_id bigint, p_channel text)
returns void language sql volatile security definer set search_path = cbt, pg_temp as $$
  update cbt.op100_notices set
    push_at  = case when p_channel = 'push'  then coalesce(push_at, now())  else push_at end,
    email_at = case when p_channel = 'email' then coalesce(email_at, now()) else email_at end
  where id = p_id $$;

revoke execute on function cbt.op100_notice_queue(int), cbt.op100_notice_done(bigint, text) from public, anon, authenticated;
grant execute on function cbt.op100_notice_queue(int), cbt.op100_notice_done(bigint, text) to service_role;
