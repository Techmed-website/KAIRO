-- Inputs for the predicted UTME score (combined in the app: apps/kairo/src/lib/predict.ts).
--
-- Why: the old prediction used only the last three finished mocks. Most mocks are submitted part-done (a timed-out
-- or abandoned mock is auto-finished with blanks), so one 10-minute try could pin a student at 3/400 for weeks, and
-- practice never moved it. This returns, for the signed-in student:
--   subjects  their four UTME subjects (profile order), [] if not set
--   mocks     the last 6 finished mocks (120 days) with how much was answered and the % per subject
--   practice  answered/correct per subject over the last 30 days of non-mock work (practice, topic tests, daily quiz)
create or replace function cbt.my_prediction_inputs() returns jsonb
language sql stable security definer set search_path to 'cbt', 'pg_temp' as $$
  with me as (select auth.uid() uid),
  mock as (
    select t.id, t.server_received_at at, s.code,
           count(*) n, count(aa.selected_option) answered, count(*) filter (where aa.is_correct) correct
      from cbt.attempts t
      join cbt.assessments a on a.id = t.assessment_id and a.type = 'mock'
      join cbt.assessment_questions aq on aq.assessment_id = t.assessment_id
      join cbt.questions q on q.id = aq.question_id
      join cbt.subjects s on s.id = q.subject_id
      left join cbt.attempt_answers aa on aa.attempt_id = t.id and aa.question_id = aq.question_id
     where t.user_id = (select uid from me) and t.status = 'final' and t.server_received_at > now() - interval '120 days'
     group by t.id, t.server_received_at, s.code),
  mocks as (
    select id, at, round(sum(answered)::numeric / nullif(sum(n), 0), 2) answered_share,
           jsonb_object_agg(code, round(100.0 * correct / nullif(n, 0))::int) subjects
      from mock group by id, at order by at desc limit 6),
  prac as (
    select s.code, count(*) n, count(*) filter (where aa.is_correct) correct
      from cbt.attempts t
      join cbt.assessments a on a.id = t.assessment_id and a.type <> 'mock'
      join cbt.attempt_answers aa on aa.attempt_id = t.id and aa.selected_option is not null
      join cbt.questions q on q.id = aa.question_id
      join cbt.subjects s on s.id = q.subject_id
     where t.user_id = (select uid from me) and t.started_at > now() - interval '30 days' and t.status::text <> 'rejected'
     group by s.code)
  select case when (select uid from me) is null then null else jsonb_build_object(
    'subjects', (select coalesce(jsonb_agg(s.code order by array_position(p.subjects, s.id)), '[]'::jsonb)
                   from cbt.profiles p join cbt.subjects s on s.id = any(p.subjects) where p.id = (select uid from me)),
    'mocks', (select coalesce(jsonb_agg(jsonb_build_object('attempt_id', id, 'submitted_at', at, 'answered_share', answered_share,
                                                           'subjects', subjects) order by at desc), '[]'::jsonb) from mocks),
    'practice', (select coalesce(jsonb_object_agg(code, jsonb_build_object('n', n, 'correct', correct)), '{}'::jsonb) from prac)
  ) end $$;

revoke all on function cbt.my_prediction_inputs() from public, anon;
grant execute on function cbt.my_prediction_inputs() to authenticated;
