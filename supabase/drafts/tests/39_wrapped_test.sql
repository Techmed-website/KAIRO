-- Behaviour tests for 20261208130000_cbt_wrapped. Run after 30-38 (uses their students and attempts).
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
set client_min_messages = notice;

select pg_temp.check((select count(*) from cbt.recap_seasons where key in ('wrapped-2026', 'season-2027')) = 2, 'both seasons are set up');
select pg_temp.check((select live_from from cbt.recap_seasons where key = 'wrapped-2026') = '2026-12-22 06:00+01', 'Wrapped goes live 22 Dec, 6 am');

-- a season that is live now and covers the test attempts (whatever the real clock says)
insert into cbt.recap_seasons (key, kind, title, period_start, period_end, build_at, live_from, live_until, full_threshold)
values ('test-live', 'wrapped', 'Test Wrapped', '2000-01-01', '2100-01-01', now() - interval '1 hour', now() - interval '1 hour', now() + interval '1 day', 5);
update cbt.recap_seasons set enabled = false where key in ('wrapped-2026', 'season-2027');

-- students cannot build
select pg_temp.as_user('0a360000-0000-0000-0000-000000000002');
do $$ begin perform cbt.build_wrapped('test-live'); raise exception 'FAIL: a student built Wrapped';
exception when insufficient_privilege then raise notice 'ok  students cannot build Wrapped'; end $$;
reset role;

select set_config('request.jwt.claim.sub', '', false);  -- the scheduler has no signed-in user
select cbt.wrapped_tick();
select pg_temp.check((select built_at is not null and rows_built > 0 from cbt.recap_seasons where key = 'test-live'), 'the tick builds a season once build_at passes');
select pg_temp.check((select count(*) from cbt.wrapped where season = 'test-live') = (select rows_built from cbt.recap_seasons where key = 'test-live'),
                     'one story per student');
select pg_temp.check(exists (select 1 from cbt.wrapped_founder where season = 'test-live'), 'the founder recap is built too');
select pg_temp.check(not exists (select 1 from cbt.wrapped w join auth.users u on u.id = w.user_id where u.is_anonymous), 'no stories for guests');

select pg_temp.as_user('0a360000-0000-0000-0000-000000000003');
select pg_temp.check((cbt.wrapped_status() -> 'live' ->> 'key') = 'test-live', 'the home banner sees the live season');
select pg_temp.check((cbt.my_wrapped() ->> 'status') = 'live', 'a student opens their story');
select pg_temp.check((cbt.my_wrapped() -> 'data' ->> 'questions')::int > 0 and (cbt.my_wrapped() -> 'data' ->> 'type') is not null
                     and jsonb_typeof(cbt.my_wrapped() -> 'data' -> 'calendar') = 'array', 'it has numbers, a type and a calendar');
select pg_temp.check((cbt.my_wrapped() -> 'data' ->> 'tier') in ('full', 'starter'), 'every story has a tier');
select pg_temp.check((cbt.my_wrapped() -> 'data' ->> 'type_share') is not null, 'the type is shown with how rare it is');
select cbt.wrapped_event('test-live', 'viewed'); select cbt.wrapped_event('test-live', 'shared');
select pg_temp.check((select viewed_at is not null and shared_count = 1 from cbt.wrapped where season = 'test-live'
                      and user_id = '0a360000-0000-0000-0000-000000000003'), 'views and shares are counted');
select pg_temp.check(not exists (select 1 from cbt.wrapped where user_id <> '0a360000-0000-0000-0000-000000000003'), 'a student reads only their own story');
do $$ begin perform cbt.wrapped_founder_recap('test-live'); raise exception 'FAIL: a student read the founder recap';
exception when insufficient_privilege then raise notice 'ok  the founder recap is admin only'; end $$;
reset role;

-- the public page: first name and headline numbers, nothing private
create temp table code as select share_code c from cbt.wrapped where season = 'test-live' and user_id = '0a360000-0000-0000-0000-000000000003';
grant all on code to anon, authenticated;
set role anon;
select pg_temp.check((cbt.public_wrapped((select c from code)) ->> 'name') = 'Bola', 'anyone with the link sees the first name');
select pg_temp.check(not (cbt.public_wrapped((select c from code)) ?| array['email', 'phone', 'full_name']), 'and nothing private');
select pg_temp.check(cbt.public_wrapped('nope') is null, 'a wrong code shows nothing');
reset role;

-- a student who joins after the build gets a story on the spot
delete from cbt.wrapped where season = 'test-live' and user_id = '0a360000-0000-0000-0000-000000000002';
select pg_temp.as_user('0a360000-0000-0000-0000-000000000002');
select pg_temp.check((cbt.my_wrapped() ->> 'status') = 'live' and (cbt.my_wrapped() ->> 'share_code') is not null, 'a late student gets theirs on the spot');
reset role;

-- before it is live: students wait, the founder previews with real numbers
update cbt.recap_seasons set live_from = now() + interval '2 days', live_until = now() + interval '3 days' where key = 'test-live';
select pg_temp.as_user('0a360000-0000-0000-0000-000000000003');
select pg_temp.check((cbt.my_wrapped('test-live') ->> 'status') = 'not_yet', 'students wait until it goes live');
select pg_temp.check(cbt.wrapped_status() -> 'live' = 'null'::jsonb, 'no banner before it is live');
reset role;
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000f1');
select pg_temp.check((cbt.my_wrapped('test-live') ->> 'status') = 'preview', 'the founder previews before it goes live');
select pg_temp.check((cbt.wrapped_founder_recap('test-live') ->> 'students_active')::int > 0, 'the founder recap has platform numbers');
reset role;
update cbt.recap_seasons set enabled = true where key in ('wrapped-2026', 'season-2027');

-- launch-day push (20261208140000): the 6 am push announces Wrapped; other mornings are unchanged
select pg_temp.check((cbt.kairo_push_plan('morning', '2026-12-22 06:00+01') ->> 'title') like '%KAIRO Wrapped 2026%'
                     and (cbt.kairo_push_plan('morning', '2026-12-22 06:00+01') ->> 'url') like '%/wrapped', 'the launch morning push announces Wrapped');
select pg_temp.check(coalesce(cbt.kairo_push_plan('morning', '2026-12-23 06:00+01') ->> 'title', '') not like '%Wrapped%', 'the next morning is the usual Morning Charge');

-- ── The story edition (20261210170000): version 2 numbers ──
reset role;
create temp table w2 as select cbt._wrapped_compute('0a360000-0000-0000-0000-000000000003', 'test-live') d;
select pg_temp.check((select (d ->> 'v')::int = 2 from w2), 'stories are version 2');
select pg_temp.check((select d -> 'first' ->> 'at' is not null and d -> 'first' ? 'ok' from w2), 'the story knows the first question');
select pg_temp.check((select jsonb_typeof(d -> 'weeks') = 'array' and jsonb_array_length(d -> 'weeks') > 0
                             and (select sum((x ->> 'n')::int) from jsonb_array_elements(d -> 'weeks') x) = (d ->> 'questions')::int from w2),
                     'the weeks add up to every question');
select pg_temp.check((select (d -> 'best_day' ->> 'n')::int > 0 from w2), 'the biggest day is found');
select pg_temp.check((select (d ->> 'mistakes_fixed')::int >= 0 from w2), 'mistakes fixed is counted');
select pg_temp.check((select (d -> 'community' ->> 'students')::int > 0 and (d -> 'community' ->> 'questions')::int >= (d ->> 'questions')::int from w2),
                     'the community chapter has everyone''s numbers');
select pg_temp.check((select (d ->> 'calendar_start')::date + jsonb_array_length(d -> 'calendar') - 1 = (d ->> 'period_end')::date from w2),
                     'the calendar starts on calendar_start and ends on the last day');
select pg_temp.check((select d ? 'toughest' and d ? 'rf_best' and d ? 'bosses_beaten' from w2), 'the toughest question and the game records are there');
select pg_temp.check((select d ? 'questions' and d ? 'type' and d ? 'subjects' and d ? 'hours' and d ? 'top_pct' from w2), 'every version 1 number is still there');

-- a student who learns: wrong on day 1, right on day 2 → one mistake fixed; a hard question they got right shows as toughest
do $$
declare u uuid := '0a390000-0000-0000-0000-000000000001'; a uuid; t1 uuid; t2 uuid; q uuid; others int;
begin
  insert into auth.users (id, is_anonymous) values (u, false) on conflict do nothing;
  insert into cbt.profiles (id, full_name) values (u, 'Tolu Ade') on conflict (id) do nothing;
  select id into q from cbt.questions where status = 'published' and passage_id is null order by id limit 1;
  update cbt.questions set media_url = null, stem = rpad(stem, 40, '.') where id = q;   -- a short, picture-free question
  insert into cbt.assessments (type, title, status, created_by, personal, opens_at) values ('practice', 'Mixed practice', 'live', u, true, now() - interval '3 days') returning id into a;
  insert into cbt.assessment_questions (assessment_id, question_id, question_version, position)
    select a, q, version, 1 from cbt.questions where id = q;
  insert into cbt.attempts (id, origin, assessment_id, user_id, status, started_at, submitted_at, server_received_at, score, total)
    values (gen_random_uuid(), 'online', a, u, 'final', now() - interval '2 days', now() - interval '2 days', now() - interval '2 days', 0, 1) returning id into t1;
  insert into cbt.attempt_answers (attempt_id, question_id, question_version, selected_option, is_correct)
    select t1, q, version, case when (select correct_option from cbt.question_versions v where v.question_id = q and v.version = questions.version) = 'A' then 'B' else 'A' end, false from cbt.questions where id = q;
  insert into cbt.attempts (id, origin, assessment_id, user_id, status, started_at, submitted_at, server_received_at, score, total)
    values (gen_random_uuid(), 'online', a, u, 'final', now() - interval '1 day', now() - interval '1 day', now() - interval '1 day', 1, 1) returning id into t2;
  insert into cbt.attempt_answers (attempt_id, question_id, question_version, selected_option, is_correct)
    select t2, q, version, (select correct_option from cbt.question_versions v where v.question_id = q and v.version = questions.version), true
    from cbt.questions where id = q;
  -- 12 other students got it wrong: it is a hard question
  for others in 1..12 loop
    declare o uuid := gen_random_uuid(); tt uuid;
    begin
      insert into auth.users (id, is_anonymous) values (o, false);
      insert into cbt.profiles (id, full_name) values (o, 'Other Student');
      insert into cbt.attempts (id, origin, assessment_id, user_id, status, started_at, submitted_at, server_received_at, score, total)
        values (gen_random_uuid(), 'online', a, o, 'final', now() - interval '1 day', now() - interval '1 day', now() - interval '1 day', 0, 1) returning id into tt;
      insert into cbt.attempt_answers (attempt_id, question_id, question_version, selected_option, is_correct)
        select tt, q, version, case when (select correct_option from cbt.question_versions v where v.question_id = q and v.version = questions.version) = 'A' then 'B' else 'A' end, false from cbt.questions where id = q;
    end;
  end loop;
end $$;
create temp table w3 as select cbt._wrapped_compute('0a390000-0000-0000-0000-000000000001', 'test-live') d;
select pg_temp.check((select (d ->> 'mistakes_fixed')::int = 1 from w3), 'a question got wrong then right counts as a mistake fixed');
select pg_temp.check((select (d -> 'toughest' ->> 'pct')::int < 50 and (d -> 'toughest' ->> 'takers')::int >= 10
                             and d -> 'toughest' ->> 'stem_html' is not null from w3), 'a hard question they got right is their toughest');
select pg_temp.check((select (d -> 'first' ->> 'ok')::boolean = false from w3), 'their first answer was the wrong one');
