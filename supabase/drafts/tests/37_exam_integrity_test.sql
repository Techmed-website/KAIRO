-- Behaviour tests for 20261208110000_cbt_exam_integrity. Run after 30-36.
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
update cbt.integrity_config set min_answer_ms = 1500, mock_min_sec_per_answer = 5 where id;  -- 21 switched them off

select pg_temp.check((cbt.integrity_settings() ->> 'max_leaves')::int = 3 and (cbt.integrity_settings() ->> 'focus_guard')::boolean,
                     'the app can read the guard settings');

-- an open paper of Paul (36)
create temp table ta as
select t.id, t.user_id from cbt.attempts t where t.user_id = '0a360000-0000-0000-0000-000000000002' limit 1;
grant all on ta to authenticated;
update cbt.attempts set status = 'in_progress' where id = (select id from ta);
select pg_temp.as_user('0a360000-0000-0000-0000-000000000002');
select pg_temp.check(cbt.log_focus_loss((select id from ta)) = 1, 'first departure is counted');
select pg_temp.check(cbt.log_focus_loss((select id from ta)) = 2, 'second departure is counted');
select pg_temp.check(cbt.log_focus_loss((select id from ta), true) = 3, 'third departure submits');
select pg_temp.check((select auto_submitted from cbt.attempt_focus where attempt_id = (select id from ta)), 'auto-submit is recorded');
reset role;
-- someone else cannot add to it
select pg_temp.as_user('0a360000-0000-0000-0000-000000000001');
select pg_temp.check(cbt.log_focus_loss((select id from ta)) = 0, 'another student cannot log on my paper');
select pg_temp.check(not exists (select 1 from cbt.attempt_focus where attempt_id = (select id from ta)), 'and cannot read it');
reset role;
-- a submitted paper cannot be changed
update cbt.attempts set status = 'final' where id = (select id from ta);
select pg_temp.as_user('0a360000-0000-0000-0000-000000000002');
select pg_temp.check(cbt.log_focus_loss((select id from ta)) = 0, 'nothing is logged after submit');
reset role;

-- points: answers tapped in under 1.5 s earn nothing; rejected attempts earn nothing
update cbt.attempt_answers set time_ms = 20000 where attempt_id in (select id from cbt.attempts where user_id = '0a360000-0000-0000-0000-000000000003');
create temp table xp_before as select coalesce(sum(xp), 0) s from cbt._xp_events('0a360000-0000-0000-0000-000000000003') where kind = 'answers';
update cbt.attempt_answers set time_ms = 300 where attempt_id in (select id from cbt.attempts where user_id = '0a360000-0000-0000-0000-000000000003');
select pg_temp.check((select coalesce(sum(xp), 0) from cbt._xp_events('0a360000-0000-0000-0000-000000000003') where kind = 'answers') = 0
                     and (select s from xp_before) > 0, 'answers tapped through in under 1.5 s earn no points');
update cbt.attempt_answers set time_ms = 20000 where attempt_id in (select id from cbt.attempts where user_id = '0a360000-0000-0000-0000-000000000003');
update cbt.attempts set reject_reason = 'test' where user_id = '0a360000-0000-0000-0000-000000000003';
select pg_temp.check(not exists (select 1 from cbt._xp_events('0a360000-0000-0000-0000-000000000003') where kind in ('answers','day')),
                     'a rejected attempt earns no points');
update cbt.attempts set reject_reason = null where user_id = '0a360000-0000-0000-0000-000000000003';
