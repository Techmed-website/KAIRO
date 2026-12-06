-- Batch 2 (6 Dec 2026, founder's request): protect the daily habit.
--   1. Streak freezes: earned every 7 days in a row (hold 2 at most). A missed day is covered automatically at
--      00:05 Lagos if the student has a freeze. Every student active in the last 14 days gets 1 freeze to start.
--   2. Streak repair: a student who missed yesterday after a streak of 2+ days can get it back today only, by
--      finishing 2 sessions (quizzes or practice) before midnight. Once a week at most.
--   3. Rewards: freezes, plus new badges for 60 and 100 days (25 XP each, like every badge).
--   4. Reminders that are hard to ignore (each respects the student's "reminders" push setting):
--        07:30 rescue   (a freeze saved you / your streak broke: repair it today)
--        12:30 midday   (streak waiting)          19:30 evening (unchanged)
--        21:00 late     (3 hours left)            22:45 last call (75 minutes left)
--      Operation 100: 20:00, 22:00 and 22:50 to anyone whose set for today is not done.
--      Streak reminders share one web_push_topic, so each replaces the last on the phone instead of piling up.

-- ───────────────────────── Tables ─────────────────────────
create table if not exists cbt.streak_wallet (
  user_id     uuid primary key references auth.users(id) on delete cascade,
  freezes     int not null default 0 check (freezes between 0 and 2),
  earned      int not null default 0,
  used        int not null default 0,
  repairs     int not null default 0,
  last_repair date,
  updated_at  timestamptz not null default now()
);
create table if not exists cbt.streak_saves (
  user_id    uuid not null references auth.users(id) on delete cascade,
  day        date not null,
  kind       text not null check (kind in ('freeze', 'repair')),
  created_at timestamptz not null default now(),
  primary key (user_id, day)
);
create table if not exists cbt.streak_freeze_awards (
  user_id    uuid not null references auth.users(id) on delete cascade,
  run_start  date not null,
  milestone  int not null,
  awarded_at timestamptz not null default now(),
  primary key (user_id, run_start, milestone)
);
alter table cbt.streak_wallet enable row level security;
alter table cbt.streak_saves enable row level security;
alter table cbt.streak_freeze_awards enable row level security;
-- No policies: read and written only through the security definer functions below.

-- ───────────────────────── Streak days ─────────────────────────
-- Every day that counts for the streak: days with a finished attempt, plus days covered by a freeze or a repair.
create or replace function cbt._streak_days(p_uid uuid)
returns table (d date, saved text) language sql stable security definer set search_path = cbt, pg_temp as $$
  select x.d, max(x.saved) from (
    select cbt._attempt_day(t) as d, null::text as saved from cbt.attempts t
    where t.user_id = p_uid and t.status = 'final' and t.server_received_at is not null
    union all
    select s.day, s.kind from cbt.streak_saves s where s.user_id = p_uid
  ) x group by x.d $$;
revoke execute on function cbt._streak_days(uuid) from public, anon, authenticated;

-- Length of the run of streak days ending exactly on p_day (0 when p_day itself does not count).
create or replace function cbt._streak_len_at(p_uid uuid, p_day date)
returns int language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare n int := 0; x date := p_day; s date[];
begin
  select array_agg(d) into s from cbt._streak_days(p_uid) where d <= p_day and d > p_day - 500;
  if s is null then return 0; end if;
  while x = any(s) loop n := n + 1; x := x - 1; end loop;
  return n;
end $$;
revoke execute on function cbt._streak_len_at(uuid, date) from public, anon, authenticated;

-- Same shape as before (current, best, today, days, week) plus freezes and the saved days of the last week.
create or replace function cbt._streak(p_uid uuid, p_now timestamptz default now())
returns jsonb language sql stable security definer set search_path = cbt, pg_temp as $$
  with days as (
    select d, saved from cbt._streak_days(p_uid)
  ), runs as (
    select d, d - (row_number() over (order by d))::int grp from days
  ), islands as (
    select min(d) s, max(d) e, count(*)::int n from runs group by grp
  ), today as (select (p_now at time zone 'Africa/Lagos')::date v)
  select jsonb_build_object(
    'current', coalesce((select n from islands, today where e >= today.v - 1 order by e desc limit 1), 0),
    'best', coalesce((select max(n) from islands), 0),
    'today', exists (select 1 from days, today where d = today.v and saved is null),
    'days', coalesce((select count(*) from days where saved is null), 0),
    'week', (select coalesce(jsonb_agg(exists (select 1 from days where d = g::date) order by g), '[]'::jsonb)
             from today, generate_series(today.v - 6, today.v, interval '1 day') g),
    'freezes', coalesce((select w.freezes from cbt.streak_wallet w where w.user_id = p_uid), 0),
    'saved', (select coalesce(jsonb_agg(jsonb_build_object('day', d, 'kind', saved) order by d), '[]'::jsonb)
              from days, today where saved is not null and d >= today.v - 6)) $$;
revoke execute on function cbt._streak(uuid, timestamptz) from public, anon, authenticated;

-- ───────────────────────── Freezes ─────────────────────────
-- One freeze for every 7 days of the current run (7, 14, 21, ...), never more than 2 held. Returns freezes added.
create or replace function cbt._award_freezes(p_uid uuid, p_now timestamptz default now())
returns int language plpgsql security definer set search_path = cbt, pg_temp as $$
declare v_today date := (p_now at time zone 'Africa/Lagos')::date; v_end date; n int; v_start date; m int; k int := 0;
begin
  v_end := case when exists (select 1 from cbt._streak_days(p_uid) where d = v_today) then v_today else v_today - 1 end;
  n := cbt._streak_len_at(p_uid, v_end);
  if n < 7 then return 0; end if;
  v_start := v_end - n + 1;
  insert into cbt.streak_wallet (user_id) values (p_uid) on conflict do nothing;
  for m in select g from generate_series(7, n, 7) g loop
    insert into cbt.streak_freeze_awards (user_id, run_start, milestone) values (p_uid, v_start, m) on conflict do nothing;
    if found then
      update cbt.streak_wallet set freezes = freezes + 1, earned = earned + 1, updated_at = now()
      where user_id = p_uid and freezes < 2;
      if found then k := k + 1; end if;
    end if;
  end loop;
  return k;
end $$;
revoke execute on function cbt._award_freezes(uuid, timestamptz) from public, anon, authenticated;

-- 00:05 Lagos: a freeze covers yesterday for anyone who missed it after a streak; freezes are awarded for the day.
create or replace function cbt.streak_nightly(p_now timestamptz default now())
returns jsonb language plpgsql security definer set search_path = cbt, pg_temp as $$
declare v_y date := (p_now at time zone 'Africa/Lagos')::date - 1; r record; frozen int := 0; awarded int := 0;
begin
  for r in select distinct t.user_id from cbt.attempts t
           where t.status = 'final' and t.server_received_at > p_now - interval '60 days' and t.user_id is not null loop
    if exists (select 1 from cbt._streak_days(r.user_id) where d = v_y) then
      awarded := awarded + cbt._award_freezes(r.user_id, p_now);
    elsif cbt._streak_len_at(r.user_id, v_y - 1) >= 1 then
      update cbt.streak_wallet set freezes = freezes - 1, used = used + 1, updated_at = now()
      where user_id = r.user_id and freezes > 0;
      if found then
        insert into cbt.streak_saves (user_id, day, kind) values (r.user_id, v_y, 'freeze') on conflict do nothing;
        frozen := frozen + 1;
      end if;
    end if;
  end loop;
  insert into cbt.audit_log (action, entity, entity_id, diff)
  values ('streak_nightly', 'streaks', v_y::text, jsonb_build_object('frozen', frozen, 'freezes_awarded', awarded));
  return jsonb_build_object('day', v_y, 'frozen', frozen, 'freezes_awarded', awarded);
end $$;
revoke execute on function cbt.streak_nightly(timestamptz) from public, anon, authenticated;

-- Repair state for today: yesterday missed after 2+ days, not repaired in the last 7 days. Repairs once 2 sessions
-- are finished today. Returns {available, done, need, previous, repaired}.
create or replace function cbt._streak_repair(p_uid uuid, p_now timestamptz default now())
returns jsonb language plpgsql security definer set search_path = cbt, pg_temp as $$
declare v_today date := (p_now at time zone 'Africa/Lagos')::date; v_prev int; v_n int; w cbt.streak_wallet; v_ok boolean;
begin
  if exists (select 1 from cbt.streak_saves where user_id = p_uid and day = v_today - 1 and kind = 'repair') then
    return jsonb_build_object('available', false, 'repaired', true, 'need', 2, 'done', 2,
                              'previous', cbt._streak_len_at(p_uid, v_today - 2));
  end if;
  if exists (select 1 from cbt._streak_days(p_uid) where d = v_today - 1) then
    return jsonb_build_object('available', false, 'repaired', false);
  end if;
  v_prev := cbt._streak_len_at(p_uid, v_today - 2);
  select * into w from cbt.streak_wallet where user_id = p_uid;
  v_ok := v_prev >= 2 and (w.last_repair is null or w.last_repair < v_today - 6);
  if not v_ok then return jsonb_build_object('available', false, 'repaired', false, 'previous', v_prev); end if;
  select count(*) into v_n from cbt.attempts t
  where t.user_id = p_uid and t.status = 'final' and t.server_received_at is not null and cbt._attempt_day(t) = v_today;
  if v_n >= 2 then
    insert into cbt.streak_saves (user_id, day, kind) values (p_uid, v_today - 1, 'repair') on conflict do nothing;
    insert into cbt.streak_wallet (user_id, repairs, last_repair) values (p_uid, 1, v_today)
    on conflict (user_id) do update set repairs = cbt.streak_wallet.repairs + 1, last_repair = v_today, updated_at = now();
    return jsonb_build_object('available', false, 'repaired', true, 'need', 2, 'done', 2, 'previous', v_prev, 'just_now', true);
  end if;
  return jsonb_build_object('available', true, 'repaired', false, 'need', 2, 'done', v_n, 'previous', v_prev);
end $$;
revoke execute on function cbt._streak_repair(uuid, timestamptz) from public, anon, authenticated;

-- ───────────────────────── Badges: 60 and 100 days ─────────────────────────
insert into cbt.badges (code, title, description, icon, goal, sort, category) values
  ('streak_60',  'Iron habit',   'Practise 60 days in a row.',  '🛡️', 60,  41, 'consistency'),
  ('streak_100', 'Centurion',    'Practise 100 days in a row.', '👑', 100, 42, 'consistency')
on conflict (code) do update set title = excluded.title, description = excluded.description, icon = excluded.icon,
  goal = excluded.goal, sort = excluded.sort, category = excluded.category;

create or replace function cbt.award_badges(p_uid uuid)
returns text[] language plpgsql security definer set search_path = cbt, pg_temp as $$
declare s jsonb; f jsonb; v_daily int; v_week int; v_new text[];
begin
  if p_uid is null then return '{}'; end if;
  s := cbt._streak(p_uid);
  f := cbt._badge_facts(p_uid);
  v_week := cbt._best_week_rank(p_uid);
  select count(distinct t.assessment_id) into v_daily from cbt.attempts t join cbt.assessments a on a.id = t.assessment_id
   where t.user_id = p_uid and t.status = 'final' and a.type = 'daily_quiz';

  with earned(code) as (
    select 'first_quiz' where (s ->> 'days')::int >= 1
    union all select 'streak_3'  where (s ->> 'best')::int >= 3
    union all select 'streak_7'  where (s ->> 'best')::int >= 7
    union all select 'streak_14' where (s ->> 'best')::int >= 14
    union all select 'streak_30' where (s ->> 'best')::int >= 30
    union all select 'streak_60' where (s ->> 'best')::int >= 60
    union all select 'streak_100' where (s ->> 'best')::int >= 100
    union all select 'daily_7'  where v_daily >= 7
    union all select 'daily_30' where v_daily >= 30
    union all select 'questions_100'  where (f ->> 'answered')::int >= 100
    union all select 'questions_500'  where (f ->> 'answered')::int >= 500
    union all select 'questions_1000' where (f ->> 'answered')::int >= 1000
    union all select 'questions_5000' where (f ->> 'answered')::int >= 5000
    union all select 'accuracy_80' where (f ->> 'answered')::int >= 200 and (f ->> 'correct')::int >= 0.8 * (f ->> 'answered')::int
    union all select 'accuracy_90' where (f ->> 'answered')::int >= 300 and (f ->> 'correct')::int >= 0.9 * (f ->> 'answered')::int
    union all select 'perfect' where exists (select 1 from cbt.attempts t where t.user_id = p_uid and t.status = 'final'
                                             and t.total >= 10 and t.score = t.total)
    union all select 'rising' where coalesce((f ->> 'rising')::boolean, false)
    union all select 'mock_done' where (f ->> 'mocks')::int >= 1
    union all select 'mocks_5'  where (f ->> 'mocks')::int >= 5
    union all select 'mocks_10' where (f ->> 'mocks')::int >= 10
    union all select 'mocks_25' where (f ->> 'mocks')::int >= 25
    union all select 'top_10' where exists (
      select 1 from cbt.attempts mine
      where mine.user_id = p_uid and mine.counts_for_rank and mine.status = 'final'
        and (select count(*) from cbt.attempts o where o.assessment_id = mine.assessment_id and o.counts_for_rank
               and o.status = 'final' and (o.score > mine.score or (o.score = mine.score and o.duration_sec < mine.duration_sec))) < 10)
    union all select 'weekly_top10' where v_week <= 10
    union all select 'weekly_champion' where v_week = 1
    union all select 'all_subjects' where (f ->> 'subjects')::int >= 5
    union all select 'topics_25' where (f ->> 'topics')::int >= 25
    union all select 'topic_master' where exists (select 1 from cbt.topic_stats ts where ts.user_id = p_uid
                                                  and ts.attempted >= 20 and ts.correct >= 0.8 * ts.attempted)
  ), ins as (
    insert into cbt.user_badges (user_id, badge_code) select p_uid, code from earned
    on conflict do nothing returning badge_code
  ) select coalesce(array_agg(badge_code), '{}') into v_new from ins;
  return v_new;
end $$;

-- ───────────────────────── my_progress: repair, freezes ─────────────────────────
create or replace function cbt.my_progress()
returns jsonb language plpgsql security definer set search_path = cbt, pg_temp as $$
declare uid uuid := auth.uid(); v_new text[]; s jsonb; f jsonb; v_daily int; v_repair jsonb; v_earned int;
begin
  if uid is null then return null; end if;
  v_repair := cbt._streak_repair(uid);          -- may repair yesterday (2 sessions finished today)
  v_earned := cbt._award_freezes(uid);
  v_new := cbt.award_badges(uid);
  s := cbt._streak(uid) || jsonb_build_object('repair', v_repair);
  f := cbt._badge_facts(uid);
  select count(distinct t.assessment_id) into v_daily from cbt.attempts t join cbt.assessments a on a.id = t.assessment_id
   where t.user_id = uid and t.status = 'final' and a.type = 'daily_quiz';
  return jsonb_build_object(
    'streak', s,
    'freeze_earned', v_earned,
    'questions', (f ->> 'answered')::int,
    'correct', (f ->> 'correct')::int,
    'daily_quizzes', v_daily,
    'quizzes', (select count(*) from cbt.attempts t where t.user_id = uid and t.status = 'final'),
    'xp', cbt._xp_summary(uid),
    'new', to_jsonb(v_new),
    'badges', (select jsonb_agg(jsonb_build_object(
        'code', b.code, 'title', b.title, 'description', b.description, 'icon', b.icon, 'goal', b.goal, 'category', b.category,
        'earned_at', ub.earned_at,
        'progress', case b.code
          when 'first_quiz' then least((s ->> 'days')::int, 1)
          when 'streak_3' then least((s ->> 'best')::int, 3) when 'streak_7' then least((s ->> 'best')::int, 7)
          when 'streak_14' then least((s ->> 'best')::int, 14) when 'streak_30' then least((s ->> 'best')::int, 30)
          when 'streak_60' then least((s ->> 'best')::int, 60) when 'streak_100' then least((s ->> 'best')::int, 100)
          when 'daily_7' then least(v_daily, 7) when 'daily_30' then least(v_daily, 30)
          when 'questions_100' then least((f ->> 'answered')::int, 100) when 'questions_500' then least((f ->> 'answered')::int, 500)
          when 'questions_1000' then least((f ->> 'answered')::int, 1000) when 'questions_5000' then least((f ->> 'answered')::int, 5000)
          when 'mocks_5' then least((f ->> 'mocks')::int, 5) when 'mocks_10' then least((f ->> 'mocks')::int, 10)
          when 'mocks_25' then least((f ->> 'mocks')::int, 25)
          when 'all_subjects' then least((f ->> 'subjects')::int, 5) when 'topics_25' then least((f ->> 'topics')::int, 25) end)
        order by b.sort)
      from cbt.badges b left join cbt.user_badges ub on ub.badge_code = b.code and ub.user_id = uid));
end $$;

-- ───────────────────────── Reminders ─────────────────────────
-- Students with a live streak (1+ days) who have not practised today, with their streak and freezes.
create or replace function cbt._streak_at_risk(p_now timestamptz default now())
returns table (uid uuid, n int, freezes int) language sql stable security definer set search_path = cbt, pg_temp as $$
  select b.u, (b.s ->> 'current')::int, (b.s ->> 'freezes')::int from (
    select a.u, cbt._streak(a.u, p_now) s from (
      select distinct t.user_id u from cbt.attempts t
      where t.status = 'final' and t.server_received_at > p_now - interval '45 days' and t.user_id is not null) a) b
  where (b.s ->> 'current')::int >= 1 and not (b.s ->> 'today')::boolean $$;
revoke execute on function cbt._streak_at_risk(timestamptz) from public, anon, authenticated;

create or replace function cbt.kairo_push_plan(p_slot text, p_now timestamptz default now())
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare
  v_today date := (p_now at time zone 'Africa/Lagos')::date;
  v_day int := v_today - date '2026-11-10';
  v_key text := 'kairo:' || p_slot || ':' || v_today;
  v_quote text; q cbt.assessments; v_label text; v_ids uuid[]; v_groups jsonb; v_streakers uuid[];
  c cbt.op100_config; v_mins int; v_no int;
begin
  if exists (select 1 from cbt.push_log where key = v_key) then return null; end if;
  select * into q from cbt.assessments
  where type = 'daily_quiz' and status = 'live' and (opens_at at time zone 'Africa/Lagos')::date = v_today limit 1;
  v_label := coalesce(regexp_replace(q.title, '^.*—\s*Day \d+:\s*', ''), 'today''s quiz');

  if p_slot = 'morning' then
    select text into v_quote from cbt.daily_quotes where active order by id
      offset (v_day % greatest((select count(*) from cbt.daily_quotes where active), 1)) limit 1;
    return jsonb_build_object('key', v_key, 'topic', 'kairo-morning', 'audience', 'all',
      'title', '☀️ Morning Charge · Day ' || v_day,
      'body', '“' || v_quote || '” ' || case when q.id is not null then 'Today: ' || v_label || '. 10 questions, 5 minutes.' else 'Practise a topic on KAIRO today.' end,
      'url', case when q.id is not null then 'https://kairo.techmedng.com/q/' || q.id else 'https://kairo.techmedng.com/practice' end);

  elsif p_slot = 'evening' then
    select array_agg(distinct t.user_id) into v_ids from cbt.attempts t
    where t.started_at > p_now - interval '30 days'
      and not exists (select 1 from cbt.attempts x where x.user_id = t.user_id
                      and (x.started_at at time zone 'Africa/Lagos')::date = v_today);
    if v_ids is null then return null; end if;
    select coalesce(jsonb_agg(jsonb_build_object('user_ids', g.ids,
             'title', '🔥 Keep your ' || g.n || '-day streak',
             'body', case when q.id is not null then v_label || ' is still open. One quiz before midnight keeps your streak alive.'
                          else 'One short practice before midnight keeps your streak alive.' end)), '[]'::jsonb)
      into v_groups
      from (select s.n, jsonb_agg(s.uid) ids from (
              select uid, (cbt._streak(uid, p_now) ->> 'current')::int n from unnest(v_ids) uid) s
            where s.n >= 2 group by s.n) g;
    select coalesce(array_agg(uid), '{}') into v_streakers from unnest(v_ids) uid
     where (cbt._streak(uid, p_now) ->> 'current')::int >= 2;
    v_ids := array(select uid from unnest(v_ids) uid where uid <> all (v_streakers));
    return jsonb_build_object('key', v_key, 'topic', 'kairo-evening', 'audience', 'users', 'user_ids', to_jsonb(v_ids),
      'groups', v_groups,
      'title', (array['⏳ Five minutes before bed?', '📚 Quick practice tonight?', '💪 Keep your streak going', '🧠 One quiz, then rest'])[v_day % 4 + 1],
      'body', case when q.id is not null then v_label || ' is still open: 10 questions, 5 minutes, with an explanation for every answer.'
                   else 'A short practice session tonight keeps the topics fresh. Your questions are waiting on KAIRO.' end,
      'url', case when q.id is not null then 'https://kairo.techmedng.com/q/' || q.id else 'https://kairo.techmedng.com/practice' end);

  elsif p_slot = 'enrol' then
    if v_today > date '2026-12-14' or v_day % 2 <> 0 then return null; end if;
    select array_agg(p.id) into v_ids from cbt.profiles p
    where exists (select 1 from cbt.attempts t where t.user_id = p.id and t.started_at > p_now - interval '30 days')
      and not exists (select 1 from public.entitlements e where e.user_id = p.id and e.is_active and e.revoked_at is null
                      and e.resource_id like 'cohort-%' and (e.expires_at is null or e.expires_at > p_now));
    if v_ids is null then return null; end if;
    return jsonb_build_object('key', v_key, 'topic', 'kairo-classes', 'audience', 'users', 'user_ids', to_jsonb(v_ids),
      'title', case when v_today < date '2026-11-30' then 'Live classes start 30 November' else 'TECHMED live classes are running' end,
      'body', 'Want a tutor alongside your KAIRO practice? Live classes run 7 PM, Monday to Saturday. Totally optional: KAIRO stays free either way.',
      'url', 'https://techmedng.com/pricing/?utm_source=kairo&utm_medium=push&utm_campaign=classes');

  -- ── Streak reminders (batch 2) ──
  elsif p_slot in ('midday', 'late', 'lastcall') then
    with risk as (select * from cbt._streak_at_risk(p_now)),
    allowed as (select unnest(cbt.push_allowed(coalesce((select array_agg(uid) from risk), '{}'), 'reminders')) uid)
    select coalesce(jsonb_agg(jsonb_build_object('user_ids', g.ids, 'title', g.title, 'body', g.body)), '[]'::jsonb) into v_groups
    from (
      select jsonb_agg(r.uid) ids,
        case p_slot
          when 'midday' then case when r.n = 1 then '🔥 Day 2 of your streak is waiting' else '🔥 Day ' || (r.n + 1) || ' of your streak is waiting' end
          when 'late' then '⚠️ 3 hours left for your ' || r.n || '-day streak'
          else '🚨 Your ' || r.n || '-day streak ends at midnight' end as title,
        case p_slot
          when 'midday' then case when q.id is not null then v_label || ': 10 questions, 5 minutes. Do it now and the rest of your day is free.'
                                  else 'One short practice keeps your ' || r.n || '-day streak alive. Do it now and the rest of your day is free.' end
          when 'late' then 'You haven''t practised today. One 5-minute quiz before midnight keeps it alive.'
          else case when bool_or(r.freezes > 0) then '75 minutes left. A freeze would cover tonight, but then it''s gone. One quiz now saves it.'
                    else '75 minutes left and no freeze to save you. One quiz now keeps it alive.' end end as body
      from risk r where r.uid in (select uid from allowed)
      group by r.n, case when p_slot = 'lastcall' then r.freezes > 0 else true end
    ) g;
    if v_groups = '[]'::jsonb then return null; end if;
    return jsonb_build_object('key', v_key, 'topic', 'kairo-streak', 'audience', 'users', 'user_ids', '[]'::jsonb, 'groups', v_groups,
      'title', '', 'body', '',
      'url', case when q.id is not null then 'https://kairo.techmedng.com/q/' || q.id else 'https://kairo.techmedng.com/' end);

  elsif p_slot = 'rescue' then
    with frozen as (
      select s.user_id uid, cbt._streak_len_at(s.user_id, v_today - 1) n, coalesce(w.freezes, 0) k
      from cbt.streak_saves s left join cbt.streak_wallet w on w.user_id = s.user_id
      where s.day = v_today - 1 and s.kind = 'freeze'
    ), broken as (
      select a.u uid, cbt._streak_len_at(a.u, v_today - 2) n from (
        select distinct t.user_id u from cbt.attempts t
        where t.status = 'final' and t.server_received_at > p_now - interval '45 days' and t.user_id is not null) a
      left join cbt.streak_wallet w on w.user_id = a.u
      where not exists (select 1 from cbt._streak_days(a.u) d where d.d = v_today - 1)
        and (w.last_repair is null or w.last_repair < v_today - 6)
    ), allowed as (
      select unnest(cbt.push_allowed(coalesce((select array_agg(uid) from frozen), '{}') ||
                                     coalesce((select array_agg(uid) from broken), '{}'), 'reminders')) uid
    )
    select coalesce(jsonb_agg(x), '[]'::jsonb) into v_groups from (
      select jsonb_build_object('user_ids', jsonb_agg(f.uid),
        'title', '🧊 A freeze saved your ' || f.n || '-day streak',
        'body', 'You missed yesterday, but a streak freeze kept it alive. ' || f.k || ' left. Practise today so you don''t need another.') x
      from frozen f where f.uid in (select uid from allowed) and f.n >= 2 group by f.n, f.k
      union all
      select jsonb_build_object('user_ids', jsonb_agg(b.uid),
        'title', '💔 Your ' || b.n || '-day streak broke last night',
        'body', 'Today only: finish 2 quizzes or practice sessions before midnight and get your ' || b.n || ' days back.')
      from broken b where b.uid in (select uid from allowed) and b.n >= 2 group by b.n
    ) z;
    if v_groups = '[]'::jsonb then return null; end if;
    return jsonb_build_object('key', v_key, 'topic', 'kairo-streak', 'audience', 'users', 'user_ids', '[]'::jsonb, 'groups', v_groups,
      'title', '', 'body', '', 'url', 'https://kairo.techmedng.com/');

  -- ── Operation 100: today's set not done ──
  elsif p_slot in ('op100_8pm', 'op100_10pm', 'op100_last') then
    c := cbt._op100_cfg();
    if v_today < c.start_date or v_today > c.end_date then return null; end if;
    v_no := v_today - c.start_date + 1;
    v_mins := case when v_today = any(c.mock_dates) then 120 else 60 end;
    if v_mins = 120 and p_slot <> 'op100_8pm' then return null; end if;   -- a 2-hour mock must start by 9:59 pm
    select array_agg(e.user_id) into v_ids from cbt.op100_enrolments e
    where e.status = 'active' and e.joined_on <= v_today
      and not exists (select 1 from cbt.op100_days d where d.user_id = e.user_id and d.day = v_today
                      and (d.completed_at is not null or d.excuse_status in ('pending', 'approved')));
    if v_ids is null then return null; end if;
    v_ids := cbt.push_allowed(v_ids, 'reminders');
    if cardinality(v_ids) = 0 then return null; end if;
    return jsonb_build_object('key', v_key, 'topic', 'kairo-op100', 'audience', 'users', 'user_ids', to_jsonb(v_ids),
      'title', case p_slot when 'op100_8pm' then '⏳ Day ' || v_no || ': your 100 questions are still waiting'
                           when 'op100_10pm' then '🚨 Day ' || v_no || ': start within the hour'
                           else '⛔ Last call for Day ' || v_no end,
      'body', case p_slot
        when 'op100_8pm' then 'The ' || case when v_mins = 120 then '2-hour' else '60-minute' end || ' clock starts when you tap Start, so begin by '
                              || case when v_mins = 120 then '9:59' else '10:59' end || ' pm. Don''t let Day ' || v_no || ' become a miss.'
        when 'op100_10pm' then 'Your set needs 60 minutes. Start before 10:59 pm or Day ' || v_no || ' counts as a miss.'
        else 'Start now: 60 minutes on the clock and the day ends at 11:59 pm. A miss uses one of your 2 for the week.' end,
      'url', 'https://kairo.techmedng.com/op100');
  end if;
  raise exception 'unknown slot %', p_slot using errcode = '22023';
end $$;

-- ───────────────────────── Launch gift and schedules ─────────────────────────
-- Everyone who practised in the last 14 days starts with one freeze.
insert into cbt.streak_wallet (user_id, freezes, earned)
select distinct t.user_id, 1, 1 from cbt.attempts t join auth.users u on u.id = t.user_id
where t.status = 'final' and t.server_received_at > now() - interval '14 days'
on conflict (user_id) do nothing;

do $$
declare j text; s text;
begin
  foreach j in array array['kairo-push-midday','kairo-push-late','kairo-push-lastcall','kairo-push-rescue',
                           'kairo-op100-8pm','kairo-op100-10pm','kairo-op100-last','kairo-streak-nightly'] loop
    if exists (select 1 from cron.job where jobname = j) then perform cron.unschedule(j); end if;
  end loop;
  -- UTC times (Lagos is UTC+1)
  for j, s in select * from (values
      ('midday', '30 11 * * *'), ('late', '0 20 * * *'), ('lastcall', '45 21 * * *'), ('rescue', '30 6 * * *'),
      ('op100_8pm', '0 19 * * *'), ('op100_10pm', '0 21 * * *'), ('op100_last', '50 21 * * *')) v(a, b) loop
    perform cron.schedule(
      case when j like 'op100%' then 'kairo-op100-' || replace(j, 'op100_', '') else 'kairo-push-' || j end, s,
      format($c$select net.http_post(url := 'https://unbgborbhxzsotaieiun.supabase.co/functions/v1/kairo-push', body := '{"slot":"%s"}'::jsonb, headers := jsonb_build_object('Content-Type','application/json','x-techmed-notify',(select value from public.app_secrets where name='notify_hook_secret')), timeout_milliseconds := 30000)$c$, j));
  end loop;
  perform cron.schedule('kairo-streak-nightly', '5 23 * * *', 'select cbt.streak_nightly()');
end $$;
