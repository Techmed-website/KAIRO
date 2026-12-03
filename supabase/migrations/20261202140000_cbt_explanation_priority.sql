-- Explain first what students actually see.
--
-- ~7,700 published questions still lack a full TECHMED explanation and the free Gemini quota now covers only a
-- handful a day, so order matters. The queue used to run newest year first; 4,467 of the waiting questions have
-- already been shown to students. Now both routes take the most-seen, most-missed questions first:
--   * cbt.explanation_queue (automatic Gemini runs): ordered by priority, then year.
--   * cbt.explanation_batch_export (service role only): the same order, for the chat-assistant batch files
--     (tools/explanations/priority_batches.py → content/explanations/batches/priority/).
-- Priority = answers in the last 60 days + 2 × wrong answers in the last 60 days (+ a little for older exposure).

create or replace function cbt._explanation_waiting() returns table (question_id uuid, priority int)
language sql stable security definer set search_path to 'cbt', 'pg_temp' as $$
  with seen as (   -- one pass over all answers (no new index: it would change practice question order)
    select aa.question_id,
           (count(*) filter (where t.started_at > now() - interval '60 days')
            + 2 * count(*) filter (where t.started_at > now() - interval '60 days' and aa.selected_option is not null and not aa.is_correct)
            + count(*) / 10)::int priority
      from cbt.attempt_answers aa join cbt.attempts t on t.id = aa.attempt_id
     group by aa.question_id)
  select q.id, coalesce(seen.priority, 0)
    from cbt.questions q
    join cbt.question_keys k on k.question_id = q.id
    left join seen on seen.question_id = q.id
   where q.status = 'published'
     and k.explanation_source not in ('editor', 'ai_techmed')
     and not exists (select 1 from cbt.key_reviews r where r.question_id = q.id and r.status = 'open')
     and (coalesce(k.explanation_html, k.explanation) is null
          or coalesce(k.explanation_html, k.explanation) !~ E'\\n[A-E]: '
          or coalesce(k.explanation_html, k.explanation) ~* 'Distractors represent') $$;

create or replace function cbt.explanation_queue(p_limit integer default 100, p_subject text default null, p_include_failed boolean default false)
returns jsonb language sql stable security definer set search_path to 'cbt', 'pg_temp' as $$
  select coalesce(jsonb_agg(row order by prio desc, ord_year desc nulls last, ord_ref), '[]'::jsonb) from (
    select jsonb_build_object('question_id', q.id, 'subject', s.code, 'year', q.year, 'stem_html', v.stem_html,
             'passage_html', v.passage_html, 'options', v.options, 'media_url', q.media_url,
             'correct_option', k.correct_option, 'key_source', k.key_source,
             'topic', (select name from cbt.topics t where t.id = q.topic_id),
             'existing_explanation', coalesce(k.explanation_html, k.explanation), 'priority', w.priority) row,
           w.priority prio, q.year ord_year, q.source_ref ord_ref
      from cbt._explanation_waiting() w
      join cbt.questions q on q.id = w.question_id
      join cbt.subjects s on s.id = q.subject_id
      join cbt.question_keys k on k.question_id = q.id
      join cbt.question_versions v on v.question_id = q.id and v.version = q.version
     where (p_subject is null or s.code = p_subject)
       and (p_include_failed or coalesce((select t.tries from cbt.explanation_tries t where t.question_id = q.id), 0) < 2)
     order by w.priority desc, q.year desc nulls last, q.source_ref
     limit least(greatest(coalesce(p_limit, 100), 1), 1000)) x $$;

-- Rows for the chat batch files: text-only questions (a chat cannot see diagrams), most important first.
create or replace function cbt.explanation_batch_export(p_limit integer default 1000) returns jsonb
language sql stable security definer set search_path to 'cbt', 'pg_temp' as $$
  select coalesce(jsonb_agg(row order by prio desc, ord_ref), '[]'::jsonb) from (
    select jsonb_build_object('id', q.source_ref, 'subject', s.code, 'year', q.year,
             'topic', (select name from cbt.topics t where t.id = q.topic_id),
             'stem_html', v.stem_html, 'passage_html', v.passage_html, 'options', v.options,
             'key_given', k.correct_option, 'priority', w.priority) row,
           w.priority prio, q.source_ref ord_ref
      from cbt._explanation_waiting() w
      join cbt.questions q on q.id = w.question_id
      join cbt.subjects s on s.id = q.subject_id
      join cbt.question_keys k on k.question_id = q.id
      join cbt.question_versions v on v.question_id = q.id and v.version = q.version
     where q.media_url is null and q.source_ref is not null
       and coalesce((select t.tries from cbt.explanation_tries t where t.question_id = q.id), 0) < 2
     order by w.priority desc, q.source_ref
     limit least(greatest(coalesce(p_limit, 1000), 1), 5000)) x $$;

revoke all on function cbt._explanation_waiting() from public, anon, authenticated;
revoke all on function cbt.explanation_queue(integer, text, boolean) from public, anon, authenticated;
revoke all on function cbt.explanation_batch_export(integer) from public, anon, authenticated;
grant execute on function cbt.explanation_queue(integer, text, boolean) to service_role;
grant execute on function cbt.explanation_batch_export(integer) to service_role;
