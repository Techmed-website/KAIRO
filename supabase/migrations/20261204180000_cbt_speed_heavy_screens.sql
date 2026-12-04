-- Speed: the heaviest student screens did work for EVERY student on every request.
--
--  * Result screen (attempt_analysis): "how others did on these questions" read every answer of the last 180 days,
--    then filtered. Now it reads only the answers to this quiz's questions (new index on attempt_answers.question_id).
--  * Progress screen (my_analysis): community averages per subject/topic were recomputed from all answers on each
--    visit. Now they are saved (cbt.cached_json, refreshed every 30 minutes) and only the student's own answers are read.
--  * Practice menus (catalog) and question counts (bank_count): counted the whole bank on each call. Now saved and
--    refreshed every 30 minutes (new questions show within half an hour).
--  * Home (my_progress → award_badges → _best_week_rank): ranked every student's XP for every past week on each call.
--    Past weeks never change, so the best weekly rank per student is saved (cbt.xp_week_best, refreshed hourly).
--
-- Every saved value has a fallback: when it is missing or stale the function computes it live exactly as before,
-- so behaviour never changes, only speed. No destructive statements.

create index if not exists attempt_answers_question_idx on cbt.attempt_answers (question_id);

-- ───────────────────────── Saved values ─────────────────────────
create table if not exists cbt.cached_json (
  key       text primary key,
  value     jsonb not null,
  built_at  timestamptz not null default now()
);
alter table cbt.cached_json enable row level security;   -- no policies: read only through the functions below
revoke all on cbt.cached_json from anon, authenticated;

create or replace function cbt._cached(p_key text, p_max_age interval) returns jsonb
language sql stable security definer set search_path = cbt, pg_temp as
$$ select value from cbt.cached_json where key = p_key and built_at > now() - p_max_age $$;
revoke execute on function cbt._cached(text, interval) from public, anon, authenticated;

-- ───────────────────────── Catalog and bank count ─────────────────────────
create or replace function cbt._catalog_build() returns jsonb
language sql stable security definer set search_path = cbt, pg_temp as $$
  select jsonb_build_object(
    'subjects', (select jsonb_agg(jsonb_build_object('code', s.code, 'name', s.name,
        'count', (select count(*) from cbt.questions q where q.subject_id = s.id and q.status = 'published'),
        'years', (select jsonb_agg(jsonb_build_object('year', y, 'count', n) order by y desc)
                  from (select year y, count(*) n from cbt.questions q where q.subject_id = s.id and q.status = 'published'
                        group by year) yy),
        'topics', (select jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'count', n) order by t.name)
                   from (select topic_id, count(*) n from cbt.questions q where q.subject_id = s.id and q.status = 'published'
                           and (q.topic_auto or q.topic_source = 'editor') group by topic_id) tt
                   join cbt.topics t on t.id = tt.topic_id))
      order by s.id) from cbt.subjects s));
$$;

create or replace function cbt._bank_count_build() returns jsonb
language sql stable security definer set search_path = cbt, pg_temp as $$
  select jsonb_build_object('total', count(*),
    'by_subject', (select jsonb_object_agg(code, n) from (select s.code, count(*) n from cbt.questions q join cbt.subjects s on s.id = q.subject_id
                   where q.status = 'published' group by s.code) x))
  from cbt.questions where status = 'published'
$$;

create or replace function cbt.catalog() returns jsonb
language sql stable security definer set search_path = cbt, pg_temp as
$$ select coalesce(cbt._cached('catalog', interval '2 hours'), cbt._catalog_build()) $$;

create or replace function cbt.bank_count() returns jsonb
language sql stable security definer set search_path = cbt, pg_temp as
$$ select coalesce(cbt._cached('bank_count', interval '2 hours'), cbt._bank_count_build()) $$;

-- ───────────────────────── Answers of one student / one attempt ─────────────────────────
-- Same rows and columns as cbt._answers(), but filtered before the joins instead of after.
create or replace function cbt._answers_of(p_user uuid)
returns table (user_id uuid, attempt_id uuid, question_id uuid, subject_code text, topic_id int, is_correct boolean, time_ms int, at timestamptz)
language sql stable security definer set search_path = cbt, pg_temp as $$
  select t.user_id, t.id, aa.question_id, s.code, v.topic_id, coalesce(aa.is_correct, false),
         case when aa.time_ms between 500 and 900000 then aa.time_ms end, t.server_received_at
  from cbt.attempts t
  join cbt.attempt_answers aa on aa.attempt_id = t.id
  join cbt.question_versions v on v.question_id = aa.question_id and v.version = aa.question_version
  join cbt.questions q on q.id = aa.question_id
  join cbt.subjects s on s.id = q.subject_id
  where t.user_id = p_user and t.status = 'final' and aa.selected_option is not null
$$;
revoke execute on function cbt._answers_of(uuid) from public, anon, authenticated;

-- ───────────────────────── Community averages (Progress screen) ─────────────────────────
create or replace function cbt._community_build() returns jsonb
language sql stable security definer set search_path = cbt, pg_temp as $$
  with everyone as (select * from cbt._answers(now() - interval '180 days'))
  select jsonb_build_object(
    'pct', (select avg(is_correct::int) from everyone),
    'ms', (select avg(time_ms) from everyone),
    'subjects', (select coalesce(jsonb_object_agg(subject_code, jsonb_build_object('pct', pct, 'ms', ms)), '{}')
                 from (select subject_code, avg(is_correct::int) pct, avg(time_ms) ms from everyone group by subject_code) x),
    'topics', (select coalesce(jsonb_object_agg(topic_id::text, jsonb_build_object('pct', pct, 'ms', ms, 'n', n)), '{}')
               from (select topic_id, avg(is_correct::int) pct, avg(time_ms) ms, count(*) n from everyone
                     where topic_id is not null group by topic_id) x))
$$;

create or replace function cbt.my_analysis() returns jsonb
language sql stable security definer set search_path = cbt, pg_temp as $$
  with mine as (select * from cbt._answers_of(auth.uid())),
  com as (select coalesce(cbt._cached('community', interval '2 hours'), cbt._community_build()) j),
  subj as (
    select m.subject_code, count(*) n, count(*) filter (where m.is_correct) c, avg(m.time_ms) ms
    from mine m group by m.subject_code),
  topic as (
    select m.topic_id, max(m.subject_code) subject_code, count(*) n, count(*) filter (where m.is_correct) c, avg(m.time_ms) ms, max(m.at) last_at
    from mine m where m.topic_id is not null group by m.topic_id),
  weeks as (
    select date_trunc('week', (m.at at time zone 'Africa/Lagos'))::date wk, count(*) n, avg(m.is_correct::int) pct, avg(m.time_ms) ms
    from mine m where m.at > now() - interval '12 weeks' group by 1)
  select case when auth.uid() is null then null else jsonb_build_object(
    'totals', (select jsonb_build_object('answered', count(*), 'correct', count(*) filter (where is_correct),
                 'pct', round(100 * avg(is_correct::int), 1), 'avg_sec', round(avg(time_ms) / 1000.0, 1),
                 'community_pct', (select round(100 * (j ->> 'pct')::numeric, 1) from com),
                 'community_avg_sec', (select round((j ->> 'ms')::numeric / 1000.0, 1) from com)) from mine),
    'subjects', coalesce((select jsonb_agg(jsonb_build_object('code', s.subject_code, 'answered', s.n, 'correct', s.c,
                   'pct', round(100.0 * s.c / s.n, 1), 'avg_sec', round(s.ms / 1000.0, 1),
                   'community_pct', round(100 * (com.j -> 'subjects' -> s.subject_code ->> 'pct')::numeric, 1),
                   'community_avg_sec', round((com.j -> 'subjects' -> s.subject_code ->> 'ms')::numeric / 1000.0, 1)) order by s.n desc, s.subject_code)
                 from subj s, com), '[]'::jsonb),
    'topics', coalesce((select jsonb_agg(jsonb_build_object('topic_id', t.topic_id, 'name', tp.name, 'subject', t.subject_code,
                   'answered', t.n, 'correct', t.c, 'pct', round(100.0 * t.c / t.n, 1), 'avg_sec', round(t.ms / 1000.0, 1),
                   'community_pct', case when (e ->> 'n')::int >= 20 then round(100 * (e ->> 'pct')::numeric, 1) end,
                   'community_avg_sec', case when (e ->> 'n')::int >= 20 then round((e ->> 'ms')::numeric / 1000.0, 1) end,
                   'last_at', t.last_at) order by t.n desc, t.topic_id)
                 from topic t join cbt.topics tp on tp.id = t.topic_id, com, lateral (select com.j -> 'topics' -> t.topic_id::text e) x), '[]'::jsonb),
    'weeks', coalesce((select jsonb_agg(jsonb_build_object('week', wk, 'answered', n, 'pct', round(100 * pct, 1),
                 'avg_sec', round(ms / 1000.0, 1)) order by wk) from weeks), '[]'::jsonb),
    'next', (select jsonb_build_object('topic_id', t.topic_id, 'name', tp.name, 'subject', t.subject_code, 'pct', round(100.0 * t.c / t.n, 1))
             from topic t join cbt.topics tp on tp.id = t.topic_id
             order by (t.n >= 10) desc, (t.c::numeric / t.n) asc, t.n desc, t.topic_id limit 1)
  ) end
$$;

-- ───────────────────────── Result screen ─────────────────────────
create or replace function cbt.attempt_analysis(p_attempt uuid)
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare t cbt.attempts;
begin
  select * into t from cbt.attempts where id = p_attempt and user_id = auth.uid() and status = 'final';
  if t.id is null then return null; end if;
  return (
    with mine as (
      select aa.question_id, coalesce(aa.is_correct, false) is_correct,
             case when aa.time_ms between 500 and 900000 then aa.time_ms end time_ms
      from cbt.attempt_answers aa
      join cbt.question_versions v on v.question_id = aa.question_id and v.version = aa.question_version
      join cbt.questions qq on qq.id = aa.question_id
      where aa.attempt_id = t.id and aa.selected_option is not null),
    others as (
      select aa.question_id, coalesce(aa.is_correct, false) is_correct,
             case when aa.time_ms between 500 and 900000 then aa.time_ms end time_ms
      from cbt.attempt_answers aa join cbt.attempts o on o.id = aa.attempt_id
      where aa.question_id in (select question_id from mine) and aa.selected_option is not null
        and o.status = 'final' and o.server_received_at >= now() - interval '180 days' and o.user_id <> t.user_id),
    q as (select question_id, avg(is_correct::int) pct, avg(time_ms) ms, count(*) n from others group by question_id),
    peers as (select o.score, o.total from cbt.attempts o
              where o.assessment_id = t.assessment_id and o.status = 'final' and o.user_id <> t.user_id and o.total > 0)
    select jsonb_build_object(
      'answered', (select count(*) from mine),
      'avg_sec', (select round(avg(time_ms) / 1000.0, 1) from mine),
      'community_avg_sec', (select round(avg(ms) / 1000.0, 1) from q where n >= 3),
      'community_pct', (select round(100 * avg(pct), 1) from q where n >= 3),
      'peers', (select count(*) from peers),
      'peer_avg_pct', (select round(100 * avg(score::numeric / total), 1) from peers),
      'percentile', (select case when count(*) >= 3 then round(100.0 * count(*) filter (where score::numeric / total < t.score::numeric / nullif(t.total, 0)) / count(*)) end from peers),
      'questions', coalesce((select jsonb_agg(jsonb_build_object('question_id', m.question_id, 'correct', m.is_correct,
                     'time_sec', round(m.time_ms / 1000.0, 1),
                     'community_pct', case when q.n >= 3 then round(100 * q.pct) end,
                     'community_avg_sec', case when q.n >= 3 then round(q.ms / 1000.0, 1) end))
                   from mine m left join q using (question_id)), '[]'::jsonb),
      'beat_the_crowd', (select count(*) from mine m join q using (question_id) where q.n >= 3 and m.is_correct and q.pct < 0.5),
      'missed_easy', (select count(*) from mine m join q using (question_id) where q.n >= 3 and not m.is_correct and q.pct >= 0.7),
      'slow', (select count(*) from mine m join q using (question_id) where q.n >= 3 and m.time_ms > 2 * q.ms)));
end $$;

-- ───────────────────────── Best weekly XP rank (badges) ─────────────────────────
create table if not exists cbt.xp_week_best (
  user_id    uuid primary key,
  best_rank  int not null
);
alter table cbt.xp_week_best enable row level security;
revoke all on cbt.xp_week_best from anon, authenticated;

-- The live computation, unchanged (admins left out, see 20261204170000).
create or replace function cbt._best_week_rank_live(p_uid uuid, p_now timestamptz default now()) returns int
language sql stable security definer set search_path = cbt, pg_temp as $$
  with ev as (select user_id, cbt.week_start(at) wk, xp, at from cbt._xp_events(null) where at < cbt.week_start(p_now) and not cbt._board_hidden(user_id)),
  w as (select user_id, wk, row_number() over (partition by wk order by sum(xp) desc, max(at) asc) rnk
        from ev group by user_id, wk having sum(xp) > 0)
  select min(rnk)::int from w where user_id = p_uid
$$;
revoke execute on function cbt._best_week_rank_live(uuid, timestamptz) from public, anon, authenticated;

-- Saved table when it covers the same past weeks as p_now; otherwise computed live.
create or replace function cbt._best_week_rank(p_uid uuid, p_now timestamptz default now()) returns int
language plpgsql stable security definer set search_path = cbt, pg_temp as $$
begin
  if (cbt._cached('xp_week_best', interval '8 days') ->> 'week_start')::timestamptz = cbt.week_start(p_now) then
    return (select nullif(best_rank, 2147483647) from cbt.xp_week_best where user_id = p_uid);
  end if;
  return cbt._best_week_rank_live(p_uid, p_now);
end $$;

create or replace function cbt.refresh_xp_week_best() returns int
language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
declare v_week timestamptz := cbt.week_start(now()); n int;
begin
  if (cbt._cached('xp_week_best', interval '8 days') ->> 'week_start')::timestamptz = v_week then return 0; end if;
  with ev as (select user_id, cbt.week_start(at) wk, xp, at from cbt._xp_events(null) where at < v_week and not cbt._board_hidden(user_id)),
  w as (select user_id, row_number() over (partition by wk order by sum(xp) desc, max(at) asc) rnk
        from ev group by user_id, wk having sum(xp) > 0),
  b as (select user_id, min(rnk)::int best from w group by user_id)
  insert into cbt.xp_week_best (user_id, best_rank) select user_id, best from b
  on conflict (user_id) do update set best_rank = excluded.best_rank;
  get diagnostics n = row_count;
  -- an admin saved before being hidden from boards is not ranked any more (same answer as the live computation)
  update cbt.xp_week_best x set best_rank = 2147483647 where cbt._board_hidden(x.user_id) and best_rank <> 2147483647;
  insert into cbt.cached_json (key, value, built_at) values ('xp_week_best', jsonb_build_object('week_start', v_week), now())
  on conflict (key) do update set value = excluded.value, built_at = excluded.built_at;
  return n;
end $$;
revoke execute on function cbt.refresh_xp_week_best() from public, anon, authenticated;

-- ───────────────────────── Refresh job ─────────────────────────
create or replace function cbt.refresh_cached_json() returns void
language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
begin
  insert into cbt.cached_json (key, value, built_at) values
    ('catalog', cbt._catalog_build(), now()), ('bank_count', cbt._bank_count_build(), now()), ('community', cbt._community_build(), now())
  on conflict (key) do update set value = excluded.value, built_at = excluded.built_at;
  perform cbt.refresh_xp_week_best();
end $$;
revoke execute on function cbt.refresh_cached_json() from public, anon, authenticated;
alter function cbt.refresh_cached_json() set jit = off;

select cron.schedule('kairo-refresh-cached', '*/30 * * * *', $c$select cbt.refresh_cached_json()$c$);
