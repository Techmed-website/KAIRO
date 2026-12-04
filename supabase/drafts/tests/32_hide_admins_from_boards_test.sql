-- Behaviour tests for 20261204170000_cbt_hide_admins_from_boards. Run after 31 (the founder is enrolled there).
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

select pg_temp.check(cbt._board_hidden('0a100000-0000-0000-0000-0000000000f1') and not cbt._board_hidden('0a100000-0000-0000-0000-0000000000a1')
                     and not cbt._board_hidden('0a100000-0000-0000-0000-0000000001e1'), 'only admins are hidden (not students, not editors)');
select pg_temp.check(exists (select 1 from cbt.op100_enrolments where user_id = '0a100000-0000-0000-0000-0000000000f1'), 'founder is enrolled');

-- race counter leaves the founder out
select pg_temp.check((cbt._op100_counter() ->> 'started')::int = (select count(*) from cbt.op100_enrolments) - 1, 'started count excludes the founder');
select pg_temp.check((cbt._op100_counter() ->> 'still_in')::int =
  (select count(*) from cbt.op100_enrolments where status in ('active','finished') and user_id <> '0a100000-0000-0000-0000-0000000000f1'), 'still-in count excludes the founder');
select pg_temp.check(coalesce((cbt._op100_counter() -> 'by_tier' ->> 'diamond')::int, 0) =
  (select count(*) from cbt.op100_enrolments where status in ('active','finished') and cardinality(subjects) = 4
     and user_id <> '0a100000-0000-0000-0000-0000000000f1'), 'tier counts exclude the founder');

-- tier leaderboards: a Diamond student never sees the founder, on any board
create temp table seen (k text, rows jsonb); grant all on seen to authenticated;
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000a1');
insert into seen select k, cbt.op100_leaderboard(k, 100) -> 'rows' from unnest(array['today','overall','streak']) k;
reset role;
select pg_temp.check(not exists (select 1 from seen, jsonb_array_elements(rows) r where r ->> 'name' = 'Wisdom'), 'founder is on no Operation 100 board');
select pg_temp.check(exists (select 1 from seen where k = 'overall' and jsonb_array_length(rows) > 0), 'students still see the board');
select pg_temp.check(not (cbt.op100_spotlight()::text like '%Wisdom%'), 'founder is not in the spotlight')
  from (select set_config('request.jwt.claim.sub', '0a100000-0000-0000-0000-0000000000f1', false)) x;
reset role;
