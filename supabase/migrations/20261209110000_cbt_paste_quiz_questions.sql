-- Paste tutors' questions straight into a weekly or monthly quiz (9 Dec 2026)
--
-- The founder asks tutors for questions in one plain-text format (apps/kairo/src/features/admin/pasteFormat.ts),
-- pastes the reply into the quiz form, and KAIRO checks it, saves the questions and adds them to the quiz.
--
-- Pasted questions are "TECHMED Practice Questions" with source 'techmed_quiz' and status 'reviewed': they work
-- in staff quizzes but stay out of practice, Operation 100 and the daily quiz (all of which use only published
-- questions), so nobody meets a weekly quiz question before the quiz.

create or replace function cbt.admin_paste_questions(p_subject text, p_questions jsonb)
returns jsonb language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
declare
  uid uuid := cbt._require_staff();
  v_subject smallint := (select id from cbt.subjects where code = upper(btrim(coalesce(p_subject, ''))));
  x jsonb; i int := 0; v_qid uuid; v_ver int; v_stem text; v_opts jsonb; v_correct text; v_expl text; v_hash text;
  v_out jsonb := '[]'::jsonb; n_new int := 0; n_reused int := 0;
begin
  if v_subject is null then raise exception 'choose a subject (ENG, MTH, PHY, CHM, BIO)' using errcode = '22023'; end if;
  if jsonb_typeof(p_questions) <> 'array' or jsonb_array_length(p_questions) not between 1 and 200 then
    raise exception 'paste between 1 and 200 questions at a time' using errcode = '22023';
  end if;
  for x in select * from jsonb_array_elements(p_questions) loop
    i := i + 1;
    v_stem := btrim(coalesce(x ->> 'stem', ''));
    if v_stem = '' then raise exception 'question %: no question text', i using errcode = '22023'; end if;
    if jsonb_typeof(x -> 'options') <> 'array' or jsonb_array_length(x -> 'options') not between 4 and 5 then
      raise exception 'question %: give 4 options', i using errcode = '22023';
    end if;
    v_opts := (select jsonb_agg(jsonb_build_object('key', chr(64 + o::int), 'html', btrim(t)) order by o)
               from jsonb_array_elements_text(x -> 'options') with ordinality u(t, o));
    if exists (select 1 from jsonb_array_elements(v_opts) o where coalesce(o ->> 'html', '') = '') then
      raise exception 'question %: an option is empty', i using errcode = '22023';
    end if;
    v_correct := upper(btrim(coalesce(x ->> 'correct', '')));
    if not exists (select 1 from jsonb_array_elements(v_opts) o where o ->> 'key' = v_correct) then
      raise exception 'question %: the answer must be one of its option letters', i using errcode = '22023';
    end if;
    v_expl := nullif(btrim(coalesce(x ->> 'explanation', '')), '');
    v_hash := md5('techmed_quiz|' || lower(v_stem) || v_opts::text || v_correct);

    -- The same question pasted again (say, for next month's quiz) is reused, not duplicated.
    select q.id, q.version into v_qid, v_ver from cbt.questions q
    where q.content_hash = v_hash and q.source = 'techmed_quiz' and q.subject_id = v_subject limit 1;
    if v_qid is not null then
      n_reused := n_reused + 1;
      if v_expl is not null then
        update cbt.question_keys set explanation = v_expl, explanation_html = v_expl, explanation_source = 'editor'
        where question_id = v_qid and coalesce(explanation_html, explanation, '') is distinct from v_expl;
      end if;
    else
      insert into cbt.questions (subject_id, source, stem, stem_html, options, status, content_hash)
      values (v_subject, 'techmed_quiz', v_stem, v_stem, v_opts, 'reviewed', v_hash)
      returning id, version into v_qid, v_ver;
      insert into cbt.question_keys (question_id, correct_option, key_source, explanation, explanation_html, explanation_source)
      values (v_qid, v_correct, 'editor', v_expl, v_expl, 'editor');
      insert into cbt.question_versions (question_id, version, stem_html, options, correct_option, explanation_html)
      values (v_qid, v_ver, v_stem, v_opts, v_correct, v_expl);
      n_new := n_new + 1;
    end if;
    v_out := v_out || jsonb_build_object('id', v_qid, 'subject', upper(btrim(p_subject)), 'topic', null, 'year', null, 'stem', v_stem);
    v_qid := null;
  end loop;
  perform cbt._audit('paste_questions', 'subject', upper(btrim(p_subject)),
                     jsonb_build_object('new', n_new, 'reused', n_reused, 'via', case when uid is null then 'api' else 'app' end));
  return jsonb_build_object('added', n_new, 'reused', n_reused, 'questions', v_out);
end $$;
revoke execute on function cbt.admin_paste_questions(text, jsonb) from public, anon;
grant execute on function cbt.admin_paste_questions(text, jsonb) to authenticated, service_role;

-- Let staff quizzes use pasted questions. The live admin_save_quiz has drifted from its repo copy, so edit the
-- one check in place, and stop if it cannot be found. Running this again is harmless.
do $mig$
declare v_def text := pg_get_functiondef('cbt.admin_save_quiz(jsonb)'::regprocedure);
  v_old text := $x$q.id = x and q.status = 'published')$x$;
  v_new text := $x$q.id = x and (q.status = 'published' or (q.source = 'techmed_quiz' and q.status = 'reviewed')))$x$;
begin
  if position(v_new in v_def) > 0 then return; end if;
  if position(v_old in v_def) = 0 then raise exception 'admin_save_quiz: the published-question check was not found'; end if;
  execute replace(v_def, v_old, v_new);
end $mig$;
