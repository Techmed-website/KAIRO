-- Behaviour tests for 20261210150000_cbt_op100_midnight_open: an Operation 100 set opens at 00:00 Lagos on its day
-- (it used to be 06:00), and a student opening the app just after midnight is handed that day's open set. Run after 30-43.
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

-- the founder (enrolled in 31) builds a new day: it opens at that day's midnight
update cbt.op100_enrolments set status = 'active' where user_id = '0a100000-0000-0000-0000-0000000000f1';
delete from cbt.op100_days where user_id = '0a100000-0000-0000-0000-0000000000f1' and day = '2026-12-22';
select cbt._op100_build_day('0a100000-0000-0000-0000-0000000000f1', '2026-12-22');
select pg_temp.check((select a.opens_at from cbt.op100_days d join cbt.assessments a on a.id = d.assessment_id
                      where d.user_id = '0a100000-0000-0000-0000-0000000000f1' and d.day = '2026-12-22') = '2026-12-22 00:00+01',
                     'a set opens at 00:00 Lagos on its day');

-- one minute after midnight, op100_today hands over today's set, already open, with the usual 11:59 pm deadline
select set_config('cbt.op100_now', '2026-12-22 00:01+01', false);
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000f1');
select pg_temp.check((cbt.op100_today() -> 'today' ->> 'day') = '2026-12-22', 'just after midnight, today is the new day');
select pg_temp.check((cbt.op100_today() -> 'today' ->> 'opens_at')::timestamptz = '2026-12-22 00:00+01', 'the app is told it opened at midnight');
select pg_temp.check((cbt.op100_today() -> 'today' ->> 'opens_at')::timestamptz <= '2026-12-22 00:01+01', 'so it can be started at 00:01');
select pg_temp.check((cbt.op100_today() -> 'today' ->> 'deadline')::timestamptz = '2026-12-23 00:00+01', 'the deadline is still the end of the day');
reset role;
select set_config('cbt.op100_now', '', false);
