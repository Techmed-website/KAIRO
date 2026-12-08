-- KAIRO Wrapped (founder's brief, 8 Dec 2026): a story of each student's KAIRO journey that goes live by itself.
--
-- cbt.recap_seasons holds one row per story. Two are set up:
--   wrapped-2026  KAIRO Wrapped 2026     activity 18 Nov to 21 Dec, built 21 Dec 23:30, live 22 Dec 06:00 to 4 Jan
--   season-2027   UTME 2027 Season Recap  activity 18 Nov to 9 Mar,  built 9 Mar 23:30,  live 10 Mar 06:00 to 31 Mar
-- Change any date, title or threshold in the Supabase table editor; nothing else needs to change.
--
-- cbt.wrapped_tick() (pg_cron, every 15 minutes) builds a season once its build_at has passed: one story per student
-- in cbt.wrapped, plus the founder's platform recap in cbt.wrapped_founder. A student who first opens it after the
-- build gets theirs worked out on the spot. Before live_from only admins can open it (preview with real data).
-- Every student gets a story: 'full' (full_threshold+ questions: 10 slides) or 'starter' (a short first chapter
-- with a goal). The words are written in the app (features/wrapped/copy.ts); the database only supplies numbers.

create table if not exists cbt.recap_seasons (
  key text primary key,
  kind text not null check (kind in ('wrapped', 'season')),
  title text not null,
  period_start date not null,
  period_end date not null,
  build_at timestamptz not null,
  live_from timestamptz not null,
  live_until timestamptz not null,
  full_threshold int not null default 50 check (full_threshold >= 1),
  utme_date date not null default '2027-03-15',
  public_share boolean not null default true,
  enabled boolean not null default true,
  built_at timestamptz,
  rows_built int,
  check (period_end >= period_start and live_until > live_from)
);
alter table cbt.recap_seasons enable row level security;
drop policy if exists recap_seasons_read on cbt.recap_seasons;
create policy recap_seasons_read on cbt.recap_seasons for select to anon, authenticated using (enabled);
grant select on cbt.recap_seasons to anon, authenticated;

insert into cbt.recap_seasons (key, kind, title, period_start, period_end, build_at, live_from, live_until, full_threshold)
values
  ('wrapped-2026', 'wrapped', 'KAIRO Wrapped 2026', '2026-11-18', '2026-12-21',
   '2026-12-21 23:30+01', '2026-12-22 06:00+01', '2027-01-04 23:59+01', 50),
  ('season-2027', 'season', 'UTME 2027 Season Recap', '2026-11-18', '2027-03-09',
   '2027-03-09 23:30+01', '2027-03-10 06:00+01', '2027-03-31 23:59+01', 300)
on conflict (key) do nothing;

create table if not exists cbt.wrapped (
  season text not null references cbt.recap_seasons(key) on delete cascade,
  user_id uuid not null references cbt.profiles(id) on delete cascade,
  data jsonb not null,
  share_code text not null unique,
  built_at timestamptz not null default now(),
  viewed_at timestamptz,
  completed_at timestamptz,
  shared_count int not null default 0,
  primary key (season, user_id)
);
alter table cbt.wrapped enable row level security;
drop policy if exists wrapped_own on cbt.wrapped;
create policy wrapped_own on cbt.wrapped for select to authenticated using (user_id = auth.uid());
grant select on cbt.wrapped to authenticated;

create table if not exists cbt.wrapped_founder (
  season text primary key references cbt.recap_seasons(key) on delete cascade,
  data jsonb not null,
  built_at timestamptz not null default now()
);
alter table cbt.wrapped_founder enable row level security;

-- ───────────────────────── one student's story (numbers only) ─────────────────────────
create or replace function cbt._wrapped_compute(p_user uuid, p_season text) returns jsonb
language plpgsql volatile security definer set search_path = cbt, pg_temp set jit = off as $$
declare
  s cbt.recap_seasons; v jsonb; v_q int; v_c int; v_type text; v_tod text;
  v_days int; v_long int; v_saves int; v_builder int; v_mocks int; v_refs int; v_topics int; v_late int; v_early int;
  v_acc int; v_since int; v_joined date;
begin
  select * into s from cbt.recap_seasons where key = p_season;
  if s.key is null then return null; end if;

  create temp table if not exists _wa (attempt_id uuid, assessment_id uuid, atype text, d date, hr int, score int, total int,
                                       dur int, at_ timestamptz) on commit drop;
  create temp table if not exists _wq (attempt_id uuid, d date, hr int, ok boolean, subj text, subj_name text, topic_id int,
                                       topic text, at_ timestamptz) on commit drop;
  truncate _wa; truncate _wq;

  insert into _wa
  select t.id, t.assessment_id, a.type::text, (coalesce(t.submitted_at, t.server_received_at, t.started_at) at time zone 'Africa/Lagos')::date,
         extract(hour from coalesce(t.submitted_at, t.server_received_at, t.started_at) at time zone 'Africa/Lagos')::int,
         t.score, t.total, least(coalesce(t.duration_sec, 0), 10800), coalesce(t.submitted_at, t.server_received_at, t.started_at)
  from cbt.attempts t join cbt.assessments a on a.id = t.assessment_id
  where t.user_id = p_user and t.status = 'final' and t.reject_reason is null
    and (coalesce(t.submitted_at, t.server_received_at, t.started_at) at time zone 'Africa/Lagos')::date between s.period_start and s.period_end;

  insert into _wq
  select w.attempt_id, w.d, w.hr, coalesce(aa.is_correct, false), sb.code, sb.name, q.topic_id, tp.name, w.at_
  from _wa w join cbt.attempt_answers aa on aa.attempt_id = w.attempt_id
  join cbt.questions q on q.id = aa.question_id
  left join cbt.subjects sb on sb.id = q.subject_id
  left join cbt.topics tp on tp.id = q.topic_id
  where aa.selected_option is not null;

  select count(*), count(*) filter (where ok) into v_q, v_c from _wq;
  if v_q = 0 and not exists (select 1 from _wa) then return null; end if;
  v_acc := case when v_q > 0 then round(100.0 * v_c / v_q) else 0 end;

  select count(distinct d) into v_days from _wa;
  select coalesce(max(n), 0) into v_long from (
    select count(*) n from (select d, d - (row_number() over (order by d))::int g from (select distinct d from _wa) x) y group by g) z;
  select count(*) into v_saves from cbt.streak_saves where user_id = p_user and day between s.period_start and s.period_end;
  select count(distinct assessment_id) into v_builder from _wa where atype = 'daily_quiz';
  select count(*) into v_mocks from _wa where atype = 'mock';
  select count(*) into v_refs from cbt.referrals where referrer_id = p_user and activated_at is not null
    and (activated_at at time zone 'Africa/Lagos')::date between s.period_start and s.period_end;
  select count(distinct topic_id) into v_topics from _wq where topic_id is not null;
  select coalesce(round(100.0 * count(*) filter (where hr >= 21 or hr < 4) / nullif(count(*), 0)), 0),
         coalesce(round(100.0 * count(*) filter (where hr between 4 and 7) / nullif(count(*), 0)), 0)
    into v_late, v_early from _wq;
  select (created_at at time zone 'Africa/Lagos')::date into v_joined from cbt.profiles where id = p_user;
  v_joined := least(coalesce(v_joined, s.period_start), coalesce((select min(d) from _wa), s.period_start));
  v_since := greatest(s.period_end - greatest(v_joined, s.period_start) + 1, 1);

  v_tod := case when v_late >= 40 then 'night' when v_early >= 30 then 'morning' else 'day' end;
  v_type := case
    when v_refs >= 3 then 'recruiter'
    when v_mocks >= 2 then 'marathoner'
    when v_builder >= greatest(5, v_since / 2) then 'builder'
    when v_q >= 1000 then 'grinder'
    when v_acc >= 70 and v_q >= 100 then 'sharpshooter'
    when v_saves >= 1 and v_long >= 5 then 'comeback'
    when v_topics >= 25 then 'explorer'
    else 'rising' end;

  v := jsonb_build_object(
    'v', 1, 'season', s.key, 'kind', s.kind, 'title', s.title,
    'period_start', s.period_start, 'period_end', s.period_end, 'utme_date', s.utme_date,
    'tier', case when v_q >= s.full_threshold then 'full' else 'starter' end, 'full_threshold', s.full_threshold,
    'name', cbt._first_name((select full_name from cbt.profiles where id = p_user)), 'joined_on', v_joined, 'days_in', v_since,
    'questions', v_q, 'correct', v_c, 'accuracy', v_acc,
    'minutes', (select coalesce(round(sum(dur) / 60.0), 0) from _wa),
    'quizzes', (select count(*) from _wa),
    'active_days', v_days, 'longest_streak', v_long, 'streak_saves', v_saves,
    'calendar', (select coalesce(jsonb_agg(case when exists (select 1 from cbt.streak_saves ss where ss.user_id = p_user and ss.day = g::date) then 2
                                                when exists (select 1 from _wa w where w.d = g::date) then 1 else 0 end order by g), '[]')
                 from generate_series(greatest(v_joined, s.period_start), s.period_end, interval '1 day') g),
    'builder', jsonb_build_object(
       'played', v_builder,
       'best_score', (select max(score) from _wa where atype = 'daily_quiz'),
       'best_total', (select total from _wa where atype = 'daily_quiz' order by score desc, dur asc limit 1),
       'fastest_full_sec', (select min(dur) from _wa where atype = 'daily_quiz' and total > 0 and score = total and dur > 0),
       'avg_pct', (select round(avg(100.0 * score / nullif(total, 0))) from _wa where atype = 'daily_quiz'),
       'beat_pct', (with mine as (select avg(100.0 * score / nullif(total, 0)) m from _wa where atype = 'daily_quiz'),
                         everyone as (select t.user_id, avg(100.0 * t.score / nullif(t.total, 0)) m
                                      from cbt.attempts t join cbt.assessments a on a.id = t.assessment_id
                                      where a.type = 'daily_quiz' and t.status = 'final' and t.reject_reason is null
                                        and (coalesce(t.submitted_at, t.started_at) at time zone 'Africa/Lagos')::date between s.period_start and s.period_end
                                      group by 1)
                    select round(100.0 * count(*) filter (where e.m < (select m from mine)) / nullif(count(*), 0)) from everyone e
                    where (select m from mine) is not null)),
    'subjects', (select coalesce(jsonb_agg(x order by (x ->> 'answered')::int desc), '[]') from (
                   select jsonb_build_object('code', subj, 'name', subj_name, 'answered', count(*), 'correct', count(*) filter (where ok),
                                             'pct', round(100.0 * count(*) filter (where ok) / count(*))) x
                   from _wq where subj is not null group by subj, subj_name) y),
    'best_topic', (select jsonb_build_object('id', topic_id, 'name', topic, 'subject', min(subj), 'answered', count(*),
                                             'pct', round(100.0 * count(*) filter (where ok) / count(*)))
                   from _wq where topic_id is not null group by topic_id, topic having count(*) >= 10
                   order by count(*) filter (where ok)::numeric / count(*) desc, count(*) desc limit 1),
    'boss_topic', (select jsonb_build_object('id', topic_id, 'name', topic, 'subject', min(subj), 'answered', count(*),
                                             'pct', round(100.0 * count(*) filter (where ok) / count(*)))
                   from _wq where topic_id is not null group by topic_id, topic having count(*) >= 10
                   order by count(*) filter (where ok)::numeric / count(*) asc, count(*) desc limit 1),
    'topics_covered', v_topics,
    'hours', (select coalesce(jsonb_agg(n order by h), '[]') from (
                select h, (select count(*) from _wq where hr = h) n from generate_series(0, 23) h) z),
    'peak_hour', (select hr from _wq group by hr order by count(*) desc, hr desc limit 1),
    'late_pct', v_late, 'early_pct', v_early, 'time_of_day', v_tod,
    'mocks', v_mocks,
    'mock_best', (select max(round(100.0 * score / nullif(total, 0))) from _wa where atype = 'mock'),
    'referrals', v_refs,
    'badges', (select count(*) from cbt.user_badges where user_id = p_user
               and (earned_at at time zone 'Africa/Lagos')::date between s.period_start and s.period_end),
    'best_week_rank', (select best_rank from cbt.xp_week_best where user_id = p_user),
    'op100_days', (select count(*) from cbt.op100_days where user_id = p_user and completed_at is not null
                   and day between s.period_start and s.period_end),
    'acc_first', (select round(100.0 * count(*) filter (where ok) / nullif(count(*), 0)) from (
                    select ok from _wq order by at_ limit greatest(v_q / 4, 1)) f),
    'acc_last', (select round(100.0 * count(*) filter (where ok) / nullif(count(*), 0)) from (
                    select ok from _wq order by at_ desc limit greatest(v_q / 4, 1)) l),
    'top_pct', (with mine as (select v_q n),
                     everyone as (select t.user_id, count(*) n from cbt.attempts t
                                  join cbt.attempt_answers aa on aa.attempt_id = t.id and aa.selected_option is not null
                                  where t.status = 'final' and t.reject_reason is null
                                    and (coalesce(t.submitted_at, t.started_at) at time zone 'Africa/Lagos')::date between s.period_start and s.period_end
                                  group by 1)
                select greatest(1, ceil(100.0 * (count(*) filter (where e.n > (select n from mine)) + 1) / nullif(count(*), 0)))::int
                from everyone e),
    'type', v_type,
    'built_at', now());
  return v;
end $$;

create or replace function cbt._wrapped_code() returns text language sql volatile as $$
  select translate(substr(md5(gen_random_uuid()::text), 1, 10), '0o1l', 'xyzw') $$;

create or replace function cbt._wrapped_store(p_user uuid, p_season text) returns cbt.wrapped
language plpgsql security definer set search_path = cbt, pg_temp as $$
declare v jsonb := cbt._wrapped_compute(p_user, p_season); r cbt.wrapped;
begin
  if v is null then return null; end if;
  insert into cbt.wrapped (season, user_id, data, share_code) values (p_season, p_user, v, cbt._wrapped_code())
  on conflict (season, user_id) do update set data = excluded.data, built_at = now()
  returning * into r;
  return r;
end $$;

-- ───────────────────────── the founder's platform recap ─────────────────────────
create or replace function cbt._wrapped_founder_compute(p_season text) returns jsonb
language plpgsql stable security definer set search_path = cbt, pg_temp set jit = off as $$
declare s cbt.recap_seasons;
begin
  select * into s from cbt.recap_seasons where key = p_season;
  if s.key is null then return null; end if;
  return (
    with att as (
      select t.id, t.user_id, a.type::text atype, t.score, t.total, least(coalesce(t.duration_sec, 0), 10800) dur,
             (coalesce(t.submitted_at, t.started_at) at time zone 'Africa/Lagos') lt
      from cbt.attempts t join cbt.assessments a on a.id = t.assessment_id
      join auth.users u on u.id = t.user_id
      where t.status = 'final' and t.reject_reason is null and not coalesce(u.is_anonymous, false)
        and not cbt._board_hidden(t.user_id)
        and (coalesce(t.submitted_at, t.started_at) at time zone 'Africa/Lagos')::date between s.period_start and s.period_end
    ), ans as (
      select att.user_id, att.lt, coalesce(aa.is_correct, false) ok, q.subject_id, q.topic_id
      from att join cbt.attempt_answers aa on aa.attempt_id = att.id join cbt.questions q on q.id = aa.question_id
      where aa.selected_option is not null
    ), per_student as (
      select user_id, count(*) n from ans group by 1
    )
    select jsonb_build_object(
      'season', s.key, 'title', s.title, 'period_start', s.period_start, 'period_end', s.period_end,
      'students_active', (select count(distinct user_id) from att),
      'new_signups', (select count(*) from cbt.profiles p join auth.users u on u.id = p.id
                      where not coalesce(u.is_anonymous, false)
                        and (p.created_at at time zone 'Africa/Lagos')::date between s.period_start and s.period_end),
      'questions', (select count(*) from ans),
      'accuracy', (select round(100.0 * count(*) filter (where ok) / nullif(count(*), 0)) from ans),
      'hours', (select round(sum(dur) / 3600.0) from att),
      'papers', (select count(*) from att),
      'builder_plays', (select count(*) from att where atype = 'daily_quiz'),
      'builder_players', (select count(distinct user_id) from att where atype = 'daily_quiz'),
      'builder_best_day', (select jsonb_build_object('day', lt::date, 'players', count(distinct user_id))
                           from att where atype = 'daily_quiz' group by lt::date order by count(distinct user_id) desc limit 1),
      'mocks', (select count(*) from att where atype = 'mock'),
      'busiest_day', (select jsonb_build_object('day', lt::date, 'questions', count(*)) from ans group by lt::date order by count(*) desc limit 1),
      'peak_hour', (select extract(hour from lt)::int from ans group by 1 order by count(*) desc limit 1),
      'subjects', (select coalesce(jsonb_agg(x order by (x ->> 'answered')::int desc), '[]') from (
                     select jsonb_build_object('name', sb.name, 'answered', count(*), 'pct', round(100.0 * count(*) filter (where ok) / count(*))) x
                     from ans join cbt.subjects sb on sb.id = ans.subject_id group by sb.name) y),
      'hardest_topics', (select coalesce(jsonb_agg(x), '[]') from (
                     select jsonb_build_object('name', tp.name, 'subject', sb.code, 'answered', count(*),
                                               'pct', round(100.0 * count(*) filter (where ok) / count(*))) x
                     from ans join cbt.topics tp on tp.id = ans.topic_id join cbt.subjects sb on sb.id = tp.subject_id
                     group by tp.name, sb.code having count(*) >= 200
                     order by count(*) filter (where ok)::numeric / count(*) asc limit 5) y),
      'top_students', (select coalesce(jsonb_agg(jsonb_build_object('name', cbt._first_name(p.full_name) || ' ' || coalesce(left(split_part(btrim(p.full_name), ' ', 2), 1), ''),
                                                                    'questions', ps.n) order by ps.n desc), '[]')
                       from (select * from per_student order by n desc limit 10) ps join cbt.profiles p on p.id = ps.user_id),
      'median_questions', (select percentile_cont(0.5) within group (order by n) from per_student),
      'students_50_plus', (select count(*) from per_student where n >= 50),
      'students_1000_plus', (select count(*) from per_student where n >= 1000),
      'streak_saves', (select count(*) from cbt.streak_saves where day between s.period_start and s.period_end),
      'referrals_activated', (select count(*) from cbt.referrals where activated_at is not null
                              and (activated_at at time zone 'Africa/Lagos')::date between s.period_start and s.period_end),
      'reviews', (select jsonb_build_object('avg', r ->> 'avg_rating', 'rated', r ->> 'rated', 'published', r ->> 'total') from (select cbt.public_reviews(1) r) z),
      'op100', (select jsonb_build_object('enrolled', count(*), 'still_in', count(*) filter (where status = 'active'),
                                          'sets_done', (select count(*) from cbt.op100_days where completed_at is not null
                                                        and day between s.period_start and s.period_end))
                from cbt.op100_enrolments),
      'types', (select coalesce(jsonb_object_agg(t, n), '{}') from (select data ->> 'type' t, count(*) n from cbt.wrapped
                                                                     where season = s.key group by 1) z),
      'wrapped', (select jsonb_build_object('stories', count(*), 'viewed', count(viewed_at), 'completed', count(completed_at),
                                            'shares', coalesce(sum(shared_count), 0)) from cbt.wrapped where season = s.key),
      'built_at', now()));
end $$;

-- ───────────────────────── building ─────────────────────────
create or replace function cbt.build_wrapped(p_season text) returns jsonb
language plpgsql security definer set search_path = cbt, pg_temp set jit = off as $$
declare s cbt.recap_seasons; r record; n int := 0;
begin
  -- the scheduler runs with no signed-in user; a signed-in caller must be an admin
  if auth.uid() is not null and not coalesce(cbt.is_admin(), false) then
    raise exception 'admins only' using errcode = '42501';
  end if;
  select * into s from cbt.recap_seasons where key = p_season;
  if s.key is null then raise exception 'unknown season %', p_season using errcode = 'P0002'; end if;
  for r in select distinct t.user_id from cbt.attempts t join auth.users u on u.id = t.user_id
           join cbt.profiles p on p.id = t.user_id
           where t.status = 'final' and not coalesce(u.is_anonymous, false)
             and (coalesce(t.submitted_at, t.server_received_at, t.started_at) at time zone 'Africa/Lagos')::date between s.period_start and s.period_end loop
    if (cbt._wrapped_store(r.user_id, p_season)).user_id is not null then n := n + 1; end if;
  end loop;
  -- how rare each student's type is
  update cbt.wrapped w set data = w.data || jsonb_build_object('type_share', x.share)
  from (select user_id, round(100.0 * count(*) over (partition by data ->> 'type') / count(*) over ())::int share
        from cbt.wrapped where season = p_season) x
  where w.season = p_season and w.user_id = x.user_id;
  insert into cbt.wrapped_founder (season, data) values (p_season, cbt._wrapped_founder_compute(p_season))
  on conflict (season) do update set data = excluded.data, built_at = now();
  update cbt.recap_seasons set built_at = now(), rows_built = n where key = p_season;
  return jsonb_build_object('season', p_season, 'stories', n);
end $$;

create or replace function cbt.wrapped_tick() returns jsonb
language plpgsql security definer set search_path = cbt, pg_temp as $$
declare r record; out jsonb := '[]';
begin
  for r in select key from cbt.recap_seasons where enabled and built_at is null and build_at <= now() order by build_at loop
    out := out || cbt.build_wrapped(r.key);
  end loop;
  return out;
end $$;

-- ───────────────────────── what the app calls ─────────────────────────
-- Home banner: the season that is live now (and the next one, for a teaser).
create or replace function cbt.wrapped_status() returns jsonb
language sql stable security definer set search_path = cbt, pg_temp as $$
  select jsonb_build_object(
    'live', (select jsonb_build_object('key', key, 'kind', kind, 'title', title, 'live_until', live_until,
                                       'opened', exists (select 1 from cbt.wrapped w where w.season = s.key and w.user_id = auth.uid() and w.viewed_at is not null))
             from cbt.recap_seasons s where enabled and now() between live_from and live_until order by live_from desc limit 1),
    'next', (select jsonb_build_object('key', key, 'kind', kind, 'title', title, 'live_from', live_from)
             from cbt.recap_seasons where enabled and live_from > now() order by live_from limit 1),
    'admin', coalesce(cbt.is_admin(), false)) $$;
grant execute on function cbt.wrapped_status() to anon, authenticated;

-- The student's own story. Before it goes live only admins see it (worked out live, as a preview).
create or replace function cbt.my_wrapped(p_season text default null) returns jsonb
language plpgsql security definer set search_path = cbt, pg_temp set jit = off as $$
declare uid uuid := auth.uid(); s cbt.recap_seasons; w cbt.wrapped; v_admin boolean := coalesce(cbt.is_admin(), false); v_live boolean;
begin
  if uid is null or cbt.is_guest() then return jsonb_build_object('status', 'sign_in'); end if;
  if p_season is null then
    select * into s from cbt.recap_seasons where enabled and now() between live_from and live_until order by live_from desc limit 1;
    if s.key is null and v_admin then
      select * into s from cbt.recap_seasons where enabled order by abs(extract(epoch from live_from - now())) limit 1;
    end if;
  else
    select * into s from cbt.recap_seasons where key = p_season and enabled;
  end if;
  if s.key is null then return jsonb_build_object('status', 'none'); end if;
  v_live := now() between s.live_from and s.live_until;
  if not v_live and not v_admin then
    return jsonb_build_object('status', case when now() < s.live_from then 'not_yet' else 'ended' end,
                              'title', s.title, 'live_from', s.live_from, 'live_until', s.live_until);
  end if;
  if not v_live then   -- admin preview: always fresh, never shared
    return jsonb_build_object('status', 'preview', 'season', s.key, 'data', cbt._wrapped_compute(uid, s.key), 'share_code', null);
  end if;
  select * into w from cbt.wrapped where season = s.key and user_id = uid;
  if w.user_id is null then w := cbt._wrapped_store(uid, s.key); end if;
  if w.user_id is null then
    return jsonb_build_object('status', 'empty', 'title', s.title, 'season', s.key, 'name', cbt._first_name((select full_name from cbt.profiles where id = uid)), 'utme_date', s.utme_date);
  end if;
  return jsonb_build_object('status', 'live', 'season', s.key, 'data', w.data, 'share_code', w.share_code,
                            'ref_code', (select referral_code from cbt.profiles where id = uid));
end $$;
grant execute on function cbt.my_wrapped(text) to authenticated;

create or replace function cbt.wrapped_event(p_season text, p_event text) returns void
language sql security definer set search_path = cbt, pg_temp as $$
  update cbt.wrapped set
    viewed_at = case when p_event = 'viewed' then coalesce(viewed_at, now()) else viewed_at end,
    completed_at = case when p_event = 'completed' then coalesce(completed_at, now()) else completed_at end,
    shared_count = shared_count + case when p_event = 'shared' then 1 else 0 end
  where season = p_season and user_id = auth.uid() $$;
grant execute on function cbt.wrapped_event(text, text) to authenticated;

-- The public share page: first name and headline numbers only (no phone, email or school).
create or replace function cbt.public_wrapped(p_code text) returns jsonb
language sql stable security definer set search_path = cbt, pg_temp as $$
  select jsonb_build_object(
    'season', s.key, 'kind', s.kind, 'title', s.title, 'utme_date', s.utme_date,
    'name', w.data ->> 'name', 'type', w.data ->> 'type', 'time_of_day', w.data ->> 'time_of_day', 'tier', w.data ->> 'tier',
    'questions', (w.data ->> 'questions')::int, 'active_days', (w.data ->> 'active_days')::int,
    'longest_streak', (w.data ->> 'longest_streak')::int, 'top_pct', (w.data ->> 'top_pct')::int,
    'best_subject', (select x ->> 'name' from jsonb_array_elements(w.data -> 'subjects') x
                     order by (x ->> 'answered')::int >= 20 desc, (x ->> 'pct')::int desc limit 1),
    'ref_code', p.referral_code)
  from cbt.wrapped w join cbt.recap_seasons s on s.key = w.season join cbt.profiles p on p.id = w.user_id
  where w.share_code = p_code and s.enabled and s.public_share and now() <= s.live_until + interval '60 days' $$;
grant execute on function cbt.public_wrapped(text) to anon, authenticated;

create or replace function cbt.wrapped_founder_recap(p_season text default null) returns jsonb
language plpgsql security definer set search_path = cbt, pg_temp as $$
declare v_season text := p_season; f cbt.wrapped_founder;
begin
  perform cbt._require_admin();
  if v_season is null then
    select key into v_season from cbt.recap_seasons where enabled order by abs(extract(epoch from live_from - now())) limit 1;
  end if;
  select * into f from cbt.wrapped_founder where season = v_season;
  if f.season is not null then return f.data || jsonb_build_object('stored', true); end if;
  return cbt._wrapped_founder_compute(v_season) || jsonb_build_object('stored', false);   -- live preview before the build
end $$;
grant execute on function cbt.wrapped_founder_recap(text) to authenticated;

-- the schedule (pg_cron is not in the local test database)
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'kairo-wrapped-tick';
    perform cron.schedule('kairo-wrapped-tick', '*/15 * * * *', 'select cbt.wrapped_tick()');
  end if;
end $$;
