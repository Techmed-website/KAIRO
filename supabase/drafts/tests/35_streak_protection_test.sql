-- Behaviour tests for 20261206090000_cbt_streak_protection: freezes (earned every 7 days, used at night), repair
-- (2 sessions the day after a miss), and the new reminder slots. Dates are in 2030 so earlier suites do not interfere.
\set ON_ERROR_STOP on
set client_min_messages = warning;
reset role;
create or replace function pg_temp.check(ok boolean, msg text) returns void language plpgsql as
$$ begin if not coalesce(ok, false) then raise exception 'FAIL: %', msg; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.done(p_day date, n int default 1) returns void language plpgsql as $$
begin
  for i in 1..n loop
    insert into cbt.attempts (id, user_id, assessment_id, origin, started_at, submitted_at, server_received_at, status, score, total)
    values (gen_random_uuid(), '00000000-0000-0000-0000-0000000000e5', 'e5000000-0000-0000-0000-000000000001', 'online',
            (p_day + time '10:00') at time zone 'Africa/Lagos', (p_day + time '10:05') at time zone 'Africa/Lagos',
            (p_day + time '10:05') at time zone 'Africa/Lagos', 'final', 7, 10);
  end loop;
end $$;
insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000e5', 'kemi@example.com') on conflict do nothing;
insert into cbt.profiles (id, full_name) values ('00000000-0000-0000-0000-0000000000e5', 'Kemi Bello') on conflict do nothing;
insert into cbt.assessments (id, type, title, status) values ('e5000000-0000-0000-0000-000000000001', 'practice', 'Kemi practice', 'live');
select pg_temp.done(d::date) from generate_series(date '2030-01-01', date '2030-01-07', interval '1 day') d;
create temp table r (k text, j jsonb);
set client_min_messages = notice;

-- 7 days in a row earn one freeze, once
select pg_temp.check(cbt._award_freezes('00000000-0000-0000-0000-0000000000e5', '2030-01-07 21:00+01') = 1, '7 days in a row earn a freeze');
select pg_temp.check(cbt._award_freezes('00000000-0000-0000-0000-0000000000e5', '2030-01-07 22:00+01') = 0, 'the same milestone pays once');
select pg_temp.check((cbt._streak('00000000-0000-0000-0000-0000000000e5', '2030-01-07 22:00+01') ->> 'freezes')::int = 1, 'streak shows the freeze');

-- 8 Jan, nothing done: she is at risk; the 22:45 reminder mentions her freeze
select pg_temp.check(exists (select 1 from cbt._streak_at_risk('2030-01-08 20:00+01') x
                             where x.uid = '00000000-0000-0000-0000-0000000000e5' and x.n = 7 and x.freezes = 1), 'at risk: 7-day streak, not done today');
insert into r select 'last', cbt.kairo_push_plan('lastcall', '2030-01-08 22:45+01');
select pg_temp.check((select exists (select 1 from jsonb_array_elements(j -> 'groups') g
                       where g -> 'user_ids' ? '00000000-0000-0000-0000-0000000000e5'
                         and g ->> 'title' = '🚨 Your 7-day streak ends at midnight' and g ->> 'body' like '%freeze would cover%') from r where k = 'last'),
  'last call: "ends at midnight", with the freeze warning');
insert into r select 'mid', cbt.kairo_push_plan('midday', '2030-01-08 12:30+01');
select pg_temp.check((select exists (select 1 from jsonb_array_elements(j -> 'groups') g
                       where g -> 'user_ids' ? '00000000-0000-0000-0000-0000000000e5' and g ->> 'title' = '🔥 Day 8 of your streak is waiting') from r where k = 'mid'),
  'midday: "Day 8 of your streak is waiting"');

-- 00:05 on the 9th: the freeze covers the 8th
insert into r select 'n1', cbt.streak_nightly('2030-01-09 00:05+01');
select pg_temp.check(exists (select 1 from cbt.streak_saves where user_id = '00000000-0000-0000-0000-0000000000e5' and day = '2030-01-08' and kind = 'freeze'),
  'the nightly job uses a freeze for the missed day');
select pg_temp.check((select freezes = 0 and used = 1 from cbt.streak_wallet where user_id = '00000000-0000-0000-0000-0000000000e5'), 'the freeze is spent');
select pg_temp.check((cbt._streak('00000000-0000-0000-0000-0000000000e5', '2030-01-09 12:00+01') ->> 'current')::int = 8, 'the streak survives (8 days)');
insert into r select 'res1', cbt.kairo_push_plan('rescue', '2030-01-09 07:30+01');
select pg_temp.check((select exists (select 1 from jsonb_array_elements(j -> 'groups') g
                       where g -> 'user_ids' ? '00000000-0000-0000-0000-0000000000e5' and g ->> 'title' = '🧊 A freeze saved your 8-day streak') from r where k = 'res1'),
  'morning: "A freeze saved your 8-day streak"');

-- She misses the 9th too, with no freeze left: the streak breaks
insert into r select 'n2', cbt.streak_nightly('2030-01-10 00:05+01');
select pg_temp.check(not exists (select 1 from cbt.streak_saves where user_id = '00000000-0000-0000-0000-0000000000e5' and day = '2030-01-09'), 'no freeze, no save');
select pg_temp.check((cbt._streak('00000000-0000-0000-0000-0000000000e5', '2030-01-10 12:00+01') ->> 'current')::int = 0, 'the streak breaks');
insert into r select 'res2', cbt.kairo_push_plan('rescue', '2030-01-10 07:30+01');
select pg_temp.check((select exists (select 1 from jsonb_array_elements(j -> 'groups') g
                       where g -> 'user_ids' ? '00000000-0000-0000-0000-0000000000e5' and g ->> 'title' = '💔 Your 8-day streak broke last night') from r where k = 'res2'),
  'morning: "Your 8-day streak broke", with the repair offer');

-- Repair on the 10th: 2 sessions bring it back
select pg_temp.check((cbt._streak_repair('00000000-0000-0000-0000-0000000000e5', '2030-01-10 09:00+01') ->> 'available')::boolean, 'repair is offered');
select pg_temp.done('2030-01-10');
select pg_temp.check((select (x ->> 'done')::int = 1 and (x ->> 'available')::boolean
                      from (select cbt._streak_repair('00000000-0000-0000-0000-0000000000e5', '2030-01-10 11:00+01') x) z), 'one session: 1 of 2');
select pg_temp.done('2030-01-10');
select pg_temp.check((cbt._streak_repair('00000000-0000-0000-0000-0000000000e5', '2030-01-10 11:00+01') ->> 'just_now')::boolean, 'two sessions repair it');
select pg_temp.check((cbt._streak('00000000-0000-0000-0000-0000000000e5', '2030-01-10 21:00+01') ->> 'current')::int = 10, 'the streak is back: 8 + repaired day + today = 10');
select pg_temp.check((cbt._streak_repair('00000000-0000-0000-0000-0000000000e5', '2030-01-10 22:00+01') ->> 'repaired')::boolean, 'repair stays done');

-- A second break within a week: no repair offered
select pg_temp.check(not (cbt._streak_repair('00000000-0000-0000-0000-0000000000e5', '2030-01-12 09:00+01') ->> 'available')::boolean,
  'one repair a week');

-- Other slots run, schedules exist, new badges exist
select cbt.kairo_push_plan('late', '2030-01-11 21:00+01');
select cbt.kairo_push_plan('op100_8pm', '2026-12-20 20:00+01');
select cbt.kairo_push_plan('op100_last', '2026-12-20 22:50+01');
select pg_temp.check((select count(*) = 8 from cron.job where jobname in ('kairo-push-midday','kairo-push-late','kairo-push-lastcall','kairo-push-rescue',
                      'kairo-op100-8pm','kairo-op100-10pm','kairo-op100-last','kairo-streak-nightly')), 'all 8 schedules are set');
select pg_temp.check((select count(*) = 2 from cbt.badges where code in ('streak_60','streak_100')), '60- and 100-day badges exist');

-- Students cannot call the internals
set role authenticated; select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e5', false);
do $$ begin perform cbt.streak_nightly(); raise exception 'FAIL: student ran the nightly job';
exception when insufficient_privilege then raise notice 'ok  students cannot run the nightly job'; end $$;
select pg_temp.check((cbt.my_progress() -> 'streak' -> 'repair') is not null, 'my_progress carries the repair state');
reset role;

-- 20261207100000: my_progress counts today's finished sessions for the Home goal
set role authenticated; select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e5', false);
select pg_temp.check((cbt.my_progress() -> 'streak' ->> 'sessions_today') is not null, 'my_progress counts today''s sessions');
reset role;
