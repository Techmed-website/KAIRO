-- BOSS BATTLE (10 Dec 2026): a third Rapid Fire mode, aimed at the student's weak spots.
--   * One topic is the boss (KAIRO suggests the student's weakest; any topic can be picked). The boss has boss_hp HP.
--   * Every right answer is a hit. 3 lives, the same clock, points and skips as Rapid Fire. Questions come only from that
--     topic, unseen ones first.
--   * Win: the boss's HP reaches 0 (end_reason 'defeated'). Lose: lives gone. Either way the result screen teaches every
--     mistake and offers Flashcards on that topic.
--   * Off the Endless board (Endless only, as before). It counts for the streak, XP and topic stats like any run.
-- Built on the Rapid Fire engine: the server marks each answer, the key is never on the phone. Endless and Full paper
-- behave exactly as before.

alter table cbt.rf_config add column if not exists boss_hp int not null default 10 check (boss_hp between 3 and 50);
comment on column cbt.rf_config.boss_hp is 'Boss Battle: right answers needed to defeat a topic boss.';
alter table cbt.rf_runs add column if not exists boss_topic int references cbt.topics(id);
alter table cbt.rf_runs drop constraint if exists rf_runs_mode_check;
alter table cbt.rf_runs add constraint rf_runs_mode_check check (mode in ('endless', 'paper', 'boss'));
create index if not exists rf_runs_boss_idx on cbt.rf_runs (user_id, boss_topic) where boss_topic is not null;

/** Boss Battle: add p_n more questions from one topic (unseen first, no passages, no repeats within the run). */
create or replace function cbt._rf_draw_topic(p_assessment uuid, p_uid uuid, p_topic int, p_n int) returns int
language plpgsql security definer set search_path to 'cbt', 'pg_temp'
as $$
declare v_from int; v_n int;
begin
  select coalesce(max(position), 0) into v_from from cbt.assessment_questions where assessment_id = p_assessment;
  insert into cbt.assessment_questions (assessment_id, question_id, question_version, position)
  with used as (select distinct coalesce(q3.twin_key, q3.id::text) tk from cbt.assessment_questions x
                join cbt.questions q3 on q3.id = x.question_id where x.assessment_id = p_assessment),
  mine as (select distinct q2.twin_key from cbt.attempts t2 join cbt.attempt_answers aa on aa.attempt_id = t2.id
           join cbt.questions q2 on q2.id = aa.question_id where t2.user_id = p_uid and q2.topic_id = p_topic)
  select p_assessment, id, version, v_from + row_number() over (order by rk)
  from (
    select distinct on (coalesce(q.twin_key, q.id::text)) q.id, q.version, (m.twin_key is not null)::int + random() rk
    from cbt.questions q
    left join mine m on m.twin_key = q.twin_key
    left join used u on u.tk = coalesce(q.twin_key, q.id::text)
    where q.status = 'published' and q.topic_id = p_topic and q.passage_id is null and u.tk is null
    order by coalesce(q.twin_key, q.id::text), random()
  ) k
  order by rk
  limit p_n;
  get diagnostics v_n = row_count;
  return v_n;
end $$;
revoke all on function cbt._rf_draw_topic(uuid, uuid, int, int) from public, anon, authenticated;

create or replace function cbt._rf_state(r cbt.rf_runs) returns jsonb
language sql stable security definer set search_path to 'cbt', 'pg_temp'
as $$
  select jsonb_build_object(
    'attempt_id', r.attempt_id, 'mode', r.mode, 'pos', r.pos, 'total', r.total,
    'correct', r.correct, 'wrong', r.wrong, 'timeouts', r.timeouts, 'skips', r.skips,
    'skips_left', greatest(c.free_skips - r.skips, 0),
    'lives', case when r.mode in ('endless', 'boss') then c.lives end,
    'lives_left', case when r.mode in ('endless', 'boss') then greatest(c.lives - r.wrong - r.timeouts, 0) end,
    'points', r.points, 'level', r.level, 'clock_sec', cbt._rf_clock(r.level),
    'next_level_at', r.level * c.correct_per_level,
    'streak', r.streak, 'best_streak', r.best_streak, 'fast', r.fast,
    'avg_correct_ms', case when r.correct > 0 then (r.correct_ms / r.correct)::int end,
    'elapsed_ms', case when r.ended_at is null then (extract(epoch from (now() - r.last_at)) * 1000)::int end,
    'ended', r.ended_at is not null, 'end_reason', r.end_reason, 'counts', r.counts,
    'challenge_of', r.challenge_of, 'subjects', to_jsonb(r.subjects))
  || case when r.mode = 'boss' then jsonb_build_object(
       'boss_hp', c.boss_hp, 'boss_hp_left', greatest(c.boss_hp - r.correct, 0), 'boss_topic', r.boss_topic,
       'boss_name', (select t.name from cbt.topics t where t.id = r.boss_topic)) else '{}'::jsonb end
  from cbt.rf_config c where c.id
$$;

create or replace function cbt.create_rapid_fire(p jsonb) returns jsonb
language plpgsql security definer set search_path to 'cbt', 'pg_temp'
as $$
declare
  uid uuid := auth.uid(); c cbt.rf_config := cbt._rf_cfg();
  v_src uuid := nullif(p ->> 'challenge', '')::uuid; src cbt.rf_runs;
  v_mode text := case p ->> 'mode' when 'paper' then 'paper' when 'boss' then 'boss' else 'endless' end;
  v_topic int := nullif(p ->> 'topic', '')::int;
  v_codes text[]; v_a uuid; v_n int; x record; v_title text;
begin
  if uid is null then raise exception 'not signed in' using errcode = '28000'; end if;
  perform cbt.ensure_profile();
  if (select count(*) from cbt.assessments where personal and created_by = uid and created_at > now() - interval '1 hour') >= 60 then
    raise exception 'too many practice sessions; try again later' using errcode = '54000';
  end if;
  for x in select attempt_id from cbt.rf_runs where user_id = uid and ended_at is null loop
    perform cbt._rf_end(x.attempt_id, 'stopped');
  end loop;

  if v_src is not null then
    select * into src from cbt.rf_runs where attempt_id = v_src;
    if src.attempt_id is null then raise exception 'this challenge link is not valid' using errcode = 'P0002'; end if;
    v_codes := src.subjects; v_mode := src.mode; v_topic := src.boss_topic;
  elsif v_mode = 'boss' then
    select array[s.code] into v_codes from cbt.topics t join cbt.subjects s on s.id = t.subject_id where t.id = v_topic;
    if v_codes is null then raise exception 'pick a topic to fight' using errcode = '22023'; end if;
    if (select count(*) from cbt.questions q where q.topic_id = v_topic and q.status = 'published' and q.passage_id is null) < c.boss_hp + c.lives then
      raise exception 'this topic does not have enough questions for a boss yet' using errcode = '22023';
    end if;
  else
    v_codes := array(select distinct upper(jsonb_array_elements_text(coalesce(p -> 'subjects', '[]'::jsonb))));
    if cardinality(v_codes) not between 1 and 4 then raise exception 'pick 1 to 4 subjects' using errcode = '22023'; end if;
    if (select count(*) from cbt.subjects where code = any(v_codes)) <> cardinality(v_codes) then
      raise exception 'unknown subject' using errcode = '22023';
    end if;
  end if;
  v_title := case when v_src is not null then 'Rapid Fire challenge'
                  when v_mode = 'paper' then 'Rapid Fire: full paper'
                  when v_mode = 'boss' then 'Boss Battle: ' || (select name from cbt.topics where id = v_topic)
                  else 'Rapid Fire' end;

  insert into cbt.assessments (type, title, time_limit_sec, opens_at, attempts_allowed, answers_visibility, ranked,
                               offline_allowed, status, created_by, personal, guests_allowed, result_config)
  values ('rapid_fire', v_title, null, now(), 1, 'after_submit', false, false, 'live', uid, true, true,
          jsonb_build_object('mode', 'rapid_fire', 'run_mode', v_mode, 'subjects', to_jsonb(v_codes), 'challenge_of', v_src,
                             'boss_topic', case when v_mode = 'boss' then v_topic end))
  returning id into v_a;

  if v_src is not null then
    -- Same questions, same order: a fair head-to-head (an Endless or Boss challenge adds new ones if the friend goes further).
    insert into cbt.assessment_questions (assessment_id, question_id, question_version, position)
    select v_a, ap.question_id, ap.question_version, ap.position from cbt._attempt_paper(v_src) ap;
    get diagnostics v_n = row_count;
  elsif v_mode = 'boss' then
    v_n := cbt._rf_draw_topic(v_a, uid, v_topic, 30);
  else
    v_n := cbt._rf_draw(v_a, uid, v_codes, case when v_mode = 'paper' then c.run_length else c.batch_size end);
  end if;
  if v_n = 0 then raise exception 'no questions match these choices' using errcode = 'P0002'; end if;
  return jsonb_build_object('assessment_id', v_a, 'question_count', v_n, 'title', v_title, 'mode', v_mode);
end $$;

create or replace function cbt.rf_begin(p_attempt uuid) returns jsonb
language plpgsql security definer set search_path to 'cbt', 'pg_temp'
as $$
declare uid uuid := auth.uid(); t cbt.attempts; a cbt.assessments; r cbt.rf_runs;
begin
  select * into t from cbt.attempts where id = p_attempt and user_id = uid;
  if t.id is null then raise exception 'run not found' using errcode = 'P0002'; end if;
  select * into a from cbt.assessments where id = t.assessment_id;
  if a.type <> 'rapid_fire' then raise exception 'not a Rapid Fire run' using errcode = '22023'; end if;
  insert into cbt.rf_runs (attempt_id, user_id, assessment_id, challenge_of, subjects, total, counts, mode, boss_topic)
  values (t.id, uid, a.id, nullif(a.result_config ->> 'challenge_of', '')::uuid,
          array(select jsonb_array_elements_text(coalesce(a.result_config -> 'subjects', '[]'::jsonb))),
          (select count(*) from cbt._attempt_paper(t.id)),
          not cbt.is_guest() and nullif(a.result_config ->> 'challenge_of', '') is null,
          coalesce(a.result_config ->> 'run_mode', 'endless'),
          nullif(a.result_config ->> 'boss_topic', '')::int)
  on conflict (attempt_id) do nothing;
  select * into r from cbt.rf_runs where attempt_id = t.id;
  if r.ended_at is null and t.status <> 'in_progress' then
    perform cbt._rf_end(t.id, 'stopped');
    select * into r from cbt.rf_runs where attempt_id = t.id;
  end if;
  return cbt._rf_state(r);
end $$;

create or replace function cbt.rf_move(p_attempt uuid, p_question uuid, p_choice text, p_skip boolean, p_time_ms int) returns jsonb
language plpgsql security definer set search_path to 'cbt', 'pg_temp'
as $$
declare
  uid uuid := auth.uid(); c cbt.rf_config := cbt._rf_cfg(); r cbt.rf_runs;
  v_q record; v_key char(1); v_clock_ms int; v_judge_ms int; v_server_ms int; v_ms int; v_out text; v_pts int := 0;
  v_lvl_before int; v_added int;
  v_sel char(1) := nullif(upper(btrim(coalesce(p_choice, ''))), '')::char(1);
begin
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
    return cbt._rf_state(r) || jsonb_build_object('outcome', null, 'resync', true, 'expected', v_q.question_id);
  end if;

  v_clock_ms := cbt._rf_clock(r.level) * 1000;
  v_judge_ms := cbt._rf_clock(greatest(r.level - 1, 1)) * 1000;   -- lenient right after a level-up
  v_server_ms := (extract(epoch from (now() - r.last_at)) * 1000)::int;
  v_ms := greatest(coalesce(p_time_ms, 0), 0);
  if v_server_ms - v_ms > 20000 then r.suspect := r.suspect + 1; end if;

  if v_ms > v_judge_ms + 1500 then v_out := 't'; v_sel := null;
  elsif coalesce(p_skip, false) and r.skips < c.free_skips then v_out := 's'; v_sel := null;
  elsif v_sel is null or v_sel not in ('A', 'B', 'C', 'D', 'E') then v_out := 't'; v_sel := null;
  else
    select v.correct_option into v_key from cbt.question_versions v where v.question_id = v_q.question_id and v.version = v_q.question_version;
    v_out := case when v_sel = v_key then 'c' else 'w' end;
  end if;
  v_ms := least(v_ms, v_judge_ms);

  insert into cbt.attempt_answers (attempt_id, question_id, question_version, selected_option, is_correct, time_ms, flagged)
  values (p_attempt, v_q.question_id, v_q.question_version, v_sel, v_out = 'c', v_ms, false)
  on conflict (attempt_id, question_id) do nothing;

  v_lvl_before := r.level;
  if v_out = 'c' then
    v_pts := (c.base_points + round(c.fast_bonus_points * greatest(0, 1 - v_ms::numeric / v_clock_ms)))::int * r.level;
    r.correct := r.correct + 1; r.points := r.points + v_pts; r.streak := r.streak + 1;
    r.best_streak := greatest(r.best_streak, r.streak); r.correct_ms := r.correct_ms + v_ms;
    if v_ms * 2 <= v_clock_ms then r.fast := r.fast + 1; end if;
    r.level := 1 + r.correct / greatest(c.correct_per_level, 1);
  elsif v_out = 'w' then r.wrong := r.wrong + 1; r.streak := 0;
  elsif v_out = 't' then r.timeouts := r.timeouts + 1; r.streak := 0;
  else r.skips := r.skips + 1;
  end if;

  -- Endless and Boss: keep the list topped up while the student survives.
  if r.mode = 'endless' and r.total - (r.pos + 1) <= 20 then
    v_added := cbt._rf_draw(r.assessment_id, uid, r.subjects, c.batch_size);
    r.total := r.total + v_added;
  elsif r.mode = 'boss' and r.total - (r.pos + 1) <= 10 then
    v_added := cbt._rf_draw_topic(r.assessment_id, uid, r.boss_topic, 20);
    r.total := r.total + v_added;
  end if;

  update cbt.rf_runs set pos = r.pos + 1, total = r.total, correct = r.correct, wrong = r.wrong, timeouts = r.timeouts,
         skips = r.skips, points = r.points, level = r.level, streak = r.streak, best_streak = r.best_streak, fast = r.fast,
         correct_ms = r.correct_ms, total_ms = r.total_ms + v_ms, suspect = r.suspect, last_at = now(),
         moves = r.moves || jsonb_build_array(jsonb_build_object('q', v_q.question_id, 'o', v_out, 'ms', v_ms, 'pts', v_pts))
  where attempt_id = p_attempt returning * into r;

  if r.mode = 'boss' and r.correct >= c.boss_hp then perform cbt._rf_end(p_attempt, 'defeated');
  elsif r.mode in ('endless', 'boss') and r.wrong + r.timeouts >= c.lives then perform cbt._rf_end(p_attempt, 'lives');
  elsif r.pos >= r.total then perform cbt._rf_end(p_attempt, 'finished');
  end if;
  select * into r from cbt.rf_runs where attempt_id = p_attempt;
  return cbt._rf_state(r) || jsonb_build_object('outcome', v_out, 'gained', v_pts, 'level_up', r.level > v_lvl_before,
                                                'answered', v_q.question_id);
end $$;

-- rf_home: as before, plus the student's bosses and how many Flashcards are due (the Practice tab's one call).
create or replace function cbt.rf_home() returns jsonb
language sql stable security definer set search_path to 'cbt', 'pg_temp'
as $$
  with mine as (select * from cbt.rf_runs where user_id = auth.uid())
  select jsonb_build_object(
    'rules', (select to_jsonb(c) - 'id' - 'updated_at' from cbt.rf_config c where c.id),
    'best_all', (select max(points) from mine where ended_at is not null and mode = 'endless'),
    'best_week', (select max(points) from mine where ended_at >= cbt.week_start(now()) and mode = 'endless'),
    'best_level', (select max(level) from mine where ended_at is not null and mode = 'endless'),
    'best_paper', (select max(points) from mine where ended_at is not null and mode = 'paper'),
    'best_paper_correct', (select max(correct) from mine where ended_at is not null and mode = 'paper' and end_reason = 'finished'),
    'runs', (select count(*) from mine where ended_at is not null),
    'last_subjects', (select to_jsonb(subjects) from mine where challenge_of is null and mode <> 'boss' order by started_at desc limit 1),
    'unfinished', (select m.attempt_id from mine m join cbt.attempts t on t.id = m.attempt_id
                   where m.ended_at is null and t.status = 'in_progress' order by m.started_at desc limit 1),
    'board', cbt._rf_board(auth.uid(), 'week', 5),
    'bosses_beaten', (select count(distinct boss_topic) from mine where mode = 'boss' and end_reason = 'defeated'),
    'bosses', (select coalesce(jsonb_agg(b order by b.last_at desc), '[]'::jsonb) from (
                 select m.boss_topic topic_id, t.name, s.code subject, bool_or(m.end_reason = 'defeated') beaten,
                        count(*) fights, max(m.correct) best_hits, max(m.ended_at) last_at
                 from mine m join cbt.topics t on t.id = m.boss_topic join cbt.subjects s on s.id = t.subject_id
                 where m.mode = 'boss' and m.ended_at is not null
                 group by 1, 2, 3 order by max(m.ended_at) desc limit 12) b),
    'flash_due', (select count(*) from cbt.flash_cards f where f.user_id = auth.uid() and f.due_on <= cbt._flash_today()))
  where auth.uid() is not null
$$;

-- Founder dashboard: Boss Battle and Flashcards are features of their own.
create or replace function cbt._fi_feature(p_type cbt.assessment_type, p_personal boolean, p_title text)
 returns text language sql immutable set search_path to 'cbt', 'pg_temp'
as $function$
  select case
    when p_type = 'rapid_fire' and p_title like 'Boss Battle:%' then 'boss_battle'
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
  'mock','review_retry','offline','results','leaderboard','profile','planner','syllabus','onboarding','landing','rapid_fire',
  'boss_battle','flashcards'] $function$;
