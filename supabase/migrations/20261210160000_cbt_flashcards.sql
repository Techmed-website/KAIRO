-- FLASHCARDS (10 Dec 2026, founder's request).
-- Quick revision cards made from the question bank itself: no new content and no AI cost.
--   Front: the question (the phone decides whether the options are needed to make sense of it).
--   Back:  the right answer, the "Concept" line and the TECHMED TIP from the existing explanation.
-- Decks: "Due" (cards that come back today), "My mistakes" (questions this student got wrong) and any subject/topic.
-- The student rates each card "I knew it" or "Not yet". Cards climb 5 boxes and come back after 1, 3, 7, 16, 35 days.
-- A session is 2 calls (flash_deck, flash_save), so it is light on data and on the database.
-- Safety: a card never shows a question that is in a ranked quiz still open (today's daily quiz, a live event or
-- challenge), or in one of the student's own sets they have not finished (Operation 100, practice, Rapid Fire).
-- Flashcards do not count for streaks, XP or boards: "I knew it" cannot be checked, so it must not earn anything.

create table if not exists cbt.flash_cards (
  user_id      uuid not null references auth.users(id) on delete cascade,
  question_id  uuid not null references cbt.questions(id) on delete cascade,
  box          smallint not null default 1 check (box between 1 and 5),
  due_on       date not null,
  reviews      int not null default 0,
  knew         int not null default 0,
  from_mistake boolean not null default false,
  updated_at   timestamptz not null default now(),
  primary key (user_id, question_id)
);
create index if not exists flash_cards_due_idx on cbt.flash_cards (user_id, due_on);
alter table cbt.flash_cards enable row level security;   -- no policies: only the functions below touch it
comment on table cbt.flash_cards is 'Flashcards a student has rated: Leitner box (1-5) and when the card comes back. Written only by cbt.flash_save.';

create or replace function cbt._flash_today() returns date
language sql stable set search_path to 'cbt', 'pg_temp'
as $$ select (now() at time zone 'Africa/Lagos')::date $$;

/** Days until a card in this box comes back. */
create or replace function cbt._flash_gap(p_box int) returns int
language sql immutable set search_path to 'cbt', 'pg_temp'
as $$ select (array[1, 3, 7, 16, 35])[least(greatest(p_box, 1), 5)] $$;

/** Questions a card must not reveal right now (see the header). */
create or replace function cbt._flash_blocked(p_uid uuid) returns table(question_id uuid)
language sql stable security definer set search_path to 'cbt', 'pg_temp'
as $$
  select aq.question_id from cbt.assessments a join cbt.assessment_questions aq on aq.assessment_id = a.id
  where a.ranked and not a.personal and a.status in ('live', 'scheduled')
    and (a.closes_at > now() or (a.closes_at is null and a.opens_at > now() - interval '2 days'))
  union
  select aq.question_id from cbt.assessments a join cbt.assessment_questions aq on aq.assessment_id = a.id
  where a.personal and a.created_by = p_uid and a.created_at > now() - interval '7 days'
    and not exists (select 1 from cbt.attempts t where t.assessment_id = a.id and t.user_id = p_uid and t.status <> 'in_progress')
$$;

/** The student's latest answer to every question they answered (finished attempts only). */
create or replace function cbt._flash_last_answers(p_uid uuid)
returns table(question_id uuid, is_correct boolean, selected_option char(1), at_ timestamptz)
language sql stable security definer set search_path to 'cbt', 'pg_temp'
as $$
  select distinct on (aa.question_id) aa.question_id, coalesce(aa.is_correct, false), aa.selected_option, t.started_at
  from cbt.attempts t join cbt.attempt_answers aa on aa.attempt_id = t.id
  where t.user_id = p_uid and t.status <> 'in_progress' and aa.selected_option is not null
  order by aa.question_id, t.started_at desc
$$;

/** Counts for the Flashcards screen. */
create or replace function cbt.flash_home() returns jsonb
language sql stable security definer set search_path to 'cbt', 'pg_temp'
as $$
  with c as (select * from cbt.flash_cards where user_id = auth.uid())
  select jsonb_build_object(
    'due', (select count(*) from c where due_on <= cbt._flash_today()),
    'total', (select count(*) from c),
    'known', (select count(*) from c where box >= 4),
    'reviewed_today', (select count(*) from c where (updated_at at time zone 'Africa/Lagos')::date = cbt._flash_today()),
    'mistakes', (select count(*) from cbt._flash_last_answers(auth.uid()) m
                 join cbt.questions q on q.id = m.question_id and q.status = 'published' and q.passage_id is null
                 left join c on c.question_id = m.question_id
                 where not m.is_correct and (c.question_id is null or c.due_on <= cbt._flash_today())))
  where auth.uid() is not null
$$;

/**
 * A deck of cards. p: {deck: 'due' | 'mistakes' | 'subject', subject: 'PHY', topic: 123 (optional), n: 20}.
 * Order: cards due back first, then new ones (newest mistakes first; for a subject, random short questions).
 */
create or replace function cbt.flash_deck(p jsonb) returns jsonb
language plpgsql volatile security definer set search_path to 'cbt', 'pg_temp'
as $$
declare
  uid uuid := auth.uid(); v_today date := cbt._flash_today();
  v_deck text := coalesce(nullif(p ->> 'deck', ''), 'subject');
  v_topic int := nullif(p ->> 'topic', '')::int;
  v_n int := least(greatest(coalesce(nullif(p ->> 'n', '')::int, 20), 5), 30);
  v_sid smallint; v_ids uuid[];
begin
  if uid is null then raise exception 'not signed in' using errcode = '28000'; end if;
  if v_deck not in ('due', 'mistakes', 'subject') then raise exception 'unknown deck' using errcode = '22023'; end if;
  if v_deck = 'subject' or p ? 'subject' then
    select id into v_sid from cbt.subjects where code = upper(p ->> 'subject');
    if v_deck = 'subject' and v_sid is null then raise exception 'unknown subject' using errcode = '22023'; end if;
  end if;

  if v_deck = 'due' then
    v_ids := array(
      select c.question_id from cbt.flash_cards c join cbt.questions q on q.id = c.question_id
      where c.user_id = uid and c.due_on <= v_today and q.status = 'published'
        and (v_sid is null or q.subject_id = v_sid)
        and c.question_id not in (select b.question_id from cbt._flash_blocked(uid) b)
      order by c.due_on, random() limit v_n);
  elsif v_deck = 'mistakes' then
    v_ids := array(
      select m.question_id from cbt._flash_last_answers(uid) m
      join cbt.questions q on q.id = m.question_id
      left join cbt.flash_cards c on c.user_id = uid and c.question_id = m.question_id
      where not m.is_correct and q.status = 'published' and q.passage_id is null
        and (v_sid is null or q.subject_id = v_sid)
        and (c.question_id is null or c.due_on <= v_today)
        and m.question_id not in (select b.question_id from cbt._flash_blocked(uid) b)
      order by (c.question_id is not null) desc, m.at_ desc limit v_n);
  else
    v_ids := array(
      select x.id from (
        select c.question_id id, 0 pri, random() r
        from cbt.flash_cards c join cbt.questions q on q.id = c.question_id
        where c.user_id = uid and c.due_on <= v_today and q.status = 'published' and q.subject_id = v_sid
          and (v_topic is null or q.topic_id = v_topic)
        union all
        select q.id, 1, random()
        from cbt.questions q
        where q.status = 'published' and q.subject_id = v_sid and q.passage_id is null and length(q.stem) <= 400
          and (v_topic is null or q.topic_id = v_topic)
          and not exists (select 1 from cbt.flash_cards c where c.user_id = uid and c.question_id = q.id)
      ) x
      where x.id not in (select b.question_id from cbt._flash_blocked(uid) b)
      order by x.pri, x.r limit v_n);
  end if;

  return jsonb_build_object('deck', v_deck, 'cards', coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', q.id, 'subject', s.code, 'topic_id', v.topic_id, 'topic', t.name, 'year', q.year, 'source', q.source,
      'stem_html', v.stem_html, 'options', v.options, 'media_url', q.media_url,
      'correct_option', v.correct_option, 'explanation_html', v.explanation_html,
      'box', c.box, 'my_pick', case when la.is_correct = false then la.selected_option end) order by x.ord)
    from unnest(v_ids) with ordinality x(id, ord)
    join cbt.questions q on q.id = x.id
    join cbt.question_versions v on v.question_id = q.id and v.version = q.version
    join cbt.subjects s on s.id = q.subject_id
    left join cbt.topics t on t.id = v.topic_id
    left join cbt.flash_cards c on c.user_id = uid and c.question_id = q.id
    left join lateral (
      select coalesce(aa.is_correct, false) is_correct, aa.selected_option
      from cbt.attempts at2 join cbt.attempt_answers aa on aa.attempt_id = at2.id and aa.question_id = q.id
      where at2.user_id = uid and at2.status <> 'in_progress' and aa.selected_option is not null
      order by at2.started_at desc limit 1) la on true), '[]'::jsonb));
end $$;

/**
 * Save a session's ratings. p: {results: [{q: uuid, knew: true|false, mistake: true|false}]} (one per card, at most 60).
 * New card: knew → box 3 (a mistake you now know → box 2), not yet → box 1. Known card: knew → up one box, not yet → box 1.
 */
create or replace function cbt.flash_save(p jsonb) returns jsonb
language plpgsql volatile security definer set search_path to 'cbt', 'pg_temp'
as $$
declare uid uuid := auth.uid(); v_today date := cbt._flash_today(); v_n int;
begin
  if uid is null then raise exception 'not signed in' using errcode = '28000'; end if;
  if jsonb_typeof(p -> 'results') <> 'array' or jsonb_array_length(p -> 'results') > 60 then
    raise exception 'send 1 to 60 results' using errcode = '22023';
  end if;
  insert into cbt.flash_cards as f (user_id, question_id, box, due_on, reviews, knew, from_mistake, updated_at)
  select uid, r.q, r.box, v_today + cbt._flash_gap(r.box), 1, r.knew::int, r.mistake, now()
  from (
    select distinct on (e.q) e.q, e.knew, e.mistake,
           (case when e.knew then case when e.mistake then 2 else 3 end else 1 end)::smallint box
    from (select (x ->> 'q')::uuid q, coalesce((x ->> 'knew')::boolean, false) knew, coalesce((x ->> 'mistake')::boolean, false) mistake
          from jsonb_array_elements(p -> 'results') x) e
    order by e.q
  ) r
  join cbt.questions q on q.id = r.q and q.status = 'published'
  on conflict (user_id, question_id) do update set
    box = case when excluded.knew > 0 then least(f.box + 1, 5) else 1 end,
    due_on = v_today + cbt._flash_gap(case when excluded.knew > 0 then least(f.box + 1, 5) else 1 end),
    reviews = f.reviews + 1, knew = f.knew + excluded.knew, from_mistake = f.from_mistake or excluded.from_mistake,
    updated_at = now();
  get diagnostics v_n = row_count;
  return cbt.flash_home() || jsonb_build_object('saved', v_n);
end $$;

revoke all on function cbt._flash_blocked(uuid) from public, anon, authenticated;
revoke all on function cbt._flash_last_answers(uuid) from public, anon, authenticated;
revoke all on function cbt.flash_home() from public, anon;
revoke all on function cbt.flash_deck(jsonb) from public, anon;
revoke all on function cbt.flash_save(jsonb) from public, anon;
grant execute on function cbt.flash_home() to authenticated;
grant execute on function cbt.flash_deck(jsonb) to authenticated;
grant execute on function cbt.flash_save(jsonb) to authenticated;
