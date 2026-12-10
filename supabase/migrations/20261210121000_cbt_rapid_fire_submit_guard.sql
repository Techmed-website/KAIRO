-- Rapid Fire answers are marked one at a time by cbt.rf_move. A normal submit (from the phone's outbox, or a modified
-- app) may only END a run; it can never rewrite its answers. Only the 'if a.type = 'rapid_fire'' block is new.
CREATE OR REPLACE FUNCTION cbt.submit_attempt(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'cbt', 'pg_temp'
AS $function$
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

  if a.type = 'rapid_fire' then
    if t.id is null then
      return jsonb_build_object('status', 'rejected', 'already_received', false, 'score', 0, 'total', 0,
                                'reject_reason', 'must_start_online');
    end if;
    perform cbt._rf_end(t.id, 'stopped');
    select * into t from cbt.attempts where id = v_id;
    return jsonb_build_object('status', t.status, 'already_received', true, 'score', t.score,
                              'total', t.total, 'reject_reason', t.reject_reason);
  end if;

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
end $function$;
