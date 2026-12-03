-- Behaviour tests for 20261202140000_cbt_explanation_priority.sql.
\set ON_ERROR_STOP on
reset role;
create or replace function pg_temp.check(ok boolean, msg text) returns void language plpgsql as
$$ begin if not coalesce(ok, false) then raise exception 'FAIL: %', msg; end if; raise notice 'ok  %', msg; end $$;

-- Pick a waiting question nobody has answered and make it the most-missed one.
create temp table w as select question_id id from cbt._explanation_waiting() where priority = 0 limit 1;
select pg_temp.check((select count(*) from w) = 1, 'there is a waiting question with no exposure');
insert into cbt.attempts (id, user_id, assessment_id, origin, status, started_at, submitted_at, server_received_at)
select '90000000-0000-0000-0000-0000000031b1', '00000000-0000-0000-0000-00000000000a', (select id from cbt.assessments limit 1), 'online', 'final', now(), now(), now();
insert into cbt.attempt_answers (attempt_id, question_id, question_version, selected_option, is_correct)
select '90000000-0000-0000-0000-0000000031b1', w.id, q.version,
       (select o ->> 'key' from jsonb_array_elements(v.options) o where o ->> 'key' <> v.correct_option limit 1), false
  from w join cbt.questions q on q.id = w.id join cbt.question_versions v on v.question_id = q.id and v.version = q.version;
-- Bump it well past anything earlier tests created.
update cbt.attempts set started_at = now() where id = '90000000-0000-0000-0000-0000000031b1';
select pg_temp.check((select priority from cbt._explanation_waiting() where question_id = (select id from w)) = 3,
  'one recent wrong answer = priority 3 (answered 1 + 2 x wrong)');
select pg_temp.check((cbt.explanation_queue(1000) -> 0 ->> 'priority')::int >= 3
                 and (select (e ->> 'priority')::int from jsonb_array_elements(cbt.explanation_queue(1000)) e limit 1)
                     = (select max(priority) from cbt._explanation_waiting()),
  'the queue starts with the most-seen, most-missed question');
select pg_temp.check((select bool_and((a ->> 'priority')::int >= (b ->> 'priority')::int)
                        from (select e a, lead(e) over () b from jsonb_array_elements(cbt.explanation_queue(1000)) e) x where b is not null),
  'queue priority never goes up');
select pg_temp.check(jsonb_array_length(cbt.explanation_batch_export(5000)) > 0
                 and not exists (select 1 from jsonb_array_elements(cbt.explanation_batch_export(5000)) e
                                  join cbt.questions q on q.source_ref = e ->> 'id' where q.media_url is not null),
  'batch export has no diagram questions');
select pg_temp.check((select bool_and(e ? 'key_given' and e ? 'options' and e ? 'id') from jsonb_array_elements(cbt.explanation_batch_export(50)) e),
  'batch rows carry id, options and key');
set role authenticated;
do $$ begin perform cbt.explanation_batch_export(1); raise exception 'FAIL: students can export'; exception when insufficient_privilege then raise notice 'ok  students cannot export'; end $$;
do $$ begin perform cbt.explanation_queue(1); raise exception 'FAIL: students can read the queue'; exception when insufficient_privilege then raise notice 'ok  students cannot read the queue'; end $$;
reset role;
\echo ALL EXPLANATION PRIORITY CHECKS PASSED
