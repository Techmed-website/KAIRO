-- Behaviour tests for 20261203150000_cbt_operation_100 (Operation 100: enrolment, daily sets, rules engine,
-- excuses, review questions, leaderboards, founder tools). Run after 29.
\set ON_ERROR_STOP on
set client_min_messages = warning;
reset role;
create or replace function pg_temp.check(ok boolean, msg text) returns void language plpgsql as
$$ begin if not coalesce(ok, false) then raise exception 'FAIL: %', msg; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.as_user(p uuid, p_anon boolean default false) returns void language plpgsql as $$
begin
  execute 'set role authenticated';
  perform set_config('request.jwt.claim.sub', p::text, false);
  perform set_config('request.jwt.claim.is_anonymous', p_anon::text, false);
  perform set_config('request.jwt.claim.role', '', false);
end $$;
create or replace function pg_temp.clock(p text) returns void language sql as $$ select set_config('cbt.op100_now', p, false) $$;
create temp table g (k text primary key, j jsonb);
grant all on g to authenticated, anon, service_role;

-- The website's entitlements table (only the columns Operation 100 reads).
create table if not exists public.entitlements (
  id uuid primary key default gen_random_uuid(), user_id uuid, resource_id text, is_active boolean default true,
  revoked_at timestamptz, expires_at timestamptz);
alter table public.entitlements add column if not exists customer_email text;

-- Fixtures: 12 published questions per subject in two class-order topics, key always A.
insert into cbt.subjects (code, name) values ('ENG','Use of English'),('MTH','Mathematics'),('PHY','Physics'),('CHM','Chemistry'),('BIO','Biology')
  on conflict (code) do nothing;
insert into cbt.topics (subject_id, name) select id, 'O1-' || code from cbt.subjects on conflict do nothing;
insert into cbt.topics (subject_id, name) select id, 'O2-' || code from cbt.subjects on conflict do nothing;
insert into cbt.topics (subject_id, name) select id, 'Set text (novel)' from cbt.subjects s where code = 'ENG'
  and not exists (select 1 from cbt.topics t where t.subject_id = s.id and t.name = 'Set text (novel)');
insert into cbt.topic_order (topic_id, position, in_daily)
select t.id, 9000 + row_number() over (order by t.name), false from cbt.topics t where t.name like 'O_-%'
on conflict do nothing;
update cbt.op100_config set daily_total = 10,
  excluded_topics = array(select id from cbt.topics where name = 'Set text (novel)');

-- Earlier suites left their own questions; retire them so counts here are exact.
update cbt.questions set status = 'retired' where status = 'published';

do $$
declare s record; i int; qid uuid; v_topic int;
begin
  for s in select id, code from cbt.subjects where code in ('ENG','MTH','PHY','CHM','BIO') loop
    for i in 1..(case when s.code = 'MTH' then 13 else 40 end) loop
      qid := gen_random_uuid();
      v_topic := (select id from cbt.topics where subject_id = s.id and name = case when i <= 6 then 'O1-' else 'O2-' end || s.code);
      insert into cbt.questions (id, source_ref, subject_id, topic_id, topic_auto, year, stem, options, content_hash)
      values (qid, 'op100:' || s.code || ':' || i, s.id, v_topic, true, 2015, s.code || ' op q' || i,
              '[{"key":"A","html":"a"},{"key":"B","html":"b"},{"key":"C","html":"c"},{"key":"D","html":"d"}]', 'op100' || s.code || i);
      insert into cbt.question_keys (question_id, correct_option, explanation) values (qid, 'A', 'because');
      update cbt.questions set status = 'published' where id = qid;
    end loop;
  end loop;
  -- 3 novel questions that must never appear
  for i in 1..3 loop
    qid := gen_random_uuid();
    insert into cbt.questions (id, source_ref, subject_id, topic_id, topic_auto, year, stem, options, content_hash)
    values (qid, 'op100:novel:' || i, (select id from cbt.subjects where code = 'ENG'),
            (select min(id) from cbt.topics where name = 'Set text (novel)'), true, 2015, 'NOVEL q' || i,
            '[{"key":"A","html":"a"},{"key":"B","html":"b"},{"key":"C","html":"c"},{"key":"D","html":"d"}]', 'op100novel' || i);
    insert into cbt.question_keys (question_id, correct_option) values (qid, 'A');
    update cbt.questions set status = 'published' where id = qid;
  end loop;
end $$;

insert into auth.users (id, email, is_anonymous, raw_user_meta_data) values
  ('0a100000-0000-0000-0000-0000000000a1', 'ada@example.com', false, '{"full_name":"Ada Obi"}'),     -- public, 4 subjects
  ('0a100000-0000-0000-0000-0000000000b1', 'bayo@example.com', false, '{"full_name":"Bayo Lawal"}'),  -- member, 2 subjects
  ('0a100000-0000-0000-0000-0000000000c1', 'chi@example.com', false, '{"full_name":"Chi Eze"}'),      -- Ultimate
  ('0a100000-0000-0000-0000-0000000000d1', null, true, '{}'),                                         -- guest
  ('0a100000-0000-0000-0000-0000000000e1', 'emeka@example.com', false, '{"full_name":"Emeka Uche"}'), -- three misses
  ('0a100000-0000-0000-0000-0000000000f1', 'founder@example.com', false, '{"full_name":"Wisdom J"}'), -- admin
  ('0a100000-0000-0000-0000-0000000000a9', 'gift@example.com', false, '{"full_name":"Gift Ade"}'),    -- excuse limit
  ('0a100000-0000-0000-0000-0000000000a8', 'hauwa@example.com', false, '{"full_name":"Hauwa Musa"}')  -- Maths only, runs out
on conflict do nothing;
insert into cbt.profiles (id, full_name, email, role) values ('0a100000-0000-0000-0000-0000000000f1', 'Wisdom J', 'founder@example.com', 'admin')
on conflict (id) do update set role = 'admin';
insert into public.entitlements (user_id, resource_id, is_active) values
  ('0a100000-0000-0000-0000-0000000000b1', 'cohort-core-standard', true),
  ('0a100000-0000-0000-0000-0000000000c1', 'cohort-ultimate', true);
set client_min_messages = notice;

-- Finish a student's set for a day: answer every question with p_sel (A = correct), reporting p_dur seconds.
create or replace function pg_temp.finish(p_user uuid, p_day date, p_sel text default 'A', p_dur int default 900, p_skip int default 0)
returns jsonb language plpgsql as $$
declare v_a uuid := (select assessment_id from cbt.op100_days where user_id = p_user and day = p_day); v_t uuid := gen_random_uuid(); v jsonb;
begin
  update cbt.assessments set opens_at = now() - interval '1 minute' where id = v_a;   -- real clock is before the race
  perform pg_temp.as_user(p_user);
  perform cbt.start_attempt(v_t, v_a, 'test', null);
  -- timed sets (60 min since 20261205230000) measure time on the server: start the clock p_dur seconds ago
  execute 'reset role';
  update cbt.attempts set started_at = now() - make_interval(secs => p_dur),
         deadline_at = case when deadline_at is null then null else now() - make_interval(secs => p_dur) + (deadline_at - started_at) end
  where id = v_t;
  perform pg_temp.as_user(p_user);
  v := cbt.submit_attempt(jsonb_build_object('id', v_t, 'origin', 'online', 'duration_sec', p_dur, 'answers',
         (select jsonb_agg(jsonb_build_object('question_id', q ->> 'id', 'selected', p_sel))
          from (select q from jsonb_array_elements(cbt.get_paper(v_a) -> 'questions') q offset p_skip) z)));
  execute 'reset role';
  return v;
end $$;

-- These tests were written for the original rules (3 Dec). 20261208100000 made them fairer and configurable;
-- pin the original values here so this file keeps checking what it was written for (36_ checks the new ones).
update cbt.op100_config set min_answered_pct = 100, timeout_min_pct = 100, caught_up_counts_as_miss = true,
       soft_until = '2000-01-01', new_member_grace_days = 0, late_join_hour = 22,
       join_week_rolls_over = false where id;

-- ── Prices ──
select pg_temp.check(cbt.op100_price('join','member',3) = 2500 and cbt.op100_price('join','member',4) = 3000
                     and cbt.op100_price('join','public',4) = 5000 and cbt.op100_price('join','public',1) = 1500, 'join prices');
select pg_temp.check(cbt.op100_price('upgrade','member',4,3) = 1000 and cbt.op100_price('upgrade','public',3,1) = 3000, 'upgrade prices');
select pg_temp.check(cbt.op100_price('reentry','public',4) = 4000, 're-entry is ₦1,000 per subject');

-- ── Rules acceptance ──
select pg_temp.clock('2026-12-03 10:00+01');
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000d1', true);
do $$ begin perform cbt.op100_accept_rules('["daily"]'); raise exception 'FAIL: guest accepted rules';
exception when sqlstate '28000' then raise notice 'ok  guests must sign in to join'; end $$;
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000a1');
do $$ begin perform cbt.op100_accept_rules('["daily","misses"]'); raise exception 'FAIL: partial rules accepted';
exception when sqlstate '22023' then raise notice 'ok  every rule must be ticked'; end $$;
select pg_temp.check((cbt.op100_accept_rules('["daily","misses","catchup","removal","speed","excuses","outages","late","removal_means","reentry","classes"]') ->> 'accepted')::boolean,
  'student accepts every rule');
reset role;

-- ── Paid enrolment (website, service role) ──
do $$ begin perform cbt._op100_enrol('0a100000-0000-0000-0000-0000000000b1', array['ENG','CHM'], 'member', 2000, 'join');
  raise exception 'FAIL: enrolled without accepting rules';
exception when sqlstate '42501' then raise notice 'ok  no enrolment before the rules are accepted'; end $$;
set role service_role; set request.jwt.claim.role = 'service_role';
select pg_temp.check((cbt.op100_enrol_paid('0a100000-0000-0000-0000-0000000000a1', 'join', array['PHY','CHM','ENG','BIO'], 'public', 5000) ->> 'tier') = 'diamond',
  'four subjects = Diamond');
reset role; set request.jwt.claim.role = '';
select pg_temp.check((select joined_on = date '2026-12-05' and subjects[1] = (select id from cbt.subjects where code = 'ENG')
                      from cbt.op100_enrolments where user_id = '0a100000-0000-0000-0000-0000000000a1'),
  'joining before the race starts on Day 1, English first');
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000a1');
do $$ begin perform cbt.op100_enrol_paid('0a100000-0000-0000-0000-0000000000a1', 'join', array['ENG'], 'public', 0);
  raise exception 'FAIL: student called the payment hook';
exception when insufficient_privilege then raise notice 'ok  students cannot call the payment hook'; end $$;
reset role;

-- Bayo: member, 2 subjects. Emeka joins later. Gift and Hauwa for excuse and review tests.
do $$ declare u uuid; begin
  foreach u in array array['0a100000-0000-0000-0000-0000000000b1','0a100000-0000-0000-0000-0000000000e1',
                           '0a100000-0000-0000-0000-0000000000a9','0a100000-0000-0000-0000-0000000000a8']::uuid[] loop
    insert into cbt.profiles (id, full_name, email) select id, raw_user_meta_data ->> 'full_name', email from auth.users where id = u on conflict do nothing;
    insert into cbt.op100_rule_acceptances (user_id, version, rules) values (u, '2026-12-03', '[]');
  end loop; end $$;
select cbt._op100_enrol('0a100000-0000-0000-0000-0000000000b1', array['ENG','CHM'], 'member', 2000, 'join');
select cbt._op100_enrol('0a100000-0000-0000-0000-0000000000a9', array['BIO'], 'public', 1500, 'join');
select cbt._op100_enrol('0a100000-0000-0000-0000-0000000000a8', array['MTH'], 'public', 1500, 'join');

-- ── Ultimate joins free; others cannot ──
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000c1');
select cbt.op100_accept_rules('["daily","misses","catchup","removal","speed","excuses","outages","late","removal_means","reentry","classes"]');
select pg_temp.check((cbt.op100_join_free(array['ENG','PHY','CHM']) ->> 'tier') = 'gold', 'Ultimate student joins free (3 subjects = Gold)');
select pg_temp.check((cbt.op100_info() -> 'me' ->> 'price_type') = 'ultimate' and (cbt.op100_info() ->> 'ultimate')::boolean, 'info shows Ultimate entry');
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000e1');
do $$ begin perform cbt.op100_join_free(array['ENG']); raise exception 'FAIL: non-Ultimate joined free';
exception when insufficient_privilege then raise notice 'ok  free entry is only for Ultimate'; end $$;
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000b1');
select pg_temp.check((cbt.op100_info() ->> 'member')::boolean and not (cbt.op100_info() ->> 'ultimate')::boolean, 'member price flag for paid-class students');
-- A class plan linked only by email (bought on the website before the account existed) still counts.
reset role;
insert into auth.users (id, email, raw_user_meta_data) values ('0a100000-0000-0000-0000-0000000000a5', 'Kemi@Example.com', '{"full_name":"Kemi A"}') on conflict do nothing;
insert into public.entitlements (customer_email, resource_id, is_active) values ('kemi@example.com', 'cohort-ultimate', true);
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000a5');
select pg_temp.check((cbt.op100_info() ->> 'member')::boolean and (cbt.op100_info() ->> 'ultimate')::boolean,
  'a plan linked by email gives the member price and Ultimate entry (matches op100-pay)');
reset role;

-- ── Before Day 1 there is no set ──
select pg_temp.clock('2026-12-04 09:00+01');
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000a1');
select pg_temp.check((cbt.op100_today() -> 'today') = 'null'::jsonb, 'no set before Day 1');
reset role;

-- ── Day 1: sets of 10, split evenly, English first, novel questions excluded ──
select pg_temp.clock('2026-12-05 07:00+01');
select pg_temp.check(cbt.op100_build_all() >= 5, 'the 05:30 job builds today''s sets');
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000a1');
insert into g select 'a1', cbt.op100_today();
reset role;
select pg_temp.check((j -> 'today' ->> 'day_no')::int = 1 and (j -> 'today' ->> 'total')::int = 10, 'Day 1 set has the daily total') from g where k = 'a1';
select pg_temp.check((select string_agg(s.code || ':' || n, ',' order by min_pos) from (
    select s.code, count(*) n, min(aq.position) min_pos from cbt.op100_days d join cbt.assessment_questions aq on aq.assessment_id = d.assessment_id
    join cbt.questions q on q.id = aq.question_id join cbt.subjects s on s.id = q.subject_id
    where d.user_id = '0a100000-0000-0000-0000-0000000000a1' and d.day = '2026-12-05' group by s.code) s) = 'ENG:3,PHY:3,CHM:2,BIO:2',
  'split 3/3/2/2 with English first');
select pg_temp.check(not exists (select 1 from cbt.op100_days d join cbt.assessment_questions aq on aq.assessment_id = d.assessment_id
                     join cbt.questions q on q.id = aq.question_id where q.stem like 'NOVEL%'), 'old novel questions never appear');
select pg_temp.check((select bool_and(q.topic_id = (select id from cbt.topics where name = 'O1-' || s.code))
                      from cbt.op100_days d join cbt.assessment_questions aq on aq.assessment_id = d.assessment_id
                      join cbt.questions q on q.id = aq.question_id join cbt.subjects s on s.id = q.subject_id
                      where d.user_id = '0a100000-0000-0000-0000-0000000000a1' and d.day = '2026-12-05'),
  'Day 1 follows class topic order (first topic first)');
select pg_temp.check((select count(*) = 10 and bool_and(subject_id = (select id from cbt.subjects where code = 'MTH'))
                      from cbt.op100_days d join cbt.assessment_questions aq on aq.assessment_id = d.assessment_id
                      join cbt.questions q on q.id = aq.question_id
                      where d.user_id = '0a100000-0000-0000-0000-0000000000a8' and d.day = '2026-12-05'),
  'one subject = all 100 (here 10) in that subject');

-- Ada finishes Day 1 properly; a partial submit does not count; a speed-run is flagged, not voided.
select pg_temp.finish('0a100000-0000-0000-0000-0000000000a1', '2026-12-05', 'A', 900, 2);
select pg_temp.check((select completed_at is null from cbt.op100_days where user_id = '0a100000-0000-0000-0000-0000000000a1' and day = '2026-12-05'),
  'a set with unanswered questions does not count');
select pg_temp.finish('0a100000-0000-0000-0000-0000000000a1', '2026-12-05', 'A', 900);
select pg_temp.check((select on_time and score = 10 and not flagged from cbt.op100_days where user_id = '0a100000-0000-0000-0000-0000000000a1' and day = '2026-12-05'),
  'whole set on the day = done on time');
select pg_temp.finish('0a100000-0000-0000-0000-0000000000a9', '2026-12-05', 'B', 30);
select pg_temp.check((select on_time and flagged and not voided from cbt.op100_days where user_id = '0a100000-0000-0000-0000-0000000000a9' and day = '2026-12-05'),
  'a very fast set counts but is flagged for the founder');
select pg_temp.finish('0a100000-0000-0000-0000-0000000000a8', '2026-12-05', 'B', 900);   -- Hauwa gets all 10 wrong
select pg_temp.finish('0a100000-0000-0000-0000-0000000000a8', '2026-12-05', 'A', 900);   -- and retakes it after reading the answers
select pg_temp.check((select score = 0 from cbt.op100_days where user_id = '0a100000-0000-0000-0000-0000000000a8' and day = '2026-12-05'),
  'retaking a finished set does not raise its score (first full submission counts)');

-- Report: subjects, weakest topics first, links.
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000a1');
select pg_temp.check(jsonb_array_length(cbt.op100_day_report('2026-12-05') -> 'subjects') = 4
                     and (cbt.op100_day_report('2026-12-05') -> 'subjects' -> 0 ->> 'subject') = 'ENG', 'report scores every subject, English first');
select pg_temp.check((cbt.op100_today() ->> 'streak')::int = 1 and (cbt.op100_today() ->> 'days_done')::int = 1, 'streak and days done');
reset role;

-- ── Day 2 (Sunday): catch-up and the Sunday deadline ──
select pg_temp.clock('2026-12-06 20:00+01');
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000b1');
insert into g select 'b2', cbt.op100_today();
reset role;
select pg_temp.check(jsonb_array_length(j -> 'catch_up') = 1 and (j -> 'catch_up' -> 0 ->> 'day') = '2026-12-05', 'yesterday''s missed set is offered for catch-up')
  from g where k = 'b2';
select pg_temp.finish('0a100000-0000-0000-0000-0000000000b1', '2026-12-05');
select pg_temp.finish('0a100000-0000-0000-0000-0000000000b1', '2026-12-06');
select pg_temp.check((select completed_at is not null and not on_time from cbt.op100_days where user_id = '0a100000-0000-0000-0000-0000000000b1' and day = '2026-12-05'),
  'a caught-up set is cleared but still a miss');
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000b1');
select pg_temp.check((cbt.op100_home() -> 'today' ->> 'completed')::boolean and (cbt.op100_home() ->> 'catch_up')::int = 0
                     and (cbt.op100_home() ->> 'streak')::int = 1, 'Home card summary (read only)');
reset role;
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000a9'); select cbt.op100_today(); reset role;
select pg_temp.finish('0a100000-0000-0000-0000-0000000000a9', '2026-12-06', 'A', 900);
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000a8'); select cbt.op100_today(); reset role;
select pg_temp.finish('0a100000-0000-0000-0000-0000000000a8', '2026-12-06', 'A', 900);

-- Hauwa (Maths only, 13 in the bank): Day 2 has 3 new + 7 Review questions, all from her Day 1 wrong answers.
select pg_temp.check((select cardinality(review_ids) = 7 from cbt.op100_days where user_id = '0a100000-0000-0000-0000-0000000000a8' and day = '2026-12-06'),
  'when a subject runs out, Review questions fill the set');
select pg_temp.check((select bool_and(r = any(array(select aq.question_id from cbt.op100_days d1 join cbt.assessment_questions aq on aq.assessment_id = d1.assessment_id
                                                       where d1.user_id = '0a100000-0000-0000-0000-0000000000a8' and d1.day = '2026-12-05')))
                      from cbt.op100_days d, unnest(d.review_ids) r where d.user_id = '0a100000-0000-0000-0000-0000000000a8' and d.day = '2026-12-06'),
  'Review questions are ones she got wrong');

-- Monday 00:05: Ada never did Sunday → removed (unfinished set at the deadline). Bayo caught up → stays.
select pg_temp.clock('2026-12-07 00:05+01');
insert into g select 'n1', cbt.op100_nightly();
select pg_temp.check((select status = 'removed' and removal_reason = 'unfinished_set_at_sunday_deadline' from cbt.op100_enrolments
                      where user_id = '0a100000-0000-0000-0000-0000000000a1'), 'unfinished set at the Sunday deadline = removed');
select pg_temp.check((select status = 'active' from cbt.op100_enrolments where user_id = '0a100000-0000-0000-0000-0000000000b1'),
  'a student who caught up stays in');
select pg_temp.check((select status = 'removed' from cbt.op100_enrolments where user_id = '0a100000-0000-0000-0000-0000000000c1'),
  'Ultimate students follow the same rules');

-- Removed students lose the leaderboard and daily sets; re-entry restarts them today.
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000a1');
select pg_temp.check((cbt.op100_today() -> 'today') = 'null'::jsonb and (cbt.op100_today() -> 'me' ->> 'status') = 'removed', 'removed: no new sets');
reset role;
select pg_temp.clock('2026-12-07 09:00+01');
set role service_role; set request.jwt.claim.role = 'service_role';
select pg_temp.check((cbt.op100_enrol_paid('0a100000-0000-0000-0000-0000000000a1', 'reentry', array['ENG','PHY','CHM','BIO'], 'public', 4000) ->> 'status') = 'active',
  'paid re-entry puts the student back in the race');
reset role; set request.jwt.claim.role = '';
select pg_temp.check((select joined_on = date '2026-12-07' and reentries = 1 from cbt.op100_enrolments where user_id = '0a100000-0000-0000-0000-0000000000a1'),
  're-entry starts from the current day');

-- Late joiner after 18:00 starts tomorrow.
select pg_temp.clock('2026-12-07 22:30+01');
select cbt._op100_enrol('0a100000-0000-0000-0000-0000000000e1', array['ENG','PHY','CHM','BIO'], 'public', 5000, 'join');
select pg_temp.check((select joined_on = date '2026-12-08' from cbt.op100_enrolments where user_id = '0a100000-0000-0000-0000-0000000000e1'),
  'joining after 10 pm starts the race the next day');

-- Upgrade: Bayo adds a subject and moves up a tier.
set role service_role; set request.jwt.claim.role = 'service_role';
select pg_temp.check((cbt.op100_enrol_paid('0a100000-0000-0000-0000-0000000000b1', 'upgrade', array['BIO'], 'member', 1000) ->> 'tier') = 'gold',
  'adding a subject moves Silver to Gold');
reset role; set request.jwt.claim.role = '';

-- ── Third miss in a week removes the student ──
select pg_temp.clock('2026-12-09 00:05+01'); select cbt._op100_evaluate('0a100000-0000-0000-0000-0000000000e1', '2026-12-08');
select pg_temp.clock('2026-12-10 00:05+01'); select cbt._op100_evaluate('0a100000-0000-0000-0000-0000000000e1', '2026-12-09');
select pg_temp.check((select status = 'active' from cbt.op100_enrolments where user_id = '0a100000-0000-0000-0000-0000000000e1'), 'two misses: still in');
select pg_temp.clock('2026-12-11 00:05+01'); select cbt._op100_evaluate('0a100000-0000-0000-0000-0000000000e1', '2026-12-10');
select pg_temp.check((select status = 'removed' and removal_reason = 'missed_3_days_in_a_week' from cbt.op100_enrolments
                      where user_id = '0a100000-0000-0000-0000-0000000000e1'), 'third miss in a week = removed');
-- He was ill on Thursday: removed at 00:05 Friday, he still sends the "day after" excuse, the founder approves, he is back.
select pg_temp.clock('2026-12-11 09:00+01');
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000e1');
select pg_temp.check((cbt.op100_request_excuse('2026-12-10', 'illness', 'fever') ->> 'sent')::boolean, 'a removed student can still excuse the day that removed him');
do $$ begin perform cbt.op100_request_excuse('2026-12-09', 'illness'); raise exception 'FAIL: removed student excused an older day';
exception when sqlstate '42501' then raise notice 'ok  only the removal day can be excused after removal'; end $$;
reset role;
insert into g select 'ex', to_jsonb(id) from cbt.op100_excuses where user_id = '0a100000-0000-0000-0000-0000000000e1' and day = '2026-12-10';
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000f1');
select pg_temp.check((cbt.op100_admin_decide_excuse((select (j #>> '{}')::bigint from g where k = 'ex'), true) ->> 'reinstated')::boolean,
  'approving that excuse reinstates him');
reset role;
select pg_temp.check((select status = 'active' and removed_on is null from cbt.op100_enrolments where user_id = '0a100000-0000-0000-0000-0000000000e1')
                     and (select (excuse_status, excuse_source) = ('approved','outage') from cbt.op100_days where user_id = '0a100000-0000-0000-0000-0000000000e1' and day = '2026-12-11'),
  'reinstated: back in, and the day spent waiting needs no make-up');
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000e1');
select pg_temp.check((select string_agg(c ->> 'day', ',' order by c ->> 'day') from jsonb_array_elements(cbt.op100_today() -> 'catch_up') c)
                     = '2026-12-08,2026-12-09,2026-12-10', 'catch-up: his misses and the excused day (by next Sunday), oldest first');
reset role;
select cbt._op100_remove('0a100000-0000-0000-0000-0000000000e1', 'test_reset');   -- the founder tools below re-enrol him

-- ── Excuses: pending/approved days are not misses; a 4th request withdraws ──
select pg_temp.clock('2026-12-07 21:00+01');
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000a9');
select pg_temp.check((cbt.op100_request_excuse('2026-12-07', 'illness', 'malaria') ->> 'excuses_left')::int = 2, 'excuse sent, 2 left');
reset role;
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000b1');
do $$ begin perform cbt.op100_request_excuse('2026-12-06', 'illness'); raise exception 'FAIL: excuse spent on a day done on time';
exception when sqlstate '22023' then raise notice 'ok  no excuse for a day already done on time'; end $$;
reset role;
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000a9');
do $$ begin perform cbt.op100_request_excuse('2026-12-01', 'illness'); raise exception 'FAIL: old excuse accepted';
exception when sqlstate '22023' then raise notice 'ok  excuses only on the day or the day after'; end $$;
reset role;
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000a1');
do $$ begin perform cbt.op100_admin_excuses(); raise exception 'FAIL: student read excuses';
exception when insufficient_privilege then raise notice 'ok  only the founder sees excuses'; end $$;
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000f1');
select pg_temp.check(jsonb_array_length(cbt.op100_admin_excuses()) = 1, 'founder sees the pending excuse');
select pg_temp.check((cbt.op100_admin_decide_excuse((cbt.op100_admin_excuses() -> 0 ->> 'id')::bigint, true) ->> 'status') = 'approved',
  'founder approves');
reset role;
select pg_temp.check((select excuse_status = 'approved' from cbt.op100_days where user_id = '0a100000-0000-0000-0000-0000000000a9' and day = '2026-12-07'),
  'the day is marked excused');
select pg_temp.clock('2026-12-08 21:00+01');
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000a9'); select cbt.op100_request_excuse('2026-12-08', 'school_exam'); reset role;
select pg_temp.clock('2026-12-09 21:00+01');
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000a9'); select cbt.op100_request_excuse('2026-12-09', 'family_emergency'); reset role;
select pg_temp.clock('2026-12-10 21:00+01');
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000a9');
select pg_temp.check((cbt.op100_request_excuse('2026-12-10', 'other') ->> 'withdrawn')::boolean, 'a 4th excuse request withdraws the student');
reset role;
select pg_temp.check((select status = 'withdrawn' from cbt.op100_enrolments where user_id = '0a100000-0000-0000-0000-0000000000a9'), 'withdrawn status');

-- ── Founder tools ──
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000f1');
select pg_temp.check(jsonb_array_length(cbt.op100_admin_flags(30)) >= 1, 'flag list shows the speed-run');
select pg_temp.check((cbt.op100_admin_void('0a100000-0000-0000-0000-0000000000a9', '2026-12-05') ->> 'voided')::boolean, 'founder voids a day');
select pg_temp.check((cbt.op100_admin_overview() -> 'counter' ->> 'started')::int = 6, 'overview counts everyone who started');
select pg_temp.check(cbt.op100_admin_outage('2026-12-10') >= 1, 'outage excuses the whole cohort for a day');
select pg_temp.check((cbt.op100_admin_enrol('emeka@example.com', array['ENG','PHY','CHM','BIO'], 'reentry') ->> 'status') = 'active', 'founder re-enrols by email');
select pg_temp.check((cbt.op100_spotlight('2026-12-05') -> 'tiers' -> 'bronze' -> 'top' -> 0 ->> 'name') is not null, 'daily spotlight per tier');
reset role;
select pg_temp.check((select (excuse_status, excuse_source) = ('approved','outage') from cbt.op100_days
                      where user_id = '0a100000-0000-0000-0000-0000000000b1' and day = '2026-12-10'), 'outage day is excused');
select pg_temp.clock('2026-12-11 09:00+01');
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000b1');
select pg_temp.check(not exists (select 1 from jsonb_array_elements(cbt.op100_today() -> 'catch_up') c where c ->> 'day' = '2026-12-10'),
  'an outage day is not offered for catch-up (no make-up)');
reset role;
select pg_temp.check((select count(*) from cbt.op100_excuses where user_id = '0a100000-0000-0000-0000-0000000000b1') = 0,
  'outage excuses do not use up a student''s 3');

-- ── Leaderboards stay inside the tier ──
select pg_temp.clock('2026-12-05 22:00+01');
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000a8');
select pg_temp.check((cbt.op100_leaderboard('overall') ->> 'tier') = 'bronze'
                     and (select bool_and(r ->> 'name' in ('Hauwa','Gift')) from jsonb_array_elements(cbt.op100_leaderboard('overall') -> 'rows') r),
  'a Bronze student sees only Bronze');
select pg_temp.check((select count(*) filter (where (r ->> 'me')::boolean) = 1 from jsonb_array_elements(cbt.op100_leaderboard('overall', 1) -> 'rows') r),
  'the caller always sees their own row');
select pg_temp.check(jsonb_array_length(cbt.op100_leaderboard('streak') -> 'rows') >= 1, 'streak board');
select pg_temp.check(jsonb_array_length(cbt.op100_leaderboard('today') -> 'rows') >= 1, 'today''s board lists finished sets');
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000d1', true);
do $$ begin perform cbt.op100_leaderboard('overall'); raise exception 'FAIL: outsider saw the leaderboard';
exception when insufficient_privilege then raise notice 'ok  outsiders cannot see Operation 100 leaderboards'; end $$;
reset role;

-- ── Mock Saturday: UTME format and a timer ──
select pg_temp.clock('2026-12-12 07:00+01');
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000b1');
insert into g select 'mock', cbt.op100_today();
reset role;
select pg_temp.check((j -> 'today' ->> 'is_mock')::boolean and (j -> 'today' ->> 'total')::int = 120, 'mock day: English 60 + 40 per other subject, capped by the bank (40+40+40)') from g where k = 'mock';
select pg_temp.check((select time_limit_sec > 0 from cbt.assessments a join cbt.op100_days d on d.assessment_id = a.id
                      where d.user_id = '0a100000-0000-0000-0000-0000000000b1' and d.day = '2026-12-12'), 'mock is timed');
-- Bayo runs out of time with 30 questions blank: the timer started a full time limit ago and the deadline just passed.
do $$
declare v_a uuid := (select assessment_id from cbt.op100_days where user_id = '0a100000-0000-0000-0000-0000000000b1' and day = '2026-12-12');
        v_lim int := (select time_limit_sec from cbt.assessments where id = v_a); v_t uuid := gen_random_uuid();
begin
  update cbt.assessments set opens_at = now() - make_interval(secs => v_lim + 120) where id = v_a;
  perform pg_temp.as_user('0a100000-0000-0000-0000-0000000000b1');
  perform cbt.start_attempt(v_t, v_a, 'test', null);
  execute 'reset role';
  update cbt.attempts set started_at = now() - make_interval(secs => v_lim + 5), deadline_at = now() - interval '5 seconds' where id = v_t;
  perform pg_temp.as_user('0a100000-0000-0000-0000-0000000000b1');
  perform cbt.submit_attempt(jsonb_build_object('id', v_t, 'origin', 'online', 'answers',
         (select jsonb_agg(jsonb_build_object('question_id', q ->> 'id', 'selected', 'A'))
          from (select q from jsonb_array_elements(cbt.get_paper(v_a) -> 'questions') q offset 30) z)));
  execute 'reset role';
end $$;
select pg_temp.check((select completed_at is not null and on_time from cbt.op100_days where user_id = '0a100000-0000-0000-0000-0000000000b1' and day = '2026-12-12'),
  'a mock submitted when the timer ran out counts, even with blanks');

-- ── Checkout: a paid website order enrols the student; a failure is kept for the founder ──
select pg_temp.clock('2026-12-12 10:00+01');
create table if not exists public.orders (reference text primary key, product_id text, status text default 'pending', email text, amount numeric);
create or replace trigger op100_order_paid after update of status on public.orders
  for each row execute function cbt._op100_order_paid_trigger();
insert into auth.users (id, email, raw_user_meta_data) values
  ('0a100000-0000-0000-0000-0000000000a7', 'ifeoma@example.com', '{"full_name":"Ifeoma N"}'),
  ('0a100000-0000-0000-0000-0000000000a6', 'jide@example.com', '{"full_name":"Jide K"}');
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000a7');
select cbt.op100_accept_rules('["daily","misses","catchup","removal","speed","excuses","outages","late","removal_means","reentry","classes"]');
reset role;
insert into cbt.profiles (id, full_name, email) values ('0a100000-0000-0000-0000-0000000000a6', 'Jide K', 'jide@example.com') on conflict do nothing;
insert into cbt.op100_orders (reference, user_id, kind, subjects, price_type, amount) values
  ('ref-ok', '0a100000-0000-0000-0000-0000000000a7', 'join', array['ENG','BIO'], 'public', 3000),
  ('ref-norules', '0a100000-0000-0000-0000-0000000000a6', 'join', array['ENG'], 'public', 1500);
insert into public.orders (reference, product_id, amount) values ('ref-ok', 'operation-100', 3000), ('ref-norules', 'operation-100', 1500);
update public.orders set status = 'paid' where reference in ('ref-ok', 'ref-norules');
select pg_temp.check((select status = 'enrolled' from cbt.op100_orders where reference = 'ref-ok')
                     and exists (select 1 from cbt.op100_enrolments where user_id = '0a100000-0000-0000-0000-0000000000a7' and amount_paid = 3000),
  'a paid order enrols the student');
select pg_temp.check((select status = 'failed' and error like '%rules%' from cbt.op100_orders where reference = 'ref-norules'),
  'an order that cannot enrol is kept as failed with the reason');
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000a7');
select pg_temp.check((cbt.op100_order_status('ref-ok') ->> 'status') = 'enrolled', 'student polls own order');
do $$ begin perform cbt.op100_order_status('ref-norules'); raise exception 'FAIL: read another student''s order';
exception when no_data_found then raise notice 'ok  students only see their own orders'; end $$;
reset role;
insert into cbt.op100_rule_acceptances (user_id, version, rules) values ('0a100000-0000-0000-0000-0000000000a6', '2026-12-03', '[]');
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000f1');
select pg_temp.check(cbt.op100_admin_retry_order('ref-norules') = 'enrolled', 'founder retries a failed order');
reset role;
update public.orders set status = 'pending' where reference = 'ref-ok'; update public.orders set status = 'paid' where reference = 'ref-ok';
select pg_temp.check((select reentries = 0 and amount_paid = 3000 from cbt.op100_enrolments where user_id = '0a100000-0000-0000-0000-0000000000a7'),
  'a repeated paid update does not enrol twice');
-- Paying at 10:30 pm on Day 100 would start the race after it ends: refused.
select pg_temp.clock('2027-03-14 22:30+01');
insert into cbt.profiles (id, full_name, email) values ('0a100000-0000-0000-0000-0000000000a5', 'Kemi A', 'kemi@example.com') on conflict do nothing;
insert into cbt.op100_rule_acceptances (user_id, version, rules) values ('0a100000-0000-0000-0000-0000000000a5', '2026-12-03', '[]');
do $$ begin perform cbt._op100_enrol('0a100000-0000-0000-0000-0000000000a5', array['ENG'], 'public', 1500, 'join');
  raise exception 'FAIL: enrolled to start after Day 100';
exception when sqlstate 'P0001' then raise notice 'ok  no enrolment that would start after Day 100'; end $$;

-- ── Removal notices (push + email, once each) ──
reset role;
create temp table nq as select 1 as dummy;
create or replace function pg_temp.notice(p_user uuid) returns jsonb language sql as $f$
  select q.j from jsonb_array_elements(cbt.op100_notice_queue()) q(j) where q.j ->> 'user_id' = p_user::text $f$;
select pg_temp.clock('2026-12-09 00:05+01');
update cbt.op100_enrolments set status = 'active', removed_on = null, removal_reason = null where user_id = '0a100000-0000-0000-0000-0000000000a8';
select cbt._op100_remove('0a100000-0000-0000-0000-0000000000a8', 'missed_3_days_in_a_week');
select pg_temp.check((select count(*) = 1 from cbt.op100_notices where user_id = '0a100000-0000-0000-0000-0000000000a8' and reason = 'missed_3_days_in_a_week'),
  'a rule removal queues one notice');
select pg_temp.check((pg_temp.notice('0a100000-0000-0000-0000-0000000000a8') ->> 'excuse_open')::boolean
                 and (pg_temp.notice('0a100000-0000-0000-0000-0000000000a8') ->> 'push_due')::boolean
                 and (pg_temp.notice('0a100000-0000-0000-0000-0000000000a8') ->> 'reentry_price')::int = (pg_temp.notice('0a100000-0000-0000-0000-0000000000a8') ->> 'subjects')::int * 1000,
  'the queue offers the excuse and prices re-entry per subject');
select cbt.op100_notice_done((select id from cbt.op100_notices where user_id = '0a100000-0000-0000-0000-0000000000a8'), 'push');
select pg_temp.check(coalesce(not (pg_temp.notice('0a100000-0000-0000-0000-0000000000a8') ->> 'push_due')::boolean, true), 'a push already sent is not due again');
select pg_temp.clock('2026-12-10 01:00+01');
select pg_temp.check(not (pg_temp.notice('0a100000-0000-0000-0000-0000000000a8') ->> 'excuse_open')::boolean or pg_temp.notice('0a100000-0000-0000-0000-0000000000a8') is null,
  'a notice sent after the removal day no longer offers the excuse');
select pg_temp.clock('2026-12-09 00:05+01');
select cbt._op100_remove('0a100000-0000-0000-0000-0000000000b1', 'excuse_limit_reached', 'withdrawn');
select pg_temp.check(not exists (select 1 from cbt.op100_notices where reason = 'excuse_limit_reached'), 'only the two rule removals send a notice');
update cbt.op100_enrolments set status = 'active', removed_on = null, removal_reason = null where user_id = '0a100000-0000-0000-0000-0000000000a8';
select pg_temp.check(pg_temp.notice('0a100000-0000-0000-0000-0000000000a8') is null, 'a reinstated student gets no notice');
select pg_temp.clock('');
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000b1');
do $$ begin perform cbt.op100_notice_queue(); raise exception 'FAIL: student read the notice queue';
exception when insufficient_privilege then raise notice 'ok  students cannot read the notice queue'; end $$;
reset role;

-- ── Anonymous role cannot call anything ──
reset role; set role anon;
do $$ begin perform cbt.op100_info(); raise exception 'FAIL: anon called op100_info';
exception when insufficient_privilege then raise notice 'ok  anon cannot call'; end $$;
reset role;
select pg_temp.clock('');
\echo ALL OPERATION 100 CHECKS PASSED
