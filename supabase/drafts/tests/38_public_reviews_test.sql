-- Behaviour tests for 20261208120000_cbt_public_reviews. Run after 26 and 30-37.
\set ON_ERROR_STOP on
reset role; reset request.jwt.claim.sub; reset request.jwt.claim.is_anonymous;
create or replace function pg_temp.check(ok boolean, msg text) returns void language plpgsql as
$$ begin if not coalesce(ok, false) then raise exception 'FAIL: %', msg; end if; raise notice 'ok  %', msg; end $$;
create or replace function pg_temp.as_user(u text) returns void language plpgsql as
$$ begin perform set_config('role', 'authenticated', false); perform set_config('request.jwt.claim.sub', u, false);
         perform set_config('request.jwt.claim.is_anonymous', 'false', false); end $$;

update cbt.voice_settings set auto_publish = true where id;
select pg_temp.check(cbt._voice_needs_check('call me [number removed]') and cbt._voice_needs_check('see www.x.com')
                     and not cbt._voice_needs_check('I scored 285 in 2025 mocks; 100 questions a day on KAIRO!'), 'spam check');

-- Grace (36) writes a clean review: it is live at once
select pg_temp.as_user('0a360000-0000-0000-0000-000000000001');
select pg_temp.check((cbt.voice_submit_testimonial(jsonb_build_object('id', gen_random_uuid(), 'body', 'KAIRO has changed how I prepare for JAMB every single day.',
                      'rating', 5, 'display_mode', 'first', 'consent', true)) ->> 'published')::boolean, 'a clean review is published at once');
reset role;
select pg_temp.check(exists (select 1 from jsonb_array_elements(cbt.public_reviews() -> 'reviews') r where r ->> 'body' like 'KAIRO has changed%'),
                     'it appears on the public reviews');
-- Paul writes one with a phone number: waits for the founder
select pg_temp.as_user('0a360000-0000-0000-0000-000000000002');
select pg_temp.check(not (cbt.voice_submit_testimonial(jsonb_build_object('id', gen_random_uuid(), 'body', 'Great app, join our group at www.examgroup.com today',
                      'display_mode', 'anon', 'consent', true)) ->> 'published')::boolean, 'a review with a link waits for a check');
reset role;
select pg_temp.check(not exists (select 1 from jsonb_array_elements(cbt.public_reviews() -> 'reviews') r where r ->> 'body' like '%examgroup%'),
                     'and is not public');

-- private stars count in the public average (anonymously)
insert into cbt.feedback (id, user_id, category, rating, trigger) values (gen_random_uuid(), '0a360000-0000-0000-0000-000000000003', 'overall', 4, 'voluntary');
select pg_temp.check((cbt.public_reviews() ->> 'rated')::int >= 2 and (cbt.public_reviews() -> 'breakdown' ->> '4')::int >= 1,
                     'in-app star ratings count in the public average');

-- a great Builder quiz asks for a rating (Paul has no rating yet)
update cbt.feedback_prompts set shown_at = now() - interval '60 days' where user_id = '0a360000-0000-0000-0000-000000000002';
create temp table qa as
select t.id from cbt.attempts t join cbt.assessments a on a.id = t.assessment_id
where t.user_id = '0a360000-0000-0000-0000-000000000002' and t.status = 'final' limit 1;
grant all on qa to authenticated;
update cbt.assessments set type = 'daily_quiz' where id = (select assessment_id from cbt.attempts where id = (select id from qa));
update cbt.attempts set score = 9, total = 10 where id = (select id from qa);
delete from cbt.feedback_prompts where user_id = '0a360000-0000-0000-0000-000000000002';
select pg_temp.as_user('0a360000-0000-0000-0000-000000000002');
select pg_temp.check((cbt.voice_prompt('result', (select id from qa)) ->> 'prompt') = 'experience_rating', 'a great Builder quiz asks for stars');
reset role;
