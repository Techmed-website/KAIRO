-- Behaviour tests for 20261209140000_cbt_storage_tidy.
\set ON_ERROR_STOP on
set client_min_messages = warning;
reset role;
create or replace function pg_temp.check(ok boolean, msg text) returns void language plpgsql as
$$ begin if not coalesce(ok, false) then raise exception 'FAIL: %', msg; end if; raise notice 'ok  %', msg; end $$;
insert into auth.users (id, email) values ('0a430000-0000-0000-0000-000000000001', 'tidy@example.com') on conflict do nothing;
insert into cbt.profiles (id, full_name, email) values ('0a430000-0000-0000-0000-000000000001', 'Tidy', 'tidy@example.com') on conflict do nothing;
create temp table qs as
  select q.id, q.version, k.correct_option, row_number() over (order by q.id)::smallint as pos
  from cbt.questions q join cbt.question_keys k on k.question_id = q.id
  where q.status = 'published' and exists (select 1 from cbt.question_versions v where v.question_id = q.id and v.version = q.version)
  order by q.id limit 3;

-- a1: old finished practice; a2: old never started; a3: new never started; a4: old finished mock.
insert into cbt.assessments (id, type, title, opens_at, answers_visibility, ranked, offline_allowed, status, created_by, personal, created_at) values
 ('0a430000-0000-0000-0000-0000000000a1', 'practice', 'Practice', now() - interval '40 days', 'after_submit', false, true, 'live', '0a430000-0000-0000-0000-000000000001', true, now() - interval '40 days'),
 ('0a430000-0000-0000-0000-0000000000a2', 'practice', 'Practice', now() - interval '10 days', 'after_submit', false, true, 'live', '0a430000-0000-0000-0000-000000000001', true, now() - interval '10 days'),
 ('0a430000-0000-0000-0000-0000000000a3', 'practice', 'Practice', now() - interval '1 day',  'after_submit', false, true, 'live', '0a430000-0000-0000-0000-000000000001', true, now() - interval '1 day'),
 ('0a430000-0000-0000-0000-0000000000a4', 'mock',     'JAMB mock', now() - interval '40 days', 'after_submit', false, true, 'live', '0a430000-0000-0000-0000-000000000001', true, now() - interval '40 days');
insert into cbt.assessment_questions (assessment_id, question_id, question_version, position)
select a.id, qs.id, qs.version, qs.pos from qs cross join (values ('0a430000-0000-0000-0000-0000000000a1'::uuid), ('0a430000-0000-0000-0000-0000000000a2'::uuid),
  ('0a430000-0000-0000-0000-0000000000a3'::uuid), ('0a430000-0000-0000-0000-0000000000a4'::uuid)) a(id);
insert into cbt.attempts (id, user_id, assessment_id, origin, status, started_at, submitted_at, server_received_at) values
 ('0a430000-0000-0000-0000-0000000000b1', '0a430000-0000-0000-0000-000000000001', '0a430000-0000-0000-0000-0000000000a1', 'online', 'final', now() - interval '40 days', now() - interval '40 days', now() - interval '40 days'),
 ('0a430000-0000-0000-0000-0000000000b4', '0a430000-0000-0000-0000-000000000001', '0a430000-0000-0000-0000-0000000000a4', 'online', 'final', now() - interval '40 days', now() - interval '40 days', now() - interval '40 days');
-- Answered two of three in a1: first right, second wrong.
insert into cbt.attempt_answers (attempt_id, question_id, question_version, selected_option, is_correct)
select '0a430000-0000-0000-0000-0000000000b1', id, version,
       case when pos = 1 then correct_option else case when correct_option = 'A' then 'B' else 'A' end end, pos = 1
from qs where pos <= 2;
insert into cbt.events (id, name, created_at) values (gen_random_uuid(), 'page_viewed', now() - interval '40 days'), (gen_random_uuid(), 'page_viewed', now() - interval '2 days'), (gen_random_uuid(), 'user_login', now() - interval '40 days');
set client_min_messages = notice;

select pg_temp.check((cbt.storage_tidy() ->> 'unstarted_sessions')::int >= 1, 'the nightly tidy runs');
select pg_temp.check(not exists (select 1 from cbt.events where name = 'page_viewed' and created_at < now() - interval '30 days'), 'page views older than 30 days are removed');
select pg_temp.check(exists (select 1 from cbt.events where name = 'page_viewed' and created_at > now() - interval '3 days'), 'recent page views stay');
select pg_temp.check(exists (select 1 from cbt.events where name = 'user_login' and created_at < now() - interval '30 days'), 'other tracking is untouched');
select pg_temp.check(not exists (select 1 from cbt.assessments where id = '0a430000-0000-0000-0000-0000000000a2'), 'a session never started for a week is removed');
select pg_temp.check(exists (select 1 from cbt.assessments where id = '0a430000-0000-0000-0000-0000000000a3'), 'a session made yesterday stays');
select pg_temp.check(not exists (select 1 from cbt.assessment_questions where assessment_id = '0a430000-0000-0000-0000-0000000000a1'), 'an old finished practice loses its question list');
select pg_temp.check((select count(*) from cbt.attempt_answers where attempt_id = '0a430000-0000-0000-0000-0000000000b1') = 2, 'its answers are kept');
select pg_temp.check((select count(*) from cbt.assessment_questions where assessment_id = '0a430000-0000-0000-0000-0000000000a4') = 3, 'mocks keep their question list');

set role authenticated; set request.jwt.claim.sub = '0a430000-0000-0000-0000-000000000001';
select pg_temp.check(jsonb_array_length(cbt.get_review('0a430000-0000-0000-0000-0000000000b1') -> 'items') = 2, 'the old session can still be reviewed (answered questions)');
select pg_temp.check((cbt.create_retry('{"attempt_id":"0a430000-0000-0000-0000-0000000000b1"}') ->> 'question_count')::int = 1, 'retry my mistakes still works on it');
reset role;
\echo ALL STORAGE TIDY CHECKS PASSED
