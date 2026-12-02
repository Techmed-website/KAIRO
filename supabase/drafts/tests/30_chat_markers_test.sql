-- Behaviour tests for 20261202130000_cbt_strip_chat_citation_markers.sql.
\set ON_ERROR_STOP on
reset role;
create or replace function pg_temp.check(ok boolean, msg text) returns void language plpgsql as
$$ begin if not coalesce(ok, false) then raise exception 'FAIL: %', msg; end if; raise notice 'ok  %', msg; end $$;

select pg_temp.check(cbt._strip_chat_markers('ring around pith[span_51](start_span)[span_51](end_span).') = 'ring around pith.',
  'markers removed, no space left before the full stop');
select pg_temp.check(cbt._strip_chat_markers('A: cite [span_134](start_span)[span_134](end_span) is a verb') = 'A: cite is a verb', 'markers mid-sentence');
select pg_temp.check(cbt._strip_chat_markers(E'Concept: x\nSteps:\n1. y\nWhy the other options are wrong:\nB: z') = E'Concept: x\nSteps:\n1. y\nWhy the other options are wrong:\nB: z',
  'clean text and line breaks are untouched');
select pg_temp.check(cbt._strip_chat_markers(null) is null, 'null stays null');

-- save_explanation cleans what it stores.
create temp table pk as select k.question_id id, k.correct_option opt from cbt.question_keys k where k.explanation_source <> 'editor' limit 1;
select pg_temp.check(cbt.save_explanation(jsonb_build_object('question_id', (select id from pk), 'model', 't', 'expected_option', (select opt from pk),
  'explanation', E'Concept: series resistors add[span_1](start_span)[span_1](end_span).\nSteps:\n1. Add them.\nWhy the other options are wrong:\nA: subtracts[span_2](start_span)[span_2](end_span).\nTECHMED TIP: add.')),
  'save_explanation accepts a reply with markers');
select pg_temp.check((select explanation !~ 'span_' and explanation_html !~ 'span_' and explanation like '%resistors add.%' from cbt.question_keys where question_id = (select id from pk)),
  'and stores it without them');
select pg_temp.check(not has_table_privilege('authenticated', 'cbt.question_keys_marker_backup', 'select'), 'backup table is not readable by students');
\echo ALL CHAT MARKER CHECKS PASSED
