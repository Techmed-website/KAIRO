-- Behaviour tests for 20261209100000_cbt_no_repeats_one_passage. Run after 30-39 (uses their config and subjects).
\set ON_ERROR_STOP on
set client_min_messages = warning;
reset role;
create or replace function pg_temp.check(ok boolean, msg text) returns void language plpgsql as
$$ begin if not coalesce(ok, false) then raise exception 'FAIL: %', msg; end if; raise notice 'ok  %', msg; end $$;
set client_min_messages = notice;

-- ── Twin key ──
select pg_temp.check(
  cbt._twin_key(gen_random_uuid(), 'What is the <b>unit</b> of force?', null,
    '[{"key":"A","html":"Newton"},{"key":"B","html":"Joule"},{"key":"C","html":"Watt"},{"key":"D","html":"Pascal"}]', null, null)
  = cbt._twin_key(gen_random_uuid(), 'What is the unit of force ?', null,
    '[{"key":"A","html":"Pascal"},{"key":"B","html":"Watt"},{"key":"C","html":"newton"},{"key":"D","html":"Joule"}]', null, null),
  'the same question from two years (options reordered, spacing and tags different) has one twin key');
select pg_temp.check(
  cbt._twin_key(gen_random_uuid(), 'What is the unit of force?', null, '[{"key":"A","html":"Newton"},{"key":"B","html":"Joule"}]', null, null)
  <> cbt._twin_key(gen_random_uuid(), 'What is the unit of force?', null, '[{"key":"A","html":"Newton"},{"key":"B","html":"Watt"}]', null, null),
  'different options make a different question');
select pg_temp.check(
  cbt._twin_key(gen_random_uuid(), 'Which is labelled X in the diagram?', null, '[{"key":"A","html":"P"}]', 'a.png', null)
  <> cbt._twin_key(gen_random_uuid(), 'Which is labelled X in the diagram?', null, '[{"key":"A","html":"P"}]', 'b.png', null),
  'a different diagram makes a different question');
select pg_temp.check(cbt._twin_key('00000000-0000-0000-0000-0000000000aa', '', null, '[]', null, null) = '00000000-0000-0000-0000-0000000000aa',
  'an empty question is only its own twin');

-- ── Fixtures: a test subject with twins, and English passages ──
insert into cbt.subjects (code, name) values ('TWN', 'Twin test') on conflict do nothing;
insert into cbt.topics (subject_id, name) select id, 'T1' from cbt.subjects where code = 'TWN' on conflict do nothing;
insert into cbt.topics (subject_id, name) select id, 'Comprehension' from cbt.subjects where code = 'ENG' on conflict do nothing;
insert into cbt.topics (subject_id, name) select id, 'Sentence completion' from cbt.subjects where code = 'ENG' on conflict do nothing;
insert into auth.users (id, email) values ('0a400000-0000-0000-0000-000000000001', 'twin@example.com') on conflict do nothing;
insert into cbt.profiles (id, full_name, email) values ('0a400000-0000-0000-0000-000000000001', 'Twin', 'twin@example.com') on conflict do nothing;

do $$
declare s smallint := (select id from cbt.subjects where code = 'TWN'); t int := (select id from cbt.topics where name = 'T1' and subject_id = (select id from cbt.subjects where code = 'TWN'));
  qid uuid; i int;
begin
  -- 6 questions, each set in 2015 and again in 2018 with the options reversed: 12 rows, 6 real questions.
  for i in 1..6 loop
    qid := gen_random_uuid();
    insert into cbt.questions (id, source_ref, subject_id, topic_id, topic_auto, year, stem, options, content_hash)
    values (qid, 'twn:2015:' || i, s, t, true, 2015, 'Twin question ' || i,
            jsonb_build_array(jsonb_build_object('key','A','html','a' || i), jsonb_build_object('key','B','html','b'), jsonb_build_object('key','C','html','c'), jsonb_build_object('key','D','html','d')),
            'twn15' || i);
    insert into cbt.question_keys (question_id, correct_option) values (qid, 'A'); update cbt.questions set status = 'published' where id = qid;
    qid := gen_random_uuid();
    insert into cbt.questions (id, source_ref, subject_id, topic_id, topic_auto, year, stem, options, content_hash)
    values (qid, 'twn:2018:' || i, s, t, true, 2018, 'Twin  question ' || i || '.',
            jsonb_build_array(jsonb_build_object('key','A','html','d'), jsonb_build_object('key','B','html','c'), jsonb_build_object('key','C','html','b'), jsonb_build_object('key','D','html','A' || i)),
            'twn18' || i);
    insert into cbt.question_keys (question_id, correct_option) values (qid, 'D'); update cbt.questions set status = 'published' where id = qid;
  end loop;
end $$;

select pg_temp.check((select count(distinct twin_key) from cbt.questions where source_ref like 'twn:%') = 6, 'the 12 test rows are 6 twin pairs');

-- Operation 100: a 4-question set has no twins, and the next sets never bring back a twin of an earlier one.
do $$
declare u uuid := '0a400000-0000-0000-0000-000000000001'; s smallint := (select id from cbt.subjects where code = 'TWN');
  a uuid; picked uuid[];
begin
  picked := array(select question_id from cbt._op100_pick2(u, s, 4, false, '{}', false));
  perform pg_temp.check(cardinality(picked) = 4, 'four questions picked');
  perform pg_temp.check((select count(distinct twin_key) from cbt.questions where id = any(picked)) = 4, 'no twin pair inside one set');
  -- Record the set as an Operation 100 day, then pick again.
  insert into cbt.op100_rule_acceptances (user_id, version, rules) select u, rules_version, '[]' from cbt.op100_config;
  perform cbt._op100_enrol(u, array['BIO'], 'public', 1500, 'join');
  delete from cbt.op100_days where user_id = u;
  insert into cbt.assessments (type, title, opens_at, answers_visibility, ranked, offline_allowed, status, created_by, personal)
  values ('practice', 'twin day 1', now(), 'after_submit', false, false, 'live', u, true) returning id into a;
  insert into cbt.assessment_questions (assessment_id, question_id, question_version, position)
  select a, x, 1, row_number() over () from unnest(picked) x;
  insert into cbt.op100_days (user_id, day, day_no, assessment_id, is_mock, review_ids, total)
  values (u, (select start_date from cbt.op100_config), 1, a, false, '{}', 4)
  on conflict (user_id, day) do update set assessment_id = excluded.assessment_id;
  perform pg_temp.check(
    (select count(*) from cbt._op100_pick2(u, s, 4, false, '{}', false) p where not p.is_review) = 2,
    'only the 2 unseen questions come back fresh; the twins of yesterday''s 4 are not fresh');
  perform pg_temp.check(
    not exists (select 1 from cbt._op100_pick2(u, s, 4, false, '{}', false) p join cbt.questions q on q.id = p.question_id
                where not p.is_review and q.twin_key in (select twin_key from cbt.questions where id = any(picked))),
    'no twin of an earlier day is offered as new');
end $$;

-- ── Passages: one comprehension passage and one cloze passage per set, each whole ──
do $$
declare s smallint := (select id from cbt.subjects where code = 'ENG');
  tc int := (select min(id) from cbt.topics where subject_id = (select id from cbt.subjects where code = 'ENG') and name = 'Comprehension');
  tz int := (select min(id) from cbt.topics where subject_id = (select id from cbt.subjects where code = 'ENG') and name = 'Sentence completion');
  p uuid; qid uuid; i int; j int;
begin
  for i in 1..3 loop   -- three comprehension passages of 5 questions
    p := gen_random_uuid(); insert into cbt.passages (id, source_ref, html) values (p, 'pas:comp:' || i, '<p>Passage ' || i || '</p>');
    for j in 1..5 loop
      qid := gen_random_uuid();
      insert into cbt.questions (id, source_ref, subject_id, topic_id, topic_auto, year, stem, options, content_hash, passage_id)
      values (qid, 'pas:comp:' || i || ':' || j, s, tc, true, 2010 + i, 'Comp ' || i || ' q' || j,
              jsonb_build_array(jsonb_build_object('key','A','html','x' || i || j), jsonb_build_object('key','B','html','b'), jsonb_build_object('key','C','html','c'), jsonb_build_object('key','D','html','d')), 'pc' || i || j, p);
      insert into cbt.question_keys (question_id, correct_option) values (qid, 'A'); update cbt.questions set status = 'published' where id = qid;
    end loop;
  end loop;
  for i in 1..2 loop   -- two cloze passages of 5 questions
    p := gen_random_uuid(); insert into cbt.passages (id, source_ref, html) values (p, 'pas:cloze:' || i, '<p>Cloze ' || i || '</p>');
    for j in 1..5 loop
      qid := gen_random_uuid();
      insert into cbt.questions (id, source_ref, subject_id, topic_id, topic_auto, year, stem, options, content_hash, passage_id)
      values (qid, 'pas:cloze:' || i || ':' || j, s, tz, true, 2010 + i, 'Cloze ' || i || ' q' || j,
              jsonb_build_array(jsonb_build_object('key','A','html','z' || i || j), jsonb_build_object('key','B','html','b'), jsonb_build_object('key','C','html','c'), jsonb_build_object('key','D','html','d')), 'pz' || i || j, p);
      insert into cbt.question_keys (question_id, correct_option) values (qid, 'A'); update cbt.questions set status = 'published' where id = qid;
    end loop;
  end loop;
end $$;

do $$
declare u uuid := gen_random_uuid(); s smallint := (select id from cbt.subjects where code = 'ENG'); n_q int;
begin
  insert into auth.users (id, email) values (u, 'eng-' || u || '@example.com');
  -- A mock: English leads with exactly one comprehension passage (all 5 of its questions), then one cloze passage.
  create temp table _m on commit drop as
    select row_number() over () as pos, p.question_id, q.passage_id, q.source_ref
    from cbt._op100_pick2(u, s, 30, true, '{}', true) p join cbt.questions q on q.id = p.question_id;
  n_q := (select count(*) from _m);
  perform pg_temp.check(n_q > 10, 'a mock English section is built');
  perform pg_temp.check((select count(distinct passage_id) from _m where source_ref like 'pas:comp:%') = 1, 'mock: exactly one comprehension passage');
  perform pg_temp.check((select count(*) from _m where source_ref like 'pas:comp:%') = 5, 'mock: all 5 questions of that passage');
  perform pg_temp.check((select count(distinct passage_id) from _m where source_ref like 'pas:cloze:%') = 1, 'mock: exactly one cloze passage');
  perform pg_temp.check((select max(pos) from _m where source_ref like 'pas:comp:%') = 5, 'mock: the comprehension passage comes first (questions 1-5)');
  perform pg_temp.check((select min(pos) from _m where source_ref like 'pas:cloze:%') = 6, 'mock: the cloze passage follows (from question 6)');
  -- A daily set never splits a passage and never carries two comprehension passages.
  perform pg_temp.check(not exists (
      select 1 from cbt._op100_pick2(u, s, 25, false, '{}', false) p join cbt.questions q on q.id = p.question_id
      where q.source_ref like 'pas:comp:%' group by q.passage_id having count(*) <> 5),
    'daily set: a passage is all in or all out');
  perform pg_temp.check((select count(distinct q.passage_id) from cbt._op100_pick2(u, s, 25, false, '{}', false) p
      join cbt.questions q on q.id = p.question_id where q.source_ref like 'pas:comp:%') <= 1,
    'daily set: at most one comprehension passage');
end $$;
