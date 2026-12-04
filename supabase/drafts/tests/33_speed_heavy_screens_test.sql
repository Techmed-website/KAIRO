-- Behaviour tests for 20261204180000_cbt_speed_heavy_screens: the saved/faster versions give exactly the same answers
-- as the original computations. Run last (uses the attempts every earlier suite left behind).
\set ON_ERROR_STOP on
set client_min_messages = warning;
reset role;
create or replace function pg_temp.check(ok boolean, msg text) returns void language plpgsql as
$$ begin if not coalesce(ok, false) then raise exception 'FAIL: %', msg; end if; raise notice 'ok  %', msg; end $$;

-- The original attempt_analysis (before this migration), as the reference.
create or replace function pg_temp.old_analysis(p_attempt uuid) returns jsonb language plpgsql stable as $$
declare t cbt.attempts;
begin
  select * into t from cbt.attempts where id = p_attempt and status = 'final';
  if t.id is null then return null; end if;
  return (
    with mine as (select * from cbt._answers('-infinity') where attempt_id = t.id),
    others as (select e.* from cbt._answers(now() - interval '180 days') e
               where e.user_id <> t.user_id and e.question_id in (select question_id from mine)),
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
                     'community_avg_sec', case when q.n >= 3 then round(q.ms / 1000.0, 1) end) order by m.question_id)
                   from mine m left join q using (question_id)), '[]'::jsonb),
      'beat_the_crowd', (select count(*) from mine m join q using (question_id) where q.n >= 3 and m.is_correct and q.pct < 0.5),
      'missed_easy', (select count(*) from mine m join q using (question_id) where q.n >= 3 and not m.is_correct and q.pct >= 0.7),
      'slow', (select count(*) from mine m join q using (question_id) where q.n >= 3 and m.time_ms > 2 * q.ms)));
end $$;
-- the new one, with question rows sorted the same way for comparison
create or replace function pg_temp.new_analysis(p_attempt uuid) returns jsonb language plpgsql as $$
declare j jsonb; u uuid := (select user_id from cbt.attempts where id = p_attempt);
begin
  perform set_config('request.jwt.claim.sub', u::text, true);
  j := cbt.attempt_analysis(p_attempt);
  if j is null then return null; end if;
  return j || jsonb_build_object('questions', coalesce((select jsonb_agg(x order by x ->> 'question_id') from jsonb_array_elements(j -> 'questions') x), '[]'::jsonb));
end $$;

-- The original my_analysis (live definition before this migration), as the reference. Only change: the same
-- tie-breaks as the new one (the original left the order of equal topics and subjects to chance).
create or replace function pg_temp.old_my_analysis() returns jsonb language sql stable as $$
  with mine as (select * from cbt._answers('-infinity') where user_id = auth.uid()),
  everyone as (select * from cbt._answers(now() - interval '180 days')),
  e_subj as (select subject_code, avg(is_correct::int) pct, avg(time_ms) ms from everyone group by subject_code),
  e_topic as (select topic_id, avg(is_correct::int) pct, avg(time_ms) ms, count(*) n from everyone group by topic_id),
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
                 'community_pct', (select round(100 * avg(is_correct::int), 1) from everyone),
                 'community_avg_sec', (select round(avg(time_ms) / 1000.0, 1) from everyone)) from mine),
    'subjects', coalesce((select jsonb_agg(jsonb_build_object('code', s.subject_code, 'answered', s.n, 'correct', s.c,
                   'pct', round(100.0 * s.c / s.n, 1), 'avg_sec', round(s.ms / 1000.0, 1),
                   'community_pct', round(100 * e.pct, 1), 'community_avg_sec', round(e.ms / 1000.0, 1)) order by s.n desc, s.subject_code)
                 from subj s left join e_subj e using (subject_code)), '[]'::jsonb),
    'topics', coalesce((select jsonb_agg(jsonb_build_object('topic_id', t.topic_id, 'name', tp.name, 'subject', t.subject_code,
                   'answered', t.n, 'correct', t.c, 'pct', round(100.0 * t.c / t.n, 1), 'avg_sec', round(t.ms / 1000.0, 1),
                   'community_pct', case when e.n >= 20 then round(100 * e.pct, 1) end,
                   'community_avg_sec', case when e.n >= 20 then round(e.ms / 1000.0, 1) end,
                   'last_at', t.last_at) order by t.n desc, t.topic_id)
                 from topic t join cbt.topics tp on tp.id = t.topic_id left join e_topic e using (topic_id)), '[]'::jsonb),
    'weeks', coalesce((select jsonb_agg(jsonb_build_object('week', wk, 'answered', n, 'pct', round(100 * pct, 1),
                 'avg_sec', round(ms / 1000.0, 1)) order by wk) from weeks), '[]'::jsonb),
    'next', (select jsonb_build_object('topic_id', t.topic_id, 'name', tp.name, 'subject', t.subject_code, 'pct', round(100.0 * t.c / t.n, 1))
             from topic t join cbt.topics tp on tp.id = t.topic_id
             order by (t.n >= 10) desc, (t.c::numeric / t.n) asc, t.n desc, t.topic_id limit 1)
  ) end $$;
set client_min_messages = notice;

select pg_temp.check((select count(*) from cbt.attempts where status = 'final') >= 5, 'enough attempts to compare');
select pg_temp.check(not exists (
  select 1 from cbt.attempts t where t.status = 'final' and pg_temp.new_analysis(t.id) is distinct from pg_temp.old_analysis(t.id)),
  'result-screen analysis is identical to the original for every attempt');

-- my_analysis: same answer live (nothing saved) and from the saved community averages
create temp table live_a as select p.id, (select pg_temp.old_my_analysis() from (select set_config('request.jwt.claim.sub', p.id::text, false)) s) j
  from cbt.profiles p where exists (select 1 from cbt.attempts t where t.user_id = p.id and t.status = 'final');
select pg_temp.check((select bool_or(j is not null) from live_a), 'progress analysis computed');
select pg_temp.check(not exists (
  select 1 from live_a l where (select cbt.my_analysis() from (select set_config('request.jwt.claim.sub', l.id::text, false)) s) is distinct from l.j),
  'progress analysis identical to the original (computed live): ' || coalesce((select string_agg(distinct k, ',') from live_a l,
     lateral (select cbt.my_analysis() n from (select set_config('request.jwt.claim.sub', l.id::text, false)) s) x, jsonb_object_keys(l.j) k
     where l.j -> k is distinct from x.n -> k), 'none'));
select pg_temp.check(cbt._cached('catalog', interval '1 hour') is null, 'nothing saved yet');
select cbt.refresh_cached_json();
select pg_temp.check(cbt._cached('catalog', interval '1 hour') = cbt._catalog_build() and cbt.catalog() = cbt._catalog_build(), 'catalog served from the saved copy, identical');
select pg_temp.check(cbt.bank_count() = cbt._bank_count_build(), 'bank count served from the saved copy, identical');
select pg_temp.check(not exists (
  select 1 from live_a l where (select cbt.my_analysis() from (select set_config('request.jwt.claim.sub', l.id::text, false)) s) is distinct from l.j),
  'progress analysis identical to the original (saved community averages)');

-- best weekly rank: saved table gives the live answer for everyone
select pg_temp.check((cbt._cached('xp_week_best', interval '1 hour') ->> 'week_start')::timestamptz = cbt.week_start(now()), 'weekly ranks saved for this week');
select pg_temp.check(not exists (select 1 from cbt.profiles p where cbt._best_week_rank(p.id) is distinct from cbt._best_week_rank_live(p.id)),
  'saved best weekly rank equals the live computation for every student');
select pg_temp.check(cbt._best_week_rank(p.id, now() - interval '30 days') is not distinct from cbt._best_week_rank_live(p.id, now() - interval '30 days'), 'other dates still computed live')
  from (select id from cbt.profiles limit 1) p;
select pg_temp.check(cbt.refresh_xp_week_best() = 0, 'weekly refresh runs once per week');
select pg_temp.check(exists (select 1 from cron.job where jobname = 'kairo-refresh-cached'), 'refresh job scheduled');
reset role;
