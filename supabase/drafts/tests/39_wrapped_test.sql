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
