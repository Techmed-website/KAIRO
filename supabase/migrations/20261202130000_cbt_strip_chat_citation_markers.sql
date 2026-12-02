-- Strip chat-app citation markers from explanations.
--
-- 1,229 explanations loaded from Gemini chat replies (tools/explanations/ingest.py, 29 Nov 2026) carry the app's
-- citation markers, e.g. "around pith[span_51](start_span)[span_51](end_span)." Students saw them verbatim.
--   * cbt._strip_chat_markers(text): removes "[span_N](start_span)" / "[span_N](end_span)" (and tidies the space left).
--   * cbt.save_explanation now cleans every explanation it saves (both the chat loader and the API pipeline use it).
--   * Existing rows are cleaned; the originals are kept in cbt.question_keys_marker_backup.

create or replace function cbt._strip_chat_markers(t text) returns text
language sql immutable set search_path to 'cbt', 'pg_temp' as $$
  select case when t is null then null else
    regexp_replace(regexp_replace(t, '\s*\[span_\d+\]\((?:start|end)_span\)', '', 'g'), '[ \t]+([.,;:!?)])', '\1', 'g') end $$;

create or replace function cbt.save_explanation(p jsonb) returns boolean
language plpgsql security definer set search_path to 'cbt', 'pg_temp' as $$
declare n int; v text := cbt._strip_chat_markers(p ->> 'explanation');
begin
  if coalesce(length(v), 0) < 40 then raise exception 'explanation too short' using errcode = '22023'; end if;
  if v !~ E'\\n[A-E]: ' then raise exception 'explanation must explain the wrong options' using errcode = '22023'; end if;
  update cbt.question_keys
     set explanation = v, explanation_html = v,
         explanation_source = 'ai_techmed', explanation_model = p ->> 'model', explained_at = now()
   where question_id = (p ->> 'question_id')::uuid and explanation_source <> 'editor'
     and (p ->> 'expected_option' is null or correct_option = p ->> 'expected_option');
  get diagnostics n = row_count;
  return n = 1;
end $$;

create table if not exists cbt.question_keys_marker_backup (
  question_id uuid primary key, explanation text, explanation_html text, backed_up_at timestamptz not null default now());
alter table cbt.question_keys_marker_backup enable row level security;
revoke all on cbt.question_keys_marker_backup from public, anon, authenticated;

insert into cbt.question_keys_marker_backup (question_id, explanation, explanation_html)
select question_id, explanation, explanation_html from cbt.question_keys
 where explanation ~ '\[span_\d+\]\((start|end)_span\)' or explanation_html ~ '\[span_\d+\]\((start|end)_span\)'
on conflict (question_id) do nothing;

update cbt.question_keys
   set explanation = cbt._strip_chat_markers(explanation), explanation_html = cbt._strip_chat_markers(explanation_html)
 where explanation ~ '\[span_\d+\]\((start|end)_span\)' or explanation_html ~ '\[span_\d+\]\((start|end)_span\)';

revoke all on function cbt._strip_chat_markers(text) from public, anon, authenticated;
