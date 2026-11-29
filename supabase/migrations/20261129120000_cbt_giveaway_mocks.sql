-- Giveaway mocks ("events"): TECHMED's prize mocks, run natively on KAIRO instead of QuizBoot.
-- Built on the existing quiz engine (cbt.assessments type 'challenge', guest sessions, server marking, review), adding:
--   * sections with a random draw per section (100-question pool → each student gets their own 14 + 13 + 13);
--   * cbt.attempt_questions: the paper actually served to one attempt (the core RPCs now read it when present);
--   * cbt.event_entries: name + WhatsApp number per attempt, ONE attempt per normalised number, tab-switch log,
--     flags and prize payment;
--   * assessments.require_phone and assessments.event_config (instructions, prizes, pass/neutral/fail messages,
--     rotating promo lines appended to every explanation at render time, links);
--   * student RPCs: event_start, event_tab_switch, event_result; public: event_leaderboard;
--   * admin RPCs (staff in the app, or the kairo-admin Edge Function with the service role, or SQL as postgres):
--     admin_event_save / _sections / _add_questions / _update_question / _remove_question / _publish / _action /
--     _list / _detail / _stats / _winners / _entries / _mark_paid / _flag;
--   * cbt.events_tick() every minute: scheduled → live, live → closed, and finishes timed-out event attempts.
-- Keys and explanations stay server-side until submit, exactly as before.

-- ── 1. Columns and tables ───────────────────────────────────────────────────────────────────
alter table cbt.assessments
  add column if not exists require_phone boolean not null default false,
  add column if not exists event_config jsonb not null default '{}'::jsonb;

create table if not exists cbt.assessment_sections (
  id uuid primary key default gen_random_uuid(),
  assessment_id uuid not null references cbt.assessments(id) on delete cascade,
  name text not null check (length(btrim(name)) > 0),
  subject_id smallint references cbt.subjects(id),
  draw_count smallint not null check (draw_count > 0),
  sort_order smallint not null default 0,
  unique (assessment_id, name)
);
alter table cbt.assessment_sections enable row level security;
revoke all on cbt.assessment_sections from anon, authenticated;

alter table cbt.assessment_questions
  add column if not exists section_id uuid references cbt.assessment_sections(id) on delete cascade,
  add column if not exists promo text;   -- optional fixed promo line for this question (overrides the rotation)
create index if not exists assessment_questions_section_idx on cbt.assessment_questions (section_id) where section_id is not null;

create table if not exists cbt.attempt_questions (
  attempt_id uuid not null references cbt.attempts(id) on delete cascade,
  question_id uuid not null,
  question_version int not null,
  position smallint not null,
  primary key (attempt_id, question_id),
  foreign key (question_id, question_version) references cbt.question_versions(question_id, version)
);
alter table cbt.attempt_questions enable row level security;
revoke all on cbt.attempt_questions from anon, authenticated;

create table if not exists cbt.event_entries (
  attempt_id uuid primary key references cbt.attempts(id) on delete cascade,
  assessment_id uuid not null references cbt.assessments(id) on delete cascade,
  user_id uuid not null,
  display_name text not null,
  phone_raw text not null,
  phone text not null check (phone ~ '^0[789][01][0-9]{8}$'),   -- normalised: 080XXXXXXXX
  tab_switches int not null default 0,
  flagged boolean not null default false,
  flag_reason text,
  paid_at timestamptz,
  paid_by uuid,
  created_at timestamptz not null default now(),
  unique (assessment_id, phone)
);
create index if not exists event_entries_assessment_idx on cbt.event_entries (assessment_id);
alter table cbt.event_entries enable row level security;
revoke all on cbt.event_entries from anon, authenticated;

-- ── 2. Helpers ──────────────────────────────────────────────────────────────────────────────
-- Nigerian mobile numbers to one form: "+234 803 123 4567", "2348031234567", "8031234567" → "08031234567". Else null.
create or replace function cbt.norm_ng_phone(p text) returns text language sql immutable set search_path = cbt, pg_temp as $$
  select case when d ~ '^0[789][01][0-9]{8}$' then d end
  from (select case
                 when x ~ '^234[0-9]{10}$' then '0' || substr(x, 4)
                 when x ~ '^[789][01][0-9]{8}$' then '0' || x
                 else x end d
        from (select regexp_replace(coalesce(p, ''), '\D', '', 'g') x) s) s2 $$;

create or replace function cbt.mask_phone(p text) returns text language sql immutable set search_path = cbt, pg_temp as
$$ select case when p is null then null else left(p, 4) || '****' || right(p, 3) end $$;

-- First name only, capitalised (public boards).
create or replace function cbt._first_name(p text) returns text language sql immutable set search_path = cbt, pg_temp as
$$ select coalesce(nullif(initcap(split_part(btrim(coalesce(p, '')), ' ', 1)), ''), 'Builder') $$;

-- Who may run events: staff signed in to KAIRO, the kairo-admin Edge Function (service role), or SQL as postgres
-- (Supabase SQL editor / MCP). Returns the acting user id, or null for the backend callers.
create or replace function cbt._require_event_admin() returns uuid language plpgsql stable security definer set search_path = cbt, pg_temp as $$
begin
  if (session_user = 'postgres' and auth.uid() is null)
     or coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role',
                 nullif(current_setting('request.jwt.claim.role', true), '')) = 'service_role' then
    return null;
  end if;
  return cbt._require_staff();
end $$;
revoke execute on function cbt._require_event_admin() from public, anon, authenticated;

create or replace function cbt._is_draw(p_assessment uuid) returns boolean language sql stable security definer set search_path = cbt, pg_temp as
$$ select exists (select 1 from cbt.assessment_sections where assessment_id = p_assessment) $$;
revoke execute on function cbt._is_draw(uuid) from public, anon, authenticated;

-- The questions of one attempt: its own drawn paper when it has one, otherwise the assessment's fixed list.
create or replace function cbt._attempt_paper(p_attempt uuid)
returns table(question_id uuid, question_version int, "position" smallint)
language sql stable security definer set search_path = cbt, pg_temp as $$
  select x.question_id, x.question_version, x.position from cbt.attempt_questions x where x.attempt_id = p_attempt
  union all
  select aq.question_id, aq.question_version, aq.position
  from cbt.attempts t join cbt.assessment_questions aq on aq.assessment_id = t.assessment_id
  where t.id = p_attempt and not exists (select 1 from cbt.attempt_questions x where x.attempt_id = p_attempt) $$;
revoke execute on function cbt._attempt_paper(uuid) from public, anon, authenticated;

-- Draw a fresh paper for an attempt: draw_count random questions from each section's pool, grouped by section.
create or replace function cbt._draw_paper(p_attempt uuid, p_assessment uuid) returns int
language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
declare n int;
begin
  insert into cbt.attempt_questions (attempt_id, question_id, question_version, position)
  select p_attempt, x.question_id, x.question_version, row_number() over (order by x.sort_order, x.r)
  from (select aq.question_id, aq.question_version, s.sort_order, s.draw_count, random() r,
               row_number() over (partition by aq.section_id order by random()) rn
        from cbt.assessment_questions aq join cbt.assessment_sections s on s.id = aq.section_id
        where aq.assessment_id = p_assessment) x
  where x.rn <= x.draw_count;
  get diagnostics n = row_count;
  if n = 0 then raise exception 'this mock has no questions yet' using errcode = 'P0002'; end if;
  return n;
end $$;
revoke execute on function cbt._draw_paper(uuid, uuid) from public, anon, authenticated;

-- How many questions one student gets (the draw total for events; the list length otherwise).
create or replace function cbt._paper_size(p_assessment uuid) returns int language sql stable security definer set search_path = cbt, pg_temp as $$
  select coalesce((select sum(draw_count)::int from cbt.assessment_sections where assessment_id = p_assessment),
                  (select count(*)::int from cbt.assessment_questions where assessment_id = p_assessment)) $$;
revoke execute on function cbt._paper_size(uuid) from public, anon, authenticated;

-- ── 3. Core engine: per-attempt papers ──────────────────────────────────────────────────────
-- start_attempt: as before, plus (a) a scheduled quiz whose opening time has passed opens itself (no waiting for the
-- cron), (b) a phone-gated event can only be started through event_start, (c) event papers are drawn per attempt.
create or replace function cbt.start_attempt(p_attempt uuid, p_assessment uuid, p_device text, p_passcode text)
returns jsonb language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
declare a cbt.assessments; t cbt.attempts; uid uuid := auth.uid(); v_guest boolean := cbt.is_guest(); v_first boolean; r record;
begin
  if uid is null then raise exception 'not signed in' using errcode = '28000'; end if;
  perform cbt.ensure_profile();
  select * into t from cbt.attempts where id = p_attempt;
  if t.id is not null then
    if t.user_id <> uid then raise exception 'attempt belongs to another user' using errcode = '42501'; end if;
    return cbt._attempt_state(t, true);
  end if;
  select * into a from cbt.assessments where id = p_assessment;
  if a.status = 'scheduled' and a.opens_at is not null and a.opens_at <= now() and (a.closes_at is null or now() < a.closes_at) then
    update cbt.assessments set status = 'live' where id = a.id and status = 'scheduled';
    select * into a from cbt.assessments where id = p_assessment;
  end if;
  if a.id is null or a.status <> 'live' or (a.opens_at is not null and now() < a.opens_at)
     or (a.closes_at is not null and now() >= a.closes_at)
     or (a.personal and a.created_by is distinct from uid) then
    raise exception 'assessment is not open' using errcode = 'P0001';
  end if;
  if v_guest and not a.guests_allowed then raise exception 'sign in to take this quiz' using errcode = '28000'; end if;
  select * into t from cbt.attempts
  where user_id = uid and assessment_id = a.id and status = 'in_progress' and (deadline_at is null or deadline_at > now())
  order by started_at desc limit 1;
  if t.id is not null then return cbt._attempt_state(t, true); end if;
  if a.require_phone and coalesce(current_setting('cbt.event_entry', true), '') = '' then
    raise exception 'enter your name and WhatsApp number to start' using errcode = '22023';
  end if;
  if not cbt.is_staff() and exists (select 1 from cbt.assessment_secrets s where s.assessment_id = a.id and s.passcode_hash is not null) then
    if nullif(btrim(p_passcode), '') is null or not exists (
         select 1 from cbt.assessment_secrets s where s.assessment_id = a.id and s.passcode_hash = extensions.crypt(btrim(p_passcode), s.passcode_hash)) then
      raise exception 'wrong passcode' using errcode = '28P01';
    end if;
  end if;
  for r in select id from cbt.attempts where user_id = uid and assessment_id = a.id and status = 'in_progress'
           and deadline_at is not null and deadline_at <= now() loop
    perform cbt._finish_attempt(r.id);
  end loop;
  if a.attempts_allowed is not null and
     (select count(*) from cbt.attempts where user_id = uid and assessment_id = a.id
        and (status = 'final' or (status = 'in_progress' and counts_for_rank))) >= a.attempts_allowed then
    raise exception 'already attempted' using errcode = '23505';
  end if;
  v_first := a.ranked and not v_guest and not exists (
    select 1 from cbt.attempts where user_id = uid and assessment_id = a.id and (counts_for_rank or status in ('final', 'rejected')));
  insert into cbt.attempts (id, user_id, assessment_id, origin, counts_for_rank, shuffle_seed, started_at, deadline_at, device_id)
  values (p_attempt, uid, a.id, 'online', v_first, (random() * 2147483647)::int, now(),
          case when a.time_limit_sec is not null
               then least(now() + make_interval(secs => a.time_limit_sec), coalesce(a.closes_at, 'infinity')) end, p_device)
  returning * into t;
  if cbt._is_draw(a.id) then perform cbt._draw_paper(t.id, a.id); end if;
  return cbt._attempt_state(t, false);
end $$;
revoke execute on function cbt.start_attempt(uuid, uuid, text, text) from public, anon;
grant execute on function cbt.start_attempt(uuid, uuid, text, text) to authenticated;

-- get_paper: an event hands each student only their own drawn questions (staff without an attempt see the pool).
create or replace function cbt.get_paper(p_assessment uuid)
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare a cbt.assessments; with_keys boolean; v_attempt uuid;
begin
  select * into a from cbt.assessments where id = p_assessment and status in ('live','closed');
  if a is null or (a.personal and a.created_by is distinct from auth.uid() and not cbt.is_staff()) then
    raise exception 'assessment not available' using errcode = 'P0002';
  end if;
  if a.ranked and a.status = 'live' and not cbt.is_staff() and not exists (
       select 1 from cbt.attempts where user_id = auth.uid() and assessment_id = a.id) then
    raise exception 'start the attempt first' using errcode = '42501';
  end if;
  if not cbt.is_staff() and exists (select 1 from cbt.assessment_secrets s where s.assessment_id = a.id and s.passcode_hash is not null) and not exists (
       select 1 from cbt.attempts where user_id = auth.uid() and assessment_id = a.id) then
    raise exception 'enter the passcode first' using errcode = '42501';
  end if;
  if cbt._is_draw(a.id) then
    select t.id into v_attempt from cbt.attempts t where t.user_id = auth.uid() and t.assessment_id = a.id order by t.started_at desc limit 1;
    if v_attempt is null and not cbt.is_staff() then raise exception 'start the attempt first' using errcode = '42501'; end if;
  end if;
  with_keys := not a.ranked and a.offline_allowed and a.answers_visibility = 'per_question';
  return jsonb_build_object(
    'assessment', to_jsonb(a) - 'created_by',
    'questions', (select coalesce(jsonb_agg(
        jsonb_build_object('id', v.question_id, 'version', v.version, 'position', aq.position,
                           'stem_html', v.stem_html, 'passage_html', v.passage_html,
                           'options', v.options, 'topic_id', v.topic_id,
                           'subject', s.code, 'year', q.year, 'source', q.source, 'media_url', q.media_url)
        || case when with_keys then jsonb_build_object('correct_option', v.correct_option,
                                                         'explanation_html', v.explanation_html)
                else '{}'::jsonb end
        order by aq.position), '[]'::jsonb)
      from (select x.question_id, x.question_version, x.position from cbt._attempt_paper(v_attempt) x where v_attempt is not null
            union all
            select y.question_id, y.question_version, y.position from cbt.assessment_questions y where v_attempt is null and y.assessment_id = a.id) aq
      join cbt.question_versions v on v.question_id = aq.question_id and v.version = aq.question_version
      join cbt.questions q on q.id = aq.question_id
      join cbt.subjects s on s.id = q.subject_id));
end $$;

create or replace function cbt.save_answers(p_attempt uuid, p_answers jsonb)
returns jsonb language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
declare uid uuid := auth.uid(); t cbt.attempts; n int;
begin
  if uid is null then raise exception 'not signed in' using errcode = '28000'; end if;
  select * into t from cbt.attempts where id = p_attempt for update;
  if t.id is null or t.user_id <> uid then raise exception 'unknown attempt' using errcode = 'P0002'; end if;
  if t.status <> 'in_progress' then raise exception 'attempt already finished' using errcode = 'P0001'; end if;
  if t.deadline_at is not null and now() > t.deadline_at then raise exception 'time is up' using errcode = 'P0001'; end if;
  if jsonb_typeof(p_answers) <> 'array' then raise exception 'answers must be an array' using errcode = '22023'; end if;
  insert into cbt.attempt_answers (attempt_id, question_id, question_version, selected_option, time_ms, flagged)
  select t.id, aq.question_id, aq.question_version, nullif(upper(x ->> 'selected'), '')::char(1),
         greatest(0, coalesce((x ->> 'time_ms')::int, 0)), coalesce((x ->> 'flagged')::boolean, false)
  from jsonb_array_elements(p_answers) x
  join cbt._attempt_paper(t.id) aq on aq.question_id = (x ->> 'question_id')::uuid
  on conflict (attempt_id, question_id) do update
    set selected_option = excluded.selected_option, time_ms = excluded.time_ms, flagged = excluded.flagged;
  get diagnostics n = row_count;
  return jsonb_build_object('saved', n, 'server_now', now(), 'deadline_at', t.deadline_at);
end $$;

-- submit_attempt: marks against the attempt's own paper. For phone-gated events a submit that arrives more than a
-- minute after the deadline is not rejected: it is marked on the answers the server saved before time ran out.
create or replace function cbt.submit_attempt(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
declare
  uid uuid := auth.uid();
  a cbt.assessments; t cbt.attempts;
  v_id uuid := (p ->> 'id')::uuid;
  v_origin cbt.attempt_origin := coalesce(p ->> 'origin', 'offline')::cbt.attempt_origin;
  v_grace interval := interval '10 minutes';
  v_reject text;
  v_late boolean := false;
  v_score int; v_total int;
begin
  if uid is null then raise exception 'not signed in' using errcode = '28000'; end if;
  if v_id is null then raise exception 'attempt id required' using errcode = '22023'; end if;
  perform cbt.ensure_profile();
  perform pg_advisory_xact_lock(hashtextextended(v_id::text, 0));

  select * into t from cbt.attempts where id = v_id;
  if t.id is not null and t.user_id <> uid then
    raise exception 'attempt belongs to another user' using errcode = '42501';
  end if;
  if t.status in ('final','rejected') then
    return jsonb_build_object('status', t.status, 'already_received', true, 'score', t.score,
                              'total', t.total, 'reject_reason', t.reject_reason);
  end if;

  select * into a from cbt.assessments where id = coalesce(t.assessment_id, (p ->> 'assessment_id')::uuid);
  if a is null then raise exception 'unknown assessment' using errcode = 'P0002'; end if;

  if t.id is null then
    if a.ranked or not a.offline_allowed then
      v_reject := 'must_start_online';
    end if;
    insert into cbt.attempts (id, user_id, assessment_id, origin, counts_for_rank, started_at, device_id)
    values (v_id, uid, a.id, v_origin, false,
            coalesce((p ->> 'started_at')::timestamptz, now()), p ->> 'device_id')
    returning * into t;
  elsif a.require_phone and t.deadline_at is not null and now() > t.deadline_at + interval '60 seconds' then
    v_late := true;
  elsif t.deadline_at is not null and now() > t.deadline_at + v_grace then
    v_reject := 'submitted_after_deadline';
  end if;

  if a.attempts_allowed is not null and not a.ranked and
     (select count(*) from cbt.attempts where user_id = uid and assessment_id = a.id and status = 'final')
       >= a.attempts_allowed then
    v_reject := 'attempt_limit_reached';
  end if;

  if not v_late then
    insert into cbt.attempt_answers (attempt_id, question_id, question_version, selected_option, time_ms, flagged)
    select t.id, aq.question_id, aq.question_version,
           nullif(upper(x ->> 'selected'), '')::char(1),
           greatest(0, coalesce((x ->> 'time_ms')::int, 0)),
           coalesce((x ->> 'flagged')::boolean, false)
    from jsonb_array_elements(coalesce(p -> 'answers', '[]'::jsonb)) x
    join cbt._attempt_paper(t.id) aq on aq.question_id = (x ->> 'question_id')::uuid
    on conflict (attempt_id, question_id) do update
      set selected_option = excluded.selected_option, time_ms = excluded.time_ms, flagged = excluded.flagged;
  end if;

  update cbt.attempt_answers aa set is_correct = (aa.selected_option = v.correct_option)
  from cbt.question_versions v
  where aa.attempt_id = t.id and v.question_id = aa.question_id and v.version = aa.question_version;

  select count(*) into v_total from cbt._attempt_paper(t.id);
  select count(*) filter (where is_correct) into v_score from cbt.attempt_answers where attempt_id = t.id;

  update cbt.attempts set
    status = case when v_reject is null then 'final' else 'rejected' end::cbt.attempt_status,
    counts_for_rank = counts_for_rank and v_reject is null,
    reject_reason = v_reject,
    score = v_score, total = v_total,
    submitted_at = case when v_late then t.deadline_at else coalesce((p ->> 'submitted_at')::timestamptz, now()) end,
    duration_sec = case
      when t.deadline_at is not null
        then least(extract(epoch from (least(now(), case when v_late then t.deadline_at else now() end) - t.started_at))::int,
                   coalesce(a.time_limit_sec, 2147483647))
      else least(greatest(coalesce((p ->> 'duration_sec')::int, 0), 0), coalesce(a.time_limit_sec, 86400))
    end,
    server_received_at = now()
  where id = t.id
  returning * into t;

  insert into cbt.topic_stats (user_id, topic_id, attempted, correct, last_attempt_at)
  select uid, v.topic_id, count(*), count(*) filter (where aa.is_correct), now()
  from cbt.attempt_answers aa
  join cbt.question_versions v on v.question_id = aa.question_id and v.version = aa.question_version
  where aa.attempt_id = t.id and aa.selected_option is not null and v.topic_id is not null
  group by v.topic_id
  on conflict (user_id, topic_id) do update
    set attempted = topic_stats.attempted + excluded.attempted,
        correct = topic_stats.correct + excluded.correct,
        last_attempt_at = excluded.last_attempt_at;

  return jsonb_build_object('status', t.status, 'already_received', false, 'score', t.score,
                            'total', t.total, 'reject_reason', t.reject_reason,
                            'duration_sec', t.duration_sec, 'late', v_late);
end $$;

create or replace function cbt._finish_attempt(p_attempt uuid)
returns text language plpgsql security definer set search_path = cbt, pg_temp as $$
declare t cbt.attempts; a cbt.assessments; v_answered int; v_score int; v_total int;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_attempt::text, 0));
  select * into t from cbt.attempts where id = p_attempt for update;
  if t.id is null or t.status <> 'in_progress' or t.deadline_at is null or now() <= t.deadline_at then return 'skipped'; end if;
  select count(*) into v_answered from cbt.attempt_answers where attempt_id = t.id and selected_option is not null;
  if v_answered = 0 then
    update cbt.attempts set counts_for_rank = false where id = t.id and counts_for_rank;
    return 'released';
  end if;
  select * into a from cbt.assessments where id = t.assessment_id;
  update cbt.attempt_answers aa set is_correct = (aa.selected_option = v.correct_option)
  from cbt.question_versions v
  where aa.attempt_id = t.id and v.question_id = aa.question_id and v.version = aa.question_version;
  select count(*) into v_total from cbt._attempt_paper(t.id);
  select count(*) filter (where is_correct) into v_score from cbt.attempt_answers where attempt_id = t.id;
  update cbt.attempts set status = 'final', score = v_score, total = v_total, submitted_at = t.deadline_at,
         duration_sec = coalesce(a.time_limit_sec, extract(epoch from (t.deadline_at - t.started_at))::int),
         server_received_at = now()
  where id = t.id;
  insert into cbt.topic_stats (user_id, topic_id, attempted, correct, last_attempt_at)
  select t.user_id, v.topic_id, count(*), count(*) filter (where aa.is_correct), now()
  from cbt.attempt_answers aa
  join cbt.question_versions v on v.question_id = aa.question_id and v.version = aa.question_version
  where aa.attempt_id = t.id and aa.selected_option is not null and v.topic_id is not null
  group by v.topic_id
  on conflict (user_id, topic_id) do update
    set attempted = topic_stats.attempted + excluded.attempted, correct = topic_stats.correct + excluded.correct,
        last_attempt_at = excluded.last_attempt_at;
  return 'finished';
end $$;

-- The rotating promo line for a question at a position (a per-question override wins).
create or replace function cbt._promo_line(a cbt.assessments, p_override text, p_position int) returns text
language sql stable set search_path = cbt, pg_temp as $$
  select coalesce(nullif(btrim(p_override), ''),
    case when jsonb_typeof(a.event_config -> 'promo_lines') = 'array' and jsonb_array_length(a.event_config -> 'promo_lines') > 0
         then a.event_config -> 'promo_lines' ->> ((greatest(coalesce(p_position, 1), 1) - 1) % jsonb_array_length(a.event_config -> 'promo_lines')) end) $$;

-- get_review: positions from the attempt's own paper; events add a promo line to every item.
create or replace function cbt.get_review(p_attempt uuid)
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare t cbt.attempts; a cbt.assessments; reveal boolean;
begin
  select * into t from cbt.attempts where id = p_attempt and (user_id = auth.uid() or cbt.is_staff());
  if t is null or t.status = 'in_progress' then raise exception 'no finished attempt' using errcode = 'P0002'; end if;
  select * into a from cbt.assessments where id = t.assessment_id;
  reveal := case a.answers_visibility
              when 'after_close' then a.closes_at is not null and now() >= a.closes_at
              else true end;
  return jsonb_build_object(
    'attempt', to_jsonb(t), 'answers_revealed', reveal,
    'items', (select jsonb_agg(jsonb_build_object(
        'question_id', aa.question_id, 'stem_html', v.stem_html, 'passage_html', v.passage_html, 'options', v.options,
        'selected', aa.selected_option, 'is_correct', aa.is_correct, 'flagged', aa.flagged,
        'subject', s.code, 'year', q.year, 'media_url', q.media_url, 'topic_id', v.topic_id, 'position', ap.position)
        || case when reveal then jsonb_build_object('correct_option', v.correct_option,
                                                     'explanation_html', v.explanation_html)
                else '{}'::jsonb end
        || case when a.event_config <> '{}'::jsonb then jsonb_build_object('promo', cbt._promo_line(a, pq.promo, ap.position))
                else '{}'::jsonb end
        order by ap.position)
      from cbt.attempt_answers aa
      join cbt.question_versions v on v.question_id = aa.question_id and v.version = aa.question_version
      join cbt._attempt_paper(t.id) ap on ap.question_id = aa.question_id
      left join cbt.assessment_questions pq on pq.assessment_id = t.assessment_id and pq.question_id = aa.question_id
      join cbt.questions q on q.id = aa.question_id
      join cbt.subjects s on s.id = q.subject_id
      where aa.attempt_id = t.id));
end $$;

-- board (period leaderboards): per-subject scores from each attempt's own paper, not the whole event pool.
do $$
declare d text := pg_get_functiondef('cbt.board(text, integer, text, integer)'::regprocedure);
        old text := 'join cbt.assessment_questions aq on aq.assessment_id = at.assessment_id';
begin
  if position(old in d) = 0 then raise exception 'cbt.board changed: update the giveaway migration'; end if;
  execute replace(d, old, 'join cbt._attempt_paper(at.id) aq on true');
end $$;

-- ── 4. Public cards know about events ───────────────────────────────────────────────────────
create or replace function cbt._public_card(a cbt.assessments)
returns jsonb language sql stable security definer set search_path = cbt, pg_temp as $$
  select jsonb_build_object(
    'id', a.id, 'slug', a.slug, 'title', a.title, 'description', a.description, 'type', a.type,
    'subject', (select s.name from cbt.subjects s where s.id = a.subject_id),
    'subject_code', (select s.code from cbt.subjects s where s.id = a.subject_id),
    'topic_label', a.topic_label, 'day_number', a.day_number,
    'question_count', cbt._paper_size(a.id),
    'time_limit_sec', a.time_limit_sec, 'opens_at', a.opens_at, 'closes_at', a.closes_at, 'status', a.status,
    'featured', a.featured, 'ranked', a.ranked, 'guests_allowed', a.guests_allowed,
    'prize_text', a.prize_text, 'max_winners', a.max_winners, 'share_image_url', a.share_image_url,
    'has_passcode', exists (select 1 from cbt.assessment_secrets s where s.assessment_id = a.id and s.passcode_hash is not null),
    'attempts_count', (select count(*) from cbt.attempts t where t.assessment_id = a.id and t.status = 'final'),
    'players', (select count(distinct t.user_id) from cbt.attempts t where t.assessment_id = a.id and t.status = 'final'),
    'url', 'https://kairo.techmedng.com/q/' || a.id)
  || case when a.event_config <> '{}'::jsonb then jsonb_build_object(
       'is_event', true, 'require_phone', a.require_phone, 'attempts_allowed', a.attempts_allowed,
       'event', a.event_config - 'v',
       'sections', (select coalesce(jsonb_agg(jsonb_build_object('name', s.name, 'draw_count', s.draw_count,
                       'subject_code', (select code from cbt.subjects where id = s.subject_id)) order by s.sort_order, s.name), '[]'::jsonb)
                    from cbt.assessment_sections s where s.assessment_id = a.id),
       'entries', (select count(*) from cbt.event_entries e where e.assessment_id = a.id),
       'event_url', 'https://kairo.techmedng.com/event/' || a.slug)
     else '{}'::jsonb end $$;
revoke execute on function cbt._public_card(cbt.assessments) from public, anon, authenticated;

-- ── 5. Students ─────────────────────────────────────────────────────────────────────────────
-- Start (or resume) an event: name + WhatsApp number required, one attempt per number.
create or replace function cbt.event_start(p_attempt uuid, p_assessment uuid, p_device text, p_phone text, p_name text)
returns jsonb language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
declare uid uuid := auth.uid(); a cbt.assessments; v_phone text := cbt.norm_ng_phone(p_phone);
        v_name text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g')); e cbt.event_entries; v jsonb; v_att uuid;
begin
  if uid is null then raise exception 'not signed in' using errcode = '28000'; end if;
  select * into a from cbt.assessments where id = p_assessment;
  if a.id is null then raise exception 'assessment is not open' using errcode = 'P0001'; end if;
  if not a.require_phone then return cbt.start_attempt(p_attempt, p_assessment, p_device, null); end if;
  if length(v_name) < 2 then raise exception 'enter your name' using errcode = '22023'; end if;
  if v_phone is null then raise exception 'enter a valid Nigerian WhatsApp number, e.g. 0803 123 4567' using errcode = '22023'; end if;
  select * into e from cbt.event_entries where assessment_id = a.id and phone = v_phone;
  if e.attempt_id is not null and e.user_id <> uid then
    raise exception 'this WhatsApp number has already taken this mock (one attempt per number)' using errcode = '23505';
  end if;
  perform set_config('cbt.event_entry', v_phone, true);
  v := cbt.start_attempt(p_attempt, p_assessment, p_device, null);
  perform set_config('cbt.event_entry', '', true);
  v_att := (v -> 'attempt' ->> 'id')::uuid;
  if not exists (select 1 from cbt.event_entries where attempt_id = v_att) then
    begin
      insert into cbt.event_entries (attempt_id, assessment_id, user_id, display_name, phone_raw, phone)
      values (v_att, a.id, uid, left(v_name, 80), left(btrim(p_phone), 40), v_phone);
    exception when unique_violation then
      raise exception 'this WhatsApp number has already taken this mock (one attempt per number)' using errcode = '23505';
    end;
    -- Same phone/browser, a different number: keep both, flag them for the winners check.
    update cbt.event_entries e2 set flagged = true, flag_reason = coalesce(e2.flag_reason, 'same device, different WhatsApp numbers')
    from cbt.attempts t2
    where e2.assessment_id = a.id and t2.id = e2.attempt_id and coalesce(p_device, '') not in ('', 'unknown') and t2.device_id = p_device
      and exists (select 1 from cbt.event_entries e3 join cbt.attempts t3 on t3.id = e3.attempt_id
                  where e3.assessment_id = a.id and t3.device_id = p_device and e3.phone <> e2.phone);
    update cbt.profiles set full_name = case when coalesce(btrim(full_name), '') = '' then left(v_name, 80) else full_name end,
                            phone = coalesce(nullif(phone, ''), v_phone)
    where id = uid;
  end if;
  return v || jsonb_build_object('entry', (select jsonb_build_object('display_name', display_name, 'phone_masked', cbt.mask_phone(phone))
                                           from cbt.event_entries where attempt_id = v_att));
end $$;

-- Leaving the tab during an event is allowed but logged.
create or replace function cbt.event_tab_switch(p_attempt uuid)
returns int language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
declare n int;
begin
  update cbt.event_entries e set tab_switches = e.tab_switches + 1
  from cbt.attempts t
  where e.attempt_id = p_attempt and t.id = e.attempt_id and t.user_id = auth.uid() and t.status = 'in_progress'
  returning e.tab_switches into n;
  return coalesce(n, 0);
end $$;

-- Ranking of an event: score, then faster, then earlier submission. One row per WhatsApp number by construction;
-- flagged and rejected attempts are left out.
create or replace function cbt._event_ranked(p_assessment uuid)
returns table(attempt_id uuid, rank int, user_id uuid, display_name text, phone text, score smallint, total smallint,
              duration_sec int, submitted_at timestamptz, tab_switches int, paid_at timestamptz)
language sql stable security definer set search_path = cbt, pg_temp as $$
  select e.attempt_id, (row_number() over (order by t.score desc, t.duration_sec asc nulls last, t.server_received_at asc))::int,
         e.user_id, e.display_name, e.phone, t.score, t.total, t.duration_sec, t.submitted_at, e.tab_switches, e.paid_at
  from cbt.event_entries e join cbt.attempts t on t.id = e.attempt_id
  where e.assessment_id = p_assessment and t.status = 'final' and not e.flagged $$;
revoke execute on function cbt._event_ranked(uuid) from public, anon, authenticated;

create or replace function cbt._prize_for(a cbt.assessments, p_rank int) returns jsonb language sql stable set search_path = cbt, pg_temp as $$
  select x from jsonb_array_elements(case when jsonb_typeof(a.event_config -> 'prize_config') = 'array' then a.event_config -> 'prize_config' else '[]' end) x
  where (x ->> 'place')::int = p_rank limit 1 $$;

-- The event result screen: score, rank, the pass/neutral/fail message and the prize table.
create or replace function cbt.event_result(p_attempt uuid)
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare t cbt.attempts; a cbt.assessments; e cbt.event_entries; v_pct numeric; v_rank int; v_players int; v_band text; m jsonb;
begin
  select * into t from cbt.attempts where id = p_attempt and (user_id = auth.uid() or cbt.is_staff());
  if t.id is null or t.status = 'in_progress' then raise exception 'no finished attempt' using errcode = 'P0002'; end if;
  select * into a from cbt.assessments where id = t.assessment_id;
  select * into e from cbt.event_entries where attempt_id = t.id;
  v_pct := case when t.total > 0 then round(100.0 * t.score / t.total, 1) else 0 end;
  select r.rank into v_rank from cbt._event_ranked(a.id) r where r.attempt_id = t.id;
  select count(*) into v_players from cbt._event_ranked(a.id);
  m := coalesce(a.event_config -> 'result_messages', '{}'::jsonb);
  v_band := case when v_pct >= coalesce((m -> 'pass' ->> 'min_pct')::numeric, 70) then 'pass'
                 when v_pct >= coalesce((m -> 'neutral' ->> 'min_pct')::numeric, 40) then 'neutral'
                 else 'fail' end;
  return jsonb_build_object(
    'assessment_id', a.id, 'slug', a.slug, 'title', a.title, 'status', t.status, 'reject_reason', t.reject_reason,
    'score', t.score, 'total', t.total, 'pct', v_pct, 'duration_sec', t.duration_sec,
    'rank', v_rank, 'players', v_players, 'band', v_band, 'message_html', m -> v_band ->> 'html',
    'prize', case when v_rank is not null then cbt._prize_for(a, v_rank) end,
    'prizes', coalesce(a.event_config -> 'prize_config', '[]'::jsonb),
    'closes_at', a.closes_at, 'closed', a.closes_at is not null and now() >= a.closes_at,
    'flagged', coalesce(e.flagged, false), 'display_name', e.display_name, 'phone_masked', cbt.mask_phone(e.phone),
    'links', coalesce(a.event_config -> 'links', '{}'::jsonb), 'share_text', a.event_config ->> 'share_text',
    'show_leaderboard', coalesce((a.event_config ->> 'show_leaderboard')::boolean, true),
    'event_url', 'https://kairo.techmedng.com/event/' || a.slug);
end $$;

-- Public leaderboard: first names and masked numbers only.
create or replace function cbt.event_leaderboard(p_slug text, p_limit int default 20)
returns jsonb language sql stable security definer set search_path = cbt, pg_temp as $$
  select jsonb_build_object(
    'title', a.title, 'slug', a.slug, 'status', a.status, 'opens_at', a.opens_at, 'closes_at', a.closes_at,
    'prizes', coalesce(a.event_config -> 'prize_config', '[]'::jsonb),
    'players', (select count(*) from cbt._event_ranked(a.id)),
    'rows', case when coalesce((a.event_config ->> 'show_leaderboard')::boolean, true) then
      (select coalesce(jsonb_agg(jsonb_build_object('rank', r.rank, 'name', cbt._first_name(r.display_name),
                 'phone', cbt.mask_phone(r.phone), 'score', r.score, 'total', r.total, 'duration_sec', r.duration_sec,
                 'is_me', r.user_id = auth.uid()) order by r.rank), '[]'::jsonb)
       from cbt._event_ranked(a.id) r where r.rank <= least(greatest(coalesce(p_limit, 20), 1), 100))
      else '[]'::jsonb end)
  from cbt.assessments a
  where a.slug = p_slug and a.event_config <> '{}'::jsonb and a.status in ('live', 'scheduled', 'closed', 'archived') $$;

revoke execute on function cbt.event_start(uuid, uuid, text, text, text) from public, anon;
grant execute on function cbt.event_start(uuid, uuid, text, text, text) to authenticated;
revoke execute on function cbt.event_tab_switch(uuid) from public, anon;
grant execute on function cbt.event_tab_switch(uuid) to authenticated;
revoke execute on function cbt.event_result(uuid) from public, anon;
grant execute on function cbt.event_result(uuid) to authenticated;
revoke execute on function cbt.event_leaderboard(text, int) from public;
grant execute on function cbt.event_leaderboard(text, int) to anon, authenticated;

-- ── 6. Admin ────────────────────────────────────────────────────────────────────────────────
create or replace function cbt._naira(p numeric) returns text language sql immutable set search_path = cbt, pg_temp as
$$ select '₦' || to_char(p, 'FM999,999,999,990') $$;

create or replace function cbt._event_caption(a cbt.assessments) returns text language sql stable security definer set search_path = cbt, pg_temp as $$
  select concat_ws(E'\n',
    case when a.title ~ '^[🎁🏆🔥🎉]' then a.title else '🎁 ' || a.title end,
    '',
    '📝 ' || cbt._paper_size(a.id) || ' questions' || coalesce(' · ' || round(a.time_limit_sec / 60.0) || ' minutes', '')
      || case when a.attempts_allowed = 1 then ' · 1 attempt' else '' end,
    case when a.prize_text is not null then '🏆 ' || a.prize_text end,
    case when a.opens_at is not null then '⏰ Opens ' || to_char(a.opens_at at time zone 'Africa/Lagos', 'Dy DD Mon, HH12:MI AM') end,
    case when a.closes_at is not null then '⌛ Closes ' || to_char(a.closes_at at time zone 'Africa/Lagos', 'Dy DD Mon, HH12:MI AM') || ' (Lagos time)' end,
    '👉 https://kairo.techmedng.com/event/' || a.slug,
    '',
    'Share with every UTME 2027 candidate you know. Practise free every day on KAIRO: https://kairo.techmedng.com',
    '#TECHMED #KAIRO #UTME2027') $$;
revoke execute on function cbt._event_caption(cbt.assessments) from public, anon, authenticated;

-- Problems that stop an event from going live (empty array = ready).
create or replace function cbt._event_issues(p_id uuid) returns text[] language sql stable security definer set search_path = cbt, pg_temp as $$
  select array_remove(array[
    case when a.closes_at is null then 'set a closing time' end,
    case when a.closes_at is not null and a.closes_at <= coalesce(a.opens_at, now()) then 'closing time must be after opening time' end,
    case when a.closes_at is not null and a.closes_at <= now() then 'closing time is in the past' end,
    case when a.time_limit_sec is null then 'set a time limit' end,
    case when not exists (select 1 from cbt.assessment_sections s where s.assessment_id = a.id) then 'add at least one section' end,
    (select string_agg(format('section "%s" has %s question(s) but draws %s', s.name,
              (select count(*) from cbt.assessment_questions aq where aq.section_id = s.id), s.draw_count), '; ')
     from cbt.assessment_sections s where s.assessment_id = a.id
       and (select count(*) from cbt.assessment_questions aq where aq.section_id = s.id) < s.draw_count),
    (select count(*) || ' question(s) are not in any section' from cbt.assessment_questions aq
     where aq.assessment_id = a.id and aq.section_id is null having count(*) > 0),
    (select count(*) || ' question(s) have no explanation' from cbt.assessment_questions aq
     join cbt.question_versions v on v.question_id = aq.question_id and v.version = aq.question_version
     where aq.assessment_id = a.id and coalesce(btrim(v.explanation_html), '') = '' having count(*) > 0)
  ], null) from cbt.assessments a where a.id = p_id $$;
revoke execute on function cbt._event_issues(uuid) from public, anon, authenticated;

create or replace function cbt._event_or_fail(p_id uuid, p_lock boolean default false) returns cbt.assessments
language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
declare a cbt.assessments;
begin
  select * into a from cbt.assessments where id = p_id and event_config <> '{}'::jsonb;
  if a.id is null then raise exception 'unknown event' using errcode = 'P0002'; end if;
  if p_lock and exists (select 1 from cbt.attempts where assessment_id = p_id) then
    raise exception 'students have already started this mock: its questions and sections are locked. Duplicate it to change them.' using errcode = '55000';
  end if;
  return a;
end $$;
revoke execute on function cbt._event_or_fail(uuid, boolean) from public, anon, authenticated;

-- Create or edit an event. Keys (all optional on edit):
--   title, slug, description (shown before start), instructions_html, opens_at, closes_at, time_limit_sec (1800),
--   attempts_allowed (1), require_phone (true), guests_allowed (true), show_answers_after (true), show_leaderboard (true),
--   log_tab_switch (true), featured, cover_image_url, share_image_url, share_text,
--   prize_config [{place, amount, currency:'NGN', type:'airtime'}], result_messages {pass:{min_pct,html},neutral:{min_pct,html},fail:{html}},
--   promo_lines [text], links {orientation, whatsapp, ...}, publish (true = validate and schedule).
create or replace function cbt.admin_event_save(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
declare
  uid uuid := cbt._require_event_admin();
  v_id uuid := (p ->> 'id')::uuid;
  a cbt.assessments; v_before jsonb; v_has boolean := false;
  v_opens timestamptz; v_closes timestamptz; v_slug text; v_cfg jsonb; v_prizes jsonb;
begin
  if v_id is not null then
    a := cbt._event_or_fail(v_id);
    v_before := to_jsonb(a);
    v_has := exists (select 1 from cbt.attempts where assessment_id = v_id);
  elsif coalesce(btrim(p ->> 'title'), '') = '' then
    raise exception 'a title is required' using errcode = '22023';
  end if;
  v_opens := case when p ? 'opens_at' then (p ->> 'opens_at')::timestamptz else a.opens_at end;
  v_closes := case when p ? 'closes_at' then (p ->> 'closes_at')::timestamptz else a.closes_at end;
  if v_closes is not null and v_opens is not null and v_closes <= v_opens then
    raise exception 'closing time must be after opening time' using errcode = '22023';
  end if;
  if v_has and ((p ? 'time_limit_sec' and (p ->> 'time_limit_sec')::int is distinct from a.time_limit_sec)
                or (p ? 'attempts_allowed' and nullif((p ->> 'attempts_allowed')::int, 0) is distinct from a.attempts_allowed)
                or (p ? 'require_phone' and (p ->> 'require_phone')::boolean is distinct from a.require_phone)) then
    raise exception 'students have already started: time limit, attempts and the phone rule are locked' using errcode = '55000';
  end if;
  if (p ->> 'time_limit_sec')::int is not null and (p ->> 'time_limit_sec')::int not between 60 and 21600 then
    raise exception 'time limit must be between 1 minute and 6 hours' using errcode = '22023';
  end if;
  if coalesce(btrim(p ->> 'slug'), '') <> '' then
    v_slug := cbt.slugify(p ->> 'slug');
    if exists (select 1 from cbt.assessments where slug = v_slug and id is distinct from v_id) then
      raise exception 'the web address "%" is taken', v_slug using errcode = '23505';
    end if;
  end if;
  v_prizes := p -> 'prize_config';
  if v_prizes is not null and (jsonb_typeof(v_prizes) <> 'array' or exists (
       select 1 from jsonb_array_elements(v_prizes) x
       where jsonb_typeof(x) <> 'object' or coalesce((x ->> 'place')::int, 0) < 1 or coalesce((x ->> 'amount')::numeric, -1) < 0)) then
    raise exception 'prize_config must be a list like [{"place":1,"amount":2000}]' using errcode = '22023';
  end if;
  if p ? 'promo_lines' and jsonb_typeof(p -> 'promo_lines') <> 'array' then
    raise exception 'promo_lines must be a list of lines' using errcode = '22023';
  end if;

  if v_id is null then
    insert into cbt.assessments (type, title, slug, created_by, status, ranked, shuffle_questions, shuffle_options,
                                 offline_allowed, answers_visibility, guests_allowed, require_phone, attempts_allowed,
                                 time_limit_sec, event_config)
    values ('challenge', btrim(p ->> 'title'), coalesce(v_slug, cbt._unique_slug(p ->> 'title')), uid, 'draft', true, true, false,
            false, 'after_submit', true, true, 1, 1800, '{"v":1}'::jsonb)
    returning * into a;
    v_id := a.id;
  end if;

  v_cfg := a.event_config || jsonb_strip_nulls(jsonb_build_object(
    'instructions_html', p -> 'instructions_html', 'prize_config', v_prizes, 'result_messages', p -> 'result_messages',
    'promo_lines', p -> 'promo_lines', 'links', p -> 'links', 'cover_image_url', p -> 'cover_image_url',
    'share_text', p -> 'share_text', 'show_leaderboard', p -> 'show_leaderboard', 'log_tab_switch', p -> 'log_tab_switch'));

  update cbt.assessments set
    title = coalesce(nullif(btrim(p ->> 'title'), ''), title),
    slug = coalesce(v_slug, slug),
    description = case when p ? 'description' then nullif(btrim(p ->> 'description'), '') else description end,
    opens_at = v_opens, closes_at = v_closes,
    time_limit_sec = coalesce((p ->> 'time_limit_sec')::int, time_limit_sec),
    attempts_allowed = case when p ? 'attempts_allowed' then nullif((p ->> 'attempts_allowed')::int, 0) else attempts_allowed end,
    require_phone = coalesce((p ->> 'require_phone')::boolean, require_phone),
    guests_allowed = coalesce((p ->> 'guests_allowed')::boolean, guests_allowed),
    answers_visibility = case when p ? 'show_answers_after'
      then (case when (p ->> 'show_answers_after')::boolean then 'after_submit' else 'after_close' end)::cbt.answers_visibility
      else answers_visibility end,
    featured = coalesce((p ->> 'featured')::boolean, featured),
    share_image_url = case when p ? 'share_image_url' then nullif(btrim(p ->> 'share_image_url'), '') else share_image_url end,
    event_config = v_cfg,
    max_winners = coalesce(nullif(jsonb_array_length(coalesce(v_cfg -> 'prize_config', '[]')), 0), max_winners),
    prize_text = coalesce((select 'Top ' || count(*) || ' win ' || coalesce(min(x ->> 'type'), 'prizes') || ': '
                                  || string_agg(cbt._naira((x ->> 'amount')::numeric), ' · ' order by (x ->> 'place')::int)
                           from jsonb_array_elements(coalesce(v_cfg -> 'prize_config', '[]')) x), prize_text)
  where id = v_id
  returning * into a;
  update cbt.assessments set caption = cbt._event_caption(a) where id = v_id returning * into a;

  perform cbt._audit(case when v_before is null then 'event_create' else 'event_edit' end, 'assessment', v_id::text,
                     jsonb_build_object('before', v_before, 'request', p, 'via', case when uid is null then 'api' else 'app' end));
  if coalesce((p ->> 'publish')::boolean, false) then perform cbt.admin_event_publish(v_id); end if;
  return cbt.admin_event_detail(v_id);
end $$;

-- Sections: [{name, draw_count, subject?: 'ENG', sort_order?, delete?: true}] upserted by name.
create or replace function cbt.admin_event_sections(p_id uuid, p_sections jsonb)
returns jsonb language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
declare x jsonb; o int := 0;
begin
  perform cbt._require_event_admin();
  perform cbt._event_or_fail(p_id, true);
  if jsonb_typeof(p_sections) <> 'array' then raise exception 'sections must be a list' using errcode = '22023'; end if;
  for x in select * from jsonb_array_elements(p_sections) loop
    o := o + 1;
    if coalesce(btrim(x ->> 'name'), '') = '' then raise exception 'every section needs a name' using errcode = '22023'; end if;
    if coalesce((x ->> 'delete')::boolean, false) then
      delete from cbt.assessment_sections where assessment_id = p_id and name = btrim(x ->> 'name');
      continue;
    end if;
    if coalesce((x ->> 'draw_count')::int, 0) < 1 then raise exception 'section "%" needs a draw_count of at least 1', x ->> 'name' using errcode = '22023'; end if;
    if x ->> 'subject' is not null and not exists (select 1 from cbt.subjects where code = x ->> 'subject') then
      raise exception 'unknown subject %', x ->> 'subject' using errcode = '22023';
    end if;
    insert into cbt.assessment_sections (assessment_id, name, subject_id, draw_count, sort_order)
    values (p_id, btrim(x ->> 'name'), (select id from cbt.subjects where code = x ->> 'subject'), (x ->> 'draw_count')::int,
            coalesce((x ->> 'sort_order')::int, o))
    on conflict (assessment_id, name) do update
      set draw_count = excluded.draw_count, subject_id = coalesce(excluded.subject_id, assessment_sections.subject_id),
          sort_order = excluded.sort_order;
  end loop;
  perform cbt._audit('event_sections', 'assessment', p_id::text, jsonb_build_object('sections', p_sections));
  update cbt.assessments a set caption = cbt._event_caption(a) where a.id = p_id;
  return cbt.admin_event_detail(p_id);
end $$;

-- Add up to 100 questions to a section's pool. Each item is either a bank question {question_id} or an event question
-- {stem, options: ["…","…",…] or {"A":"…",…}, correct: "B", explanation, subject?, topic_id?, promo?}.
-- Event questions are stored as unpublished questions (status 'reviewed'), so they never appear in normal practice.
create or replace function cbt.admin_event_add_questions(p_id uuid, p_section text, p_questions jsonb)
returns jsonb language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
declare
  uid uuid := cbt._require_event_admin();
  s cbt.assessment_sections; x jsonb; v_qid uuid; v_ver int; v_opts jsonb; v_correct text; v_subject smallint;
  v_hash text; v_stem text; v_pos int; n_added int := 0; n_skipped int := 0; v_skipped jsonb := '[]'::jsonb; i int := 0;
begin
  perform cbt._event_or_fail(p_id, true);
  select * into s from cbt.assessment_sections where assessment_id = p_id and name = btrim(p_section);
  if s.id is null then raise exception 'unknown section "%": add it with admin_event_sections first', p_section using errcode = 'P0002'; end if;
  if jsonb_typeof(p_questions) <> 'array' or jsonb_array_length(p_questions) not between 1 and 100 then
    raise exception 'send between 1 and 100 questions per call' using errcode = '22023';
  end if;
  select coalesce(max(position), 0) into v_pos from cbt.assessment_questions where assessment_id = p_id;
  for x in select * from jsonb_array_elements(p_questions) loop
    i := i + 1;
    if x ? 'question_id' then
      select q.id, q.version into v_qid, v_ver from cbt.questions q where q.id = (x ->> 'question_id')::uuid and q.status = 'published';
      if v_qid is null then raise exception 'item %: question % is not a published bank question', i, x ->> 'question_id' using errcode = '22023'; end if;
    else
      v_stem := btrim(coalesce(x ->> 'stem', ''));
      if v_stem = '' then raise exception 'item %: a stem (question text) is required', i using errcode = '22023'; end if;
      v_opts := case jsonb_typeof(x -> 'options')
        when 'array' then (select jsonb_agg(jsonb_build_object('key', chr(64 + o::int), 'html', btrim(t)) order by o)
                           from jsonb_array_elements_text(x -> 'options') with ordinality u(t, o))
        when 'object' then (select jsonb_agg(jsonb_build_object('key', upper(k), 'html', btrim(v)) order by upper(k))
                            from jsonb_each_text(x -> 'options') e(k, v))
        end;
      if v_opts is null or jsonb_array_length(v_opts) not between 4 and 5
         or exists (select 1 from jsonb_array_elements(v_opts) o where coalesce(o ->> 'html', '') = '' or o ->> 'key' !~ '^[A-E]$') then
        raise exception 'item %: give 4 or 5 non-empty options (A–E)', i using errcode = '22023';
      end if;
      v_correct := upper(btrim(coalesce(x ->> 'correct', '')));
      if not exists (select 1 from jsonb_array_elements(v_opts) o where o ->> 'key' = v_correct) then
        raise exception 'item %: correct answer "%" is not one of the options', i, x ->> 'correct' using errcode = '22023';
      end if;
      v_subject := coalesce((select id from cbt.subjects where code = x ->> 'subject'), s.subject_id);
      if v_subject is null then raise exception 'item %: give a subject (ENG, MTH, PHY, CHM, BIO) or set one on the section', i using errcode = '22023'; end if;
      v_hash := md5(lower(v_stem) || v_opts::text);
      select aq.question_id into v_qid from cbt.assessment_questions aq join cbt.questions q on q.id = aq.question_id
      where aq.assessment_id = p_id and q.content_hash = v_hash limit 1;
      if v_qid is not null then
        n_skipped := n_skipped + 1; v_skipped := v_skipped || jsonb_build_object('item', i, 'reason', 'already in this mock');
        v_qid := null; continue;
      end if;
      insert into cbt.questions (subject_id, topic_id, source, stem, stem_html, options, status, content_hash, topic_source)
      values (v_subject, (x ->> 'topic_id')::int, 'techmed_event', v_stem, v_stem, v_opts, 'reviewed', v_hash,
              case when x ? 'topic_id' then 'editor' end)
      returning id, version into v_qid, v_ver;
      insert into cbt.question_keys (question_id, correct_option, key_source, explanation, explanation_html, explanation_source)
      values (v_qid, v_correct, 'editor', nullif(btrim(x ->> 'explanation'), ''), nullif(btrim(x ->> 'explanation'), ''), 'editor');
      insert into cbt.question_versions (question_id, version, stem_html, options, correct_option, explanation_html, topic_id)
      values (v_qid, v_ver, v_stem, v_opts, v_correct, nullif(btrim(x ->> 'explanation'), ''), (x ->> 'topic_id')::int);
    end if;
    if exists (select 1 from cbt.assessment_questions where assessment_id = p_id and question_id = v_qid) then
      n_skipped := n_skipped + 1; v_skipped := v_skipped || jsonb_build_object('item', i, 'reason', 'already in this mock');
      v_qid := null; continue;
    end if;
    v_pos := v_pos + 1;
    insert into cbt.assessment_questions (assessment_id, question_id, question_version, position, section_id, promo)
    values (p_id, v_qid, v_ver, v_pos, s.id, nullif(btrim(x ->> 'promo'), ''));
    n_added := n_added + 1; v_qid := null;
  end loop;
  perform cbt._audit('event_add_questions', 'assessment', p_id::text,
                     jsonb_build_object('section', s.name, 'added', n_added, 'skipped', n_skipped, 'via', case when uid is null then 'api' else 'app' end));
  return jsonb_build_object('added', n_added, 'skipped', n_skipped, 'skipped_items', v_skipped,
                            'section', s.name, 'pool', (select count(*) from cbt.assessment_questions where section_id = s.id),
                            'draw_count', s.draw_count, 'issues', to_jsonb(cbt._event_issues(p_id)));
end $$;

-- Edit an event question. Explanation and promo line can change at any time; stem, options and key only before anyone starts.
create or replace function cbt.admin_event_update_question(p_id uuid, p_question uuid, p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
declare aq cbt.assessment_questions; q cbt.questions; v_has boolean;
begin
  perform cbt._require_event_admin();
  perform cbt._event_or_fail(p_id);
  select * into aq from cbt.assessment_questions where assessment_id = p_id and question_id = p_question;
  if aq.question_id is null then raise exception 'that question is not in this mock' using errcode = 'P0002'; end if;
  select * into q from cbt.questions where id = p_question;
  v_has := exists (select 1 from cbt.attempts where assessment_id = p_id);
  if p ? 'promo' then
    update cbt.assessment_questions set promo = nullif(btrim(p ->> 'promo'), '') where assessment_id = p_id and question_id = p_question;
  end if;
  if p ? 'explanation' then
    if q.source <> 'techmed_event' then raise exception 'bank questions are edited in the Question desk' using errcode = '22023'; end if;
    update cbt.question_keys set explanation = nullif(btrim(p ->> 'explanation'), ''), explanation_html = nullif(btrim(p ->> 'explanation'), ''),
           explanation_source = 'editor' where question_id = p_question;
    update cbt.question_versions set explanation_html = nullif(btrim(p ->> 'explanation'), '')
    where question_id = p_question and version = aq.question_version;
  end if;
  if p ? 'stem' or p ? 'options' or p ? 'correct' then
    if q.source <> 'techmed_event' then raise exception 'bank questions are edited in the Question desk' using errcode = '22023'; end if;
    if v_has then raise exception 'students have already started: the question text and key are locked' using errcode = '55000'; end if;
    perform cbt.admin_event_remove_question(p_id, p_question);
    return cbt.admin_event_add_questions(p_id, (select name from cbt.assessment_sections where id = aq.section_id), jsonb_build_array(
      jsonb_build_object('stem', coalesce(p ->> 'stem', q.stem),
                         'options', coalesce(p -> 'options', (select jsonb_object_agg(o ->> 'key', o ->> 'html') from jsonb_array_elements(q.options) o)),
                         'correct', coalesce(p ->> 'correct', (select correct_option from cbt.question_keys where question_id = p_question)),
                         'explanation', coalesce(p ->> 'explanation', (select explanation from cbt.question_keys where question_id = p_question)),
                         'subject', (select code from cbt.subjects where id = q.subject_id), 'topic_id', q.topic_id,
                         'promo', coalesce(p ->> 'promo', aq.promo))));
  end if;
  perform cbt._audit('event_update_question', 'assessment', p_id::text, jsonb_build_object('question', p_question, 'change', p));
  return jsonb_build_object('updated', p_question);
end $$;

create or replace function cbt.admin_event_remove_question(p_id uuid, p_question uuid)
returns jsonb language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
begin
  perform cbt._require_event_admin();
  perform cbt._event_or_fail(p_id, true);
  delete from cbt.assessment_questions where assessment_id = p_id and question_id = p_question;
  if not found then raise exception 'that question is not in this mock' using errcode = 'P0002'; end if;
  -- An event-only question that is no longer used anywhere is retired (never deleted).
  update cbt.questions set status = 'retired' where id = p_question and source = 'techmed_event'
    and not exists (select 1 from cbt.assessment_questions where question_id = p_question);
  perform cbt._audit('event_remove_question', 'assessment', p_id::text, jsonb_build_object('question', p_question));
  return jsonb_build_object('removed', p_question, 'issues', to_jsonb(cbt._event_issues(p_id)));
end $$;

-- Validate and schedule: live now if the opening time has passed, otherwise scheduled (it opens itself).
create or replace function cbt.admin_event_publish(p_id uuid)
returns jsonb language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
declare a cbt.assessments; v_issues text[];
begin
  perform cbt._require_event_admin();
  a := cbt._event_or_fail(p_id);
  if a.status not in ('draft', 'scheduled') then raise exception 'this mock is already %', a.status using errcode = '55000'; end if;
  v_issues := cbt._event_issues(p_id);
  if cardinality(v_issues) > 0 then raise exception 'not ready to publish: %', array_to_string(v_issues, '; ') using errcode = '22023'; end if;
  update cbt.assessments set opens_at = coalesce(opens_at, now()),
         status = case when coalesce(opens_at, now()) <= now() then 'live' else 'scheduled' end::cbt.assessment_status
  where id = p_id returning * into a;
  update cbt.assessments set caption = cbt._event_caption(a) where id = p_id;
  perform cbt._audit('event_publish', 'assessment', p_id::text, jsonb_build_object('status', a.status));
  return jsonb_build_object('id', a.id, 'status', a.status, 'opens_at', a.opens_at, 'closes_at', a.closes_at,
                            'event_url', 'https://kairo.techmedng.com/event/' || a.slug);
end $$;

-- unpublish (back to draft, before anyone starts) | close (now) | reopen (needs a later closes_at) | archive | duplicate
create or replace function cbt.admin_event_action(p_id uuid, p_action text, p_closes_at timestamptz default null)
returns jsonb language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
declare uid uuid := cbt._require_event_admin(); a cbt.assessments; v_new uuid; m record;
begin
  a := cbt._event_or_fail(p_id);
  case p_action
    when 'unpublish' then
      if exists (select 1 from cbt.attempts where assessment_id = p_id) then raise exception 'students have started: close it instead' using errcode = '55000'; end if;
      update cbt.assessments set status = 'draft' where id = p_id;
    when 'close' then
      if a.status not in ('live', 'scheduled') then raise exception 'this mock is not open' using errcode = '55000'; end if;
      update cbt.assessments set status = 'closed', featured = false,
             opens_at = least(coalesce(opens_at, now()), now() - interval '1 second'), closes_at = least(coalesce(closes_at, now()), now())
      where id = p_id;
    when 'reopen' then
      if p_closes_at is null or p_closes_at <= now() then raise exception 'give a new closing time in the future' using errcode = '22023'; end if;
      update cbt.assessments set status = 'live', closes_at = p_closes_at where id = p_id;
    when 'archive' then
      update cbt.assessments set status = 'archived', featured = false where id = p_id;
    when 'duplicate' then
      insert into cbt.assessments (type, title, slug, description, time_limit_sec, attempts_allowed, shuffle_questions, shuffle_options,
             answers_visibility, ranked, offline_allowed, guests_allowed, prize_text, max_winners, result_config, share_image_url,
             require_phone, event_config, created_by, status)
      select type, title || ' (copy)', cbt._unique_slug(title || ' copy'), description, time_limit_sec, attempts_allowed, true, true,
             answers_visibility, true, false, guests_allowed, prize_text, max_winners, result_config, share_image_url,
             require_phone, event_config, uid, 'draft'
      from cbt.assessments where id = p_id returning id into v_new;
      for m in select * from cbt.assessment_sections where assessment_id = p_id loop
        with ns as (insert into cbt.assessment_sections (assessment_id, name, subject_id, draw_count, sort_order)
                    values (v_new, m.name, m.subject_id, m.draw_count, m.sort_order) returning id)
        insert into cbt.assessment_questions (assessment_id, question_id, question_version, position, section_id, promo)
        select v_new, aq.question_id, aq.question_version, aq.position, (select id from ns), aq.promo
        from cbt.assessment_questions aq where aq.section_id = m.id;
      end loop;
      perform cbt._audit('event_duplicate', 'assessment', v_new::text, jsonb_build_object('from', p_id));
      return cbt.admin_event_detail(v_new);
    else raise exception 'unknown action %', p_action using errcode = '22023';
  end case;
  perform cbt._audit('event_' || p_action, 'assessment', p_id::text, jsonb_build_object('before_status', a.status));
  return (select jsonb_build_object('id', id, 'status', status, 'opens_at', opens_at, 'closes_at', closes_at) from cbt.assessments where id = p_id);
end $$;

create or replace function cbt.admin_event_list()
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
begin
  perform cbt._require_event_admin();
  return (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'title', a.title, 'slug', a.slug, 'status', a.status,
            'opens_at', a.opens_at, 'closes_at', a.closes_at, 'paper_size', cbt._paper_size(a.id),
            'pool', (select count(*) from cbt.assessment_questions aq where aq.assessment_id = a.id),
            'entries', (select count(*) from cbt.event_entries e where e.assessment_id = a.id),
            'finished', (select count(*) from cbt.event_entries e join cbt.attempts t on t.id = e.attempt_id where e.assessment_id = a.id and t.status = 'final'),
            'event_url', 'https://kairo.techmedng.com/event/' || a.slug) order by coalesce(a.opens_at, a.created_at) desc), '[]'::jsonb)
          from cbt.assessments a where a.event_config <> '{}'::jsonb and a.status <> 'archived');
end $$;

create or replace function cbt.admin_event_detail(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare a cbt.assessments;
begin
  perform cbt._require_event_admin();
  a := cbt._event_or_fail(p_id);
  return jsonb_build_object(
    'event', (to_jsonb(a) - 'created_by' - 'result_config') || jsonb_build_object(
      'paper_size', cbt._paper_size(a.id), 'has_attempts', exists (select 1 from cbt.attempts where assessment_id = a.id),
      'event_url', 'https://kairo.techmedng.com/event/' || a.slug,
      'leaderboard_url', 'https://kairo.techmedng.com/event/' || a.slug || '/leaderboard'),
    'issues', to_jsonb(cbt._event_issues(a.id)),
    'sections', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'draw_count', s.draw_count, 'sort_order', s.sort_order,
                    'subject', (select code from cbt.subjects where id = s.subject_id),
                    'pool', (select count(*) from cbt.assessment_questions aq where aq.section_id = s.id)) order by s.sort_order, s.name), '[]'::jsonb)
                 from cbt.assessment_sections s where s.assessment_id = a.id),
    'questions', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'position', aq.position,
                    'section', (select name from cbt.assessment_sections where id = aq.section_id),
                    'subject', sj.code, 'source', q.source, 'year', q.year,
                    'stem', left(regexp_replace(coalesce(v.stem_html, ''), '<[^>]+>', '', 'g'), 240),
                    'options', v.options, 'correct', v.correct_option,
                    'explanation', v.explanation_html, 'promo', aq.promo,
                    'promo_shown', cbt._promo_line(a, aq.promo, aq.position::int)) order by aq.position), '[]'::jsonb)
                  from cbt.assessment_questions aq join cbt.questions q on q.id = aq.question_id
                  join cbt.question_versions v on v.question_id = aq.question_id and v.version = aq.question_version
                  join cbt.subjects sj on sj.id = q.subject_id
                  where aq.assessment_id = a.id));
end $$;

create or replace function cbt.admin_event_stats(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare a cbt.assessments;
begin
  perform cbt._require_event_admin();
  a := cbt._event_or_fail(p_id);
  return (
    with e as (select e.*, t.status, t.score, t.total, t.duration_sec from cbt.event_entries e join cbt.attempts t on t.id = e.attempt_id
               where e.assessment_id = a.id)
    select jsonb_build_object(
      'status', a.status, 'opens_at', a.opens_at, 'closes_at', a.closes_at,
      'entries', (select count(*) from e),
      'finished', (select count(*) from e where status = 'final'),
      'in_progress', (select count(*) from e where status = 'in_progress'),
      'completion_rate', (select round(100.0 * count(*) filter (where status = 'final') / nullif(count(*), 0), 1) from e),
      'avg_score', (select round(avg(score), 2) from e where status = 'final'),
      'avg_pct', (select round(avg(100.0 * score / nullif(total, 0)), 1) from e where status = 'final'),
      'top_score', (select max(score) from e where status = 'final'),
      'avg_duration_sec', (select round(avg(duration_sec)) from e where status = 'final'),
      'flagged', (select count(*) from e where flagged),
      'with_tab_switches', (select count(*) from e where tab_switches > 0),
      'guests', (select count(*) from e join auth.users u on u.id = e.user_id where coalesce(u.is_anonymous, false)),
      'sections', (select coalesce(jsonb_agg(jsonb_build_object('name', x.name, 'answered', x.n, 'correct', x.c,
                      'accuracy', round(100.0 * x.c / nullif(x.n, 0), 1)) order by x.sort_order), '[]'::jsonb)
                   from (select s.name, s.sort_order, count(aa.*) n, count(*) filter (where aa.is_correct) c
                         from cbt.assessment_sections s
                         join cbt.assessment_questions aq on aq.section_id = s.id
                         join cbt.attempt_answers aa on aa.question_id = aq.question_id
                         join e on e.attempt_id = aa.attempt_id and e.status = 'final'
                         where s.assessment_id = a.id
                         group by s.name, s.sort_order) x)));
end $$;

-- Ranked winners with full numbers (default: as many places as the prize table has, else 5).
create or replace function cbt.admin_event_winners(p_id uuid, p_top int default null)
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare a cbt.assessments; v_top int;
begin
  perform cbt._require_event_admin();
  a := cbt._event_or_fail(p_id);
  v_top := least(greatest(coalesce(p_top, nullif(jsonb_array_length(coalesce(a.event_config -> 'prize_config', '[]')), 0), a.max_winners, 5), 1), 500);
  return jsonb_build_object('closed', a.closes_at is not null and now() >= a.closes_at, 'top', v_top,
    'winners', (select coalesce(jsonb_agg(jsonb_build_object('rank', r.rank, 'attempt_id', r.attempt_id, 'name', r.display_name,
                   'phone', r.phone, 'phone_masked', cbt.mask_phone(r.phone), 'email', p.email,
                   'guest', coalesce(u.is_anonymous, false), 'score', r.score, 'total', r.total, 'duration_sec', r.duration_sec,
                   'submitted_at', r.submitted_at, 'tab_switches', r.tab_switches,
                   'prize', cbt._prize_for(a, r.rank), 'paid_at', r.paid_at) order by r.rank), '[]'::jsonb)
                from cbt._event_ranked(a.id) r left join cbt.profiles p on p.id = r.user_id left join auth.users u on u.id = r.user_id
                where r.rank <= v_top),
    'flagged', (select coalesce(jsonb_agg(jsonb_build_object('attempt_id', e.attempt_id, 'name', e.display_name, 'phone', e.phone,
                   'score', t.score, 'total', t.total, 'duration_sec', t.duration_sec, 'reason', e.flag_reason)
                   order by t.score desc nulls last, t.duration_sec), '[]'::jsonb)
                from cbt.event_entries e join cbt.attempts t on t.id = e.attempt_id where e.assessment_id = a.id and e.flagged));
end $$;

-- Every entry (CSV export / WhatsApp follow-up), with per-section scores.
create or replace function cbt.admin_event_entries(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare a cbt.assessments;
begin
  perform cbt._require_event_admin();
  a := cbt._event_or_fail(p_id);
  return (select coalesce(jsonb_agg(jsonb_build_object(
            'rank', r.rank, 'attempt_id', e.attempt_id, 'name', e.display_name, 'phone', e.phone, 'phone_raw', e.phone_raw,
            'email', p.email, 'guest', coalesce(u.is_anonymous, false), 'status', t.status, 'score', t.score, 'total', t.total,
            'pct', case when t.total > 0 then round(100.0 * t.score / t.total, 1) end, 'duration_sec', t.duration_sec,
            'started_at', t.started_at, 'submitted_at', t.submitted_at, 'tab_switches', e.tab_switches,
            'flagged', e.flagged, 'flag_reason', e.flag_reason, 'paid_at', e.paid_at,
            'sections', (select coalesce(jsonb_object_agg(x.name, x.c || '/' || x.n), '{}'::jsonb) from (
                           select s.name, count(*) n, count(*) filter (where aa.is_correct) c
                           from cbt.attempt_questions ap
                           join cbt.assessment_questions aq on aq.assessment_id = a.id and aq.question_id = ap.question_id
                           join cbt.assessment_sections s on s.id = aq.section_id
                           left join cbt.attempt_answers aa on aa.attempt_id = ap.attempt_id and aa.question_id = ap.question_id
                           where ap.attempt_id = e.attempt_id group by s.name) x))
          order by r.rank nulls last, t.score desc nulls last, e.created_at), '[]'::jsonb)
          from cbt.event_entries e join cbt.attempts t on t.id = e.attempt_id
          left join cbt._event_ranked(a.id) r on r.attempt_id = e.attempt_id
          left join cbt.profiles p on p.id = e.user_id left join auth.users u on u.id = e.user_id
          where e.assessment_id = a.id);
end $$;

create or replace function cbt.admin_event_mark_paid(p_attempt uuid, p_paid boolean default true)
returns jsonb language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
declare uid uuid := cbt._require_event_admin(); e cbt.event_entries;
begin
  update cbt.event_entries set paid_at = case when p_paid then now() end, paid_by = case when p_paid then uid end
  where attempt_id = p_attempt returning * into e;
  if e.attempt_id is null then raise exception 'unknown entry' using errcode = 'P0002'; end if;
  perform cbt._audit(case when p_paid then 'event_paid' else 'event_unpaid' end, 'attempt', p_attempt::text, null);
  return jsonb_build_object('attempt_id', e.attempt_id, 'paid_at', e.paid_at);
end $$;

-- Flag an entry (off the ranking, with a reason) or clear the flag.
create or replace function cbt.admin_event_flag(p_attempt uuid, p_flag boolean, p_reason text default null)
returns jsonb language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
declare e cbt.event_entries;
begin
  perform cbt._require_event_admin();
  if p_flag and coalesce(btrim(p_reason), '') = '' then raise exception 'give a reason' using errcode = '22023'; end if;
  update cbt.event_entries set flagged = p_flag, flag_reason = case when p_flag then btrim(p_reason) end
  where attempt_id = p_attempt returning * into e;
  if e.attempt_id is null then raise exception 'unknown entry' using errcode = 'P0002'; end if;
  perform cbt._audit(case when p_flag then 'event_flag' else 'event_unflag' end, 'attempt', p_attempt::text, jsonb_build_object('reason', p_reason));
  return jsonb_build_object('attempt_id', e.attempt_id, 'flagged', e.flagged, 'flag_reason', e.flag_reason);
end $$;

do $$ declare f text; begin
  foreach f in array array['admin_event_save(jsonb)', 'admin_event_sections(uuid, jsonb)', 'admin_event_add_questions(uuid, text, jsonb)',
    'admin_event_update_question(uuid, uuid, jsonb)', 'admin_event_remove_question(uuid, uuid)', 'admin_event_publish(uuid)',
    'admin_event_action(uuid, text, timestamptz)', 'admin_event_list()', 'admin_event_detail(uuid)', 'admin_event_stats(uuid)',
    'admin_event_winners(uuid, int)', 'admin_event_entries(uuid)', 'admin_event_mark_paid(uuid, boolean)',
    'admin_event_flag(uuid, boolean, text)'] loop
    execute format('revoke execute on function cbt.%s from public, anon', f);
    execute format('grant execute on function cbt.%s to authenticated, service_role', f);
  end loop;
end $$;

-- ── 7. Opens and closes by itself ───────────────────────────────────────────────────────────
create or replace function cbt.events_tick()
returns jsonb language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
declare n_open int; n_close int; n_fin int := 0; r record;
begin
  update cbt.assessments set status = 'live'
  where status = 'scheduled' and opens_at <= now() and (closes_at is null or closes_at > now());
  get diagnostics n_open = row_count;
  update cbt.assessments set status = 'closed', featured = false
  where status in ('live', 'scheduled') and event_config <> '{}'::jsonb and closes_at <= now();
  get diagnostics n_close = row_count;
  -- Event attempts whose time ran out (plus the 1-minute submit grace) are marked on what the server saved.
  for r in select t.id from cbt.attempts t join cbt.assessments a on a.id = t.assessment_id
           where t.status = 'in_progress' and a.require_phone and t.deadline_at < now() - interval '2 minutes' limit 500 loop
    if cbt._finish_attempt(r.id) = 'finished' then n_fin := n_fin + 1; end if;
  end loop;
  return jsonb_build_object('opened', n_open, 'closed', n_close, 'finished', n_fin);
end $$;
revoke execute on function cbt.events_tick() from public, anon, authenticated;

select cron.schedule('kairo-events-tick', '* * * * *', 'select cbt.events_tick()');
