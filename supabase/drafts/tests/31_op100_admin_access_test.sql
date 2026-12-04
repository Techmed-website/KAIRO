-- Behaviour tests for 20261204150000_cbt_op100_admin_access: the founder (admin) joins Operation 100 free and the
-- app is told so; editors and ordinary students still cannot. Run after 30 (reuses its fixtures).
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
select set_config('cbt.op100_now', '2026-12-05 09:00+01', false);
insert into auth.users (id, email, is_anonymous, raw_user_meta_data) values
  ('0a100000-0000-0000-0000-0000000001e1', 'editor@example.com', false, '{"full_name":"Ed Itor"}')
on conflict do nothing;
insert into cbt.profiles (id, full_name, email, role) values ('0a100000-0000-0000-0000-0000000001e1', 'Ed Itor', 'editor@example.com', 'editor')
on conflict (id) do update set role = 'editor';
set client_min_messages = notice;

-- founder: info says admin, joins free with price_type admin, can upgrade free
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000f1');
select pg_temp.check((cbt.op100_info() ->> 'admin')::boolean, 'info flags the admin');
select pg_temp.check(cbt.op100_info() -> 'me' is null or cbt.op100_info() -> 'me' = 'null'::jsonb, 'founder not enrolled yet');
select cbt.op100_accept_rules('["daily","misses","catchup","removal","speed","excuses","outages","late","removal_means","reentry","classes"]');
select pg_temp.check((cbt.op100_join_free(array['ENG','PHY']) ->> 'price_type') = 'admin', 'admin joins free (price_type admin)');
select pg_temp.check((cbt.op100_join_free(array['ENG','PHY','CHM','BIO']) ->> 'tier') = 'diamond', 'admin upgrades free');
select pg_temp.check((cbt.op100_today() ->> 'enrolled')::boolean, 'admin gets daily sets like a student');

-- editor and ordinary student: no admin flag, no free entry
select pg_temp.as_user('0a100000-0000-0000-0000-0000000001e1');
select pg_temp.check(not (cbt.op100_info() ->> 'admin')::boolean, 'editors are not admins');
do $$ begin perform cbt.op100_join_free(array['ENG']); raise exception 'FAIL: editor joined free';
exception when insufficient_privilege then raise notice 'ok  editors still pay'; end $$;
select pg_temp.as_user('0a100000-0000-0000-0000-0000000000a1');
select pg_temp.check(not (cbt.op100_info() ->> 'admin')::boolean, 'students are not admins');
reset role;
select pg_temp.check((select amount_paid from cbt.op100_enrolments where user_id = '0a100000-0000-0000-0000-0000000000f1') = 0, 'admin paid nothing');
