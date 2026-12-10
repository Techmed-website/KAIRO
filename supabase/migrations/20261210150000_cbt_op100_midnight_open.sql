-- Operation 100: each day's set opens at 00:00 (midnight) Lagos instead of 06:00 (founder's request, 10 Dec 2026).
-- Students asked to be able to do a day's set as soon as the day starts, ahead of their own schedule, instead of
-- waiting for 6 am. Nothing else changes: the 60-minute clock, the 11:59 pm deadline, catch-up and the rules.
--   1. New sets are built with opens_at = midnight of their day.
--   2. The day data the app reads (op100_today) reports the midnight opening time.
--   3. Sets already built for a day that has not started yet are moved to midnight too.
--   4. The rules check (op100-nightly) now runs at 00:00 Lagos and the pre-build at 00:02, so yesterday is judged
--      before anyone starts today and sets are waiting. Students who open the app at 00:00 get theirs built on the
--      spot by op100_today(), as before.

create or replace function cbt._op100_build_day(p_user uuid, p_day date)
returns cbt.op100_days language plpgsql volatile security definer set search_path = cbt, pg_temp set jit = off as $$
declare
  c cbt.op100_config := cbt._op100_cfg(); e cbt.op100_enrolments; d cbt.op100_days;
  v_no int := p_day - c.start_date + 1; v_mock boolean := p_day = any(c.mock_dates);
  v_n int; v_each int; v_extra int; i int := 0; v_sid smallint; v_count int; v_a uuid; v_total int;
  v_review uuid[] := '{}'; v_picked uuid[] := '{}'; r record;
begin
  perform pg_advisory_xact_lock(hashtextextended('op100:' || p_user::text || ':' || p_day::text, 0));
  select * into d from cbt.op100_days where user_id = p_user and day = p_day;
  if d.assessment_id is not null then return d; end if;
  select * into e from cbt.op100_enrolments where user_id = p_user;
  if e.user_id is null then raise exception 'not enrolled' using errcode = 'P0002'; end if;
  if p_day < c.start_date or p_day > c.end_date then raise exception 'not a race day' using errcode = '22023'; end if;

  v_n := cardinality(e.subjects);
  v_each := c.daily_total / v_n; v_extra := c.daily_total % v_n;

  insert into cbt.assessments (type, title, time_limit_sec, opens_at, attempts_allowed, answers_visibility,
                               ranked, offline_allowed, status, created_by, personal)
  values (case when v_mock then 'mock' else 'practice' end::cbt.assessment_type,
          'Operation 100 · Day ' || v_no || case when v_mock then ' · Mock' else '' end,
          3600, p_day::timestamp at time zone 'Africa/Lagos', null, 'after_submit',
          false, false, 'live', p_user, true)
  returning id into v_a;

  foreach v_sid in array e.subjects loop
    i := i + 1;
    v_count := case when v_mock then case when (select code from cbt.subjects where id = v_sid) = 'ENG' then 60 else 40 end
                    else v_each + case when i <= v_extra then 1 else 0 end end;
    for r in select * from cbt._op100_pick2(p_user, v_sid, v_count, v_no >= c.exam_mode_day or v_mock, v_picked, v_mock) loop
      insert into cbt.assessment_questions (assessment_id, question_id, question_version, position)
      values (v_a, r.question_id, r.version, cardinality(v_picked) + 1);
      v_picked := v_picked || r.question_id;
      if r.is_review then v_review := v_review || r.question_id; end if;
    end loop;
  end loop;
  v_total := cardinality(v_picked);
  if v_total = 0 then raise exception 'no questions available' using errcode = 'P0002'; end if;
  if v_mock then
    update cbt.assessments set time_limit_sec = greatest(600, (7200 * v_total / 180)) where id = v_a;
  end if;

  insert into cbt.op100_days (user_id, day, day_no, assessment_id, is_mock, review_ids, total)
  values (p_user, p_day, v_no, v_a, v_mock, v_review, v_total)
  on conflict (user_id, day) do update set assessment_id = excluded.assessment_id, is_mock = excluded.is_mock,
    review_ids = excluded.review_ids, total = excluded.total
  returning * into d;
  return d;
end $$;
revoke execute on function cbt._op100_build_day(uuid, date) from public, anon, authenticated;

create or replace function cbt._op100_day_json(d cbt.op100_days) returns jsonb
language sql stable security definer set search_path = cbt, pg_temp as $$
  select jsonb_build_object('day', d.day, 'day_no', d.day_no, 'assessment_id', d.assessment_id, 'is_mock', d.is_mock,
    'opens_at', d.day::timestamp at time zone 'Africa/Lagos', 'deadline', cbt._op100_day_end(d.day),
    'catch_up_until', cbt._op100_day_end(cbt._op100_due(d.user_id, d.day, d.excuse_status = 'approved')),
    'completed', d.completed_at is not null, 'on_time', d.on_time, 'score', d.score, 'total', d.total,
    'review_count', cardinality(d.review_ids), 'excuse', d.excuse_status, 'voided', d.voided,
    'in_progress_attempt', (select t.id from cbt.attempts t where t.assessment_id = d.assessment_id and t.user_id = d.user_id
                            and t.status = 'in_progress' order by t.started_at desc limit 1)) $$;

-- 3. Sets built for a day that has not started yet (catch-up builds never are, but be safe) open at its midnight.
update cbt.assessments a set opens_at = d.day::timestamp at time zone 'Africa/Lagos'
from cbt.op100_days d
where a.id = d.assessment_id and a.opens_at > now() and a.opens_at <> d.day::timestamp at time zone 'Africa/Lagos';

-- 4. Jobs (UTC; Lagos is UTC+1). cron.schedule with an existing name replaces that job's schedule.
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('op100-nightly', '0 23 * * *', 'select cbt.op100_nightly()');    -- 00:00 Lagos
    perform cron.schedule('op100-build',   '2 23 * * *', 'select cbt.op100_build_all()');  -- 00:02 Lagos
  end if;
end $$;
