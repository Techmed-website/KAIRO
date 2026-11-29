-- Behaviour tests for 20261129120000_cbt_giveaway_mocks (events: per-student draws, WhatsApp gate, promo lines,
-- winners, auto open/close, admin API). Run after 26.
\set ON_ERROR_STOP on
reset role;
create or replace function pg_temp.check(ok boolean, msg text) returns void language plpgsql as
$$ begin if not coalesce(ok, false) then raise exception 'FAIL: %', msg; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.as_user(p uuid, p_anon boolean default false) returns void language plpgsql as $$
begin
  execute 'set role authenticated';
  perform set_config('request.jwt.claim.sub', p::text, false);
  perform set_config('request.jwt.claim.is_anonymous', p_anon::text, false);
  perform set_config('request.jwt.claim.role', '', false);
end $$;
create temp table g (k text primary key, j jsonb);
grant all on g to authenticated, anon, service_role;

insert into cbt.subjects (code, name) values ('ENG', 'Use of English'), ('CHM', 'Chemistry'), ('PHY', 'Physics') on conflict (code) do nothing;
insert into auth.users (id, email, is_anonymous) values
  ('ee000000-0000-0000-0000-0000000000a1', null, true),            -- guest Ada (phone A)
  ('ee000000-0000-0000-0000-0000000000a2', null, true),            -- guest on another device, same phone A
  ('ee000000-0000-0000-0000-0000000000b1', 'bola@example.com', false),
  ('ee000000-0000-0000-0000-0000000000c1', null, true),
  ('ee000000-0000-0000-0000-0000000000d1', null, true);

-- ── Helpers ──
select pg_temp.check(cbt.norm_ng_phone('+234 803 123 4567') = '08031234567', 'normalise +234 number');
select pg_temp.check(cbt.norm_ng_phone('2348031234567') = '08031234567', 'normalise 234 number');
select pg_temp.check(cbt.norm_ng_phone('0803-123-4567') = '08031234567', 'normalise local number with dashes');
select pg_temp.check(cbt.norm_ng_phone('8031234567') = '08031234567', 'normalise number without leading 0');
select pg_temp.check(cbt.norm_ng_phone('12345') is null and cbt.norm_ng_phone('08531234567') is null, 'reject non-Nigerian-mobile numbers');
select pg_temp.check(cbt.mask_phone('08031234567') = '0803****567', 'mask phone');

-- ── Students cannot run events ──
select pg_temp.as_user('ee000000-0000-0000-0000-0000000000b1');
do $$ begin perform cbt.admin_event_save('{"title":"Hack"}'); raise exception 'FAIL: student created an event';
exception when insufficient_privilege then raise notice 'ok  students cannot create events'; end $$;
reset role;

-- ── The API path (service role) builds the 29 Nov setup in a few calls ──
set role service_role; set request.jwt.claim.role = 'service_role'; set request.jwt.claim.sub = '';
insert into g select 'ev', cbt.admin_event_save(jsonb_build_object(
  'title', '🎁 TECHMED GIVEAWAY MOCK | UTME 2027', 'slug', 'giveaway-test',
  'description', 'Top 5 win airtime. WhatsApp DISCOUNT to 07044255045.',
  'instructions_html', 'Winners announced at 7:30 PM.',
  'opens_at', now() + interval '1 hour', 'closes_at', now() + interval '12 hours',
  'time_limit_sec', 1800, 'attempts_allowed', 1,
  'prize_config', '[{"place":1,"amount":2000,"currency":"NGN","type":"airtime"},{"place":2,"amount":1500,"type":"airtime"},{"place":3,"amount":1000,"type":"airtime"}]'::jsonb,
  'result_messages', '{"pass":{"min_pct":70,"html":"PASS DISCOUNT"},"neutral":{"min_pct":40,"html":"NEUTRAL DISCOUNT"},"fail":{"html":"FAIL DISCOUNT"}}'::jsonb,
  'promo_lines', '["PROMO-1","PROMO-2","PROMO-3"]'::jsonb,
  'links', '{"orientation":"https://t.me/example"}'::jsonb));
select pg_temp.check((j -> 'event' ->> 'status') = 'draft' and (j -> 'event' ->> 'slug') = 'giveaway-test'
                     and (j -> 'event' ->> 'require_phone')::boolean and (j -> 'event' ->> 'attempts_allowed')::int = 1, 'API creates a draft event with phone rule and one attempt') from g where k = 'ev';
select pg_temp.check((j -> 'event' ->> 'prize_text') like 'Top 3 win airtime: ₦2,000 · ₦1,500 · ₦1,000', 'prize text derived from the prize table') from g where k = 'ev';
do $$ declare v_id uuid := (select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'); begin
  perform cbt.admin_event_publish(v_id); raise exception 'FAIL: published an empty event';
exception when sqlstate '22023' then raise notice 'ok  an event without sections cannot publish (%)', sqlerrm; end $$;

select cbt.admin_event_sections((select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'),
  '[{"name":"Use of English","draw_count":3,"subject":"ENG"},{"name":"Chemistry","draw_count":2,"subject":"CHM"},{"name":"Physics","draw_count":2,"subject":"PHY"}]');
-- Pools: 5 ENG, 4 CHM, 3 PHY (one PHY without explanation at first).
insert into g select 'add_eng', cbt.admin_event_add_questions((select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'), 'Use of English',
  (select jsonb_agg(jsonb_build_object('stem', 'ENG question ' || i, 'options', jsonb_build_array('w' || i, 'x', 'y', 'z'), 'correct', 'A',
                                       'explanation', 'Because ' || i)) from generate_series(1, 5) i));
select pg_temp.check((j ->> 'added')::int = 5 and (j ->> 'pool')::int = 5, 'bulk add 5 English questions') from g where k = 'add_eng';
select cbt.admin_event_add_questions((select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'), 'Chemistry',
  (select jsonb_agg(jsonb_build_object('stem', 'CHM question ' || i, 'options', jsonb_build_object('A', 'a' || i, 'B', 'b', 'C', 'c', 'D', 'd'),
                                       'correct', 'b', 'explanation', 'Chem ' || i, 'promo', case when i = 1 then 'FIXED PROMO' end)) from generate_series(1, 4) i));
insert into g select 'add_phy', cbt.admin_event_add_questions((select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'), 'Physics',
  '[{"stem":"PHY 1","options":["1","2","3","4"],"correct":"C","explanation":"p1"},{"stem":"PHY 2","options":["1","2","3","4"],"correct":"C","explanation":"p2"},
    {"stem":"PHY 3","options":["1","2","3","4"],"correct":"C"},{"stem":"PHY 1","options":["1","2","3","4"],"correct":"C","explanation":"dup"}]');
select pg_temp.check((j ->> 'added')::int = 3 and (j ->> 'skipped')::int = 1, 'duplicate question in the same mock is skipped') from g where k = 'add_phy';
select pg_temp.check((j -> 'issues') @> '["1 question(s) have no explanation"]', 'missing explanation is reported') from g where k = 'add_phy';
do $$ begin
  perform cbt.admin_event_add_questions((select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'), 'Physics', '[{"stem":"bad","options":["1","2","3"],"correct":"A"}]');
  raise exception 'FAIL: 3 options accepted';
exception when sqlstate '22023' then raise notice 'ok  questions need 4 or 5 options'; end $$;
do $$ begin
  perform cbt.admin_event_add_questions((select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'), 'Physics', '[{"stem":"bad","options":["1","2","3","4"],"correct":"E"}]');
  raise exception 'FAIL: key outside options accepted';
exception when sqlstate '22023' then raise notice 'ok  the key must be one of the options'; end $$;
do $$ declare v_id uuid := (select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'); begin
  perform cbt.admin_event_publish(v_id); raise exception 'FAIL: published with a missing explanation';
exception when sqlstate '22023' then raise notice 'ok  publishing needs every explanation'; end $$;
-- Fix the explanation, then publish (opens in an hour → scheduled).
select cbt.admin_event_update_question((select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'),
  (select q.id from cbt.questions q where q.stem = 'PHY 3' and q.source = 'techmed_event'), '{"explanation":"p3"}');
insert into g select 'pub', cbt.admin_event_publish((select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'));
select pg_temp.check((j ->> 'status') = 'scheduled', 'publishing a future event schedules it') from g where k = 'pub';
reset role;
select pg_temp.check((select count(*) = 12 from cbt.questions where source = 'techmed_event' and status = 'reviewed'), 'event questions are stored unpublished (never in practice)');
select pg_temp.check((select count(*) >= 1 from cbt.audit_log where action = 'event_create' and diff ->> 'via' = 'api'), 'API changes are audited');

-- ── Public card and landing ──
set role anon;
insert into g select 'card', cbt.public_quiz('giveaway-test');
select pg_temp.check((j ->> 'question_count')::int = 7 and (j ->> 'is_event')::boolean and (j ->> 'require_phone')::boolean
                     and jsonb_array_length(j -> 'sections') = 3 and (j -> 'event' -> 'promo_lines') is not null, 'public card shows the draw size (7), not the pool (12)') from g where k = 'card';
select pg_temp.check(not ((j)::text like '%correct%'), 'public card has no keys') from g where k = 'card';
reset role;

-- ── Not open yet ──
select pg_temp.as_user('ee000000-0000-0000-0000-0000000000a1', true);
do $$ begin perform cbt.event_start('e7a10000-0000-0000-0000-000000000001', (select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'), 'dev-a', '08031234567', 'Ada Obi');
  raise exception 'FAIL: started before opening';
exception when sqlstate 'P0001' then raise notice 'ok  cannot start before the opening time'; end $$;
reset role;
update cbt.assessments set opens_at = now() - interval '1 minute' where slug = 'giveaway-test';
-- Still 'scheduled': the first start opens it by itself.

-- ── Ada (guest) starts with her WhatsApp number ──
select pg_temp.as_user('ee000000-0000-0000-0000-0000000000a1', true);
do $$ begin perform cbt.start_attempt('e7a10000-0000-0000-0000-000000000009', (select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'), 'dev-a', null);
  raise exception 'FAIL: started without phone';
exception when sqlstate '22023' then raise notice 'ok  plain start_attempt refuses a phone-gated event'; end $$;
do $$ begin perform cbt.event_start('e7a10000-0000-0000-0000-000000000001', (select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'), 'dev-a', '12345', 'Ada Obi');
  raise exception 'FAIL: bad phone';
exception when sqlstate '22023' then raise notice 'ok  invalid WhatsApp number refused'; end $$;
insert into g select 'ada', cbt.event_start('e7a10000-0000-0000-0000-000000000001', (select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'), 'dev-a', '+234 803 123 4567', 'ada obi');
select pg_temp.check((j -> 'entry' ->> 'phone_masked') = '0803****567' and not (j ->> 'resumed')::boolean, 'Ada starts; entry recorded with masked phone') from g where k = 'ada';
insert into g select 'ada_paper', cbt.get_paper((select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'));
select pg_temp.check(jsonb_array_length(j -> 'questions') = 7, 'Ada gets her own 7 questions, not the 12-question pool') from g where k = 'ada_paper';
select pg_temp.check((select count(*) filter (where q ->> 'subject' = 'ENG') = 3 and count(*) filter (where q ->> 'subject' = 'CHM') = 2
                             and count(*) filter (where q ->> 'subject' = 'PHY') = 2 from jsonb_array_elements(j -> 'questions') q), 'draw is 3 + 2 + 2 by section') from g where k = 'ada_paper';
select pg_temp.check(not exists (select 1 from jsonb_array_elements(j -> 'questions') q where q ? 'correct_option' or q ? 'explanation_html'), 'paper carries no keys or explanations') from g where k = 'ada_paper';
select pg_temp.check((cbt.event_start('e7a10000-0000-0000-0000-000000000077', (select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'), 'dev-a', '08031234567', 'Ada') ->> 'resumed')::boolean,
                     'Ada reopening the link resumes the same attempt');
select pg_temp.check(cbt.event_tab_switch('e7a10000-0000-0000-0000-000000000001') = 1 and cbt.event_tab_switch('e7a10000-0000-0000-0000-000000000001') = 2, 'tab switches are counted');
-- Answer everything right except one ENG question.
select cbt.save_answers('e7a10000-0000-0000-0000-000000000001', (select jsonb_agg(jsonb_build_object('question_id', q ->> 'id',
  'selected', case q ->> 'subject' when 'ENG' then 'A' when 'CHM' then 'B' else 'C' end)) from g, jsonb_array_elements(j -> 'questions') q where k = 'ada_paper'));
select cbt.save_answers('e7a10000-0000-0000-0000-000000000001', jsonb_build_array(jsonb_build_object('question_id',
  (select q ->> 'id' from g, jsonb_array_elements(j -> 'questions') q where k = 'ada_paper' and q ->> 'subject' = 'ENG' limit 1), 'selected', 'B')));
-- A question outside her draw is ignored.
select pg_temp.check((cbt.save_answers('e7a10000-0000-0000-0000-000000000001', jsonb_build_array(jsonb_build_object('question_id',
  (select aq.question_id from cbt.assessment_questions aq where aq.assessment_id = (select (j -> 'event' ->> 'id')::uuid from g where k = 'ev')
     and aq.question_id not in (select (q ->> 'id')::uuid from g, jsonb_array_elements(j -> 'questions') q where k = 'ada_paper') limit 1), 'selected', 'A'))) ->> 'saved')::int = 0,
  'answers to questions outside the draw are ignored');
reset role;
select pg_temp.check((select status = 'live' from cbt.assessments where slug = 'giveaway-test'), 'the first start opened the scheduled event');

-- Same phone from another device (new guest): refused.
select pg_temp.as_user('ee000000-0000-0000-0000-0000000000a2', true);
do $$ begin perform cbt.event_start('e7a20000-0000-0000-0000-000000000001', (select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'), 'dev-z', '0803 123 4567', 'Ada Again');
  raise exception 'FAIL: same phone twice';
exception when sqlstate '23505' then raise notice 'ok  one attempt per WhatsApp number (other device refused)'; end $$;
reset role;

-- Ada submits (with the payload as the client sends it).
select pg_temp.as_user('ee000000-0000-0000-0000-0000000000a1', true);
insert into g select 'ada_sub', cbt.submit_attempt(jsonb_build_object('id', 'e7a10000-0000-0000-0000-000000000001', 'origin', 'online',
  'answers', (select jsonb_agg(jsonb_build_object('question_id', aa.question_id, 'selected', aa.selected_option)) from cbt.attempt_answers aa where aa.attempt_id = 'e7a10000-0000-0000-0000-000000000001')));
select pg_temp.check((j ->> 'score')::int = 6 and (j ->> 'total')::int = 7 and j ->> 'status' = 'final', 'server marks 6/7 against her own paper') from g where k = 'ada_sub';
insert into g select 'ada_rev', cbt.get_review('e7a10000-0000-0000-0000-000000000001');
select pg_temp.check(jsonb_array_length(j -> 'items') = 7 and not exists (select 1 from jsonb_array_elements(j -> 'items') i where coalesce(i ->> 'promo', '') = ''),
                     'every reviewed question carries a promo line') from g where k = 'ada_rev';
select pg_temp.check(exists (select 1 from jsonb_array_elements(j -> 'items') i where i ->> 'explanation_html' like 'Because%'), 'review reveals explanations') from g where k = 'ada_rev';
insert into g select 'ada_res', cbt.event_result('e7a10000-0000-0000-0000-000000000001');
select pg_temp.check((j ->> 'band') = 'pass' and (j ->> 'message_html') = 'PASS DISCOUNT' and (j ->> 'rank')::int = 1 and (j -> 'prize' ->> 'amount')::int = 2000,
                     'result: pass message, rank 1, ₦2,000 provisional prize') from g where k = 'ada_res';
do $$ begin perform cbt.event_start('e7a10000-0000-0000-0000-000000000002', (select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'), 'dev-a', '08031234567', 'Ada');
  raise exception 'FAIL: second attempt';
exception when sqlstate '23505' then raise notice 'ok  no second attempt after submitting'; end $$;
reset role;

-- Promo lines are applied at render time: change once, every explanation follows.
set role service_role; set request.jwt.claim.role = 'service_role';
select cbt.admin_event_save(jsonb_build_object('id', (select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'), 'promo_lines', '["NEW-PROMO"]'::jsonb));
do $$ begin perform cbt.admin_event_save(jsonb_build_object('id', (select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'), 'time_limit_sec', 600));
  raise exception 'FAIL: time limit changed after attempts';
exception when sqlstate '55000' then raise notice 'ok  time limit locked once students started'; end $$;
do $$ begin perform cbt.admin_event_sections((select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'), '[{"name":"Physics","draw_count":3}]');
  raise exception 'FAIL: sections changed after attempts';
exception when sqlstate '55000' then raise notice 'ok  sections locked once students started'; end $$;
reset role;
select pg_temp.as_user('ee000000-0000-0000-0000-0000000000a1', true);
select pg_temp.check((select bool_and(i ->> 'promo' in ('NEW-PROMO', 'FIXED PROMO')) and bool_or(i ->> 'promo' = 'NEW-PROMO')
                      from jsonb_array_elements(cbt.get_review('e7a10000-0000-0000-0000-000000000001') -> 'items') i), 'editing the promo line updates every explanation');
reset role;

-- Bola (signed in) ties Ada on score but is slower; Cee fails; Dee finishes fastest with 6/7 too.
select pg_temp.as_user('ee000000-0000-0000-0000-0000000000b1');
select cbt.event_start('e7b10000-0000-0000-0000-000000000001', (select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'), 'dev-b', '07061234567', 'Bola Ade');
reset role;
select pg_temp.as_user('ee000000-0000-0000-0000-0000000000c1', true);
select cbt.event_start('e7c10000-0000-0000-0000-000000000001', (select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'), 'dev-c', '09091234567', 'Cee');
reset role;
select pg_temp.as_user('ee000000-0000-0000-0000-0000000000d1', true);
select cbt.event_start('e7d10000-0000-0000-0000-000000000001', (select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'), 'dev-c', '08121234567', 'Dee Uche');
reset role;
-- Mark answers directly on the drawn papers (as the server would).
insert into cbt.attempt_answers (attempt_id, question_id, question_version, selected_option)
select ap.attempt_id, ap.question_id, ap.question_version,
       case when ap.attempt_id = 'e7c10000-0000-0000-0000-000000000001' then 'D'
            when row_number() over (partition by ap.attempt_id order by ap.position) = 1 then 'D'
            else v.correct_option end
from cbt.attempt_questions ap join cbt.question_versions v on v.question_id = ap.question_id and v.version = ap.question_version
where ap.attempt_id in ('e7b10000-0000-0000-0000-000000000001', 'e7c10000-0000-0000-0000-000000000001', 'e7d10000-0000-0000-0000-000000000001');
update cbt.attempts set started_at = now() - interval '20 minutes' where id = 'e7b10000-0000-0000-0000-000000000001';
update cbt.attempts set started_at = now() - interval '30 seconds' where id = 'e7d10000-0000-0000-0000-000000000001';
select pg_temp.as_user('ee000000-0000-0000-0000-0000000000b1');
select cbt.submit_attempt('{"id":"e7b10000-0000-0000-0000-000000000001","origin":"online","answers":[]}');
reset role;
select pg_temp.as_user('ee000000-0000-0000-0000-0000000000c1', true);
insert into g select 'cee_sub', cbt.submit_attempt('{"id":"e7c10000-0000-0000-0000-000000000001","origin":"online","answers":[]}');
select pg_temp.check((cbt.event_result('e7c10000-0000-0000-0000-000000000001') ->> 'band') = 'fail', 'a low score gets the fail message');
reset role;
select pg_temp.as_user('ee000000-0000-0000-0000-0000000000d1', true);
select cbt.submit_attempt('{"id":"e7d10000-0000-0000-0000-000000000001","origin":"online","answers":[]}');
reset role;
select pg_temp.check((select bool_and(flagged) from cbt.event_entries where attempt_id in ('e7c10000-0000-0000-0000-000000000001', 'e7d10000-0000-0000-0000-000000000001')),
                     'two numbers from one device are flagged');
-- Staff review the flag on Dee and clear it.
set role service_role; set request.jwt.claim.role = 'service_role';
select cbt.admin_event_flag('e7d10000-0000-0000-0000-000000000001', false);
insert into g select 'win', cbt.admin_event_winners((select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'));
select pg_temp.check((j ->> 'top')::int = 3 and jsonb_array_length(j -> 'winners') = 3, 'winners default to the number of prizes') from g where k = 'win';
select pg_temp.check((j -> 'winners' -> 0 ->> 'name') = 'ada obi' and (j -> 'winners' -> 1 ->> 'name') = 'Dee Uche' and (j -> 'winners' -> 2 ->> 'name') = 'Bola Ade',
                     'ranking: score, then fastest time (Ada, Dee, Bola: all 6/7)') from g where k = 'win';
select pg_temp.check((j -> 'winners' -> 1 ->> 'phone') = '08121234567' and (j -> 'winners' -> 1 -> 'prize' ->> 'amount')::int = 1500, 'winners carry full numbers and prizes') from g where k = 'win';
select pg_temp.check(jsonb_array_length(j -> 'flagged') = 1, 'flagged entries are listed apart and not ranked') from g where k = 'win';
select cbt.admin_event_mark_paid((select (j -> 'winners' -> 0 ->> 'attempt_id')::uuid from g where k = 'win'));
select pg_temp.check((cbt.admin_event_winners((select (j -> 'event' ->> 'id')::uuid from g where k = 'ev')) -> 'winners' -> 0 ->> 'paid_at') is not null, 'mark paid');
insert into g select 'entries', cbt.admin_event_entries((select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'));
select pg_temp.check(jsonb_array_length(j) = 4 and (j -> 0 -> 'sections') ? 'Use of English', 'entries export: every number with per-section scores') from g where k = 'entries';
insert into g select 'stats', cbt.admin_event_stats((select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'));
select pg_temp.check((j ->> 'entries')::int = 4 and (j ->> 'finished')::int = 4 and (j ->> 'completion_rate')::numeric = 100 and jsonb_array_length(j -> 'sections') = 3, 'live stats') from g where k = 'stats';
reset role;

-- Public leaderboard: first names and masked numbers only.
set role anon;
insert into g select 'lb', cbt.event_leaderboard('giveaway-test', 10);
select pg_temp.check((j ->> 'players')::int = 3 and (j -> 'rows' -> 0 ->> 'name') = 'Ada' and (j -> 'rows' -> 1 ->> 'phone') = '0812****567'
                     and not ((j)::text like '%08121234567%'), 'public leaderboard: first name + masked phone') from g where k = 'lb';
reset role;

-- Late submit on an event: marked on what was saved before the deadline, not rejected.
insert into auth.users (id, is_anonymous) values ('ee000000-0000-0000-0000-0000000000e1', true);
select pg_temp.as_user('ee000000-0000-0000-0000-0000000000e1', true);
select cbt.event_start('e7e10000-0000-0000-0000-000000000001', (select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'), 'dev-e', '08051234567', 'Eme');
reset role;
insert into cbt.attempt_answers (attempt_id, question_id, question_version, selected_option)
select ap.attempt_id, ap.question_id, ap.question_version, v.correct_option
from cbt.attempt_questions ap join cbt.question_versions v on v.question_id = ap.question_id and v.version = ap.question_version
where ap.attempt_id = 'e7e10000-0000-0000-0000-000000000001' and ap.position <= 2;
update cbt.attempts set started_at = now() - interval '40 minutes', deadline_at = now() - interval '10 minutes' where id = 'e7e10000-0000-0000-0000-000000000001';
insert into g select 'late_payload', jsonb_build_object('id', 'e7e10000-0000-0000-0000-000000000001', 'origin', 'online',
  'answers', (select jsonb_agg(jsonb_build_object('question_id', ap.question_id, 'selected', v.correct_option)) from cbt.attempt_questions ap
              join cbt.question_versions v on v.question_id = ap.question_id and v.version = ap.question_version where ap.attempt_id = 'e7e10000-0000-0000-0000-000000000001'));
select pg_temp.as_user('ee000000-0000-0000-0000-0000000000e1', true);
insert into g select 'late', cbt.submit_attempt((select j from g where k = 'late_payload'));
select pg_temp.check((j ->> 'status') = 'final' and (j ->> 'late')::boolean and (j ->> 'score')::int = 2 and (j ->> 'total')::int = 7,
                     'late event submit keeps only answers saved before time ran out') from g where k = 'late';
reset role;

-- Non-event quizzes are unchanged: fixed paper, total = list length.
select pg_temp.check((select count(*) from cbt._attempt_paper(t.id)) = (select count(*) from cbt.assessment_questions aq where aq.assessment_id = t.assessment_id), 'fixed quizzes still use their question list')
from cbt.attempts t where not cbt._is_draw(t.assessment_id) and t.status = 'final' limit 1;

-- ── Opens and closes by itself ──
insert into cbt.assessments (id, type, title, slug, status, opens_at, closes_at, time_limit_sec, event_config, require_phone, ranked)
values ('ef000000-0000-0000-0000-000000000001', 'challenge', 'Tick test', 'tick-test', 'scheduled', now() - interval '1 minute', now() + interval '1 hour', 600, '{"v":1}', true, true),
       ('ef000000-0000-0000-0000-000000000002', 'challenge', 'Tick close', 'tick-close', 'live', now() - interval '2 hours', now() - interval '1 second', 600, '{"v":1}', true, true);
select pg_temp.check((cbt.events_tick() ->> 'opened')::int >= 1, 'tick opens scheduled events');
select pg_temp.check((select status = 'live' from cbt.assessments where slug = 'tick-test') and (select status = 'closed' from cbt.assessments where slug = 'tick-close'),
                     'tick: scheduled → live and live → closed at the set times');
select pg_temp.check(exists (select 1 from cron.job where jobname = 'kairo-events-tick' and schedule = '* * * * *'), 'tick runs every minute');

-- Closed event refuses new starts; duplicate copies sections and pool.
update cbt.assessments set closes_at = now() - interval '1 second' where slug = 'giveaway-test';
select pg_temp.as_user('ee000000-0000-0000-0000-0000000000a2', true);
do $$ begin perform cbt.event_start('e7a20000-0000-0000-0000-000000000003', (select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'), 'dev-z', '08091234567', 'Late');
  raise exception 'FAIL: started after closing';
exception when sqlstate 'P0001' then raise notice 'ok  closed event refuses new starts'; end $$;
reset role;
set role service_role; set request.jwt.claim.role = 'service_role';
insert into g select 'dup', cbt.admin_event_action((select (j -> 'event' ->> 'id')::uuid from g where k = 'ev'), 'duplicate');
select pg_temp.check((j -> 'event' ->> 'status') = 'draft' and jsonb_array_length(j -> 'sections') = 3 and jsonb_array_length(j -> 'questions') = 12, 'duplicate copies sections and pool') from g where k = 'dup';
reset role;
-- Staff in the app can also run events.
select pg_temp.as_user('00000000-0000-0000-0000-0000000000ed');
select pg_temp.check(jsonb_array_length(cbt.admin_event_list()) >= 2, 'staff list events in the app');
reset role;
