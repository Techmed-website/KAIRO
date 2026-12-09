-- Keep KAIRO inside the free 500 MB database (9 Dec 2026)
--
-- Nightly tidy (cron 'kairo-storage-tidy', 03:23 UTC):
--   1. Page-view tracking older than 30 days is deleted (80% of all tracking rows; nothing uses it after a month).
--   2. Practice sessions created but never started are deleted after 7 days (students never opened them; 7 days covers offline packs).
--   3. Ordinary practice sessions (practice / topic tests, not Operation 100 days, quizzes or mocks) finished more
--      than 30 days ago lose their saved question list. Scores, answers, mistakes, streaks and stats are kept.
--      Reviewing such a session (and "retry my mistakes") now falls back to the student's saved answers.
-- Change the day counts in cbt.founder_settings (page_views_keep_days, practice_list_keep_days).

alter table cbt.founder_settings add column if not exists page_views_keep_days int not null default 30;
alter table cbt.founder_settings add column if not exists practice_list_keep_days int not null default 30;

-- Review / scoring paper: when a session's question list has been tidied away, use the saved answers.
create or replace function cbt._attempt_paper(p_attempt uuid)
returns table(question_id uuid, question_version int, "position" smallint)
language sql stable security definer set search_path = cbt, pg_temp as $$
  select x.question_id, x.question_version, x.position from cbt.attempt_questions x where x.attempt_id = p_attempt
  union all
  select aq.question_id, aq.question_version, aq.position
  from cbt.attempts t join cbt.assessment_questions aq on aq.assessment_id = t.assessment_id
  where t.id = p_attempt and not exists (select 1 from cbt.attempt_questions x where x.attempt_id = p_attempt)
  union all
  select aa.question_id, aa.question_version, (row_number() over (order by aa.question_id))::smallint
  from cbt.attempt_answers aa
  where aa.attempt_id = p_attempt
    and not exists (select 1 from cbt.attempt_questions x where x.attempt_id = p_attempt)
    and not exists (select 1 from cbt.attempts t join cbt.assessment_questions aq on aq.assessment_id = t.assessment_id
                    where t.id = p_attempt) $$;
revoke execute on function cbt._attempt_paper(uuid) from public, anon, authenticated;

-- "Retry my mistakes" uses the same paper, so it works for tidied sessions too.
do $mig$
declare v_def text := pg_get_functiondef('cbt.create_retry(jsonb)'::regprocedure);
  v_old text := 'join cbt.assessment_questions aq on aq.assessment_id = t.assessment_id and aq.question_id = aa.question_id';
  v_new text := 'join cbt._attempt_paper(t.id) aq on aq.question_id = aa.question_id';
begin
  if position(v_new in v_def) > 0 then return; end if;
  if position(v_old in v_def) = 0 then raise exception 'create_retry: question-list join not found'; end if;
  execute replace(v_def, v_old, v_new);
end $mig$;

create or replace function cbt.storage_tidy(p_batch int default 20000) returns jsonb
language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
declare
  s cbt.founder_settings;
  n_views int; n_unstarted int; n_lists int;
begin
  select * into s from cbt.founder_settings limit 1;

  delete from cbt.events where ctid = any (array(
    select ctid from cbt.events
    where name = 'page_viewed' and created_at < now() - make_interval(days => greatest(coalesce(s.page_views_keep_days, 30), 7))
    limit p_batch));
  get diagnostics n_views = row_count;

  delete from cbt.assessments a where a.id = any (array(
    select a2.id from cbt.assessments a2
    where a2.personal and a2.created_at < now() - interval '7 days'
      and not exists (select 1 from cbt.attempts t where t.assessment_id = a2.id)
      and not exists (select 1 from cbt.op100_days d where d.assessment_id = a2.id)
      and not exists (select 1 from cbt.daily_topic_log l where l.assessment_id = a2.id)
      and not exists (select 1 from cbt.assessment_secrets x where x.assessment_id = a2.id)
    limit greatest(p_batch / 50, 1)));
  get diagnostics n_unstarted = row_count;

  delete from cbt.assessment_questions aq where aq.assessment_id = any (array(
    select a2.id from cbt.assessments a2
    where a2.personal and a2.type in ('practice', 'topic_test')
      and a2.created_at < now() - make_interval(days => greatest(coalesce(s.practice_list_keep_days, 30), 14))
      and exists (select 1 from cbt.attempts t where t.assessment_id = a2.id)
      and not exists (select 1 from cbt.attempts t where t.assessment_id = a2.id and t.status = 'in_progress')
      and not exists (select 1 from cbt.op100_days d where d.assessment_id = a2.id)
      and exists (select 1 from cbt.assessment_questions x where x.assessment_id = a2.id)
    limit greatest(p_batch / 40, 1)));
  get diagnostics n_lists = row_count;

  return jsonb_build_object('page_views', n_views, 'unstarted_sessions', n_unstarted, 'question_list_rows', n_lists);
end $$;
revoke execute on function cbt.storage_tidy(int) from public, anon, authenticated;

do $$ begin
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    perform cron.unschedule('kairo-storage-tidy') where exists (select 1 from cron.job where jobname = 'kairo-storage-tidy');
    perform cron.schedule('kairo-storage-tidy', '23 3 * * *', 'select cbt.storage_tidy()');
  end if;
end $$;
