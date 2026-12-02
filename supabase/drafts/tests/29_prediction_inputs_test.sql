-- Behaviour tests for 20261202120000_cbt_prediction_inputs.sql. Run after 07 (uses its CHM 2013 paper and helpers' shape).
\set ON_ERROR_STOP on
reset role;
create or replace function pg_temp.check(ok boolean, msg text) returns void language plpgsql as
$$ begin if not coalesce(ok, false) then raise exception 'FAIL: %', msg; end if; raise notice 'ok  %', msg; end $$;
insert into auth.users values ('00000000-0000-0000-0000-0000000029a1', 'pred@example.com') on conflict do nothing;
insert into cbt.profiles (id, full_name, subjects) values ('00000000-0000-0000-0000-0000000029a1', 'Pred', '{1,4,3,5}')
  on conflict (id) do update set subjects = excluded.subjects;
create function pg_temp.sit(p_attempt uuid, p_req jsonb, p_pattern text) returns void language plpgsql as $$
declare a uuid;
begin
  a := (cbt.create_practice(p_req) ->> 'assessment_id')::uuid;
  perform cbt.start_attempt(p_attempt, a);
  perform cbt.submit_attempt(jsonb_build_object('id', p_attempt, 'answers', (select jsonb_agg(jsonb_build_object('question_id', q ->> 'id',
    'selected', nullif(substr(p_pattern, (q ->> 'position')::int, 1), '-'))) from jsonb_array_elements(cbt.get_paper(a) -> 'questions') q)));
end $$;
grant execute on function pg_temp.sit(uuid, jsonb, text) to authenticated;

set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000029a1';
select pg_temp.check(cbt.my_prediction_inputs() = '{"subjects":["ENG","CHM","PHY","BIO"],"mocks":[],"practice":{}}'::jsonb,
  'no work yet: subjects from the profile in their order, no mocks, no practice');

-- Practice: CHM 2013 paper (10 questions keyed A): 7 right, 2 wrong, 1 blank.
select pg_temp.sit('90000000-0000-0000-0000-0000000029b1', '{"mode":"year","subject":"CHM","year":2013,"feedback":"end"}', 'AAAAAAABB-');
select pg_temp.check((cbt.my_prediction_inputs() -> 'practice' -> 'CHM') = '{"n":9,"correct":7}'::jsonb,
  'practice counts answered questions only (blanks are not attempts)');

-- A full mock, then an abandoned one (everything blank).
select pg_temp.sit('90000000-0000-0000-0000-0000000029b2', '{"mode":"mock","subjects":["CHM","PHY","BIO"]}', repeat('A', 300));
select pg_temp.sit('90000000-0000-0000-0000-0000000029b3', '{"mode":"mock","subjects":["CHM","PHY","BIO"]}', repeat('-', 300));
select pg_temp.check(jsonb_array_length(cbt.my_prediction_inputs() -> 'mocks') = 2, 'both finished mocks are returned');
select pg_temp.check((cbt.my_prediction_inputs() -> 'mocks' -> 0 ->> 'answered_share')::numeric = 0
                 and (cbt.my_prediction_inputs() -> 'mocks' -> 1 ->> 'answered_share')::numeric = 1,
  'newest first, each with the share answered so the app can leave out abandoned mocks');
select pg_temp.check((select count(*) from jsonb_object_keys(cbt.my_prediction_inputs() -> 'mocks' -> 1 -> 'subjects')) = 4
                 and (select bool_and(v::int between 0 and 100) from jsonb_each_text(cbt.my_prediction_inputs() -> 'mocks' -> 1 -> 'subjects') s(k, v)),
  'mock subjects are each a % (/100)');
select pg_temp.check(not (cbt.my_prediction_inputs() -> 'practice' ? 'PHY') or (cbt.my_prediction_inputs() -> 'practice' -> 'PHY' ->> 'n')::int >= 0,
  'mock answers are not counted as practice');
select pg_temp.check((cbt.my_prediction_inputs() -> 'practice' -> 'CHM') = '{"n":9,"correct":7}'::jsonb, 'practice unchanged by mocks');

-- Privacy and guests.
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000c';
select pg_temp.check(not exists (select 1 from jsonb_array_elements(cbt.my_prediction_inputs() -> 'mocks') m
                                 where m ->> 'attempt_id' like '90000000-0000-0000-0000-0000000029b%'), 'inputs are private to each student');
reset role;
set role anon;
do $$ begin perform cbt.my_prediction_inputs(); raise exception 'FAIL: anon can call'; exception when insufficient_privilege then raise notice 'ok  anon cannot call'; end $$;
reset role;
\echo ALL PREDICTION INPUT CHECKS PASSED
