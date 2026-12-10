-- RAPID FIRE v2 (10 Dec 2026, founder feedback):
--   * Endless is the default: no 180 cap. More questions are added in the background while you survive (batch_size at a time).
--   * New "Full UTME paper" mode: run_length questions (180), no lives, play to the end.
--   * No penalty for fast answers: a right answer in under 1.5 s scores in full (lives already stop random tapping),
--     and in Endless those answers also earn the normal answer XP.
--   * The phone no longer waits for each mark, so the server judges "out of time" against the previous level's clock
--     right after a level-up (the phone may not have heard about the level-up yet).

alter table cbt.rf_config add column if not exists batch_size int not null default 60;
comment on column cbt.rf_config.batch_size is 'Endless: questions added each time a run gets close to the end of its list.';
comment on column cbt.rf_config.run_length is 'Full UTME paper mode: number of questions.';
alter table cbt.rf_runs add column if not exists mode text not null default 'endless' check (mode in ('endless', 'paper'));

/** Add p_n more questions to a run's list: subjects take turns, unseen first, no passages, no repeats within the run. */
create or replace function cbt._rf_draw(p_assessment uuid, p_uid uuid, p_codes text[], p_n int) returns int
language plpgsql security definer set search_path to 'cbt', 'pg_temp'
as $$
declare v_ids smallint[] := array(select id from cbt.subjects where code = any(p_codes)); v_from int; v_per int; v_n int;
begin
  select coalesce(max(position), 0) into v_from from cbt.assessment_questions where assessment_id = p_assessment;
  v_per := ceil(p_n::numeric / greatest(cardinality(v_ids), 1));
  insert into cbt.assessment_questions (assessment_id, question_id, question_version, position)
  with used as (select distinct coalesce(q3.twin_key, q3.id::text) tk from cbt.assessment_questions x
                join cbt.questions q3 on q3.id = x.question_id where x.assessment_id = p_assessment),
  mine as (select distinct q2.twin_key from cbt.attempts t2 join cbt.attempt_answers aa on aa.attempt_id = t2.id
           join cbt.questions q2 on q2.id = aa.question_id where t2.user_id = p_uid and q2.subject_id = any(v_ids))
  select p_assessment, id, version, v_from + row_number() over (order by rn, tie)
  from (
    select k.*, row_number() over (partition by k.subject_id order by k.rk) rn, random() tie
    from (
      select distinct on (coalesce(q.twin_key, q.id::text)) q.id, q.version, q.subject_id,
             (m.twin_key is not null)::int + random() rk
      from cbt.questions q
      left join mine m on m.twin_key = q.twin_key
      left join used u on u.tk = coalesce(q.twin_key, q.id::text)
      where q.status = 'published' and q.subject_id = any(v_ids) and q.passage_id is null and u.tk is null
      order by coalesce(q.twin_key, q.id::text), random()
    ) k
  ) z
  where rn <= v_per
  order by rn, tie
  limit p_n;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

create or replace function cbt._rf_state(r cbt.rf_runs) returns jsonb
language sql stable security definer set search_path to 'cbt', 'pg_temp'
as $$
  select jsonb_build_object(
    'attempt_id', r.attempt_id, 'mode', r.mode, 'pos', r.pos, 'total', r.total,
    'correct', r.correct, 'wrong', r.wrong, 'timeouts', r.timeouts, 'skips', r.skips,
    'skips_left', greatest(c.free_skips - r.skips, 0),
    'lives', case when r.mode = 'endless' then c.lives end,
    'lives_left', case when r.mode = 'endless' then greatest(c.lives - r.wrong - r.timeouts, 0) end,
    'points', r.points, 'level', r.level, 'clock_sec', cbt._rf_clock(r.level),
    'next_level_at', r.level * c.correct_per_level,
    'streak', r.streak, 'best_streak', r.best_streak, 'fast', r.fast,
    'avg_correct_ms', case when r.correct > 0 then (r.correct_ms / r.correct)::int end,
    'elapsed_ms', case when r.ended_at is null then (extract(epoch from (now() - r.last_at)) * 1000)::int end,
    'ended', r.ended_at is not null, 'end_reason', r.end_reason, 'counts', r.counts,
    'challenge_of', r.challenge_of, 'subjects', to_jsonb(r.subjects))
  from cbt.rf_config c where c.id
$$;

create or replace function cbt.create_rapid_fire(p jsonb) returns jsonb
language plpgsql security definer set search_path to 'cbt', 'pg_temp'
as $$
declare
  uid uuid := auth.uid(); c cbt.rf_config := cbt._rf_cfg();
  v_src uuid := nullif(p ->> 'challenge', '')::uuid; src cbt.rf_runs;
  v_mode text := case when p ->> 'mode' = 'paper' then 'paper' else 'endless' end;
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
    v_codes := src.subjects; v_mode := src.mode;
  else
    v_codes := array(select distinct upper(jsonb_array_elements_text(coalesce(p -> 'subjects', '[]'::jsonb))));
    if cardinality(v_codes) not between 1 and 4 then raise exception 'pick 1 to 4 subjects' using errcode = '22023'; end if;
    if (select count(*) from cbt.subjects where code = any(v_codes)) <> cardinality(v_codes) then
      raise exception 'unknown subject' using errcode = '22023';
    end if;
  end if;
  v_title := case when v_src is not null then 'Rapid Fire challenge' when v_mode = 'paper' then 'Rapid Fire: full paper' else 'Rapid Fire' end;

  insert into cbt.assessments (type, title, time_limit_sec, opens_at, attempts_allowed, answers_visibility, ranked,
                               offline_allowed, status, created_by, personal, guests_allowed, result_config)
  values ('rapid_fire', v_title, null, now(), 1, 'after_submit', false, false, 'live', uid, true, true,
          jsonb_build_object('mode', 'rapid_fire', 'run_mode', v_mode, 'subjects', to_jsonb(v_codes), 'challenge_of', v_src))
  returning id into v_a;

  if v_src is not null then
    -- Same questions, same order: a fair head-to-head (an Endless challenge adds new ones if the friend goes further).
    insert into cbt.assessment_questions (assessment_id, question_id, question_version, position)
    select v_a, ap.question_id, ap.question_version, ap.position from cbt._attempt_paper(v_src) ap;
    get diagnostics v_n = row_count;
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
  insert into cbt.rf_runs (attempt_id, user_id, assessment_id, challenge_of, subjects, total, counts, mode)
  values (t.id, uid, a.id, nullif(a.result_config ->> 'challenge_of', '')::uuid,
          array(select jsonb_array_elements_text(coalesce(a.result_config -> 'subjects', '[]'::jsonb))),
          (select count(*) from cbt._attempt_paper(t.id)),
          not cbt.is_guest() and nullif(a.result_config ->> 'challenge_of', '') is null,
          coalesce(a.result_config ->> 'run_mode', 'endless'))
  on conflict (attempt_id) do nothing;
  select * into r from cbt.rf_runs where attempt_id = t.id;
  if r.ended_at is null and t.status <> 'in_progress' then
    perform cbt._rf_end(t.id, 'stopped');
    select * into r from cbt.rf_runs where attempt_id = t.id;
  end if;
  return cbt._rf_state(r);
end $$;

/** Questions after position p_after (no answers): the phone tops up its list during an Endless run. */
create or replace function cbt.rf_questions(p_attempt uuid, p_after int) returns jsonb
language sql stable security definer set search_path to 'cbt', 'pg_temp'
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', v.question_id, 'version', v.version, 'position', ap.position,
           'stem_html', v.stem_html, 'passage_html', v.passage_html, 'options', v.options, 'topic_id', v.topic_id,
           'subject', s.code, 'year', q.year, 'source', q.source, 'media_url', q.media_url) order by ap.position), '[]'::jsonb)
  from cbt.rf_runs r
  join cbt._attempt_paper(r.attempt_id) ap on ap.position > p_after
  join cbt.question_versions v on v.question_id = ap.question_id and v.version = ap.question_version
  join cbt.questions q on q.id = ap.question_id
  join cbt.subjects s on s.id = q.subject_id
  where r.attempt_id = p_attempt and r.user_id = auth.uid()
$$;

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

  -- Endless: keep the list topped up while the student survives.
  if r.mode = 'endless' and r.total - (r.pos + 1) <= 20 then
    v_added := cbt._rf_draw(r.assessment_id, uid, r.subjects, c.batch_size);
    r.total := r.total + v_added;
  end if;

  update cbt.rf_runs set pos = r.pos + 1, total = r.total, correct = r.correct, wrong = r.wrong, timeouts = r.timeouts,
         skips = r.skips, points = r.points, level = r.level, streak = r.streak, best_streak = r.best_streak, fast = r.fast,
         correct_ms = r.correct_ms, total_ms = r.total_ms + v_ms, suspect = r.suspect, last_at = now(),
         moves = r.moves || jsonb_build_array(jsonb_build_object('q', v_q.question_id, 'o', v_out, 'ms', v_ms, 'pts', v_pts))
  where attempt_id = p_attempt returning * into r;

  if r.mode = 'endless' and r.wrong + r.timeouts >= c.lives then perform cbt._rf_end(p_attempt, 'lives');
  elsif r.pos >= r.total then perform cbt._rf_end(p_attempt, 'finished');
  end if;
  select * into r from cbt.rf_runs where attempt_id = p_attempt;
  return cbt._rf_state(r) || jsonb_build_object('outcome', v_out, 'gained', v_pts, 'level_up', r.level > v_lvl_before,
                                                'answered', v_q.question_id);
end $$;

-- The board is for Endless runs (how far can you go?). Full-paper runs keep a personal best.
create or replace function cbt._rf_board(p_uid uuid, p_period text, p_limit int) returns jsonb
language sql stable security definer set search_path to 'cbt', 'pg_temp'
as $$
  with w as (select case when p_period = 'all' then '-infinity'::timestamptz else cbt.week_start(now()) end s),
  best as (
    select distinct on (r.user_id) r.user_id, r.points, r.level, r.correct, r.ended_at
    from cbt.rf_runs r, w
    where r.counts and r.mode = 'endless' and r.ended_at is not null and r.ended_at >= w.s and r.challenge_of is null
      and r.points > 0 and not cbt._board_hidden(r.user_id)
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
    'last_subjects', (select to_jsonb(subjects) from mine where challenge_of is null order by started_at desc limit 1),
    'unfinished', (select m.attempt_id from mine m join cbt.attempts t on t.id = m.attempt_id
                   where m.ended_at is null and t.status = 'in_progress' order by m.started_at desc limit 1),
    'board', cbt._rf_board(auth.uid(), 'week', 5))
  where auth.uid() is not null
$$;

create or replace function cbt.rf_result(p_attempt uuid) returns jsonb
language sql stable security definer set search_path to 'cbt', 'pg_temp'
as $$
  with r as (select * from cbt.rf_runs where attempt_id = p_attempt and (user_id = auth.uid() or cbt.is_staff())),
  prev as (select max(o.points) best from cbt.rf_runs o, r
           where o.user_id = r.user_id and o.mode = r.mode and o.attempt_id <> r.attempt_id and o.ended_at is not null
             and o.started_at < r.started_at),
  skips as (select (m ->> 'q')::uuid q from r, jsonb_array_elements(r.moves) m where m ->> 'o' = 's'),
  should as (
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
    'week', case when r.counts and r.mode = 'endless' then (select jsonb_build_object('rank', b -> 'me' -> 'rank',
                 'participants', b -> 'participants', 'best', b -> 'me' -> 'points') from board) end,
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

create or replace function cbt.rf_challenge_card(p_attempt uuid) returns jsonb
language sql stable security definer set search_path to 'cbt', 'pg_temp'
as $$
  select jsonb_build_object('attempt_id', r.attempt_id, 'mode', r.mode, 'name', split_part(cbt._rf_name(r.user_id), ' ', 1),
         'points', r.points, 'level', r.level, 'correct', r.correct, 'pos', r.pos, 'best_streak', r.best_streak,
         'subjects', to_jsonb(r.subjects), 'ended', r.ended_at is not null,
         'avg_correct_ms', case when r.correct > 0 then (r.correct_ms / r.correct)::int end,
         'players', (select count(*) from cbt.rf_runs o where o.challenge_of = r.attempt_id and o.ended_at is not null))
  from cbt.rf_runs r where r.attempt_id = p_attempt
$$;

-- XP: Endless answers count even under 1.5 s (a wrong tap costs a life, so fast answers are not farmed).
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
      and (coalesce(aa.time_ms, 0) >= coalesce((select min_answer_ms from cfg), 0)
           or (fa.atype = 'rapid_fire' and exists (select 1 from cbt.rf_runs rr where rr.attempt_id = fa.id and rr.mode = 'endless')))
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

revoke all on function cbt._rf_draw(uuid, uuid, text[], int) from public, anon, authenticated;
revoke all on function cbt.rf_questions(uuid, int) from public;
grant execute on function cbt.rf_questions(uuid, int) to authenticated;
