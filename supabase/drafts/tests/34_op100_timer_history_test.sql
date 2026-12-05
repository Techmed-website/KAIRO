-- Behaviour tests for 20261205230000_cbt_op100_timer_and_history: new daily sets carry a 60-minute clock,
-- mock days keep the JAMB clock, and op100_my_days returns only the caller's days, newest first. Run after 30-33.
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

-- the founder (enrolled in 31) gets a fresh day built with the new function
select set_config('cbt.op100_now', '2026-12-20 09:00+01', false);
update cbt.op100_enrolments set status = 'active' where user_id = '0a100000-0000-0000-0000-0000000000f1';
delete from cbt.op100_days where user_id = '0a100000-0000-0000-0000-0000000000f1' and day = '2026-12-20';
select cbt._op100_build_day('0a100000-0000-0000-0000-0000000000f1', '2026-12-20');
select pg_temp.check((select a.time_limit_sec from cbt.op100_days d join cbt.assessments a on a.id = d.assessment_id
                      where d.user_id = '0a100000-0000-0000-0000-0000000000f1' and d.day = '2026-12-20') = 3600,
                     'a daily set is timed at 60 minutes');
select pg_temp.check(not exists (select 1 from cbt.op100_days d join cbt.assessments a on a.id = d.assessment_id
                                 where d.is_mock and a.time_limit_sec = 3600 and d.total > 100),
                     'mock days keep the JAMB clock');

select pg_temp.as_user('0a100000-0000-0000-0000-0000000000f1');
select pg_temp.check(jsonb_array_length(cbt.op100_my_days()) >= 1, 'history lists the caller''s days');
select pg_temp.check((cbt.op100_my_days() -> 0 ->> 'day') = '2026-12-20', 'newest day first');
select pg_temp.check(not exists (select 1 from jsonb_array_elements(cbt.op100_my_days()) x where (x ->> 'day')::date > '2026-12-20'),
                     'no future days');
reset role;
