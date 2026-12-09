-- Behaviour tests for 20261209120000_cbt_class_only_quizzes. Uses suite 41's pasted quiz and users from 13.
\set ON_ERROR_STOP on
set client_min_messages = warning;
reset role;
create or replace function pg_temp.check(ok boolean, msg text) returns void language plpgsql as
$$ begin if not coalesce(ok, false) then raise exception 'FAIL: %', msg; end if; raise notice 'ok  %', msg; end $$;
create temp table cq as select id from cbt.assessments where title = 'Biology Weekly Quiz 1' and status = 'live' limit 1;
grant select on cq to authenticated;
insert into auth.users (id, email) values ('0a420000-0000-0000-0000-000000000001', 'paid@example.com'), ('0a420000-0000-0000-0000-000000000002', 'free@example.com') on conflict do nothing;
insert into cbt.profiles (id, full_name, email) values ('0a420000-0000-0000-0000-000000000001', 'Paid', 'paid@example.com'), ('0a420000-0000-0000-0000-000000000002', 'Free', 'free@example.com') on conflict do nothing;
set client_min_messages = notice;

-- Staff mark the quiz class-only.
set role authenticated; set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000ed';
select pg_temp.check((cbt.admin_set_members_only((select id from cq), true) ->> 'members_only')::boolean, 'staff mark a quiz for class students only');
select pg_temp.check((cbt.quiz_access((select id from cq)) ->> 'allowed')::boolean, 'staff can always open it');
-- A free student sees it is locked and cannot open or start it.
set request.jwt.claim.sub = '0a420000-0000-0000-0000-000000000002';
select pg_temp.check((select (a ->> 'members_only')::boolean and not (a ->> 'allowed')::boolean from cbt.quiz_access((select id from cq)) a), 'a free student is told it is for class students');
do $$ begin perform cbt.get_paper((select id from cq)); raise exception 'FAIL: paper served';
  exception when insufficient_privilege then raise notice 'ok  a free student cannot load the questions'; end $$;
do $$ begin perform cbt.start_attempt(gen_random_uuid(), (select id from cq), 'test', null); raise exception 'FAIL: attempt started';
  exception when insufficient_privilege then raise notice 'ok  a free student cannot start it'; end $$;
-- A student with an active class plan (matched by email, as the website records it) gets in automatically.
reset role;
insert into public.entitlements (customer_email, resource_id, is_active, revoked_at, expires_at)
values ('PAID@example.com', 'cohort-core', true, null, now() + interval '30 days');
set role authenticated; set request.jwt.claim.sub = '0a420000-0000-0000-0000-000000000001';
select pg_temp.check((cbt.quiz_access((select id from cq)) ->> 'allowed')::boolean, 'a class student is allowed (plan found by email)');
select pg_temp.check((select cbt.start_attempt(gen_random_uuid(), (select id from cq), 'test', null) is not null), 'a class student starts the quiz');
select pg_temp.check(jsonb_array_length(cbt.get_paper((select id from cq)) -> 'questions') = 2, 'a class student loads the questions');
-- An expired plan locks it again; an open quiz stays open to everyone.
reset role; update public.entitlements set expires_at = now() - interval '1 day' where customer_email = 'PAID@example.com';
set role authenticated;
select pg_temp.check(not (cbt.quiz_access((select id from cq)) ->> 'allowed')::boolean, 'an expired plan no longer opens it');
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000ed';
select cbt.admin_set_members_only((select id from cq), false);
set request.jwt.claim.sub = '0a420000-0000-0000-0000-000000000002';
select pg_temp.check((cbt.quiz_access((select id from cq)) ->> 'allowed')::boolean, 'switched back off, anyone can take it');
reset role;
