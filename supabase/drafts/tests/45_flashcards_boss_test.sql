-- Behaviour tests for 20261210160000_cbt_flashcards and 20261210161000_cbt_boss_battle. Run after 01-44.
-- Boss Battle: a topic boss falls after boss_hp right answers, 3 misses end the fight, small topics are refused, and
-- Endless / Full paper still behave as before. Flashcards: mistakes become cards, ratings move cards between boxes,
-- and a card never reveals a question from a ranked quiz still open or from the student's own unfinished set.
\set ON_ERROR_STOP on
set client_min_messages = warning;
reset role;
create or replace function pg_temp.check(ok boolean, msg text) returns void language plpgsql as
$$ begin if not coalesce(ok, false) then raise exception 'FAIL: %', msg; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.as_user(p uuid) returns void language plpgsql as $$
begin
  execute 'set role authenticated';
  perform set_config('request.jwt.claim.sub', coalesce(p::text, ''), false);
  perform set_config('request.jwt.claim.is_anonymous', 'false', false);
  perform set_config('request.jwt.claim.role', '', false);
end $$;
-- Start a run as the student: create, start the attempt, begin. Returns the attempt id.
create or replace function pg_temp.run(p_user uuid, p jsonb) returns uuid language plpgsql as $$
declare a uuid; t uuid := gen_random_uuid();
begin
  perform pg_temp.as_user(p_user);
  a := (cbt.create_rapid_fire(p) ->> 'assessment_id')::uuid;
  perform cbt.start_attempt(t, a, 'test-device', null);
  perform cbt.rf_begin(t);
  execute 'reset role';
  return t;
end $$;
-- Answer the next question right or wrong, as the student. Returns the server's state.
create or replace function pg_temp.mv(p_att uuid, p_user uuid, p_right boolean) returns jsonb language plpgsql as $$
declare q uuid; k char(1); r jsonb;
begin
  execute 'reset role';
  select ap.question_id into q from cbt._attempt_paper(p_att) ap
  where ap.position = (select pos + 1 from cbt.rf_runs where attempt_id = p_att);
  select correct_option into k from cbt.question_keys where question_id = q;
  perform pg_temp.as_user(p_user);
  r := cbt.rf_move(p_att, q, case when p_right then k when k = 'A' then 'B' else 'A' end, false, 3000);
  execute 'reset role';
  return r;
end $$;
set client_min_messages = notice;

-- ── Fixtures: a subject with a 25-question topic (a boss) and a 5-question topic (too small for a boss) ──
insert into cbt.subjects (code, name) values ('FLS', 'Flash test') on conflict do nothing;
insert into cbt.topics (subject_id, name) select id, 'Boss topic' from cbt.subjects where code = 'FLS' on conflict do nothing;
insert into cbt.topics (subject_id, name) select id, 'Small topic' from cbt.subjects where code = 'FLS' on conflict do nothing;
insert into auth.users (id, email) values ('0a450000-0000-0000-0000-000000000001', 'boss1@example.com'),
                                          ('0a450000-0000-0000-0000-000000000002', 'boss2@example.com') on conflict do nothing;
insert into cbt.profiles (id, full_name, email) values ('0a450000-0000-0000-0000-000000000001', 'Ada Boss', 'boss1@example.com'),
                                                       ('0a450000-0000-0000-0000-000000000002', 'Bayo Boss', 'boss2@example.com') on conflict do nothing;
do $$
declare s smallint := (select id from cbt.subjects where code = 'FLS'); qid uuid; i int; tp record;
begin
  for tp in select id, name, case name when 'Boss topic' then 25 else 5 end n from cbt.topics where subject_id = s loop
    for i in 1..tp.n loop
      qid := gen_random_uuid();
      insert into cbt.questions (id, source_ref, subject_id, topic_id, topic_auto, year, stem, options, content_hash)
      values (qid, 'fls:' || tp.name || ':' || i, s, tp.id, true, 2020, tp.name || ' question ' || i,
              jsonb_build_array(jsonb_build_object('key','A','html','right ' || i), jsonb_build_object('key','B','html','b'),
                                jsonb_build_object('key','C','html','c'), jsonb_build_object('key','D','html','d')),
              'fls' || tp.name || i);
      insert into cbt.question_keys (question_id, correct_option, explanation, explanation_html)
      values (qid, 'A', E'Concept: idea ' || i || E'\nTECHMED TIP: tip ' || i, E'Concept: idea ' || i || E'\nTECHMED TIP: tip ' || i);
      update cbt.questions set status = 'published' where id = qid;
    end loop;
  end loop;
end $$;
create temp table ids as select
  '0a450000-0000-0000-0000-000000000001'::uuid u1, '0a450000-0000-0000-0000-000000000002'::uuid u2,
  (select t.id from cbt.topics t join cbt.subjects s on s.id = t.subject_id where s.code = 'FLS' and t.name = 'Boss topic') boss,
  (select t.id from cbt.topics t join cbt.subjects s on s.id = t.subject_id where s.code = 'FLS' and t.name = 'Small topic') small;
grant select on ids to authenticated;

-- ── Boss Battle: win ──
create temp table st (k text primary key, v jsonb, a uuid);
grant all on st to authenticated;
insert into st (k, a) select 'win', pg_temp.run(u1, jsonb_build_object('mode', 'boss', 'topic', boss)) from ids;
select pg_temp.check((select title from cbt.assessments a join cbt.attempts t on t.assessment_id = a.id where t.id = (select a from st where k = 'win'))
                     = 'Boss Battle: Boss topic', 'a boss run is titled with its topic');
select pg_temp.check((select count(*) from cbt._attempt_paper((select a from st where k = 'win')) ap
                      join cbt.questions q on q.id = ap.question_id where q.topic_id <> (select boss from ids)) = 0,
                     'every question comes from the boss topic');
select pg_temp.check((select mode = 'boss' and boss_topic = (select boss from ids) from cbt.rf_runs where attempt_id = (select a from st where k = 'win')),
                     'the run is a boss run on that topic');
select pg_temp.mv((select a from st where k = 'win'), (select u1 from ids), false);
select pg_temp.mv((select a from st where k = 'win'), (select u1 from ids), false);
do $$ declare i int; r jsonb; begin
  for i in 1..9 loop r := pg_temp.mv((select a from st where k = 'win'), (select u1 from ids), true); end loop;
  perform pg_temp.check((r ->> 'boss_hp_left')::int = 1 and not (r ->> 'ended')::boolean, '9 hits: the boss has 1 HP left and the fight goes on');
  r := pg_temp.mv((select a from st where k = 'win'), (select u1 from ids), true);
  perform pg_temp.check((r ->> 'ended')::boolean and r ->> 'end_reason' = 'defeated', 'the 10th hit defeats the boss');
  perform pg_temp.check((r ->> 'lives_left')::int = 1 and (r ->> 'boss_hp')::int = 10 and r ->> 'boss_name' = 'Boss topic', 'the state shows lives, HP and the boss name');
end $$;
select pg_temp.check((select status from cbt.attempts where id = (select a from st where k = 'win')) = 'final', 'a won fight is a finished attempt (streak, XP, topic stats)');
select pg_temp.check((select attempted = 12 and correct = 10 from cbt.topic_stats where user_id = (select u1 from ids) and topic_id = (select boss from ids)),
                     'topic stats record the fight');

-- ── Boss Battle: lose, and the topic that is too small ──
insert into st (k, a) select 'lose', pg_temp.run(u1, jsonb_build_object('mode', 'boss', 'topic', boss)) from ids;
select pg_temp.mv((select a from st where k = 'lose'), (select u1 from ids), true);
select pg_temp.mv((select a from st where k = 'lose'), (select u1 from ids), false);
select pg_temp.mv((select a from st where k = 'lose'), (select u1 from ids), false);
update st set v = pg_temp.mv((select a from st where k = 'lose'), (select u1 from ids), false) where k = 'lose';
select pg_temp.check((select v ->> 'end_reason' = 'lives' and (v ->> 'boss_hp_left')::int = 9 from st where k = 'lose'), '3 misses: the boss survives with 9 HP');
select pg_temp.check((select count(*) from cbt._attempt_paper((select a from st where k = 'lose')) ap
                      join cbt.attempt_answers w on w.attempt_id = (select a from st where k = 'win') and w.question_id = ap.question_id
                      where ap.position <= 4) = 0, 'a new fight starts with questions not seen in the last one');
do $$ begin
  perform pg_temp.as_user((select u1 from ids));
  begin
    perform cbt.create_rapid_fire(jsonb_build_object('mode', 'boss', 'topic', (select small from ids)));
    execute 'reset role';
    perform pg_temp.check(false, 'a 5-question topic is refused');
  exception when others then
    execute 'reset role';
    perform pg_temp.check(sqlerrm like '%not have enough questions%', 'a 5-question topic is refused');
  end;
end $$;

select pg_temp.as_user((select u1 from ids));
select pg_temp.check((cbt.rf_home() ->> 'bosses_beaten')::int = 1, 'rf_home counts the bosses beaten');
select pg_temp.check((cbt.rf_home() -> 'bosses' -> 0 ->> 'beaten')::boolean and (cbt.rf_home() -> 'bosses' -> 0 ->> 'fights')::int = 2,
                     'rf_home lists the boss: beaten, 2 fights');
select pg_temp.check(cbt.rf_home() -> 'last_subjects' = 'null'::jsonb, 'boss runs do not change the subjects Rapid Fire suggests');
reset role;
select pg_temp.check((cbt.rf_board('week', 50) ->> 'participants')::int = (select count(distinct user_id) from cbt.rf_runs where counts and mode = 'endless' and ended_at >= cbt.week_start(now()) and points > 0),
                     'boss runs stay off the Endless board');

-- ── Endless and Full paper unchanged ──
insert into st (k, a) select 'endless', pg_temp.run(u2, '{"mode":"endless","subjects":["FLS"]}') from ids;
update st set v = pg_temp.mv(a, (select u2 from ids), true) where k = 'endless';
select pg_temp.check((select v ->> 'mode' = 'endless' and (v ->> 'lives')::int = 3 and not v ? 'boss_hp' from st where k = 'endless'), 'Endless: 3 lives, no boss');
select pg_temp.mv((select a from st where k = 'endless'), (select u2 from ids), false);
select pg_temp.mv((select a from st where k = 'endless'), (select u2 from ids), false);
update st set v = pg_temp.mv(a, (select u2 from ids), false) where k = 'endless';
select pg_temp.check((select v ->> 'end_reason' = 'lives' from st where k = 'endless'), 'Endless still ends on the 3rd miss');
insert into st (k, a) select 'paper', pg_temp.run(u2, '{"mode":"paper","subjects":["FLS"]}') from ids;
update st set v = pg_temp.mv(a, (select u2 from ids), false) where k = 'paper';
select pg_temp.check((select v ->> 'mode' = 'paper' and v -> 'lives' = 'null'::jsonb and not (v ->> 'ended')::boolean from st where k = 'paper'), 'Full paper: no lives');
select pg_temp.as_user((select u2 from ids));
select pg_temp.check((cbt.rf_quit((select a from st where k = 'paper'), 'stopped') ->> 'end_reason') = 'stopped', 'a Full paper run can be ended');
reset role;

-- ── Flashcards: mistakes become cards ──
-- Ada got 2 wrong in the won fight and 3 in the lost one: 5 different questions.
select pg_temp.as_user((select u1 from ids));
select pg_temp.check((cbt.flash_home() ->> 'mistakes')::int = 5 and (cbt.flash_home() ->> 'total')::int = 0, 'five mistakes waiting, no cards yet');
reset role;
select pg_temp.as_user((select u1 from ids));
create temp table deck1 as select cbt.flash_deck('{"deck":"mistakes"}') d;
select pg_temp.check(jsonb_array_length((select d -> 'cards' from deck1)) = 5, 'the mistakes deck has the 5 cards');
select pg_temp.check((select bool_and(c ->> 'correct_option' = 'A' and c ->> 'explanation_html' like '%TECHMED TIP%' and c ->> 'my_pick' = 'B'
                                      and c ->> 'topic' = 'Boss topic')
                      from deck1, jsonb_array_elements(d -> 'cards') c), 'each card has the answer, the explanation and what the student picked');
-- Rate: 3 known, 2 not yet.
create temp table rated as
  select (c ->> 'id')::uuid q, (row_number() over () <= 3) knew from deck1, jsonb_array_elements(d -> 'cards') c;
select pg_temp.check((cbt.flash_save(jsonb_build_object('results', (select jsonb_agg(jsonb_build_object('q', q, 'knew', knew, 'mistake', true)) from rated))) ->> 'saved')::int = 5,
                     'five ratings saved');
select pg_temp.check((cbt.flash_home() ->> 'due')::int = 0 and (cbt.flash_home() ->> 'mistakes')::int = 0 and (cbt.flash_home() ->> 'reviewed_today')::int = 5,
                     'nothing due today after rating; the mistakes are all on cards');
reset role;
select pg_temp.check((select count(*) from cbt.flash_cards f join rated r on r.q = f.question_id
                      where f.user_id = (select u1 from ids)
                        and ((r.knew and f.box = 2 and f.due_on = cbt._flash_today() + 3) or (not r.knew and f.box = 1 and f.due_on = cbt._flash_today() + 1))) = 5,
                     'known mistakes go to box 2 (back in 3 days), not-yet cards to box 1 (back tomorrow)');

-- A day later the 2 not-yet cards are due again; knowing one moves it up a box.
update cbt.flash_cards set due_on = due_on - 1 where user_id = (select u1 from ids);
select pg_temp.as_user((select u1 from ids));
select pg_temp.check((cbt.flash_home() ->> 'due')::int = 2, 'next day: the 2 not-yet cards are due');
select pg_temp.check(jsonb_array_length(cbt.flash_deck('{"deck":"due"}') -> 'cards') = 2, 'the due deck holds them');
select pg_temp.check(jsonb_array_length(cbt.flash_deck('{"deck":"mistakes"}') -> 'cards') = 2, 'the mistakes deck shows due mistake cards again');
select cbt.flash_save(jsonb_build_object('results', jsonb_build_array(jsonb_build_object('q', (select q from rated where not knew limit 1), 'knew', true))));
reset role;
select pg_temp.check((select box = 2 and reviews = 2 and knew = 1 from cbt.flash_cards where user_id = (select u1 from ids) and question_id = (select q from rated where not knew limit 1)),
                     'a due card you now know climbs to box 2');

-- ── Flashcards: subject and topic decks ──
select pg_temp.as_user((select u1 from ids));
create temp table deck2 as select cbt.flash_deck(jsonb_build_object('deck', 'subject', 'subject', 'FLS', 'topic', (select boss from ids), 'n', 30)) d;
select pg_temp.check((select count(*) from deck2, jsonb_array_elements(d -> 'cards') c where (c ->> 'id')::uuid in (select q from rated where knew)) = 0,
                     'a topic deck skips cards that are not due');
select pg_temp.check(jsonb_array_length((select d -> 'cards' from deck2)) = 21 , 'and holds the due card plus every new question in the topic (21)');
select pg_temp.check((select (d -> 'cards' -> 0 ->> 'box')::int = 1 from deck2), 'due cards come first');
select pg_temp.check(jsonb_array_length(cbt.flash_deck(jsonb_build_object('deck', 'subject', 'subject', 'FLS', 'topic', (select small from ids))) -> 'cards') = 5,
                     'a small topic gives its 5 cards');
reset role;

-- ── Flashcards never reveal an open ranked quiz or the student's own unfinished set ──
create temp table hidden as select id, row_number() over (order by id) n from cbt.questions where topic_id = (select small from ids);
grant select on hidden to authenticated;
do $$
declare a1 uuid; a2 uuid;
begin
  insert into cbt.assessments (type, title, opens_at, answers_visibility, ranked, offline_allowed, status, created_by, personal)
  values ('challenge', 'Open challenge', now() - interval '1 hour', 'after_submit', true, false, 'live', null, false) returning id into a1;
  update cbt.assessments set closes_at = now() + interval '1 day' where id = a1;
  insert into cbt.assessment_questions (assessment_id, question_id, question_version, position)
  select a1, id, 1, 1 from hidden where n = 1;
  insert into cbt.assessments (type, title, opens_at, answers_visibility, ranked, offline_allowed, status, created_by, personal)
  values ('practice', 'My unfinished set', now(), 'after_submit', false, false, 'live', (select u1 from ids), true) returning id into a2;
  insert into cbt.assessment_questions (assessment_id, question_id, question_version, position)
  select a2, id, 1, 1 from hidden where n = 2;
end $$;
select pg_temp.as_user((select u1 from ids));
create temp table deck3 as select cbt.flash_deck(jsonb_build_object('deck', 'subject', 'subject', 'FLS', 'topic', (select small from ids))) d;
select pg_temp.check(jsonb_array_length((select d -> 'cards' from deck3)) = 3, 'two of the 5 small-topic cards are held back');
select pg_temp.check((select count(*) from deck3, jsonb_array_elements(d -> 'cards') c where (c ->> 'id')::uuid in (select id from hidden where n <= 2)) = 0,
                     'the open ranked quiz question and the unfinished-set question are not shown');
reset role;
select pg_temp.as_user((select u2 from ids));
select pg_temp.check(jsonb_array_length(cbt.flash_deck(jsonb_build_object('deck', 'subject', 'subject', 'FLS', 'topic', (select small from ids))) -> 'cards') = 4,
                     'another student''s unfinished set does not hide anything from Bayo (only the open quiz does)');
select pg_temp.check((cbt.flash_home() ->> 'total')::int = 0, 'Bayo does not see Ada''s cards');
do $$ begin
  begin
    perform cbt.flash_save(jsonb_build_object('results', (select jsonb_agg(jsonb_build_object('q', gen_random_uuid(), 'knew', true)) from generate_series(1, 61))));
    perform pg_temp.check(false, 'more than 60 results are refused');
  exception when others then perform pg_temp.check(sqlerrm like '%1 to 60%', 'more than 60 results are refused'); end;
end $$;
reset role;
select pg_temp.as_user(null);
do $$ begin
  begin perform cbt.flash_deck('{"deck":"due"}'); perform pg_temp.check(false, 'signed-out callers are refused');
  exception when others then perform pg_temp.check(sqlerrm like '%not signed in%', 'signed-out callers are refused'); end;
end $$;
reset role;
