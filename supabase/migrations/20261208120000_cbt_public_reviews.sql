-- Public reviews and ratings (founder's decision, 8 Dec 2026).
--  1. A consented review is published at once (auto_publish), unless it contains a link, or had an email address
--     or phone number (already replaced by "[number removed]" when saved): those still wait for the founder. The founder can hide any review afterwards (Student voice).
--     Reviews already waiting are published by the same rule.
--  2. The public star average counts every student's latest star rating (the in-app "How is your KAIRO experience?"
--     stars too, as an anonymous average), so the Reviews page shows real numbers.
--  3. A great daily Builder quiz or challenge (great_quiz_pct or more) asks for a star rating on the result screen;
--     a student who already rated 4 or 5 stars and has no review yet is invited to write one instead.
-- Settings live in cbt.voice_settings (one row).

alter table cbt.voice_settings
  add column if not exists auto_publish boolean not null default true,
  add column if not exists great_quiz_pct int not null default 80 check (great_quiz_pct between 1 and 100);

-- Text that needs a human look before it goes public.
create or replace function cbt._voice_needs_check(p text) returns boolean
language sql immutable set search_path = cbt, pg_temp as $$
  select coalesce(p, '') ~* '(https?://|www\.|\.com\b|\.ng\b|@|wa\.me|t\.me|\[(number|email) removed\])' $$;

create or replace function cbt._voice_auto_publish(p_id uuid) returns boolean
language plpgsql security definer set search_path = cbt, pg_temp as $$
declare t cbt.testimonials;
begin
  if not coalesce((select auto_publish from cbt.voice_settings where id), false) then return false; end if;
  select * into t from cbt.testimonials where id = p_id;
  if t.id is null or t.status <> 'pending' or not t.consent or t.consent_withdrawn_at is not null
     or t.edit_status = 'awaiting_student' or cbt._voice_needs_check(t.body) or cbt._voice_needs_check(t.display_name) then
    return false;
  end if;
  update cbt.testimonials set status = 'approved', published_at = coalesce(published_at, now()), moderated_at = now(),
         moderation_note = coalesce(moderation_note, 'auto-published'), updated_at = now() where id = p_id;
  update cbt.testimonials set status = 'hidden', updated_at = now() where user_id = t.user_id and id <> p_id and status = 'approved';
  perform cbt._voice_event('testimonial_published', t.user_id, p_id::text, p_id::text, '{"auto":true}');
  return true;
end $$;

create or replace function cbt.voice_submit_testimonial(p jsonb) returns jsonb
language plpgsql security definer set search_path = cbt, pg_temp as $$
declare uid uuid := cbt._voice_student(); v_id uuid; v_body text; v_mode text := p ->> 'display_mode'; v_name text; v_rating smallint; v_old uuid;
        v_live boolean;
begin
  begin v_id := (p ->> 'id')::uuid; exception when others then raise exception 'bad id' using errcode = '22023'; end;
  if v_id is null then raise exception 'bad id' using errcode = '22023'; end if;
  if exists (select 1 from cbt.testimonials where id = v_id) then
    if exists (select 1 from cbt.testimonials where id = v_id and user_id = uid) then
      return jsonb_build_object('ok', true, 'id', v_id, 'duplicate', true,
                                'published', exists (select 1 from cbt.testimonials where id = v_id and status = 'approved'));
    end if;
    raise exception 'bad id' using errcode = '22023';
  end if;
  if coalesce((p ->> 'consent')::boolean, false) is not true then
    raise exception 'Tick the consent box to let KAIRO show your review publicly.' using errcode = '22023';
  end if;
  v_body := cbt._voice_clean(p ->> 'body', 600);
  if v_body is null or char_length(v_body) < 20 then raise exception 'Write at least 20 characters.' using errcode = '22023'; end if;
  if v_mode not in ('chosen','first','anon') then raise exception 'Choose how your name appears.' using errcode = '22023'; end if;
  v_name := cbt._voice_clean(p ->> 'display_name', 40);
  if v_mode = 'chosen' and v_name is null then raise exception 'Enter the name to show.' using errcode = '22023'; end if;
  if v_mode <> 'chosen' then v_name := null; end if;
  begin v_rating := (p ->> 'rating')::smallint; exception when others then v_rating := null; end;
  if v_rating is not null and (v_rating < 1 or v_rating > 5) then v_rating := null; end if;
  if (select count(*) from cbt.testimonials where user_id = uid and created_at > now() - interval '1 day') >= 3 then
    raise exception 'You can send up to 3 reviews a day.' using errcode = '54000';
  end if;
  for v_old in select id from cbt.testimonials where user_id = uid and status = 'pending' loop
    update cbt.testimonials set status = 'withdrawn', consent_withdrawn_at = now(), updated_at = now() where id = v_old;
    insert into cbt.voice_audit (actor, action, entity, entity_id, detail) values (uid, 'replaced_by_student', 'testimonial', v_old::text, jsonb_build_object('by', v_id));
  end loop;
  insert into cbt.testimonials (id, user_id, body, rating, display_mode, display_name, consent, consent_at)
  values (v_id, uid, v_body, v_rating, v_mode, v_name, true, now());
  insert into cbt.voice_audit (actor, action, entity, entity_id, detail) values (uid, 'consent_given', 'testimonial', v_id::text, jsonb_build_object('display_mode', v_mode));
  perform cbt._voice_responded(uid, 'testimonial_invite', '');
  perform cbt._voice_event('testimonial_submitted', uid, v_id::text, v_id::text, jsonb_build_object('level', coalesce(v_rating, 0)));
  perform cbt._voice_event('testimonial_consent_given', uid, v_id::text, v_id::text, '{}');
  v_live := cbt._voice_auto_publish(v_id);
  return jsonb_build_object('ok', true, 'id', v_id, 'published', v_live);
end $$;

create or replace function cbt.public_reviews(p_limit integer default 12, p_offset integer default 0, p_rating integer default null)
returns jsonb language sql stable security definer set search_path = cbt, pg_temp as $$
  with pub as (select * from cbt.testimonials where status = 'approved' and consent and consent_withdrawn_at is null and published_at is not null),
  -- each student's latest stars: from their published review, else their latest "How is your KAIRO experience?" rating
  stars as (
    select distinct on (user_id) user_id, rating from (
      select user_id, rating, published_at at_, 1 pri from pub where rating is not null
      union all
      select f.user_id, f.rating, f.created_at, 2 from cbt.feedback f
      join auth.users u on u.id = f.user_id
      where f.category = 'overall' and f.rating is not null and not coalesce(u.is_anonymous, false)
    ) s order by user_id, pri, at_ desc
  )
  select jsonb_build_object(
    'total', (select count(*) from pub where p_rating is null or rating = p_rating),
    'rated', (select count(*) from stars),
    'avg_rating', (select round(avg(rating)::numeric, 1) from stars),
    'breakdown', (select coalesce(jsonb_object_agg(r, n), '{}') from (select rating r, count(*) n from stars group by 1) b),
    'reviews', (select coalesce(jsonb_agg(jsonb_build_object(
                  'id', x.id, 'body', case when x.edit_status = 'accepted' and x.edited_body is not null then x.edited_body else x.body end,
                  'rating', x.rating, 'name', cbt._voice_public_name(x), 'published_at', x.published_at,
                  'verified', exists (select 1 from cbt.attempts a where a.user_id = x.user_id and a.status = 'final')) order by x.published_at desc), '[]'::jsonb)
                from (select * from pub where p_rating is null or rating = p_rating order by published_at desc
                      limit least(greatest(coalesce(p_limit, 12), 1), 50) offset greatest(coalesce(p_offset, 0), 0)) x)) $$;
grant execute on function cbt.public_reviews(integer, integer, integer) to anon, authenticated;

create or replace function cbt.voice_prompt(p_where text, p_attempt uuid default null) returns jsonb
language plpgsql security definer set search_path = cbt, pg_temp as $$
declare
  uid uuid := auth.uid(); s cbt.voice_settings; v_prompt text; v_ctx text := ''; v_feature text; n int; v_rows int;
  v_great boolean := false; v_best smallint;
begin
  if uid is null or cbt.is_guest() then return null; end if;
  select * into s from cbt.voice_settings where id;
  if not s.enabled then return null; end if;
  if exists (select 1 from cbt.attempts where user_id = uid and status = 'in_progress' and deadline_at > now()) then return null; end if;
  if exists (select 1 from cbt.feedback_prompts where user_id = uid and shown_at > now() - make_interval(days => s.unsolicited_gap_days)) then return null; end if;
  perform pg_advisory_xact_lock(hashtext('voice:' || uid::text));
  if exists (select 1 from cbt.feedback_prompts where user_id = uid and shown_at > now() - make_interval(days => s.unsolicited_gap_days)) then return null; end if;

  -- a great daily Builder quiz or challenge: the best moment to ask
  if p_where = 'result' and p_attempt is not null then
    select true into v_great from cbt.attempts t join cbt.assessments a on a.id = t.assessment_id
    where t.id = p_attempt and t.user_id = uid and t.status = 'final' and a.type in ('daily_quiz', 'challenge')
      and t.total > 0 and t.score * 100 >= s.great_quiz_pct * t.total;
    if coalesce(v_great, false) then
      select max(rating) into v_best from cbt.feedback where user_id = uid and category = 'overall';
      if v_best >= 4 and not exists (select 1 from cbt.testimonials where user_id = uid and status in ('pending', 'approved'))
         and not exists (select 1 from cbt.feedback_prompts where user_id = uid and prompt = 'testimonial_invite' and shown_at > now() - make_interval(days => s.testimonial_gap_days)) then
        v_prompt := 'testimonial_invite';
      elsif v_best is null or not exists (select 1 from cbt.feedback where user_id = uid and category = 'overall' and created_at > now() - make_interval(days => s.rating_gap_days)) then
        if not exists (select 1 from cbt.feedback_prompts where user_id = uid and prompt = 'experience_rating' and shown_at > now() - make_interval(days => s.rating_gap_days)) then
          v_prompt := 'experience_rating';
        end if;
      end if;
    end if;
  end if;

  if v_prompt is null and p_where = 'result' and p_attempt is not null then
    select cbt._fi_feature(a.type, a.personal, a.title) into v_feature
    from cbt.attempts t join cbt.assessments a on a.id = t.assessment_id
    where t.id = p_attempt and t.user_id = uid and t.status = 'final' and a.personal and a.type <> 'mock'
      and (select count(*) from cbt.attempt_answers aa where aa.attempt_id = t.id and aa.selected_option is not null) >= s.practice_min_questions;
    if v_feature is not null
       and not exists (select 1 from cbt.feedback_prompts where user_id = uid and prompt = 'practice_helpful' and shown_at > now() - make_interval(days => s.practice_gap_days)) then
      v_prompt := 'practice_helpful'; v_ctx := p_attempt::text;
    end if;
  end if;

  if v_prompt is null and p_where in ('home', 'result') then
    n := cbt._voice_sessions(uid, s.practice_min_questions);
    if n >= s.rating_after_sessions
       and not exists (select 1 from cbt.feedback_prompts where user_id = uid and prompt = 'experience_rating' and shown_at > now() - make_interval(days => s.rating_gap_days))
       and not exists (select 1 from cbt.feedback where user_id = uid and category = 'overall' and created_at > now() - make_interval(days => s.rating_gap_days)) then
      v_prompt := 'experience_rating';
    end if;
  end if;

  if v_prompt is null and p_where = 'home' then
    select count(distinct (started_at at time zone 'Africa/Lagos')::date) into n from cbt.attempts where user_id = uid and status <> 'rejected';
    if n >= s.testimonial_after_days
       and not exists (select 1 from cbt.testimonials where user_id = uid and status in ('pending','approved'))
       and not exists (select 1 from cbt.feedback_prompts where user_id = uid and prompt = 'testimonial_invite' and shown_at > now() - make_interval(days => s.testimonial_gap_days)) then
      v_prompt := 'testimonial_invite';
    end if;
  end if;

  if v_prompt is null then return null; end if;
  insert into cbt.feedback_prompts (user_id, prompt, context, shown_at) values (uid, v_prompt, v_ctx, now())
  on conflict (user_id, prompt, context) do nothing;
  get diagnostics v_rows = row_count;
  if v_rows = 0 then
    -- the testimonial invite has an empty context and may have been shown long ago: show it again
    update cbt.feedback_prompts set shown_at = now() where user_id = uid and prompt = v_prompt and context = v_ctx
      and shown_at < now() - make_interval(days => s.unsolicited_gap_days);
    get diagnostics v_rows = row_count;
    if v_rows = 0 then return null; end if;
  end if;
  perform cbt._voice_event('feedback_prompt_eligible', uid, v_prompt || ':' || v_ctx || ':' || now()::text, nullif(v_ctx, ''), jsonb_build_object('source', v_prompt));
  return jsonb_build_object('prompt', v_prompt, 'context', nullif(v_ctx, ''), 'feature', v_feature, 'great', coalesce(v_great, false));
end $$;

-- reviews already waiting
do $$ declare r record; begin
  for r in select id from cbt.testimonials where status = 'pending' order by created_at loop perform cbt._voice_auto_publish(r.id); end loop;
end $$;
