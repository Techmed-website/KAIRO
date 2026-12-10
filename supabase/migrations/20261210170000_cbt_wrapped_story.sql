-- KAIRO Wrapped 2026, the story edition (10 Dec 2026, founder's brief: "richer, tells a story, builds an identity").
-- _wrapped_compute now returns version 2 of a student's numbers. Everything version 1 had is still there, plus the
-- chapters the new story needs:
--   first          the very first question the student answered (when, which subject and topic, right or not)
--   weeks          questions per week from the day they joined (the shape of their climb)
--   best_day       their biggest day
--   mistakes_fixed questions they got wrong and later got right (learning, not just volume)
--   toughest       the hardest question they got right: few KAIRO students got it (a short stem, no pictures or passages,
--                  never a question in a ranked paper that is open or coming up)
--   community      how many students practised and how many questions they answered in the period
--   rf_best, bosses_beaten  Rapid Fire record and Boss Battle wins in the period
--   calendar_start the date calendar[0] stands for (so the app can lay the calendar out by weekday)
-- Numbers only, as before; the words live in the app (features/wrapped/copy.tsx).

create or replace function cbt._wrapped_compute(p_user uuid, p_season text) returns jsonb
language plpgsql volatile security definer set search_path = cbt, pg_temp set jit = off as $$
declare
  s cbt.recap_seasons; v jsonb; v_q int; v_c int; v_type text; v_tod text;
  v_days int; v_long int; v_saves int; v_builder int; v_mocks int; v_refs int; v_topics int; v_late int; v_early int;
  v_acc int; v_since int; v_joined date; v_cal_start date;
  v_students int; v_all_q bigint; v_top int;
begin
  select * into s from cbt.recap_seasons where key = p_season;
  if s.key is null then return null; end if;

  create temp table if not exists _w2a (attempt_id uuid, assessment_id uuid, atype text, d date, hr int, score int, total int,
                                        dur int, at_ timestamptz) on commit drop;
  create temp table if not exists _w2q (attempt_id uuid, question_id uuid, d date, hr int, ok boolean, subj text, subj_name text,
                                        topic_id int, topic text, at_ timestamptz) on commit drop;
  truncate _w2a; truncate _w2q;

  insert into _w2a
  select t.id, t.assessment_id, a.type::text, (coalesce(t.submitted_at, t.server_received_at, t.started_at) at time zone 'Africa/Lagos')::date,
         extract(hour from coalesce(t.submitted_at, t.server_received_at, t.started_at) at time zone 'Africa/Lagos')::int,
         t.score, t.total, least(coalesce(t.duration_sec, 0), 10800), coalesce(t.submitted_at, t.server_received_at, t.started_at)
  from cbt.attempts t join cbt.assessments a on a.id = t.assessment_id
  where t.user_id = p_user and t.status = 'final' and t.reject_reason is null
    and (coalesce(t.submitted_at, t.server_received_at, t.started_at) at time zone 'Africa/Lagos')::date between s.period_start and s.period_end;

  -- one row per answer; at_ is the attempt's time plus the answer's place in it, so answers keep their order
  insert into _w2q
  select w.attempt_id, aa.question_id, w.d, w.hr, coalesce(aa.is_correct, false), sb.code, sb.name, q.topic_id, tp.name, w.at_
  from _w2a w join cbt.attempt_answers aa on aa.attempt_id = w.attempt_id
  join cbt.questions q on q.id = aa.question_id
  left join cbt.subjects sb on sb.id = q.subject_id
  left join cbt.topics tp on tp.id = q.topic_id
  where aa.selected_option is not null;

  select count(*), count(*) filter (where ok) into v_q, v_c from _w2q;
  if v_q = 0 and not exists (select 1 from _w2a) then return null; end if;
  v_acc := case when v_q > 0 then round(100.0 * v_c / v_q) else 0 end;

  select count(distinct d) into v_days from _w2a;
  select coalesce(max(n), 0) into v_long from (
    select count(*) n from (select d, d - (row_number() over (order by d))::int g from (select distinct d from _w2a) x) y group by g) z;
  select count(*) into v_saves from cbt.streak_saves where user_id = p_user and day between s.period_start and s.period_end;
  select count(distinct assessment_id) into v_builder from _w2a where atype = 'daily_quiz';
  select count(*) into v_mocks from _w2a where atype = 'mock';
  select count(*) into v_refs from cbt.referrals where referrer_id = p_user and activated_at is not null
    and (activated_at at time zone 'Africa/Lagos')::date between s.period_start and s.period_end;
  select count(distinct topic_id) into v_topics from _w2q where topic_id is not null;
  select coalesce(round(100.0 * count(*) filter (where hr >= 21 or hr < 4) / nullif(count(*), 0)), 0),
         coalesce(round(100.0 * count(*) filter (where hr between 4 and 7) / nullif(count(*), 0)), 0)
    into v_late, v_early from _w2q;
  select (created_at at time zone 'Africa/Lagos')::date into v_joined from cbt.profiles where id = p_user;
  v_joined := least(coalesce(v_joined, s.period_start), coalesce((select min(d) from _w2a), s.period_start));
  v_cal_start := greatest(v_joined, s.period_start);
  v_since := greatest(s.period_end - v_cal_start + 1, 1);

  -- everyone's question count in the period, once (for the rank and the community chapter)
  select count(*), coalesce(sum(n), 0),
         greatest(1, ceil(100.0 * (count(*) filter (where e.n > v_q) + 1) / nullif(count(*), 0)))::int
    into v_students, v_all_q, v_top
  from (select t.user_id, count(*) n from cbt.attempts t
        join cbt.attempt_answers aa on aa.attempt_id = t.id and aa.selected_option is not null
        where t.status = 'final' and t.reject_reason is null
          and (coalesce(t.submitted_at, t.started_at) at time zone 'Africa/Lagos')::date between s.period_start and s.period_end
        group by 1) e;

  v_tod := case when v_late >= 40 then 'night' when v_early >= 30 then 'morning' else 'day' end;
  v_type := case
    when v_refs >= 3 then 'recruiter'
    when v_mocks >= 2 then 'marathoner'
    when v_builder >= greatest(5, v_since / 2) then 'builder'
    when v_q >= 1000 then 'grinder'
    when v_acc >= 70 and v_q >= 100 then 'sharpshooter'
    when v_saves >= 1 and v_long >= 5 then 'comeback'
    when v_topics >= 25 then 'explorer'
    else 'rising' end;

  v := jsonb_build_object(
    'v', 2, 'season', s.key, 'kind', s.kind, 'title', s.title,
    'period_start', s.period_start, 'period_end', s.period_end, 'utme_date', s.utme_date,
    'tier', case when v_q >= s.full_threshold then 'full' else 'starter' end, 'full_threshold', s.full_threshold,
    'name', cbt._first_name((select full_name from cbt.profiles where id = p_user)), 'joined_on', v_joined, 'days_in', v_since,
    'questions', v_q, 'correct', v_c, 'accuracy', v_acc,
    'minutes', (select coalesce(round(sum(dur) / 60.0), 0) from _w2a),
    'quizzes', (select count(*) from _w2a),
    'active_days', v_days, 'longest_streak', v_long, 'streak_saves', v_saves,
    'calendar_start', v_cal_start,
    'calendar', (select coalesce(jsonb_agg(case when exists (select 1 from cbt.streak_saves ss where ss.user_id = p_user and ss.day = g::date) then 2
                                                when exists (select 1 from _w2a w where w.d = g::date) then 1 else 0 end order by g), '[]')
                 from generate_series(v_cal_start, s.period_end, interval '1 day') g),
    'builder', jsonb_build_object(
       'played', v_builder,
       'best_score', (select max(score) from _w2a where atype = 'daily_quiz'),
       'best_total', (select total from _w2a where atype = 'daily_quiz' order by score desc, dur asc limit 1),
       'fastest_full_sec', (select min(dur) from _w2a where atype = 'daily_quiz' and total > 0 and score = total and dur > 0),
       'avg_pct', (select round(avg(100.0 * score / nullif(total, 0))) from _w2a where atype = 'daily_quiz'),
       'beat_pct', (with mine as (select avg(100.0 * score / nullif(total, 0)) m from _w2a where atype = 'daily_quiz'),
                         everyone as (select t.user_id, avg(100.0 * t.score / nullif(t.total, 0)) m
                                      from cbt.attempts t join cbt.assessments a on a.id = t.assessment_id
                                      where a.type = 'daily_quiz' and t.status = 'final' and t.reject_reason is null
                                        and (coalesce(t.submitted_at, t.started_at) at time zone 'Africa/Lagos')::date between s.period_start and s.period_end
                                      group by 1)
                    select round(100.0 * count(*) filter (where e.m < (select m from mine)) / nullif(count(*), 0)) from everyone e
                    where (select m from mine) is not null)),
    'subjects', (select coalesce(jsonb_agg(x order by (x ->> 'answered')::int desc), '[]') from (
                   select jsonb_build_object('code', subj, 'name', subj_name, 'answered', count(*), 'correct', count(*) filter (where ok),
                                             'pct', round(100.0 * count(*) filter (where ok) / count(*))) x
                   from _w2q where subj is not null group by subj, subj_name) y),
    'best_topic', (select jsonb_build_object('id', topic_id, 'name', topic, 'subject', min(subj), 'answered', count(*),
                                             'pct', round(100.0 * count(*) filter (where ok) / count(*)))
                   from _w2q where topic_id is not null group by topic_id, topic having count(*) >= 10
                   order by count(*) filter (where ok)::numeric / count(*) desc, count(*) desc limit 1),
    'boss_topic', (select jsonb_build_object('id', topic_id, 'name', topic, 'subject', min(subj), 'answered', count(*),
                                             'pct', round(100.0 * count(*) filter (where ok) / count(*)))
                   from _w2q where topic_id is not null group by topic_id, topic having count(*) >= 10
                   order by count(*) filter (where ok)::numeric / count(*) asc, count(*) desc limit 1),
    'topics_covered', v_topics,
    'hours', (select coalesce(jsonb_agg(n order by h), '[]') from (
                select h, (select count(*) from _w2q where hr = h) n from generate_series(0, 23) h) z),
    'peak_hour', (select hr from _w2q group by hr order by count(*) desc, hr desc limit 1),
    'late_pct', v_late, 'early_pct', v_early, 'time_of_day', v_tod,
    'mocks', v_mocks,
    'mock_best', (select max(round(100.0 * score / nullif(total, 0))) from _w2a where atype = 'mock'),
    'referrals', v_refs,
    'badges', (select count(*) from cbt.user_badges where user_id = p_user
               and (earned_at at time zone 'Africa/Lagos')::date between s.period_start and s.period_end),
    'best_week_rank', (select best_rank from cbt.xp_week_best where user_id = p_user),
    'op100_days', (select count(*) from cbt.op100_days where user_id = p_user and completed_at is not null
                   and day between s.period_start and s.period_end),
    'acc_first', (select round(100.0 * count(*) filter (where ok) / nullif(count(*), 0)) from (
                    select ok from _w2q order by at_ limit greatest(v_q / 4, 1)) f),
    'acc_last', (select round(100.0 * count(*) filter (where ok) / nullif(count(*), 0)) from (
                    select ok from _w2q order by at_ desc limit greatest(v_q / 4, 1)) l),
    'top_pct', v_top,
    'type', v_type,
    'built_at', now())
  -- ── version 2: the story (a second object: one call takes at most 100 arguments) ──
  || jsonb_build_object(
    'first', (select jsonb_build_object('at', at_, 'subject', subj_name, 'topic', topic, 'ok', ok)
              from _w2q order by at_, attempt_id limit 1),
    'weeks', (select coalesce(jsonb_agg(jsonb_build_object('start', wk, 'n', n) order by wk), '[]') from (
                select g::date wk, (select count(*) from _w2q q where q.d >= g::date and q.d < g::date + 7) n
                from generate_series(date_trunc('week', v_cal_start::timestamp), s.period_end::timestamp, interval '1 week') g) z),
    'best_day', (select jsonb_build_object('day', d, 'n', count(*)) from _w2q group by d order by count(*) desc, d limit 1),
    'mistakes_fixed', (select count(*) from (
                         select question_id from _w2q group by question_id
                         having min(at_) filter (where not ok) < max(at_) filter (where ok)) m),
    'toughest', (with mine as (select distinct question_id from _w2q where ok),
                 cand as (select q.id, q.topic_id from mine join cbt.questions q on q.id = mine.question_id
                          where q.passage_id is null and q.media_url is null and length(q.stem) between 20 and 220
                            and not exists (select 1 from cbt.assessment_questions aq join cbt.assessments a on a.id = aq.assessment_id
                                            where aq.question_id = q.id and a.ranked and not a.personal
                                              and (a.closes_at is null or a.closes_at > now()) and a.opens_at > now() - interval '3 days')),
                 st as (select aa.question_id, count(*) n, count(*) filter (where aa.is_correct) c
                        from cand join cbt.attempt_answers aa on aa.question_id = cand.id and aa.selected_option is not null
                        join cbt.attempts t on t.id = aa.attempt_id and t.status = 'final'
                        group by 1 having count(*) >= 10)
                 select jsonb_build_object('stem_html', v2.stem_html, 'subject', sb.name, 'topic', tp.name,
                                           'pct', round(100.0 * st.c / st.n), 'takers', st.n)
                 from st join cbt.questions q on q.id = st.question_id
                 join cbt.question_versions v2 on v2.question_id = q.id and v2.version = q.version
                 left join cbt.subjects sb on sb.id = q.subject_id left join cbt.topics tp on tp.id = q.topic_id
                 where 100.0 * st.c / st.n < 50
                 order by st.c::numeric / st.n, st.n desc limit 1),
    'community', jsonb_build_object('students', v_students, 'questions', v_all_q),
    'rf_best', (select max(points) from cbt.rf_runs where user_id = p_user and mode = 'endless' and ended_at is not null
                and (started_at at time zone 'Africa/Lagos')::date between s.period_start and s.period_end),
    'bosses_beaten', (select count(distinct boss_topic) from cbt.rf_runs where user_id = p_user and end_reason = 'defeated'
                      and (started_at at time zone 'Africa/Lagos')::date between s.period_start and s.period_end));
  return v;
end $$;

revoke execute on function cbt._wrapped_compute(uuid, text) from public, anon, authenticated;
