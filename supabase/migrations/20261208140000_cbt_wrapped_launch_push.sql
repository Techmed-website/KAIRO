-- On the morning a Wrapped / Season Recap goes live, the 06:00 "Morning Charge" push to everyone announces it instead.
-- The original planner is kept as cbt._kairo_push_plan_base and used for every other slot and day.
-- (A later migration that redefines cbt.kairo_push_plan must keep this wrapper, or redefine _kairo_push_plan_base.)
do $$ begin
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 where n.nspname = 'cbt' and p.proname = '_kairo_push_plan_base') then
    alter function cbt.kairo_push_plan(text, timestamptz) rename to _kairo_push_plan_base;
  end if;
end $$;

create or replace function cbt.kairo_push_plan(p_slot text, p_now timestamptz default now()) returns jsonb
language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare s cbt.recap_seasons; v_today date := (p_now at time zone 'Africa/Lagos')::date; v_key text;
begin
  if p_slot = 'morning' then
    select * into s from cbt.recap_seasons
    where enabled and (live_from at time zone 'Africa/Lagos')::date = v_today and p_now >= live_from - interval '2 hours'
    order by live_from limit 1;
    if s.key is not null then
      v_key := 'kairo:morning:' || v_today;
      if exists (select 1 from cbt.push_log where key = v_key) then return null; end if;
      return jsonb_build_object('key', v_key, 'topic', 'kairo-morning', 'audience', 'all',
        'title', case when s.kind = 'season' then '🎓 Your UTME Season Recap is here' else '🎁 Your ' || s.title || ' is here' end,
        'body', case when s.kind = 'season' then 'Your whole UTME season in one story: your numbers, your growth, your type. Open it, then share it.'
                     else 'Your questions, your streak, your topics and your 2026 type, in one story. Open it and share it on your Status.' end,
        'url', 'https://kairo.techmedng.com/wrapped');
    end if;
  end if;
  return cbt._kairo_push_plan_base(p_slot, p_now);
end $$;
-- same access as the original: the push function (service role) only
revoke all on function cbt.kairo_push_plan(text, timestamptz) from public, anon, authenticated;
grant execute on function cbt.kairo_push_plan(text, timestamptz) to service_role;
revoke all on function cbt._kairo_push_plan_base(text, timestamptz) from public, anon, authenticated;
