-- Behaviour tests for 20261209110000_cbt_paste_quiz_questions. Uses the staff user from 13 (…00ed).
\set ON_ERROR_STOP on
set client_min_messages = warning;
reset role;
create or replace function pg_temp.check(ok boolean, msg text) returns void language plpgsql as
$$ begin if not coalesce(ok, false) then raise exception 'FAIL: %', msg; end if; raise notice 'ok  %', msg; end $$;
create temp table pr (k text, v jsonb);
grant all on pr to authenticated;
set client_min_messages = notice;

-- A student cannot paste.
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c1';
do $$ begin perform cbt.admin_paste_questions('BIO', '[{"stem":"x","options":["a","b","c","d"],"correct":"A"}]');
  raise exception 'FAIL: a student pasted questions'; exception when insufficient_privilege or raise_exception then
  if sqlerrm like 'FAIL%' then raise; end if; raise notice 'ok  a student cannot paste questions'; end $$;

-- Staff paste 2 questions, then build a weekly drill from them.
reset role; set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000ed';
insert into pr select 'p1', cbt.admin_paste_questions('bio', '[
  {"stem":"Which organelle releases energy?","options":["Nucleus","Mitochondrion","Ribosome","Golgi body"],"correct":"B","explanation":"ATP."},
  {"stem":"The basic unit of life is the","options":["cell","tissue","organ","system"],"correct":"A"}]');
select pg_temp.check((select (v ->> 'added')::int = 2 and jsonb_array_length(v -> 'questions') = 2 from pr where k = 'p1'), 'two pasted questions are saved');
insert into pr select 'p2', cbt.admin_paste_questions('BIO', '[{"stem":"Which organelle releases energy?","options":["Nucleus","Mitochondrion","Ribosome","Golgi body"],"correct":"B"}]');
select pg_temp.check((select (v ->> 'reused')::int = 1 and (v ->> 'added')::int = 0 from pr where k = 'p2'), 'the same question pasted again is reused, not duplicated');
select pg_temp.check((select (p2.v -> 'questions' -> 0 ->> 'id') = (p1.v -> 'questions' -> 0 ->> 'id') from pr p1, pr p2 where p1.k = 'p1' and p2.k = 'p2'), 'reuse returns the same question');
do $$ begin perform cbt.admin_paste_questions('BIO', '[{"stem":"Bad","options":["a","b","c","d"],"correct":"E"}]');
  raise exception 'FAIL: bad answer accepted'; exception when invalid_parameter_value then raise notice 'ok  an answer that is not an option is refused'; end $$;

insert into pr select 'quiz', cbt.admin_save_quiz(jsonb_build_object('type','weekly_drill','title','Biology Weekly Quiz 1','publish',true,
  'question_ids', (select jsonb_agg(q ->> 'id') from pr, jsonb_array_elements(v -> 'questions') q where k = 'p1')));
select pg_temp.check((select v ->> 'status' = 'live' from pr where k = 'quiz'), 'a weekly quiz is published from pasted questions');
reset role;
select pg_temp.check((select count(*) = 2 from cbt.assessment_questions aq join pr on pr.k = 'quiz' where aq.assessment_id = (pr.v ->> 'id')::uuid), 'the quiz holds both questions');
select pg_temp.check((select bool_and(status = 'reviewed' and source = 'techmed_quiz') from cbt.questions q join pr on pr.k = 'p1'
  where q.id in (select (x ->> 'id')::uuid from jsonb_array_elements(pr.v -> 'questions') x)), 'pasted questions stay out of practice (not published)');
select pg_temp.check((select correct_option = 'B' and explanation_html = 'ATP.' from cbt.question_keys k join pr on pr.k = 'p1'
  where k.question_id = (pr.v -> 'questions' -> 0 ->> 'id')::uuid), 'the answer key and explanation are stored');
