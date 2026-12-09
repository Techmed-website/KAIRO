-- No repeated questions, and JAMB-standard English passages (9 Dec 2026)
--
-- 1. Twin questions. The bank holds the same past question under two ids when it was set in two years
--    (same wording, options in a different order). Operation 100 never repeated an id, but students met
--    these twins and saw "the same question again". `questions.twin_key` = the wording + the options,
--    sorted, + the diagram + the passage, normalised. Pickers treat questions with the same key as one.
-- 2. Passages are whole blocks. A comprehension passage's questions now come together on one day, never
--    spread over several days, and a set carries at most one comprehension passage and one cloze passage
--    (the JAMB UTME layout). A full mock (Operation 100 mock days and the JAMB mock in Practice) always
--    leads English with one comprehension passage, then one cloze passage, then the single questions.
-- 3. Practice and mocks also skip twins of questions the student has already answered when fresh ones exist.
--
-- No rows are deleted or changed; the only table change is one generated column plus an index.

-- 1. Twin key -------------------------------------------------------------------------------------------
create or replace function cbt._norm_text(t text) returns text
language sql immutable parallel safe as $$
  select lower(regexp_replace(regexp_replace(coalesce(t, ''), '<[^>]+>', '', 'g'), '[^a-zA-Z0-9]+', '', 'g'))
$$;

create or replace function cbt._twin_key(p_id uuid, p_stem text, p_stem_html text, p_options jsonb, p_image text, p_passage uuid)
returns text language sql immutable parallel safe as $$
  select case when length(s) + length(o) < 8 then p_id::text  -- nothing to compare: the question is its own twin
              else md5(s || '|' || o || '|' || coalesce(p_image, '') || '|' || coalesce(p_passage::text, '')) end
  from (select cbt._norm_text(coalesce(nullif(p_stem, ''), p_stem_html)) as s,
               coalesce((select string_agg(v, '|' order by v)
                         from (select cbt._norm_text(coalesce(x ->> 'html', x ->> 'text', x #>> '{}')) as v
                               from jsonb_array_elements(case when jsonb_typeof(p_options) = 'array' then p_options else '[]'::jsonb end) x) z), '') as o) k
$$;

alter table cbt.questions add column if not exists twin_key text
  generated always as (cbt._twin_key(id, stem, stem_html, options, image_file, passage_id)) stored;
create index if not exists questions_subject_twin_idx on cbt.questions (subject_id, twin_key);

-- 2. Shared set filler ------------------------------------------------------------------------------------
-- The caller fills temp table _cand (one row per candidate, lower rk = wanted first), then calls this.
-- Returns the chosen questions in paper order: comprehension passage, cloze passage, then single questions.
create or replace function cbt._fill_units(p_n int, p_comp_max int, p_cloze_max int, p_force_passages boolean)
returns table(question_id uuid, version int, is_review boolean)
language plpgsql volatile set search_path = cbt, pg_temp set jit = off as $$
#variable_conflict use_column
declare u record; v_left int := p_n; v_comp int := 0; v_cloze int := 0; v_ord int := 0;
begin
  create temp table if not exists _cand_d (id uuid, version int, unit uuid, kind smallint, rk float8, is_review boolean, sref text) on commit drop;
  create temp table if not exists _cand_out (id uuid, version int, is_review boolean, kind smallint, uord int, sref text) on commit drop;
  truncate _cand_d; truncate _cand_out;

  -- One question per twin group (the most wanted one).
  insert into _cand_d
  select id, version, coalesce(passage_id, id), 0, rk, is_review, lpad(length(coalesce(source_ref, ''))::text, 4, '0') || coalesce(source_ref, '')
  from (select distinct on (twin_key) * from _cand order by twin_key, rk) d;

  -- kind: 1 = comprehension passage, 2 = other passage (cloze etc.), 3 = single question.
  update _cand_d d set kind = case when d.unit = d.id then 3 when k.comp then 1 else 2 end
  from (select unit, coalesce(bool_or(t.name ilike 'comprehension%'), false) as comp
        from _cand_d x join cbt.questions c on c.id = x.id left join cbt.topics t on t.id = c.topic_id group by unit) k
  where k.unit = d.unit;

  for u in
    select unit, min(kind) as kind, count(*)::int as n, min(rk) as urk from _cand_d group by unit
    order by case when p_force_passages and min(kind) < 3 then 0 else 1 end, min(rk)
  loop
    exit when v_left <= 0;
    continue when u.n > v_left;
    if u.kind = 1 then continue when v_comp >= p_comp_max; v_comp := v_comp + 1;
    elsif u.kind = 2 then continue when v_cloze >= p_cloze_max; v_cloze := v_cloze + 1;
    end if;
    v_ord := v_ord + 1;
    insert into _cand_out select id, version, is_review, kind, v_ord, sref from _cand_d where unit = u.unit;
    v_left := v_left - u.n;
  end loop;

  return query select o.id, o.version, o.is_review from _cand_out o order by o.kind, o.uord, o.sref;
end $$;
revoke execute on function cbt._fill_units(int, int, int, boolean) from public, anon, authenticated;

-- 3. Operation 100 picker ------------------------------------------------------------------------------------
create or replace function cbt._op100_pick2(p_user uuid, p_subject smallint, p_n integer, p_mixed boolean, p_exclude uuid[], p_mock boolean)
returns table(question_id uuid, version integer, is_review boolean)
language plpgsql volatile security definer set search_path = cbt, pg_temp set jit = off as $function$
#variable_conflict use_column
declare c cbt.op100_config := cbt._op100_cfg(); v_eng boolean;
begin
  v_eng := (select code from cbt.subjects where id = p_subject) = 'ENG';
  create temp table if not exists _cand (id uuid, version int, twin_key text, passage_id uuid, rk float8, is_review boolean, source_ref text) on commit drop;
  truncate _cand;

  insert into _cand
  with seen as (   -- Operation 100 questions already set for this student, by twin group
    select q.twin_key, max(d.day) as last_seen,
           bool_or(exists (select 1 from cbt.attempt_answers aa join cbt.attempts t on t.id = aa.attempt_id
                           where t.assessment_id = d.assessment_id and t.user_id = p_user and t.status = 'final'
                             and aa.question_id = aq.question_id and aa.is_correct is not true)) as wrong
    from cbt.op100_days d join cbt.assessment_questions aq on aq.assessment_id = d.assessment_id
    join cbt.questions q on q.id = aq.question_id
    where d.user_id = p_user and q.subject_id = p_subject
    group by q.twin_key
  ), elsewhere as (  -- answered in ordinary practice: still allowed, but after questions never met anywhere
    select distinct q.twin_key from cbt.attempts t join cbt.attempt_answers aa on aa.attempt_id = t.id
    join cbt.questions q on q.id = aa.question_id
    where t.user_id = p_user and q.subject_id = p_subject
  ), eligible as (
    select q.id, q.version, q.twin_key, q.passage_id, q.source_ref, coalesce(o.position, 9999) as pos,
           ('x' || substr(md5(coalesce(q.passage_id, q.id)::text || p_user::text), 1, 8))::bit(32)::bigint / 4294967296.0 as jitter
    from cbt.questions q
    left join cbt.topic_order o on o.topic_id = q.topic_id
    where q.status = 'published' and q.subject_id = p_subject
      and (q.topic_id is null or not (q.topic_id = any(c.excluded_topics)))
      and exists (select 1 from cbt.question_keys k where k.question_id = q.id)
      and not exists (select 1 from cbt.question_reports r where r.question_id = q.id and r.status = 'open')
      and not (q.id = any(p_exclude))
  )
  select e.id, e.version, e.twin_key, e.passage_id,
         case when s.twin_key is null
              then (case when p_mixed then 0 else e.pos end) * 4
                   + case when exists (select 1 from elsewhere x where x.twin_key = e.twin_key) then 2 else 0 end + e.jitter
              else 1e7 + case when s.wrong then 0 else 1e6 end + (s.last_seen - c.start_date) * 4 + e.jitter end,
         s.twin_key is not null, e.source_ref
  from eligible e left join seen s on s.twin_key = e.twin_key;

  return query select * from cbt._fill_units(p_n,
    case when v_eng then 1 else 999 end,
    case when v_eng then 1 else 999 end,
    p_mock and v_eng);
end $function$;
revoke execute on function cbt._op100_pick2(uuid, smallint, integer, boolean, uuid[], boolean) from public, anon, authenticated;

-- The old entry point stays (same signature) and now uses the new picker.
create or replace function cbt._op100_pick(p_user uuid, p_subject smallint, p_n integer, p_mixed boolean, p_exclude uuid[])
returns table(question_id uuid, version integer, is_review boolean)
language sql volatile security definer set search_path = cbt, pg_temp set jit = off as $$
  select * from cbt._op100_pick2(p_user, p_subject, p_n, p_mixed, p_exclude, false)
$$;
revoke execute on function cbt._op100_pick(uuid, smallint, integer, boolean, uuid[]) from public, anon, authenticated;

create or replace function cbt._op100_build_day(p_user uuid, p_day date)
returns cbt.op100_days language plpgsql volatile security definer set search_path = cbt, pg_temp set jit = off as $$
declare
  c cbt.op100_config := cbt._op100_cfg(); e cbt.op100_enrolments; d cbt.op100_days;
  v_no int := p_day - c.start_date + 1; v_mock boolean := p_day = any(c.mock_dates);
  v_n int; v_each int; v_extra int; i int := 0; v_sid smallint; v_count int; v_a uuid; v_total int;
  v_review uuid[] := '{}'; v_picked uuid[] := '{}'; r record;
begin
  perform pg_advisory_xact_lock(hashtextextended('op100:' || p_user::text || ':' || p_day::text, 0));
  select * into d from cbt.op100_days where user_id = p_user and day = p_day;
  if d.assessment_id is not null then return d; end if;
  select * into e from cbt.op100_enrolments where user_id = p_user;
  if e.user_id is null then raise exception 'not enrolled' using errcode = 'P0002'; end if;
  if p_day < c.start_date or p_day > c.end_date then raise exception 'not a race day' using errcode = '22023'; end if;

  v_n := cardinality(e.subjects);
  v_each := c.daily_total / v_n; v_extra := c.daily_total % v_n;

  insert into cbt.assessments (type, title, time_limit_sec, opens_at, attempts_allowed, answers_visibility,
                               ranked, offline_allowed, status, created_by, personal)
  values (case when v_mock then 'mock' else 'practice' end::cbt.assessment_type,
          'Operation 100 · Day ' || v_no || case when v_mock then ' · Mock' else '' end,
          3600, (p_day + time '06:00') at time zone 'Africa/Lagos', null, 'after_submit',
          false, false, 'live', p_user, true)
  returning id into v_a;

  foreach v_sid in array e.subjects loop
    i := i + 1;
    v_count := case when v_mock then case when (select code from cbt.subjects where id = v_sid) = 'ENG' then 60 else 40 end
                    else v_each + case when i <= v_extra then 1 else 0 end end;
    for r in select * from cbt._op100_pick2(p_user, v_sid, v_count, v_no >= c.exam_mode_day or v_mock, v_picked, v_mock) loop
      insert into cbt.assessment_questions (assessment_id, question_id, question_version, position)
      values (v_a, r.question_id, r.version, cardinality(v_picked) + 1);
      v_picked := v_picked || r.question_id;
      if r.is_review then v_review := v_review || r.question_id; end if;
    end loop;
  end loop;
  v_total := cardinality(v_picked);
  if v_total = 0 then raise exception 'no questions available' using errcode = 'P0002'; end if;
  if v_mock then
    update cbt.assessments set time_limit_sec = greatest(600, (7200 * v_total / 180)) where id = v_a;
  end if;

  insert into cbt.op100_days (user_id, day, day_no, assessment_id, is_mock, review_ids, total)
  values (p_user, p_day, v_no, v_a, v_mock, v_review, v_total)
  on conflict (user_id, day) do update set assessment_id = excluded.assessment_id, is_mock = excluded.is_mock,
    review_ids = excluded.review_ids, total = excluded.total
  returning * into d;
  return d;
end $$;
revoke execute on function cbt._op100_build_day(uuid, date) from public, anon, authenticated;

-- 4. Practice: mixed sets and the JAMB mock -------------------------------------------------------------------
create or replace function cbt.create_practice(p jsonb)
returns jsonb language plpgsql security definer set search_path = cbt, pg_temp as $$
declare
  uid uuid := auth.uid();
  v_mode text := p ->> 'mode';
  v_feedback text := coalesce(p ->> 'feedback', 'instant');
  v_time int := nullif(p ->> 'time_limit_sec', '')::int;
  v_count int := least(coalesce(nullif(p ->> 'count', '')::int, 40), 200);
  v_a uuid; v_title text; v_type cbt.assessment_type := 'practice'; v_n int; v_want int; v_eng boolean; v_i int;
  sub jsonb; v_subject smallint; v_years int[]; v_topics int[]; r record;
begin
  if uid is null then raise exception 'not signed in' using errcode = '28000'; end if;
  perform cbt.ensure_profile();
  if v_mode not in ('year','topic','mixed','mock') then raise exception 'unknown mode %', v_mode using errcode = '22023'; end if;
  if v_mode = 'mock' then v_feedback := 'end'; v_time := 7200; v_type := 'mock'; end if;
  if v_time is not null and v_mode <> 'mock' then v_type := 'topic_test'; end if;
  if p ? 'years' then v_years := array(select jsonb_array_elements_text(p -> 'years')::int); end if;
  if p ? 'topic_ids' then v_topics := array(select jsonb_array_elements_text(p -> 'topic_ids')::int); end if;

  -- Per-student rate limit: at most 60 sessions an hour.
  if (select count(*) from cbt.assessments where personal and created_by = uid and created_at > now() - interval '1 hour') >= 60 then
    raise exception 'too many practice sessions; try again later' using errcode = '54000';
  end if;

  insert into cbt.assessments (type, title, time_limit_sec, opens_at, attempts_allowed, answers_visibility,
                               ranked, offline_allowed, status, created_by, personal)
  values (v_type, 'Practice', v_time, now(), null,
          case when v_feedback = 'instant' then 'per_question' else 'after_submit' end::cbt.answers_visibility,
          false, true, 'live', uid, true)
  returning id into v_a;

  create temp table if not exists _pick (question_id uuid, version int, grp int, ord float8) on commit drop;
  truncate _pick;

  if v_mode = 'year' then
    select id into v_subject from cbt.subjects where code = p ->> 'subject';
    insert into _pick
    select q.id, q.version, 0, row_number() over (order by length(q.source_ref), q.source_ref)
    from cbt.questions q where q.status = 'published' and q.subject_id = v_subject and q.year = (p ->> 'year')::int
    order by length(q.source_ref), q.source_ref limit v_count;
    v_title := (p ->> 'subject') || ' ' || (p ->> 'year');

  elsif v_mode = 'topic' then
    select id into v_subject from cbt.subjects where code = p ->> 'subject';
    insert into _pick
    select id, version, 0, rk from (
      select distinct on (q.twin_key) q.id, q.version,
             (exists (select 1 from cbt.attempt_answers aa join cbt.attempts t on t.id = aa.attempt_id
                      join cbt.questions q2 on q2.id = aa.question_id
                      where t.user_id = uid and q2.twin_key = q.twin_key))::int + random() as rk
      from cbt.questions q
      where q.status = 'published' and q.subject_id = v_subject and q.topic_id = any(v_topics)
        and (q.topic_auto or q.topic_source = 'editor')
      order by q.twin_key, 3) t
    order by rk limit v_count;
    v_title := (p ->> 'subject') || ' topic practice';

  else
    -- mixed / mock: one group per subject, unseen first, random within; twins count once; passages whole.
    create temp table if not exists _cand (id uuid, version int, twin_key text, passage_id uuid, rk float8, is_review boolean, source_ref text) on commit drop;
    for sub in select * from jsonb_array_elements(
        case when v_mode = 'mock'
             then jsonb_build_array(jsonb_build_object('code','ENG','count',60))
                  || (select jsonb_agg(jsonb_build_object('code', c, 'count', 40)) from jsonb_array_elements_text(p -> 'subjects') c where c <> 'ENG')
             else p -> 'subjects' end) loop
      select id into v_subject from cbt.subjects where code = sub ->> 'code';
      if v_subject is null then raise exception 'unknown subject %', sub ->> 'code' using errcode = '22023'; end if;
      v_eng := sub ->> 'code' = 'ENG';
      v_want := least(coalesce((sub ->> 'count')::int, 10), 100);
      truncate _cand;
      insert into _cand
      with mine as (select distinct q.twin_key from cbt.attempts t join cbt.attempt_answers aa on aa.attempt_id = t.id
                    join cbt.questions q on q.id = aa.question_id where t.user_id = uid and q.subject_id = v_subject)
      select q.id, q.version, q.twin_key, q.passage_id,
             (exists (select 1 from mine m where m.twin_key = q.twin_key))::int
               -- one random draw per passage, so a passage is not favoured for having many questions
               + ('x' || substr(md5(coalesce(q.passage_id, q.id)::text || v_a::text), 1, 8))::bit(32)::bigint / 4294967296.0,
             false, q.source_ref
      from cbt.questions q
      where q.status = 'published' and q.subject_id = v_subject
        and (v_years is null or q.year between v_years[1] and v_years[2])
        and (v_topics is null or q.topic_id = any(v_topics));
      v_i := 0;
      for r in select * from cbt._fill_units(v_want,
                 case when v_eng then 1 else 999 end,
                 case when not v_eng then 999 when v_mode = 'mock' or v_want >= 30 then 1 else 0 end,
                 v_mode = 'mock' and v_eng) loop
        v_i := v_i + 1;
        insert into _pick values (r.question_id, r.version, v_subject, v_i);
      end loop;
    end loop;
    if v_mode = 'mock' and (select count(distinct grp) from _pick) <> 4 then
      raise exception 'a mock needs English plus exactly 3 other subjects' using errcode = '22023';
    end if;
    v_title := case when v_mode = 'mock' then 'JAMB mock' else 'Mixed practice' end;
  end if;

  insert into cbt.assessment_questions (assessment_id, question_id, question_version, position)
  select v_a, question_id, version, row_number() over (order by grp, ord) from _pick;
  get diagnostics v_n = row_count;
  if v_n = 0 then raise exception 'no questions match these choices' using errcode = 'P0002'; end if;

  update cbt.assessments set title = v_title where id = v_a;
  return jsonb_build_object('assessment_id', v_a, 'question_count', v_n, 'time_limit_sec', v_time, 'title', v_title);
end $$;
