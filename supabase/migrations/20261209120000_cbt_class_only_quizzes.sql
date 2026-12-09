-- Quizzes for TECHMED paid-class students only (9 Dec 2026)
--
-- A staff quiz can be marked "paid class students only". Everyone still sees it on KAIRO, but only students with
-- an active TECHMED class plan can open or start it: the same check Operation 100 uses for member prices
-- (`cbt._op100_plan_holder`: an active `cohort-*` entitlement in public.entitlements, matched by account or
-- email). Paying on techmedng.com creates that entitlement, so access opens by itself with no code or PIN.
-- Staff always pass. Others see a locked screen with a link to the pricing page.

alter table cbt.assessments add column if not exists members_only boolean not null default false;

create or replace function cbt._class_member(p_user uuid) returns boolean
language sql stable security definer set search_path = cbt, pg_temp as $$
  select p_user is not null and (
    exists (select 1 from cbt.profiles p where p.id = p_user and p.role::text in ('admin', 'editor'))
    or cbt._op100_plan_holder(p_user, false))
$$;
revoke execute on function cbt._class_member(uuid) from public, anon, authenticated;

-- Raised when a non-member tries to open or start a class-only quiz. The app shows the enrol screen on 'members_only'.
create or replace function cbt._members_gate(p_assessment uuid, p_user uuid) returns void
language plpgsql stable security definer set search_path = cbt, pg_temp as $$
begin
  if exists (select 1 from cbt.assessments a where a.id = p_assessment and a.members_only)
     and not cbt._class_member(p_user) then
    raise exception 'members_only' using errcode = '42501',
      hint = 'This quiz is for TECHMED class students. Enrol at techmedng.com/pricing to take it.';
  end if;
end $$;
revoke execute on function cbt._members_gate(uuid, uuid) from public, anon, authenticated;

-- Every way into a quiz creates an attempt, so the attempt itself is the gate.
create or replace function cbt._attempts_members_gate() returns trigger
language plpgsql security definer set search_path = cbt, pg_temp as $$
begin
  perform cbt._members_gate(new.assessment_id, new.user_id);
  return new;
end $$;
drop trigger if exists attempts_members_gate on cbt.attempts;
create trigger attempts_members_gate before insert on cbt.attempts
  for each row execute function cbt._attempts_members_gate();

-- The paper itself: patch the live get_paper in place (it has drifted from its repo copy) to check first.
do $mig$
declare v_def text := pg_get_functiondef('cbt.get_paper(uuid)'::regprocedure);
  v_mark text := E'\nbegin\n';
  v_gate text := E'\nbegin\n  perform cbt._members_gate(p_assessment, auth.uid());\n';
begin
  if position('_members_gate' in v_def) > 0 then return; end if;
  if (length(v_def) - length(replace(v_def, v_mark, ''))) / length(v_mark) <> 1 then
    raise exception 'get_paper: expected exactly one "begin" line';
  end if;
  execute replace(v_def, v_mark, v_gate);
end $mig$;

-- What the quiz screens need: is it class-only, and may this person take it?
create or replace function cbt.quiz_access(p_id uuid) returns jsonb
language sql stable security definer set search_path = cbt, pg_temp as $$
  select jsonb_build_object(
    'members_only', coalesce(a.members_only, false),
    'signed_in', auth.uid() is not null and not coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false),
    'allowed', not coalesce(a.members_only, false) or cbt._class_member(auth.uid()))
  from cbt.assessments a where a.id = p_id and not a.personal
$$;
grant execute on function cbt.quiz_access(uuid) to anon, authenticated;

-- Staff switch, set from the quiz form after saving.
create or replace function cbt.admin_set_members_only(p_id uuid, p_on boolean) returns jsonb
language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
declare uid uuid := cbt._require_staff();
begin
  update cbt.assessments set members_only = coalesce(p_on, false) where id = p_id and not personal;
  if not found then raise exception 'unknown quiz' using errcode = 'P0002'; end if;
  perform cbt._audit('quiz_members_only', 'assessment', p_id::text, jsonb_build_object('on', coalesce(p_on, false)));
  return jsonb_build_object('id', p_id, 'members_only', coalesce(p_on, false));
end $$;
revoke execute on function cbt.admin_set_members_only(uuid, boolean) from public, anon;
grant execute on function cbt.admin_set_members_only(uuid, boolean) to authenticated, service_role;
