-- RAPID FIRE (10 Dec 2026): an endless speed-and-accuracy run.
--
-- How a run works, in plain words:
--   * Each question has its own countdown. It starts at 40 s (UTME pace) and gets shorter as you climb levels.
--   * Every 10 correct answers = one level up. Points for a correct answer = (10 + up to 10 for speed) x your level.
--   * A wrong answer or running out of time costs a life. 3 lives. You also get 2 free skips per run.
--   * The run ends when the lives are gone, or after 180 questions (the full UTME distance).
--
-- Fairness: the answer key never goes to the phone during a run. The phone sends each answer to cbt.rf_move, the
-- server marks it and keeps the score, lives, level and clock (table cbt.rf_runs). The weekly board reads only that.
--
-- To change the rules, edit the single row in cbt.rf_config (Supabase table editor). No code change needed.
-- Before running: 20261210115900 adds the enum value (alter type cbt.assessment_type add value 'rapid_fire').

-- ---------------------------------------------------------------- rules (one row, editable in the table editor)
create table if not exists cbt.rf_config (
  id boolean primary key default true check (id),
  lives int not null default 3,                -- misses allowed before the run ends
  free_skips int not null default 2,           -- skips that cost nothing
  start_clock_sec int not null default 40,     -- level 1 clock (UTME pace: 180 questions in 2 hours)
  clock_step_sec int not null default 3,       -- clock gets this much shorter every level
  min_clock_sec int not null default 15,       -- never shorter than this
  correct_per_level int not null default 10,   -- correct answers needed to go up a level
  base_points int not null default 10,         -- points for a correct answer (before the level multiplier)
  fast_bonus_points int not null default 10,   -- extra points for speed: full bonus at 0 s, none at the buzzer
  xp_per_level int not null default 5,         -- bonus XP for each level climbed on your best run of the day
  xp_day_cap int not null default 40,          -- most bonus XP Rapid Fire can give in a day
  run_length int not null default 180,         -- questions in a run (the full UTME paper)
  updated_at timestamptz not null default now()
);
insert into cbt.rf_config (id) values (true) on conflict do nothing;
alter table cbt.rf_config enable row level security;
comment on table cbt.rf_config is 'Rapid Fire rules. One row. Change a number here and the next run uses it.';

-- ---------------------------------------------------------------- one row per run: the server's copy of the game
create table if not exists cbt.rf_runs (
  attempt_id uuid primary key references cbt.attempts(id) on delete cascade,
  user_id uuid not null,
  assessment_id uuid not null references cbt.assessments(id) on delete cascade,
  challenge_of uuid references cbt.attempts(id) on delete set null,  -- the run this one is trying to beat
  subjects text[] not null default '{}',
  total int not null,                       -- questions available in this run
  pos int not null default 0,               -- questions dealt with so far
  correct int not null default 0,
  wrong int not null default 0,
  timeouts int not null default 0,
  skips int not null default 0,
  points int not null default 0,
  level int not null default 1,
  streak int not null default 0,
  best_streak int not null default 0,
  fast int not null default 0,              -- correct answers in the first half of the clock
  correct_ms bigint not null default 0,     -- time spent on correct answers (for the average speed)
  total_ms bigint not null default 0,
  suspect int not null default 0,           -- moves whose phone time is far below the server's own clock
  moves jsonb not null default '[]',        -- [{q, o: c|w|t|s, ms, pts}] in order
  last_at timestamptz not null default now(),
  started_at timestamptz not null default now(),
  ended_at timestamptz,
  end_reason text,                          -- lives | finished | stopped | left
  counts boolean not null default true      -- goes on the weekly board (own fresh run, signed-in, clean)
);
create index if not exists rf_runs_user_idx on cbt.rf_runs (user_id, started_at desc);
create index if not exists rf_runs_board_idx on cbt.rf_runs (ended_at desc) where counts;
create index if not exists rf_runs_challenge_idx on cbt.rf_runs (challenge_of) where challenge_of is not null;
alter table cbt.rf_runs enable row level security;
comment on table cbt.rf_runs is 'Rapid Fire runs. The server keeps score here, one answer at a time (cbt.rf_move). Answers also go to attempt_answers, so XP, streaks, topic stats and review work as usual.';

-- ---------------------------------------------------------------- helpers
create or replace function cbt._rf_cfg() returns cbt.rf_config
language sql stable security definer set search_path to 'cbt', 'pg_temp'
as $$ select * from cbt.rf_config where id $$;

create or replace function cbt._rf_clock(p_level int) returns int
language sql stable security definer set search_path to 'cbt', 'pg_temp'
as $$ select greatest(c.min_clock_sec, c.start_clock_sec - c.clock_step_sec * (greatest(p_level, 1) - 1)) from cbt.rf_config c where c.id $$;

create or replace function cbt._rf_name(p_user uuid) returns text
language sql stable security definer set search_path to 'cbt', 'pg_temp'
as $$
  select coalesce(nullif(split_part(btrim(pr.full_name), ' ', 1)
           || coalesce(' ' || left(nullif(split_part(btrim(pr.full_name), ' ', 2), ''), 1) || '.', ''), ''), 'Builder')
  from (select 1) x left join cbt.profiles pr on pr.id = p_user
$$;

/** What the phone needs to draw the game: everything except the answers. */
create or replace function cbt._rf_state(r cbt.rf_runs) returns jsonb
language sql stable security definer set search_path to 'cbt', 'pg_temp'
as $$
  select jsonb_build_object(
    'attempt_id', r.attempt_id, 'pos', r.pos, 'total', r.total,
    'correct', r.correct, 'wrong', r.wrong, 'timeouts', r.timeouts, 'skips', r.skips,
    'skips_left', greatest(c.free_skips - r.skips, 0),
    'lives', c.lives, 'lives_left', greatest(c.lives - r.wrong - r.timeouts, 0),
    'points', r.points, 'level', r.level, 'clock_sec', cbt._rf_clock(r.level),
    'next_level_at', r.level * c.correct_per_level,
    'streak', r.streak, 'best_streak', r.best_streak, 'fast', r.fast,
    'avg_correct_ms', case when r.correct > 0 then (r.correct_ms / r.correct)::int end,
    'elapsed_ms', case when r.ended_at is null then (extract(epoch from (now() - r.last_at)) * 1000)::int end,
    'ended', r.ended_at is not null, 'end_reason', r.end_reason, 'counts', r.counts,
    'challenge_of', r.challenge_of, 'subjects', to_jsonb(r.subjects))
  from cbt.rf_config c where c.id
$$;

/** End a run and close its attempt (so streak, XP and topic stats pick it up). Safe to call twice. */
create or replace function cbt._rf_end(p_attempt uuid, p_reason text) returns void
language plpgsql security definer set search_path to 'cbt', 'pg_temp'
as $$
declare r cbt.rf_runs; t cbt.attempts; v_flag boolean; v_answered int; ic cbt.integrity_config;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_attempt::text, 0));
  select * into t from cbt.attempts where id = p_attempt for update;
  if t.id is null then return; end if;
  select * into r from cbt.rf_runs where attempt_id = p_attempt for update;
  select * into ic from cbt.integrity_config where id;
  if r.attempt_id is not null and r.ended_at is null then
    v_flag := exists (select 1 from cbt.attempt_focus f where f.attempt_id = p_attempt
                      and (f.auto_submitted or f.leaves >= coalesce(ic.max_leaves, 3)));
    update cbt.rf_runs set ended_at = now(), end_reason = p_reason,
           counts = counts and p_reason <> 'left' and not v_flag and suspect < 3
    where attempt_id = p_attempt returning * into r;
  end if;
  if t.status <> 'in_progress' then return; end if;
  select count(*) into v_answered from cbt.attempt_answers where attempt_id = p_attempt and selected_option is not null;
  if r.attempt_id is null or v_answered < 5 then
    -- Fewer than 5 answers is not a study session: it does not count for the streak or XP (the review still opens).
    update cbt.attempts set status = 'rejected', reject_reason = 'rapid_fire_too_short', counts_for_rank = false,
           score = coalesce(r.correct, 0), total = coalesce(r.pos, 0), submitted_at = now(), server_received_at = now(),
           duration_sec = coalesce(r.total_ms, 0) / 1000
    where id = p_attempt;
    return;
  end if;
  update cbt.attempts set status = 'final', score = r.correct, total = r.pos, submitted_at = now(),
         duration_sec = (r.total_ms / 1000)::int, server_received_at = now()
  where id = p_attempt;
  insert into cbt.topic_stats (user_id, topic_id, attempted, correct, last_attempt_at)
  select t.user_id, v.topic_id, count(*), count(*) filter (where aa.is_correct), now()
  from cbt.attempt_answers aa
  join cbt.question_versions v on v.question_id = aa.question_id and v.version = aa.question_version
  where aa.attempt_id = p_attempt and aa.selected_option is not null and v.topic_id is not null
  group by v.topic_id
  on conflict (user_id, topic_id) do update
    set attempted = topic_stats.attempted + excluded.attempted, correct = topic_stats.correct + excluded.correct,
        last_attempt_at = excluded.last_attempt_at;
end $$;

-- ---------------------------------------------------------------- create a run (fresh, or a copy of a friend's run)
create or replace function cbt.create_rapid_fire(p jsonb) returns jsonb
language plpgsql security definer set search_path to 'cbt', 'pg_temp'
as $$
declare
  uid uuid := auth.uid(); c cbt.rf_config := cbt._rf_cfg();
  v_src uuid := nullif(p ->> 'challenge', '')::uuid; src cbt.rf_runs;
  v_codes text[]; v_ids smallint[]; v_a uuid; v_n int; v_per int; x record;
begin
  if uid is null then raise exception 'not signed in' using errcode = '28000'; end if;
  perform cbt.ensure_profile();
  if (select count(*) from cbt.assessments where personal and created_by = uid and created_at > now() - interval '1 hour') >= 60 then
    raise exception 'too many practice sessions; try again later' using errcode = '54000';
  end if;
  -- Starting a new run ends any unfinished one (its points stand).
  for x in select attempt_id from cbt.rf_runs where user_id = uid and ended_at is null loop
    perform cbt._rf_end(x.attempt_id, 'stopped');
  end loop;

  if v_src is not null then
    select * into src from cbt.rf_runs where attempt_id = v_src;
    if src.attempt_id is null then raise exception 'this challenge link is not valid' using errcode = 'P0002'; end if;
    v_codes := src.subjects;
  else
    v_codes := array(select distinct upper(jsonb_array_elements_text(coalesce(p -> 'subjects', '[]'::jsonb))));
    if cardinality(v_codes) not between 1 and 4 then raise exception 'pick 1 to 4 subjects' using errcode = '22023'; end if;
  end if;
  v_ids := array(select id from cbt.subjects where code = any(v_codes));
  if cardinality(v_ids) <> cardinality(v_codes) then raise exception 'unknown subject' using errcode = '22023'; end if;

  insert into cbt.assessments (type, title, time_limit_sec, opens_at, attempts_allowed, answers_visibility, ranked,
                               offline_allowed, status, created_by, personal, guests_allowed, result_config)
  values ('rapid_fire', case when v_src is null then 'Rapid Fire' else 'Rapid Fire challenge' end, null, now(), 1,
          'after_submit', false, false, 'live', uid, true, true,
          jsonb_build_object('mode', 'rapid_fire', 'subjects', to_jsonb(v_codes), 'challenge_of', v_src))
  returning id into v_a;

  if v_src is not null then
    -- Same questions, same order: a fair head-to-head.
    insert into cbt.assessment_questions (assessment_id, question_id, question_version, position)
    select v_a, ap.question_id, ap.question_version, ap.position from cbt._attempt_paper(v_src) ap;
  else
    -- Questions you have not seen first, random within; subjects take turns; no comprehension passages (too long
    -- for a shot clock); a question and its twin count once.
    v_per := ceil(c.run_length::numeric / cardinality(v_ids));
    insert into cbt.assessment_questions (assessment_id, question_id, question_version, position)
    select v_a, id, version, row_number() over (order by rn, tie)
    from (
      select k.*, row_number() over (partition by k.subject_id order by k.rk) rn, random() tie
      from (
        select distinct on (coalesce(q.twin_key, q.id::text)) q.id, q.version, q.subject_id,
               (m.twin_key is not null)::int + random() rk
        from cbt.questions q
        left join (select distinct q2.twin_key from cbt.attempts t2
                   join cbt.attempt_answers aa on aa.attempt_id = t2.id
                   join cbt.questions q2 on q2.id = aa.question_id
                   where t2.user_id = uid and q2.subject_id = any(v_ids)) m on m.twin_key = q.twin_key
        where q.status = 'published' and q.subject_id = any(v_ids) and q.passage_id is null
        order by coalesce(q.twin_key, q.id::text), random()
      ) k
    ) z
    where rn <= v_per
    order by rn, tie
    limit c.run_length;
  end if;
  get diagnostics v_n = row_count;
  if v_n = 0 then raise exception 'no questions match these choices' using errcode = 'P0002'; end if;
  return jsonb_build_object('assessment_id', v_a, 'question_count', v_n, 'title',
                            case when v_src is null then 'Rapid Fire' else 'Rapid Fire challenge' end);
end $$;

/** Called once the attempt has started (and again on resume): creates the server's copy of the run. */
create or replace function cbt.rf_begin(p_attempt uuid) returns jsonb
language plpgsql security definer set search_path to 'cbt', 'pg_temp'
as $$
declare uid uuid := auth.uid(); t cbt.attempts; a cbt.assessments; r cbt.rf_runs;
begin
  select * into t from cbt.attempts where id = p_attempt and user_id = uid;
  if t.id is null then raise exception 'run not found' using errcode = 'P0002'; end if;
  select * into a from cbt.assessments where id = t.assessment_id;
  if a.type <> 'rapid_fire' then raise exception 'not a Rapid Fire run' using errcode = '22023'; end if;
  insert into cbt.rf_runs (attempt_id, user_id, assessment_id, challenge_of, subjects, total, counts)
  values (t.id, uid, a.id, nullif(a.result_config ->> 'challenge_of', '')::uuid,
          array(select jsonb_array_elements_text(coalesce(a.result_config -> 'subjects', '[]'::jsonb))),
          (select count(*) from cbt._attempt_paper(t.id)),
          not cbt.is_guest() and nullif(a.result_config ->> 'challenge_of', '') is null)
  on conflict (attempt_id) do nothing;
  select * into r from cbt.rf_runs where attempt_id = t.id;
  if r.ended_at is null and t.status <> 'in_progress' then
    perform cbt._rf_end(t.id, 'stopped');
    select * into r from cbt.rf_runs where attempt_id = t.id;
  end if;
  return cbt._rf_state(r);
end $$;

/**
 * One move: an answer (p_choice A-E), a skip (p_skip) or the clock ran out (neither). The server marks it.
 * The phone's time is used for speed, but a move that came in later than the clock allows counts as out of time.
 * Repeating the same move (network retry) is harmless: it returns the current state.
 */
create or replace function cbt.rf_move(p_attempt uuid, p_question uuid, p_choice text, p_skip boolean, p_time_ms int) returns jsonb
language plpgsql security definer set search_path to 'cbt', 'pg_temp'
as $$
declare
  uid uuid := auth.uid(); c cbt.rf_config := cbt._rf_cfg(); ic cbt.integrity_config; r cbt.rf_runs;
  v_q record; v_key char(1); v_clock_ms int; v_server_ms int; v_ms int; v_out text; v_pts int := 0; v_lvl_before int;
  v_sel char(1) := nullif(upper(btrim(coalesce(p_choice, ''))), '')::char(1);
begin
  select * into ic from cbt.integrity_config where id;
  perform pg_advisory_xact_lock(hashtextextended(p_attempt::text, 0));
  select * into r from cbt.rf_runs where attempt_id = p_attempt and user_id = uid for update;
  if r.attempt_id is null then raise exception 'run not found' using errcode = 'P0002'; end if;
  if r.ended_at is not null then return cbt._rf_state(r) || jsonb_build_object('outcome', null); end if;

  select ap.question_id, ap.question_version into v_q from cbt._attempt_paper(p_attempt) ap where ap.position = r.pos + 1;
  if v_q.question_id is null then
    perform cbt._rf_end(p_attempt, 'finished');
    select * into r from cbt.rf_runs where attempt_id = p_attempt;
    return cbt._rf_state(r) || jsonb_build_object('outcome', null);
  end if;
  if v_q.question_id <> p_question then
    -- A retry of a move the server already has, or the phone is out of step: send back where the run really is.
    return cbt._rf_state(r) || jsonb_build_object('outcome', null, 'resync', true);
  end if;

  v_clock_ms := cbt._rf_clock(r.level) * 1000;
  v_server_ms := (extract(epoch from (now() - r.last_at)) * 1000)::int;
  v_ms := greatest(coalesce(p_time_ms, 0), 0);
  if v_server_ms - v_ms > 20000 then r.suspect := r.suspect + 1; end if;  -- phone says much faster than the server saw

  if v_ms > v_clock_ms + 1500 then v_out := 't'; v_sel := null;
  elsif coalesce(p_skip, false) and r.skips < c.free_skips then v_out := 's'; v_sel := null;
  elsif v_sel is null or v_sel not in ('A', 'B', 'C', 'D', 'E') then v_out := 't'; v_sel := null;
  else
    select v.correct_option into v_key from cbt.question_versions v where v.question_id = v_q.question_id and v.version = v_q.question_version;
    v_out := case when v_sel = v_key then 'c' else 'w' end;
  end if;
  v_ms := least(v_ms, v_clock_ms);

  insert into cbt.attempt_answers (attempt_id, question_id, question_version, selected_option, is_correct, time_ms, flagged)
  values (p_attempt, v_q.question_id, v_q.question_version, v_sel, v_out = 'c', v_ms, false)
  on conflict (attempt_id, question_id) do nothing;

  v_lvl_before := r.level;
  if v_out = 'c' then
    v_pts := case when v_ms < coalesce(ic.min_answer_ms, 0) then 0
                  else (c.base_points + round(c.fast_bonus_points * greatest(0, 1 - v_ms::numeric / v_clock_ms)))::int * r.level end;
    r.correct := r.correct + 1; r.points := r.points + v_pts; r.streak := r.streak + 1;
    r.best_streak := greatest(r.best_streak, r.streak); r.correct_ms := r.correct_ms + v_ms;
    if v_ms * 2 <= v_clock_ms then r.fast := r.fast + 1; end if;
    r.level := 1 + r.correct / greatest(c.correct_per_level, 1);
  elsif v_out = 'w' then r.wrong := r.wrong + 1; r.streak := 0;
  elsif v_out = 't' then r.timeouts := r.timeouts + 1; r.streak := 0;
  else r.skips := r.skips + 1;
  end if;

  update cbt.rf_runs set pos = r.pos + 1, correct = r.correct, wrong = r.wrong, timeouts = r.timeouts, skips = r.skips,
         points = r.points, level = r.level, streak = r.streak, best_streak = r.best_streak, fast = r.fast,
         correct_ms = r.correct_ms, total_ms = r.total_ms + v_ms, suspect = r.suspect, last_at = now(),
         moves = r.moves || jsonb_build_array(jsonb_build_object('q', v_q.question_id, 'o', v_out, 'ms', v_ms, 'pts', v_pts))
  where attempt_id = p_attempt returning * into r;

  if r.wrong + r.timeouts >= c.lives then perform cbt._rf_end(p_attempt, 'lives');
  elsif r.pos >= r.total then perform cbt._rf_end(p_attempt, 'finished');
  end if;
  select * into r from cbt.rf_runs where attempt_id = p_attempt;
  return cbt._rf_state(r) || jsonb_build_object('outcome', v_out, 'gained', v_pts, 'level_up', r.level > v_lvl_before);
end $$;

/** End the run now: 'stopped' (the student chose to) or 'left' (left the screen too often: not on the board). */
create or replace function cbt.rf_quit(p_attempt uuid, p_reason text default 'stopped') returns jsonb
language plpgsql security definer set search_path to 'cbt', 'pg_temp'
as $$
declare r cbt.rf_runs;
begin
  if not exists (select 1 from cbt.rf_runs where attempt_id = p_attempt and user_id = auth.uid()) then
    raise exception 'run not found' using errcode = 'P0002';
  end if;
  perform cbt._rf_end(p_attempt, case when p_reason = 'left' then 'left' else 'stopped' end);
  select * into r from cbt.rf_runs where attempt_id = p_attempt;
  return cbt._rf_state(r);
end $$;

-- ---------------------------------------------------------------- weekly board (best run per student)
create or replace function cbt._rf_board(p_uid uuid, p_period text, p_limit int) returns jsonb
language sql stable security definer set search_path to 'cbt', 'pg_temp'
as $$
  with w as (select case when p_period = 'all' then '-infinity'::timestamptz else cbt.week_start(now()) end s),
  best as (
    select distinct on (r.user_id) r.user_id, r.points, r.level, r.correct, r.ended_at
    from cbt.rf_runs r, w
    where r.counts and r.ended_at is not null and r.ended_at >= w.s and r.challenge_of is null and r.points > 0
      and not cbt._board_hidden(r.user_id)
    order by r.user_id, r.points desc, r.ended_at asc
  ), ranked as (select *, row_number() over (order by points desc, ended_at asc) rnk from best)
  select jsonb_build_object(
    'period', p_period, 'starts_at', case when p_period = 'all' then null else (select s from w) end,
    'participants', (select count(*) from ranked),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('rank', rnk, 'name', cbt._rf_name(user_id), 'points', points,
                        'level', level, 'correct', correct, 'is_me', user_id = p_uid) order by rnk)
                      from ranked where rnk <= least(greatest(coalesce(p_limit, 20), 1), 100)), '[]'::jsonb),
    'me', (select jsonb_build_object('rank', rnk, 'points', points, 'level', level) from ranked where user_id = p_uid))
$$;

create or replace function cbt.rf_board(p_period text default 'week', p_limit int default 20) returns jsonb
language sql stable security definer set search_path to 'cbt', 'pg_temp'
as $$ select case when auth.uid() is null or p_period not in ('week', 'all') then null
                  else cbt._rf_board(auth.uid(), p_period, p_limit) end $$;

-- ---------------------------------------------------------------- the Rapid Fire home screen
create or replace function cbt.rf_home() returns jsonb
language sql stable security definer set search_path to 'cbt', 'pg_temp'
as $$
  with mine as (select * from cbt.rf_runs where user_id = auth.uid())
  select jsonb_build_object(
    'rules', (select to_jsonb(c) - 'id' - 'updated_at' from cbt.rf_config c where c.id),
    'best_all', (select max(points) from mine where ended_at is not null),
    'best_week', (select max(points) from mine where ended_at >= cbt.week_start(now())),
    'best_level', (select max(level) from mine where ended_at is not null),
    'runs', (select count(*) from mine where ended_at is not null),
    'last_subjects', (select to_jsonb(subjects) from mine where challenge_of is null order by started_at desc limit 1),
    'unfinished', (select m.attempt_id from mine m join cbt.attempts t on t.id = m.attempt_id
                   where m.ended_at is null and t.status = 'in_progress' order by m.started_at desc limit 1),
    'board', cbt._rf_board(auth.uid(), 'week', 5))
  where auth.uid() is not null
$$;

-- ---------------------------------------------------------------- result screen
create or replace function cbt.rf_result(p_attempt uuid) returns jsonb
language sql stable security definer set search_path to 'cbt', 'pg_temp'
as $$
  with r as (select * from cbt.rf_runs where attempt_id = p_attempt and (user_id = auth.uid() or cbt.is_staff())),
  prev as (select max(o.points) best from cbt.rf_runs o, r
           where o.user_id = r.user_id and o.attempt_id <> r.attempt_id and o.ended_at is not null and o.started_at < r.started_at),
  skips as (
    select (m ->> 'q')::uuid q from r, jsonb_array_elements(r.moves) m where m ->> 'o' = 's'
  ), should as (
    select s.q from skips s
    join cbt.attempt_answers aa on aa.attempt_id = p_attempt and aa.question_id = s.q
    join cbt.question_versions v on v.question_id = aa.question_id and v.version = aa.question_version
    join r on true
    join cbt.topic_stats ts on ts.user_id = r.user_id and ts.topic_id = v.topic_id
    where ts.attempted >= 5 and ts.correct::numeric / ts.attempted >= 0.6
  ), board as (select cbt._rf_board(r.user_id, 'week', 1) b from r)
  select cbt._rf_state(r) || jsonb_build_object(
    'moves', r.moves, 'name', cbt._rf_name(r.user_id),
    'best_before', (select best from prev),
    'is_record', r.points > 0 and r.points > coalesce((select best from prev), 0),
    'week', case when r.counts then (select jsonb_build_object('rank', b -> 'me' -> 'rank', 'participants', b -> 'participants',
                                                               'best', b -> 'me' -> 'points') from board) end,
    'should_try', coalesce((select jsonb_agg(q) from should), '[]'::jsonb),
    'opponent', (select jsonb_build_object('name', cbt._rf_name(o.user_id), 'points', o.points, 'level', o.level,
                                           'correct', o.correct, 'pos', o.pos, 'ended', o.ended_at is not null)
                 from cbt.rf_runs o where o.attempt_id = r.challenge_of),
    'challengers', (select coalesce(jsonb_agg(jsonb_build_object('name', cbt._rf_name(o.user_id), 'points', o.points,
                                                                 'beat', o.points > r.points) order by o.points desc), '[]'::jsonb)
                    from (select * from cbt.rf_runs o where o.challenge_of = r.attempt_id and o.ended_at is not null
                          order by o.points desc limit 10) o))
  from r
$$;

/** The "beat my score" landing: open to anyone with the link (no answers, first name only). */
create or replace function cbt.rf_challenge_card(p_attempt uuid) returns jsonb
language sql stable security definer set search_path to 'cbt', 'pg_temp'
as $$
  select jsonb_build_object('attempt_id', r.attempt_id, 'name', split_part(cbt._rf_name(r.user_id), ' ', 1),
         'points', r.points, 'level', r.level, 'correct', r.correct, 'pos', r.pos, 'best_streak', r.best_streak,
         'subjects', to_jsonb(r.subjects), 'ended', r.ended_at is not null,
         'avg_correct_ms', case when r.correct > 0 then (r.correct_ms / r.correct)::int end,
         'players', (select count(*) from cbt.rf_runs o where o.challenge_of = r.attempt_id and o.ended_at is not null))
  from cbt.rf_runs r where r.attempt_id = p_attempt
$$;

-- ---------------------------------------------------------------- XP: the further you climb, the more you earn
-- Answers in a run already earn the usual answer XP (same daily cap and 1.5 s minimum as everywhere). On top: xp_per_level
-- for each level climbed on your best run of the day, up to xp_day_cap. Runs ended by leaving the screen earn nothing extra.
create or replace function cbt._xp_events(p_uid uuid)
 returns table(user_id uuid, at timestamp with time zone, kind text, xp integer)
 language sql stable security definer set search_path to 'cbt', 'pg_temp'
as $function$
  with cfg as (select * from cbt.integrity_config where id),
  fa as (
    select t.id, t.user_id, t.assessment_id, t.score, t.total, t.server_received_at at_, t.duration_sec,
           (t.server_received_at at time zone 'Africa/Lagos')::date d, a.type::text atype
    from cbt.attempts t
    join cbt.assessments a on a.id = t.assessment_id
    join auth.users u on u.id = t.user_id
    where t.status = 'final' and t.server_received_at is not null and not coalesce(u.is_anonymous, false)
      and t.reject_reason is null
      and (p_uid is null or t.user_id = p_uid)
  ), ans as (
    select distinct on (fa.user_id, fa.d, aa.question_id) fa.id attempt_id, fa.user_id, fa.d, fa.at_, coalesce(aa.is_correct, false) ok
    from fa join cbt.attempt_answers aa on aa.attempt_id = fa.id
    where aa.selected_option is not null
      and coalesce(aa.time_ms, 0) >= coalesce((select min_answer_ms from cfg), 0)
    order by fa.user_id, fa.d, aa.question_id, fa.at_, fa.id
  ), per_att as (
    select attempt_id, user_id, d, min(at_) at_, sum(1 + 2 * ok::int)::int raw, count(*)::int n from ans group by 1, 2, 3
  ), capped as (
    select *, sum(raw) over (partition by user_id, d order by at_, attempt_id) cum from per_att
  ), cnt as (
    select fa.*,
      (select count(*) from cbt.attempt_answers aa where aa.attempt_id = fa.id and aa.selected_option is not null) answered,
      row_number() over (partition by fa.user_id, fa.assessment_id order by fa.at_, fa.id) nth
    from fa
  ), sess as (
    select c.user_id, c.at_, row_number() over (partition by c.user_id, c.d order by c.at_, c.id) k
    from cnt c join per_att p on p.attempt_id = c.id
    where c.nth = 1 and p.n >= 10 and c.atype not in ('daily_quiz', 'challenge', 'mock')
  ), mocks as (
    select user_id, at_, row_number() over (partition by user_id, d order by at_, id) k
    from cnt where atype = 'mock' and answered >= 120
      and coalesce(duration_sec, 0) >= answered * coalesce((select mock_min_sec_per_answer from cfg), 0)
  ), days as (
    select distinct on (user_id, d) user_id, at_ from fa order by user_id, d, at_
  ), rf as (
    select r.user_id, max(r.ended_at) at_, max(r.level) lvl
    from cbt.rf_runs r
    join fa on fa.id = r.attempt_id
    where r.ended_at is not null and r.end_reason is distinct from 'left'
    group by r.user_id, (r.ended_at at time zone 'Africa/Lagos')::date
  )
  select user_id, at_, 'answers', (least(cum, 300) - least(cum - raw, 300))::int from capped
  union all select user_id, at_, 'session', 10 from sess where k <= 5
  union all select user_id, at_, 'daily_quiz', 20 from cnt where nth = 1 and atype in ('daily_quiz', 'challenge')
  union all select user_id, at_, 'daily_quiz_strong', 10 from cnt where nth = 1 and atype in ('daily_quiz', 'challenge') and total > 0 and score >= 0.8 * total
  union all select user_id, at_, 'mock', 50 from mocks where k = 1
  union all select user_id, at_, 'day', 5 from days
  union all select rf.user_id, rf.at_, 'rapid_fire', least(c.xp_day_cap, c.xp_per_level * (rf.lvl - 1))::int
            from rf, cbt.rf_config c where c.id and rf.lvl > 1
  union all select ub.user_id, ub.earned_at, 'badge', 25 from cbt.user_badges ub join auth.users u on u.id = ub.user_id
            join cbt.badges b on b.code = ub.badge_code
            where not coalesce(u.is_anonymous, false) and (p_uid is null or ub.user_id = p_uid)
              and b.category is distinct from 'referral' $function$;

-- ---------------------------------------------------------------- founder dashboard: count Rapid Fire as its own feature
create or replace function cbt._fi_feature(p_type cbt.assessment_type, p_personal boolean, p_title text)
 returns text language sql immutable set search_path to 'cbt', 'pg_temp'
as $function$
  select case
    when p_type = 'rapid_fire' then 'rapid_fire'
    when not p_personal then case when p_type = 'daily_quiz' then 'daily_quiz' else 'challenge' end
    when p_type = 'mock' then 'mock'
    when p_title ~ '^(Retry|Review):' then 'review_retry'
    when p_title ~ '^[A-Z]{3} \d{4}$' then 'year_practice'
    when p_title ~ ' topic practice$' then 'topic_practice'
    else 'custom_practice' end $function$;

create or replace function cbt._fi_features()
 returns text[] language sql immutable set search_path to 'cbt', 'pg_temp'
as $function$ select array[
  'home','quiz_hub','daily_quiz','challenge','practice_hub','question_bank','topic_practice','year_practice','custom_practice',
  'mock','review_retry','offline','results','leaderboard','profile','planner','syllabus','onboarding','landing','rapid_fire'] $function$;

-- ---------------------------------------------------------------- who may call what
revoke all on function cbt._rf_cfg(), cbt._rf_clock(int), cbt._rf_name(uuid), cbt._rf_state(cbt.rf_runs),
  cbt._rf_end(uuid, text), cbt._rf_board(uuid, text, int) from public, anon, authenticated;
revoke all on function cbt.create_rapid_fire(jsonb), cbt.rf_begin(uuid), cbt.rf_move(uuid, uuid, text, boolean, int),
  cbt.rf_quit(uuid, text), cbt.rf_board(text, int), cbt.rf_home(), cbt.rf_result(uuid), cbt.rf_challenge_card(uuid) from public;
grant execute on function cbt.create_rapid_fire(jsonb), cbt.rf_begin(uuid), cbt.rf_move(uuid, uuid, text, boolean, int),
  cbt.rf_quit(uuid, text), cbt.rf_board(text, int), cbt.rf_home(), cbt.rf_result(uuid) to authenticated;
grant execute on function cbt.rf_challenge_card(uuid) to anon, authenticated;
