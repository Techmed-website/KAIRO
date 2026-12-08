-- Exam integrity (founder's decision, 8 Dec 2026).
--  1. Leaving the exam screen is recorded on the server (cbt.attempt_focus) for guarded papers: CBT mocks, the daily
--     Builder quiz, challenges, Operation 100 sets and ranked papers. The app warns on each departure and submits
--     the paper on the max_leaves-th one. An Operation 100 set submitted that way is flagged for review.
--  2. Leaderboard points (KAIRO points / XP) cannot be padded:
--     - answers given faster than min_answer_ms earn nothing (tapping through without reading),
--     - a mock earns its bonus only when it took at least mock_min_sec_per_answer seconds per answer,
--     - attempts rejected by staff earn nothing.
-- The numbers live in cbt.integrity_config (one row), editable in the Supabase table editor.

create table if not exists cbt.integrity_config (
  id boolean primary key default true check (id),
  focus_guard boolean not null default true,
  max_leaves int not null default 3 check (max_leaves between 1 and 20),
  min_answer_ms int not null default 1500 check (min_answer_ms >= 0),
  mock_min_sec_per_answer int not null default 5 check (mock_min_sec_per_answer >= 0),
  updated_at timestamptz not null default now()
);
insert into cbt.integrity_config (id) values (true) on conflict do nothing;
alter table cbt.integrity_config enable row level security;

create table if not exists cbt.attempt_focus (
  attempt_id uuid primary key references cbt.attempts(id) on delete cascade,
  user_id uuid not null,
  leaves int not null default 0,
  first_left_at timestamptz,
  last_left_at timestamptz,
  auto_submitted boolean not null default false
);
create index if not exists attempt_focus_user on cbt.attempt_focus (user_id);
alter table cbt.attempt_focus enable row level security;
drop policy if exists attempt_focus_own on cbt.attempt_focus;
create policy attempt_focus_own on cbt.attempt_focus for select to authenticated using (user_id = auth.uid());
grant select on cbt.attempt_focus to authenticated;

-- What the app needs to know (public: no secrets in it).
create or replace function cbt.integrity_settings() returns jsonb
language sql stable security definer set search_path = cbt, pg_temp as $$
  select jsonb_build_object('focus_guard', c.focus_guard, 'max_leaves', c.max_leaves) from cbt.integrity_config c where c.id $$;
grant execute on function cbt.integrity_settings() to anon, authenticated;

-- One departure from the exam screen. p_auto = the app is submitting the paper because of it.
-- Only the student's own paper while it is still open; the count can only go up.
create or replace function cbt.log_focus_loss(p_attempt uuid, p_auto boolean default false) returns integer
language plpgsql security definer set search_path = cbt, pg_temp as $$
declare n int;
begin
  if not exists (select 1 from cbt.attempts t where t.id = p_attempt and t.user_id = auth.uid() and t.status = 'in_progress') then
    return 0;
  end if;
  insert into cbt.attempt_focus as f (attempt_id, user_id, leaves, first_left_at, last_left_at, auto_submitted)
  values (p_attempt, auth.uid(), 1, now(), now(), coalesce(p_auto, false))
  on conflict (attempt_id) do update set leaves = f.leaves + 1, last_left_at = now(),
                                         auto_submitted = f.auto_submitted or coalesce(p_auto, false)
  returning leaves into n;
  -- giveaway mocks keep their own counter in the results table too
  update cbt.event_entries set tab_switches = tab_switches + 1 where attempt_id = p_attempt;
  return n;
end $$;
grant execute on function cbt.log_focus_loss(uuid, boolean) to authenticated;

-- Operation 100: same as 20261208100000, plus a set submitted for leaving the screen is flagged for review.
create or replace function cbt._op100_on_final(p_attempt uuid) returns void
language plpgsql security definer set search_path = cbt, pg_temp set jit = off as $$
declare
  t cbt.attempts; d cbt.op100_days; e cbt.op100_enrolments; c cbt.op100_config := cbt._op100_cfg();
  v_answered int; v_time numeric; v_at timestamptz; v_deadline timestamptz; v_limit int; v_timed_out boolean := false;
  v_total int; v_left boolean;
begin
  select * into t from cbt.attempts where id = p_attempt;
  select * into d from cbt.op100_days where assessment_id = t.assessment_id;
  if d.user_id is null or d.user_id <> t.user_id or t.status <> 'final' then return; end if;
  select * into e from cbt.op100_enrolments where user_id = d.user_id;
  if e.status <> 'active' or d.day < e.joined_on then return; end if;
  if d.completed_at is not null and not d.voided then return; end if;
  select count(*) filter (where selected_option is not null), sum(time_ms) / 1000.0
    into v_answered, v_time from cbt.attempt_answers where attempt_id = t.id;
  v_total := coalesce(t.total, d.total, c.daily_total);
  select time_limit_sec into v_limit from cbt.assessments where id = t.assessment_id;
  v_timed_out := coalesce(v_limit, 0) > 0 and (coalesce(t.duration_sec, 0) >= v_limit - 60
                  or (t.deadline_at is not null and coalesce(t.server_received_at, now()) >= t.deadline_at - interval '60 seconds'));
  if not (v_answered >= ceil(v_total * c.min_answered_pct / 100.0)
          or (v_timed_out and (d.is_mock or v_answered >= ceil(v_total * c.timeout_min_pct / 100.0)))) then
    return;
  end if;
  v_at := least(cbt._op100_now(), coalesce(t.submitted_at, cbt._op100_now()));
  v_deadline := cbt._op100_day_end(cbt._op100_due(d.user_id, d.day, d.excuse_status = 'approved'));
  if v_at > v_deadline then return; end if;
  v_time := greatest(coalesce(nullif(t.duration_sec, 0)::numeric, v_time, 0), 0);
  v_left := exists (select 1 from cbt.attempt_focus f where f.attempt_id = t.id
                    and (f.auto_submitted or f.leaves >= (select max_leaves from cbt.integrity_config where id)));
  update cbt.op100_days set
    completed_at = v_at, on_time = v_at <= cbt._op100_day_end(d.day), attempt_id = t.id,
    score = t.score, total = t.total, avg_sec = round(v_time / greatest(v_answered, 1), 1),
    flagged = (v_time / greatest(v_answered, 1)) < c.speed_flag_sec or v_left, voided = false
  where user_id = d.user_id and day = d.day;
end $$;

-- KAIRO points: as 20261127090000, with the three anti-padding filters (see the header).
create or replace function cbt._xp_events(p_uid uuid)
returns table(user_id uuid, at timestamptz, kind text, xp integer)
language sql stable security definer set search_path = cbt, pg_temp as $$
  with cfg as (select * from cbt.integrity_config where id),
  fa as (
    select t.id, t.user_id, t.assessment_id, t.score, t.total, t.server_received_at at_, t.duration_sec,
           (t.server_received_at at time zone 'Africa/Lagos')::date d, a.type::text atype
    from cbt.attempts t
    join cbt.assessments a on a.id = t.assessment_id
    join auth.users u on u.id = t.user_id
    where t.status = 'final' and t.server_received_at is not null and not coalesce(u.is_anonymous, false)
      and t.reject_reason is null
      and (p_uid is null or t.user_id = p_uid)
  ), ans as (
    select distinct on (fa.user_id, fa.d, aa.question_id) fa.id attempt_id, fa.user_id, fa.d, fa.at_, coalesce(aa.is_correct, false) ok
    from fa join cbt.attempt_answers aa on aa.attempt_id = fa.id
    where aa.selected_option is not null
      and coalesce(aa.time_ms, 0) >= coalesce((select min_answer_ms from cfg), 0)
    order by fa.user_id, fa.d, aa.question_id, fa.at_, fa.id
  ), per_att as (
    select attempt_id, user_id, d, min(at_) at_, sum(1 + 2 * ok::int)::int raw, count(*)::int n from ans group by 1, 2, 3
  ), capped as (
    select *, sum(raw) over (partition by user_id, d order by at_, attempt_id) cum from per_att
  ), cnt as (
    select fa.*,
      (select count(*) from cbt.attempt_answers aa where aa.attempt_id = fa.id and aa.selected_option is not null) answered,
      row_number() over (partition by fa.user_id, fa.assessment_id order by fa.at_, fa.id) nth
    from fa
  ), sess as (
    select c.user_id, c.at_, row_number() over (partition by c.user_id, c.d order by c.at_, c.id) k
    from cnt c join per_att p on p.attempt_id = c.id
    where c.nth = 1 and p.n >= 10 and c.atype not in ('daily_quiz', 'challenge', 'mock')
  ), mocks as (
    select user_id, at_, row_number() over (partition by user_id, d order by at_, id) k
    from cnt where atype = 'mock' and answered >= 120
      and coalesce(duration_sec, 0) >= answered * coalesce((select mock_min_sec_per_answer from cfg), 0)
  ), days as (
    select distinct on (user_id, d) user_id, at_ from fa order by user_id, d, at_
  )
  select user_id, at_, 'answers', (least(cum, 300) - least(cum - raw, 300))::int from capped
  union all select user_id, at_, 'session', 10 from sess where k <= 5
  union all select user_id, at_, 'daily_quiz', 20 from cnt where nth = 1 and atype in ('daily_quiz', 'challenge')
  union all select user_id, at_, 'daily_quiz_strong', 10 from cnt where nth = 1 and atype in ('daily_quiz', 'challenge') and total > 0 and score >= 0.8 * total
  union all select user_id, at_, 'mock', 50 from mocks where k = 1
  union all select user_id, at_, 'day', 5 from days
  union all select ub.user_id, ub.earned_at, 'badge', 25 from cbt.user_badges ub join auth.users u on u.id = ub.user_id
            join cbt.badges b on b.code = ub.badge_code
            where not coalesce(u.is_anonymous, false) and (p_uid is null or ub.user_id = p_uid)
              and b.category is distinct from 'referral' $$;
