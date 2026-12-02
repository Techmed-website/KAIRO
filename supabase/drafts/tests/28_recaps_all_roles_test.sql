-- Behaviour tests for 20261202090000_cbt_recaps_for_all_roles. Run after 27.
\set ON_ERROR_STOP on
reset role; reset request.jwt.claim.sub; reset request.jwt.claim.is_anonymous;
create or replace function pg_temp.check(ok boolean, msg text) returns void language plpgsql as
$$ begin if not coalesce(ok, false) then raise exception 'FAIL: %', msg; end if; raise notice 'ok  %', msg; end $$;
insert into auth.users (id, email, is_anonymous) values
  ('fe280000-0000-0000-0000-0000000000a1', 'admin.rc@example.org', false),
  ('fe280000-0000-0000-0000-0000000000a2', 'tutor.rc@example.org', false),
  ('fe280000-0000-0000-0000-0000000000a3', null, true),
  ('fe280000-0000-0000-0000-0000000000a4', 'idle.rc@example.org', false);
insert into cbt.profiles (id, full_name, role) values
  ('fe280000-0000-0000-0000-0000000000a1', 'Admin Practiser', 'admin'),
  ('fe280000-0000-0000-0000-0000000000a2', 'Tutor Practiser', 'tutor'),
  ('fe280000-0000-0000-0000-0000000000a3', '', 'student'),
  ('fe280000-0000-0000-0000-0000000000a4', 'Never Started', 'student');
insert into cbt.assessments (id, type, title, status, personal) values ('fe280000-0000-0000-0000-00000000aaaa', 'practice', 'RC practice', 'live', false);
insert into cbt.attempts (id, user_id, assessment_id, status, origin, started_at) values
  ('fe280000-0000-0000-0000-0000000000b1', 'fe280000-0000-0000-0000-0000000000a1', 'fe280000-0000-0000-0000-00000000aaaa', 'final', 'online', now() - interval '2 days'),
  ('fe280000-0000-0000-0000-0000000000b2', 'fe280000-0000-0000-0000-0000000000a2', 'fe280000-0000-0000-0000-00000000aaaa', 'final', 'online', now() - interval '2 days'),
  ('fe280000-0000-0000-0000-0000000000b3', 'fe280000-0000-0000-0000-0000000000a3', 'fe280000-0000-0000-0000-00000000aaaa', 'final', 'online', now() - interval '2 days');
select cbt.build_recaps('month', date '2000-01-01', current_date);
select pg_temp.check(exists (select 1 from cbt.recaps where user_id = 'fe280000-0000-0000-0000-0000000000a1' and period_start = date '2000-01-01'), 'an admin who practised gets a recap');
select pg_temp.check(exists (select 1 from cbt.recaps where user_id = 'fe280000-0000-0000-0000-0000000000a2' and period_start = date '2000-01-01'), 'a tutor who practised gets a recap');
select pg_temp.check(not exists (select 1 from cbt.recaps where user_id = 'fe280000-0000-0000-0000-0000000000a3'), 'guests still get no recap');
select pg_temp.check(not exists (select 1 from cbt.recaps where user_id = 'fe280000-0000-0000-0000-0000000000a4'), 'accounts that never started a session get no recap');
