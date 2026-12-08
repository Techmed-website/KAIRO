-- Behaviour tests for 20261208100000_cbt_op100_fairer_rules. Run after 30-35 (uses their questions and subjects).
\set ON_ERROR_STOP on
set client_min_messages = warning;
reset role;
create or replace function pg_temp.check(ok boolean, msg text) returns void language plpgsql as
$$ begin if not coalesce(ok, false) then raise exception 'FAIL: %', msg; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.as_user(p uuid) returns void language plpgsql as $$
begin
  execute 'set role authenticated';
  perform set_config('request.jwt.claim.sub', p::text, false);
  perform set_config('request.jwt.claim.is_anonymous', 'false', false);
  perform set_config('request.jwt.claim.role', '', false);
end $$;
create or replace function pg_temp.clock(p text) returns void language sql as $$ select set_config('cbt.op100_now', p, false) $$;
-- Submit a student's set for a day, leaving the first p_skip questions blank.
create or replace function pg_temp.finish(p_user uuid, p_day date, p_skip int default 0, p_dur int default 1500)
returns void language plpgsql as $$
declare v_a uuid := (select assessment_id from cbt.op100_days where user_id = p_user and day = p_day); v_t uuid := gen_random_uuid();
begin
  update cbt.assessments set opens_at = now() - interval '1 minute' where id = v_a;
  perform pg_temp.as_user(p_user);
  perform cbt.start_attempt(v_t, v_a, 'test', null);
  execute 'reset role';
  update cbt.attempts set started_at = now() - make_interval(secs => p_dur),
         deadline_at = case when deadline_at is null then null else now() - make_interval(secs => p_dur) + (deadline_at - started_at) end
  where id = v_t;
  perform pg_temp.as_user(p_user);
  perform cbt.submit_attempt(jsonb_build_object('id', v_t, 'origin', 'online', 'duration_sec', p_dur, 'answers',
         (select jsonb_agg(jsonb_build_object('question_id', q ->> 'id', 'selected', 'A'))
          from (select q from jsonb_array_elements(cbt.get_paper(v_a) -> 'questions') q offset p_skip) z)));
  execute 'reset role';
end $$;
create or replace function pg_temp.day_total(p_user uuid, p_day date) returns int language sql as
$$ select total from cbt.op100_days where user_id = p_user and day = p_day $$;
set client_min_messages = notice;

-- the new defaults (30 pinned the old ones)
update cbt.op100_config set min_answered_pct = 70, timeout_min_pct = 50, caught_up_counts_as_miss = false,
       soft_until = '2026-12-20', new_member_grace_days = 7, late_join_hour = 18, join_week_rolls_over = true,
       rules_version = '2026-12-08' where id;

insert into auth.users (id, email, raw_user_meta_data) values
  ('0a360000-0000-0000-0000-000000000001', 'grace@example.com', '{"full_name":"Grace New"}'),
  ('0a360000-0000-0000-0000-000000000002', 'paul@example.com', '{"full_name":"Paul Part"}'),
  ('0a360000-0000-0000-0000-000000000003', 'bola@example.com', '{"full_name":"Bola Blank"}')
on conflict do nothing;
insert into cbt.profiles (id, full_name, email) select id, raw_user_meta_data ->> 'full_name', email from auth.users
where id::text like '0a360000%' on conflict do nothing;
insert into cbt.op100_rule_acceptances (user_id, version, rules)
select id, '2026-12-08', '[]' from auth.users where id::text like '0a360000%';

-- ── Late join: 7 pm now starts tomorrow ──
select pg_temp.clock('2027-01-05 19:00+01');
select pg_temp.check(cbt._op100_first_day() = '2027-01-06', 'joining at 7 pm starts the race the next day');
select pg_temp.clock('2027-01-05 10:00+01');
select pg_temp.check(cbt._op100_first_day() = '2027-01-05', 'joining in the morning starts today');

-- Grace joins Tue 5 Jan, Bola too. Paul joins Sat 9 Jan (a part week).
select cbt._op100_enrol('0a360000-0000-0000-0000-000000000001', array['BIO'], 'public', 1500, 'join');
select cbt._op100_enrol('0a360000-0000-0000-0000-000000000003', array['BIO'], 'public', 1500, 'join');

-- ── Blanks: 70% answered counts, 50% does not ──
select pg_temp.as_user('0a360000-0000-0000-0000-000000000003'); select cbt.op100_today(); reset role;
select pg_temp.finish('0a360000-0000-0000-0000-000000000003', '2027-01-05',
                      ceil(pg_temp.day_total('0a360000-0000-0000-0000-000000000003', '2027-01-05') * 0.5)::int);
select pg_temp.check((select completed_at is null from cbt.op100_days where user_id = '0a360000-0000-0000-0000-000000000003' and day = '2027-01-05'),
                     'half the set left blank does not count');
select pg_temp.finish('0a360000-0000-0000-0000-000000000003', '2027-01-05',
                      floor(pg_temp.day_total('0a360000-0000-0000-0000-000000000003', '2027-01-05') * 0.25)::int);
select pg_temp.check((select completed_at is not null and on_time from cbt.op100_days where user_id = '0a360000-0000-0000-0000-000000000003' and day = '2027-01-05'),
                     'a set with a few blanks counts (blanks score as wrong)');

-- ── New-member grace: three misses give a warning, not removal ──
select pg_temp.as_user('0a360000-0000-0000-0000-000000000001'); select cbt.op100_today(); reset role;
select pg_temp.clock('2027-01-08 00:05+01');
select cbt.op100_nightly();
select pg_temp.check((select status = 'active' from cbt.op100_enrolments where user_id = '0a360000-0000-0000-0000-000000000001'),
                     'a new member who misses 3 days is not removed');
select pg_temp.check(exists (select 1 from cbt.op100_warnings where user_id = '0a360000-0000-0000-0000-000000000001'
                             and reason = 'missed_3_days_in_a_week'), 'they get a warning instead');
select pg_temp.as_user('0a360000-0000-0000-0000-000000000001');
select pg_temp.check((cbt.op100_today() -> 'warning' ->> 'reason') = 'missed_3_days_in_a_week', 'the warning shows in the app');
select pg_temp.check((cbt.op100_today() ->> 'protected_until')::date = '2027-01-11', 'the app knows when protection ends');
select pg_temp.check((cbt.op100_today() ->> 'rules_current')::boolean, 'rules accepted for the current version');
reset role;

-- ── Caught up is not a miss ──
select pg_temp.clock('2027-01-08 09:00+01');
select pg_temp.finish('0a360000-0000-0000-0000-000000000001', '2027-01-05');
select pg_temp.check(cbt._op100_week_misses('0a360000-0000-0000-0000-000000000001', '2027-01-07') = 2,
                     'a set caught up later no longer counts as a miss');

-- ── Part week: joining on Saturday, Sunday's set is due the next Sunday ──
select pg_temp.clock('2027-01-09 10:00+01');
select cbt._op100_enrol('0a360000-0000-0000-0000-000000000002', array['BIO'], 'public', 1500, 'join');
select pg_temp.as_user('0a360000-0000-0000-0000-000000000002'); select cbt.op100_today(); reset role;
select pg_temp.finish('0a360000-0000-0000-0000-000000000002', '2027-01-09');
select pg_temp.check(cbt._op100_due('0a360000-0000-0000-0000-000000000002', '2027-01-10') = '2027-01-17',
                     'a set from the week you joined is due the following Sunday');
select pg_temp.clock('2027-01-11 00:05+01');
select cbt.op100_nightly();
select pg_temp.check((select status = 'active' from cbt.op100_enrolments where user_id = '0a360000-0000-0000-0000-000000000002')
                     and not exists (select 1 from cbt.op100_warnings where user_id = '0a360000-0000-0000-0000-000000000002'),
                     'no removal and no warning at the first Sunday of a part week');
select pg_temp.clock('2027-01-11 09:00+01');
select pg_temp.as_user('0a360000-0000-0000-0000-000000000002');
select pg_temp.check(exists (select 1 from jsonb_array_elements(cbt.op100_today() -> 'catch_up') x where x ->> 'day' = '2027-01-10'),
                     'Sunday''s set waits in catch-up the next week');
reset role;

-- ── After the grace period the rules apply ──
select pg_temp.clock('2027-01-14 00:05+01');
select cbt.op100_nightly();
select pg_temp.check((select status = 'removed' and removal_reason = 'missed_3_days_in_a_week' from cbt.op100_enrolments
                      where user_id = '0a360000-0000-0000-0000-000000000001'), 'after the grace week, 3 misses remove');
