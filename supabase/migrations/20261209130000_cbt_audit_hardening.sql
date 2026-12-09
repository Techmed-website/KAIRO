-- Final audit hardening (9 Dec 2026). Nothing students use changes; this closes doors and keeps jobs healthy.
--
-- 1. Internal functions callable by anyone on the internet. These have no access check of their own and no app
--    calls them (checked in both repos): the founder business dashboards (get_founder_os, get_community_os),
--    any student's Wrapped numbers (_wrapped_compute / _wrapped_store), publishing a student review
--    (_voice_auto_publish) and heavy rebuilds that could be used to slow the database. Cron and the functions
--    that use them run as the owner, so they keep working.
-- 2. public.university_aliases had row security off: anyone could edit or empty it. Reading stays open.
-- 3. Server tools (the explanations workflow, Edge Functions) use service_role and were cut off at 8 s, which made
--    about half of the explanation runs fail when the database was busy. They now get 60 s. Students are unaffected
--    (anon 3 s, authenticated 8 s stay as they are).
-- 4. pg_cron keeps every job run forever (37,000 rows after a month). Keep 7 days.

do $$
declare f text;
begin
  foreach f in array array[
    'cbt._bank_count_build()', 'cbt._catalog_build()', 'cbt._community_build()',
    'cbt._op100_due(uuid, date, boolean)', 'cbt._ref_enabled()', 'cbt._voice_auto_publish(uuid)',
    'cbt._wrapped_compute(uuid, text)', 'cbt._wrapped_founder_compute(text)', 'cbt._wrapped_store(uuid, text)',
    'cbt.wrapped_tick()', 'public.get_founder_os()', 'public.get_community_os()'] loop
    if to_regprocedure(f) is not null then
      execute format('revoke execute on function %s from public, anon, authenticated', f);
    end if;
  end loop;
end $$;

do $$ begin
  if to_regclass('public.university_aliases') is not null then   -- website table (absent in the test database)
    alter table public.university_aliases enable row level security;
    drop policy if exists university_aliases_read on public.university_aliases;
    create policy university_aliases_read on public.university_aliases for select to anon, authenticated using (true);
    revoke insert, update, delete, truncate on public.university_aliases from anon, authenticated;
  end if;
end $$;

alter role service_role set statement_timeout = '60s';

select cron.unschedule('kairo-prune-cron-history') where exists (select 1 from cron.job where jobname = 'kairo-prune-cron-history');
select cron.schedule('kairo-prune-cron-history', '41 3 * * *',
  $$delete from cron.job_run_details where end_time < now() - interval '7 days'$$);

-- 5. Dates the founder may need to move without a developer. Edit them in Supabase → Table Editor → cbt →
--    founder_settings (one row). classes_push_until: last day of the every-other-day "TECHMED live classes" push
--    (was fixed at 14 Dec 2026 in code). Operation 100 dates (UTME day, mocks, end) live in cbt.op100_config.
create table if not exists cbt.founder_settings (
  id boolean primary key default true check (id),
  classes_push_until date not null default date '2026-12-14',
  updated_at timestamptz not null default now()
);
insert into cbt.founder_settings (id) values (true) on conflict do nothing;
alter table cbt.founder_settings enable row level security;

do $mig$
declare v_def text; v_old text := $x$v_today > date '2026-12-14'$x$;
  v_new text := $x$v_today > coalesce((select s.classes_push_until from cbt.founder_settings s), date '2026-12-14')$x$;
begin
  if to_regprocedure('cbt._kairo_push_plan_base(date)') is null and not exists (select 1 from pg_proc where proname = '_kairo_push_plan_base') then
    return;  -- not present (test database)
  end if;
  select pg_get_functiondef(oid) into v_def from pg_proc where proname = '_kairo_push_plan_base' and pronamespace = 'cbt'::regnamespace limit 1;
  if position('founder_settings' in v_def) > 0 then return; end if;
  if position(v_old in v_def) = 0 then raise notice '_kairo_push_plan_base: classes date not found, left as is'; return; end if;
  execute replace(v_def, v_old, v_new);
end $mig$;
