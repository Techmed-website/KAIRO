-- Operation 100: fairer rules (founder's decision, 8 Dec 2026).
--  1. A submitted set counts when the student answered at least min_answered_pct of it (blanks score as wrong),
--     not only when every question was answered. A daily set whose 60-minute clock ran out counts when at least
--     timeout_min_pct was answered; a mock still counts once its JAMB clock runs out.
--  2. A set caught up later in the week no longer counts as a miss (caught_up_counts_as_miss = false).
--  3. Soft start: until soft_until, and during each student's first new_member_grace_days, a broken rule gives a
--     warning (cbt.op100_warnings, shown in the app) instead of removing the student.
--  4. A student who joins part-way through a week (Tue to Sun) has until the NEXT Sunday to finish that week's sets.
--  5. Joining from 6 pm starts the race the next day (was 10 pm).
--  6. The three students removed on 7 Dec under the old rules are put back, their missed days excused, and every
--     submitted set that the new rule counts is counted.
-- Every value is a column of cbt.op100_config, so the founder can change it in the Supabase table editor.

alter table cbt.op100_config
  add column if not exists min_answered_pct int not null default 70 check (min_answered_pct between 1 and 100),
  add column if not exists timeout_min_pct int not null default 50 check (timeout_min_pct between 1 and 100),
  add column if not exists caught_up_counts_as_miss boolean not null default false,
  add column if not exists soft_until date not null default '2026-12-20',
  add column if not exists new_member_grace_days int not null default 7 check (new_member_grace_days >= 0),
  add column if not exists join_week_rolls_over boolean not null default true;
alter table cbt.op100_config alter column late_join_hour set default 18;
update cbt.op100_config set late_join_hour = 18, rules_version = '2026-12-08' where id;

create table if not exists cbt.op100_warnings (
  user_id uuid not null references cbt.profiles(id) on delete cascade,
  day date not null,
  reason text not null,
  created_at timestamptz not null default now(),
  primary key (user_id, day)
);
alter table cbt.op100_warnings enable row level security;
drop policy if exists op100_warnings_own on cbt.op100_warnings;
create policy op100_warnings_own on cbt.op100_warnings for select to authenticated using (user_id = auth.uid());
grant select on cbt.op100_warnings to authenticated;

-- The Sunday a set must be finished by: its own week's Sunday, a week later when excused, and a week later
-- when the student joined part-way through that week.
create or replace function cbt._op100_due(p_user uuid, p_day date, p_excused boolean default false) returns date
language sql stable security definer set search_path = cbt, pg_temp as $$
  select cbt._op100_week_start(p_day) + 6
       + case when p_excused then 7 else 0 end
       + case when (cbt._op100_cfg()).join_week_rolls_over
                   and exists (select 1 from cbt.op100_enrolments e where e.user_id = p_user
                           and cbt._op100_week_start(e.joined_on) = cbt._op100_week_start(p_day)
                           and e.joined_on > cbt._op100_week_start(e.joined_on)) then 7 else 0 end $$;

create or replace function cbt._op100_week_misses(p_user uuid, p_upto date) returns integer
language sql stable security definer set search_path = cbt, pg_temp as $$
  select count(*)::int from cbt.op100_days d join cbt.op100_enrolments e on e.user_id = d.user_id
  where d.user_id = p_user and d.day between greatest(cbt._op100_week_start(p_upto), e.joined_on) and p_upto
    and d.excuse_status is distinct from 'approved' and d.excuse_status is distinct from 'pending'
    and case when (cbt._op100_cfg()).caught_up_counts_as_miss then not d.on_time else d.completed_at is null end $$;

create or replace function cbt._op100_evaluate(p_user uuid, p_day date) returns text
language plpgsql security definer set search_path = cbt, pg_temp as $$
declare e cbt.op100_enrolments; c cbt.op100_config := cbt._op100_cfg(); ws date := cbt._op100_week_start(p_day);
        x date; v_reason text;
begin
  select * into e from cbt.op100_enrolments where user_id = p_user;
  if e.status <> 'active' or p_day < e.joined_on then return 'skip'; end if;
  -- every counting day of this week so far has a row (a student who never opened a day still missed it)
  for x in select generate_series(greatest(ws, e.joined_on), p_day, interval '1 day')::date loop
    insert into cbt.op100_days (user_id, day, day_no) values (p_user, x, x - c.start_date + 1) on conflict do nothing;
  end loop;
  if cbt._op100_week_misses(p_user, p_day) > c.week_miss_limit then
    v_reason := 'missed_3_days_in_a_week';
  elsif extract(isodow from p_day) = 7 then
    if exists (select 1 from cbt.op100_days d where d.user_id = p_user and d.day between e.joined_on and p_day
               and d.completed_at is null and d.excuse_status is distinct from 'approved' and d.excuse_status is distinct from 'pending'
               and cbt._op100_due(p_user, d.day, false) = p_day) then
      v_reason := 'unfinished_set_at_sunday_deadline';
    elsif exists (select 1 from cbt.op100_days d where d.user_id = p_user and d.day between e.joined_on and p_day
                  and d.completed_at is null and d.excuse_status = 'approved' and d.excuse_source is distinct from 'outage'
                  and cbt._op100_due(p_user, d.day, true) = p_day) then
      v_reason := 'excused_set_not_finished';
    end if;
  end if;
  if v_reason is not null then
    if p_day <= c.soft_until or p_day < e.joined_on + c.new_member_grace_days then
      insert into cbt.op100_warnings (user_id, day, reason) values (p_user, p_day, v_reason) on conflict do nothing;
      return 'warned';
    end if;
    perform cbt._op100_remove(p_user, v_reason);
    return 'removed';
  end if;
  if p_day >= c.end_date then
    update cbt.op100_enrolments set status = 'finished', updated_at = now() where user_id = p_user and status = 'active';
    return 'finished';
  end if;
  return 'ok';
end $$;

create or replace function cbt._op100_on_final(p_attempt uuid) returns void
language plpgsql security definer set search_path = cbt, pg_temp set jit = off as $$
declare
  t cbt.attempts; d cbt.op100_days; e cbt.op100_enrolments; c cbt.op100_config := cbt._op100_cfg();
  v_answered int; v_time numeric; v_at timestamptz; v_deadline timestamptz; v_limit int; v_timed_out boolean := false;
  v_total int;
begin
  select * into t from cbt.attempts where id = p_attempt;
  select * into d from cbt.op100_days where assessment_id = t.assessment_id;
  if d.user_id is null or d.user_id <> t.user_id or t.status <> 'final' then return; end if;
  select * into e from cbt.op100_enrolments where user_id = d.user_id;
  if e.status <> 'active' or d.day < e.joined_on then return; end if;
  if d.completed_at is not null and not d.voided then return; end if;        -- the first counted submission counts
  select count(*) filter (where selected_option is not null), sum(time_ms) / 1000.0
    into v_answered, v_time from cbt.attempt_answers where attempt_id = t.id;
  v_total := coalesce(t.total, d.total, c.daily_total);
  select time_limit_sec into v_limit from cbt.assessments where id = t.assessment_id;
  v_timed_out := coalesce(v_limit, 0) > 0 and (coalesce(t.duration_sec, 0) >= v_limit - 60
                  or (t.deadline_at is not null and coalesce(t.server_received_at, now()) >= t.deadline_at - interval '60 seconds'));
  if not (v_answered >= ceil(v_total * c.min_answered_pct / 100.0)
          or (v_timed_out and (d.is_mock or v_answered >= ceil(v_total * c.timeout_min_pct / 100.0)))) then
    return;                                                                  -- too much of the set left blank
  end if;
  -- when it was handed in (a recount later still uses the original submit time)
  v_at := least(cbt._op100_now(), coalesce(t.submitted_at, cbt._op100_now()));
  v_deadline := cbt._op100_day_end(cbt._op100_due(d.user_id, d.day, d.excuse_status = 'approved'));
  if v_at > v_deadline then return; end if;                                 -- too late to count
  v_time := greatest(coalesce(nullif(t.duration_sec, 0)::numeric, v_time, 0), 0);
  update cbt.op100_days set
    completed_at = v_at, on_time = v_at <= cbt._op100_day_end(d.day), attempt_id = t.id,
    score = t.score, total = t.total, avg_sec = round(v_time / greatest(v_answered, 1), 1),
    flagged = (v_time / greatest(v_answered, 1)) < c.speed_flag_sec, voided = false
  where user_id = d.user_id and day = d.day;
end $$;

create or replace function cbt._op100_day_json(d cbt.op100_days) returns jsonb
language sql stable security definer set search_path = cbt, pg_temp as $$
  select jsonb_build_object('day', d.day, 'day_no', d.day_no, 'assessment_id', d.assessment_id, 'is_mock', d.is_mock,
    'opens_at', (d.day + time '06:00') at time zone 'Africa/Lagos', 'deadline', cbt._op100_day_end(d.day),
    'catch_up_until', cbt._op100_day_end(cbt._op100_due(d.user_id, d.day, d.excuse_status = 'approved')),
    'completed', d.completed_at is not null, 'on_time', d.on_time, 'score', d.score, 'total', d.total,
    'review_count', cardinality(d.review_ids), 'excuse', d.excuse_status, 'voided', d.voided,
    'in_progress_attempt', (select t.id from cbt.attempts t where t.assessment_id = d.assessment_id and t.user_id = d.user_id
                            and t.status = 'in_progress' order by t.started_at desc limit 1)) $$;

create or replace function cbt.op100_today() returns jsonb
language plpgsql security definer set search_path = cbt, pg_temp set jit = off as $$
declare
  uid uuid := auth.uid(); c cbt.op100_config := cbt._op100_cfg(); e cbt.op100_enrolments; d cbt.op100_days;
  v_today date := cbt._op100_today(); ws date := cbt._op100_week_start(cbt._op100_today()); x date; v_catch jsonb := '[]';
  w cbt.op100_warnings;
begin
  if uid is null then raise exception 'not signed in' using errcode = '28000'; end if;
  select * into e from cbt.op100_enrolments where user_id = uid;
  if e.user_id is null then return jsonb_build_object('enrolled', false, 'counter', cbt._op100_counter()); end if;
  if e.status = 'active' and v_today between greatest(e.joined_on, c.start_date) and c.end_date then
    -- every unfinished set that is still open (its Sunday deadline has not passed), oldest first
    for x in select g::date from generate_series(greatest(ws - 7, e.joined_on, c.start_date), v_today - 1, interval '1 day') g
             left join cbt.op100_days dd on dd.user_id = uid and dd.day = g::date
             where dd.completed_at is null
               and not (dd.excuse_status is not distinct from 'approved' and dd.excuse_source is not distinct from 'outage')
               and cbt._op100_due(uid, g::date, dd.excuse_status is not distinct from 'approved') >= v_today
             order by 1 loop
      v_catch := v_catch || cbt._op100_day_json(cbt._op100_build_day(uid, x));
    end loop;
    d := cbt._op100_build_day(uid, v_today);
  end if;
  select * into w from cbt.op100_warnings where user_id = uid and day >= v_today - 7 order by day desc limit 1;
  return jsonb_build_object(
    'enrolled', true, 'me', cbt._op100_enrolment_json(e), 'counter', cbt._op100_counter(),
    'today', case when d.user_id is null then null else cbt._op100_day_json(d) end,
    'catch_up', v_catch,
    'week', (select coalesce(jsonb_agg(jsonb_build_object('day', dd.day, 'day_no', dd.day_no, 'completed', dd.completed_at is not null,
                                                          'on_time', dd.on_time, 'excuse', dd.excuse_status) order by dd.day), '[]')
             from cbt.op100_days dd where dd.user_id = uid and dd.day between ws and ws + 6),
    'misses_this_week', case when v_today > ws then cbt._op100_week_misses(uid, v_today - 1) else 0 end,
    'miss_limit', c.week_miss_limit,
    'excuses_left', c.excuse_limit - (select count(*) from cbt.op100_excuses x2 where x2.user_id = uid and x2.status in ('pending','approved')),
    'streak', cbt._op100_streak(uid),
    'days_done', (select count(*) from cbt.op100_days dd where dd.user_id = uid and dd.completed_at is not null),
    'questions_answered', (select coalesce(sum(dd.total), 0) from cbt.op100_days dd where dd.user_id = uid and dd.completed_at is not null),
    'warning', case when w.user_id is null then null else jsonb_build_object('day', w.day, 'reason', w.reason) end,
    'protected_until', greatest(c.soft_until, e.joined_on + c.new_member_grace_days - 1),
    'min_answered_pct', c.min_answered_pct,
    'caught_up_counts_as_miss', c.caught_up_counts_as_miss,
    'rules_current', exists (select 1 from cbt.op100_rule_acceptances a where a.user_id = uid and a.version = c.rules_version));
end $$;

-- 6. Put back the students the old rules removed on 7 Dec, excuse what they missed, then recount every submitted set.
with back as (
  update cbt.op100_enrolments set status = 'active', removed_on = null, removal_reason = null, updated_at = now()
  where status = 'removed' and removal_reason in ('missed_3_days_in_a_week', 'unfinished_set_at_sunday_deadline')
    and removed_on <= date '2026-12-08'
  returning user_id, joined_on
), logged as (
  insert into cbt.audit_log (action, entity, entity_id, diff)
  select 'op100_reinstated', 'op100_enrolment', user_id::text, jsonb_build_object('why', 'fairer rules 2026-12-08') from back
  returning entity_id
)
insert into cbt.op100_days (user_id, day, day_no, excuse_status, excuse_source)
select b.user_id, g::date, g::date - (cbt._op100_cfg()).start_date + 1, 'approved', 'outage'
from back b, generate_series(b.joined_on, cbt._op100_today() - 1, interval '1 day') g
on conflict (user_id, day) do update set excuse_status = 'approved', excuse_source = 'outage'
  where op100_days.completed_at is null
    and not exists (select 1 from cbt.attempts t where t.assessment_id = op100_days.assessment_id and t.status = 'final');

do $$
declare r record;
begin
  for r in select t.id from cbt.attempts t join cbt.op100_days d on d.assessment_id = t.assessment_id and d.user_id = t.user_id
           where t.status = 'final' and d.completed_at is null order by t.submitted_at nulls last loop
    perform cbt._op100_on_final(r.id);
  end loop;
end $$;

-- a day that now counts no longer needs the outage excuse given above
update cbt.op100_days set excuse_status = null, excuse_source = null
where excuse_source = 'outage' and completed_at is not null
  and user_id in (select entity_id::uuid from cbt.audit_log where action = 'op100_reinstated' and diff ->> 'why' = 'fairer rules 2026-12-08');
