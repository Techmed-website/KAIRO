-- Operation 100: admin (founder) access.
-- An admin account joins, upgrades and re-enters free (price_type 'admin'), so the founder can take part exactly as
-- a student does without paying. op100_info tells the app the caller is an admin so it can skip the payment step.
-- No destructive statements: create or replace only.

create or replace function cbt.op100_join_free(p_subjects text[])
returns jsonb language plpgsql security definer set search_path = cbt, pg_temp as $$
declare uid uuid := auth.uid(); v_admin boolean; v_type text;
begin
  if uid is null or cbt.is_guest() then raise exception 'sign in first' using errcode = '28000'; end if;
  v_admin := cbt.is_admin();
  if not v_admin and not cbt._op100_is_ultimate(uid) then
    raise exception 'free entry is for Ultimate students' using errcode = '42501';
  end if;
  v_type := case when v_admin then 'admin' else 'ultimate' end;
  -- _op100_enrol skips the rules check for 'admin'; the app still asks admins to accept them, like students
  if exists (select 1 from cbt.op100_enrolments where user_id = uid) then
    if cardinality(p_subjects) > (select cardinality(subjects) from cbt.op100_enrolments where user_id = uid) then
      return cbt._op100_enrol(uid, p_subjects, v_type, 0, 'upgrade');
    end if;
    return cbt._op100_enrol(uid, p_subjects, v_type, 0, 'reentry');
  end if;
  return cbt._op100_enrol(uid, p_subjects, v_type, 0, 'join');
end $$;

create or replace function cbt.op100_info()
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare uid uuid := auth.uid(); c cbt.op100_config := cbt._op100_cfg(); e cbt.op100_enrolments;
begin
  select * into e from cbt.op100_enrolments where user_id = uid;
  return jsonb_build_object(
    'counter', cbt._op100_counter(), 'prices', c.prices, 'mock_dates', c.mock_dates, 'rules_version', c.rules_version,
    'me', case when e.user_id is null then null else cbt._op100_enrolment_json(e) end,
    'member', uid is not null and cbt._op100_plan_holder(uid, false),
    'ultimate', uid is not null and cbt._op100_plan_holder(uid, true),
    'admin', uid is not null and cbt.is_admin(),
    'rules_accepted', uid is not null and exists (select 1 from cbt.op100_rule_acceptances a where a.user_id = uid and a.version = c.rules_version));
end $$;
