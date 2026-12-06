-- Operation 100, batch 1 (5 Dec 2026, founder's request):
--   1. Every daily set is timed: a fixed 60 minutes for the 100 questions (mock days keep the JAMB 2-hour clock).
--      The rule that a set counts only when every question is answered stays. If the hour runs out with blanks,
--      the set is not counted and the student opens it again (a fresh hour). Sets already built (Day 1 and any
--      catch-up) keep the clock they were built with, so nobody mid-set has the rules changed under them.
--   2. cbt.op100_my_days(): the caller's whole race history, newest first, for the "Your days" list and sharing.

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
          3600, (p_day + time '06:00') at time zone 'Africa/Lagos', null, 'after_submit',
          false, false, 'live', p_user, true)
  returning id into v_a;

  foreach v_sid in array e.subjects loop
    i := i + 1;
    v_count := case when v_mock then case when (select code from cbt.subjects where id = v_sid) = 'ENG' then 60 else 40 end
                    else v_each + case when i <= v_extra then 1 else 0 end end;
    for r in select * from cbt._op100_pick(p_user, v_sid, v_count, v_no >= c.exam_mode_day or v_mock, v_picked) loop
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

-- The caller's race history: one row per race day up to today, newest first.
create or replace function cbt.op100_my_days()
returns jsonb language sql stable security definer set search_path = cbt, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'day', d.day, 'day_no', d.day_no, 'is_mock', d.is_mock, 'completed', d.completed_at is not null,
           'on_time', coalesce(d.on_time, false), 'score', d.score, 'total', d.total, 'attempt_id', d.attempt_id,
           'excuse', d.excuse_status, 'voided', coalesce(d.voided, false)) order by d.day desc), '[]'::jsonb)
  from cbt.op100_days d
  where d.user_id = auth.uid() and d.day <= cbt._op100_today() $$;
revoke execute on function cbt.op100_my_days() from public, anon;
grant execute on function cbt.op100_my_days() to authenticated;
