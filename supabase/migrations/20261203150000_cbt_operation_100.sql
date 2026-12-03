-- Operation 100 (UTME 2027): a 100-day practice race on KAIRO.
--
-- Every enrolled student gets 100 questions a day, split evenly across the subjects they paid for (1-4), from
-- Sat 5 Dec 2026 (Day 1) to Sun 14 Mar 2027 (Day 100). The UTME starts 15 Mar 2027.
--
-- Rules (the founder's decisions, 3 Dec 2026):
--   * A day counts when the whole set is submitted (every question answered). Scores never decide removal.
--   * On time = finished on that Lagos day. Anything else is a miss. Up to 2 misses a week (Mon-Sun);
--     the 3rd miss in a week removes the student automatically, without warning.
--   * Missed sets stay open until Sunday 23:59 of the same week. Any set still unfinished then removes the student.
--   * Excuses: at most 3 in the race, approved by the founder. An approved day is not a miss and its catch-up
--     deadline moves to the following Sunday. A 4th request withdraws the student. Outage excuses (whole cohort,
--     set by the founder) do not count against the 3.
--   * Very fast sets are only FLAGGED for the founder; only the founder can void a day.
--   * Removal stops daily sets and takes the student off the leaderboard. Re-entry (paid, per subject) restarts the
--     student on the current day.
--
-- Sets are ordinary personal assessments, so the KAIRO runner, autosave, server marking, review and topic_stats all
-- work unchanged. Each subject follows the class topic order (cbt.topic_order), taking the next questions the
-- student has not seen in Operation 100; topics therefore get days in proportion to their size. From Day 71 sets are
-- mixed. When a subject runs out of new questions, "Review" questions fill the gap: ones the student got wrong first,
-- then the ones seen longest ago. Mock Saturdays use the UTME format (English 60, others 40, 2 hours for all four).
--
-- Payment lives on the website (public.orders / public.entitlements). The website calls cbt.op100_enrol_paid()
-- with the service role after a verified payment; Ultimate students and admins enrol through op100_join_free /
-- op100_admin_enrol.

-- ───────────────────────── Config ─────────────────────────
create table if not exists cbt.op100_config (
  id               boolean primary key default true check (id),
  start_date       date not null default date '2026-12-05',
  end_date         date not null default date '2027-03-14',
  utme_date        date not null default date '2027-03-15',
  exam_mode_day    int  not null default 71,
  mock_dates       date[] not null default array[date '2026-12-12', date '2027-01-09', date '2027-02-13', date '2027-03-06', date '2027-03-13'],
  daily_total      int  not null default 100,
  week_miss_limit  int  not null default 2,
  excuse_limit     int  not null default 3,
  speed_flag_sec   numeric not null default 10,
  late_join_hour   int  not null default 18,       -- joining at/after 18:00 Lagos starts the race tomorrow
  excluded_topics  int[] not null default '{}',    -- e.g. old set-text (novel) questions
  prices           jsonb not null default '{"member":{"1":1000,"2":2000,"3":2500,"4":3000},"public":{"1":1500,"2":3000,"3":4500,"4":5000},"reentry_per_subject":1000,"upgrade_per_subject":{"member":1000,"public":1500}}',
  rules_version    text not null default '2026-12-03'
);
insert into cbt.op100_config (id, excluded_topics)
select true, coalesce(array(select t.id from cbt.topics t join cbt.subjects s on s.id = t.subject_id
                            where s.code = 'ENG' and t.name ilike 'set text%'), '{}')
on conflict (id) do nothing;
alter table cbt.op100_config enable row level security;

-- ───────────────────────── Tables ─────────────────────────
create table if not exists cbt.op100_rule_acceptances (
  id          bigint generated always as identity primary key,
  user_id     uuid not null references cbt.profiles(id),
  version     text not null,
  rules       jsonb not null,                 -- the rule ids the student ticked
  accepted_at timestamptz not null default now()
);
create index if not exists op100_rule_acceptances_user on cbt.op100_rule_acceptances (user_id, accepted_at desc);

create table if not exists cbt.op100_enrolments (
  user_id        uuid primary key references cbt.profiles(id),
  subjects       smallint[] not null check (cardinality(subjects) between 1 and 4),
  price_type     text not null check (price_type in ('member','public','ultimate','admin')),
  amount_paid    int not null default 0,
  status         text not null default 'active' check (status in ('active','removed','withdrawn','finished')),
  joined_on      date not null,               -- first Lagos day that counts (reset by re-entry)
  first_joined_on date not null,
  removed_on     date,
  removal_reason text,
  reentries      int not null default 0,
  upgrades       int not null default 0,
  rules_version  text not null,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);
create index if not exists op100_enrolments_status on cbt.op100_enrolments (status);

create table if not exists cbt.op100_days (
  user_id        uuid not null references cbt.op100_enrolments(user_id),
  day            date not null,
  day_no         int not null,
  assessment_id  uuid references cbt.assessments(id),
  is_mock        boolean not null default false,
  review_ids     uuid[] not null default '{}',   -- questions shown as "Review"
  completed_at   timestamptz,
  on_time        boolean not null default false,
  attempt_id     uuid,
  score          int,
  total          int,
  avg_sec        numeric,
  flagged        boolean not null default false,
  voided         boolean not null default false,
  excuse_status  text check (excuse_status in ('pending','approved','declined')),
  excuse_source  text check (excuse_source in ('student','outage')),
  created_at     timestamptz not null default now(),
  primary key (user_id, day)
);
create unique index if not exists op100_days_assessment on cbt.op100_days (assessment_id) where assessment_id is not null;
create index if not exists op100_days_day on cbt.op100_days (day);

create table if not exists cbt.op100_excuses (
  id          bigint generated always as identity primary key,
  user_id     uuid not null references cbt.op100_enrolments(user_id),
  day         date not null,
  reason      text not null check (reason in ('illness','school_exam','family_emergency','other')),
  note        text check (length(note) <= 500),
  status      text not null default 'pending' check (status in ('pending','approved','declined')),
  decided_by  uuid,
  decided_at  timestamptz,
  decision_note text,
  created_at  timestamptz not null default now(),
  unique (user_id, day)
);

-- Weak-topic links to TECHMED resources (the founder adds rows as books are published).
create table if not exists cbt.op100_topic_resources (
  topic_id    int primary key references cbt.topics(id),
  resource_id text not null,                 -- public.products.id
  title       text not null,
  url         text not null
);
insert into cbt.op100_topic_resources (topic_id, resource_id, title, url)
select t.id, r.resource_id, r.title, 'https://techmedng.com/resources/' || r.resource_id
from cbt.topics t join cbt.subjects s on s.id = t.subject_id
join (values ('CHM', 'Chemical combination', 'mole-concept-cure', 'The Mole Concept Cure'),
             ('CHM', 'Organic Compounds', 'organic-chemistry-mastery', 'Organic Chemistry Mastery'),
             ('PHY', 'Motion', 'physics-calculation-workbook', 'TECHMED Physics Calculation Workbook'),
             ('PHY', 'Work, Energy and Power', 'physics-calculation-workbook', 'TECHMED Physics Calculation Workbook'),
             ('PHY', 'Current Electricity', 'physics-calculation-workbook', 'TECHMED Physics Calculation Workbook'),
             ('PHY', 'Electrical Energy and Power', 'physics-calculation-workbook', 'TECHMED Physics Calculation Workbook'),
             ('PHY', 'Gas Laws', 'physics-calculation-workbook', 'TECHMED Physics Calculation Workbook'),
             ('PHY', 'Quantity of Heat', 'physics-calculation-workbook', 'TECHMED Physics Calculation Workbook'),
             ('PHY', 'Elasticity', 'physics-calculation-workbook', 'TECHMED Physics Calculation Workbook'),
             ('PHY', 'Waves', 'physics-calculation-workbook', 'TECHMED Physics Calculation Workbook'))
  as r(code, topic, resource_id, title) on s.code = r.code and t.name = r.topic
on conflict (topic_id) do nothing;

alter table cbt.op100_rule_acceptances enable row level security;
alter table cbt.op100_enrolments      enable row level security;
alter table cbt.op100_days            enable row level security;
alter table cbt.op100_excuses         enable row level security;
alter table cbt.op100_topic_resources enable row level security;
-- No student policies: everything goes through the RPCs below.

-- ───────────────────────── Helpers ─────────────────────────
create or replace function cbt._op100_cfg() returns cbt.op100_config
language sql stable security definer set search_path = cbt, pg_temp as $$ select * from cbt.op100_config where id $$;

-- now(), overridable only from a direct postgres session (the SQL tests); PostgREST sessions are 'authenticator'.
create or replace function cbt._op100_now() returns timestamptz
language sql stable set search_path = cbt, pg_temp as $$
  select case when session_user = 'postgres' and coalesce(current_setting('cbt.op100_now', true), '') <> ''
              then current_setting('cbt.op100_now', true)::timestamptz else now() end $$;

create or replace function cbt._op100_today() returns date
language sql stable set search_path = cbt, pg_temp as $$ select (cbt._op100_now() at time zone 'Africa/Lagos')::date $$;

create or replace function cbt._op100_week_start(p date) returns date
language sql immutable set search_path = cbt, pg_temp as $$ select p - (extract(isodow from p)::int - 1) $$;

-- End of a Lagos day as a timestamp.
create or replace function cbt._op100_day_end(p date) returns timestamptz
language sql stable set search_path = cbt, pg_temp as $$ select ((p + 1)::timestamp at time zone 'Africa/Lagos') $$;

create or replace function cbt._op100_tier(p_n int) returns text
language sql immutable set search_path = cbt, pg_temp as $$
  select case p_n when 4 then 'diamond' when 3 then 'gold' when 2 then 'silver' else 'bronze' end $$;

-- Subject codes → ids, English first, then the order given. Rejects unknown, duplicate or more than 4.
create or replace function cbt._op100_subject_ids(p_codes text[]) returns smallint[]
language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare v smallint[]; n int;
begin
  select array_agg(s.id order by (s.code <> 'ENG'), array_position(p_codes, s.code)) into v
  from cbt.subjects s where s.code = any(p_codes);
  n := cardinality(array(select distinct upper(x) from unnest(p_codes) x));
  if v is null or cardinality(v) <> n or n not between 1 and 4 then
    raise exception 'choose 1 to 4 valid subjects' using errcode = '22023';
  end if;
  return v;
end $$;

-- Price in naira for a join, upgrade or re-entry (the website charges exactly this).
create or replace function cbt.op100_price(p_kind text, p_price_type text, p_subjects int, p_current int default 0)
returns int language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare c cbt.op100_config := cbt._op100_cfg();
begin
  if p_price_type not in ('member','public') then return 0; end if;
  if p_kind = 'join' then
    return (c.prices -> p_price_type ->> p_subjects::text)::int;
  elsif p_kind = 'upgrade' then
    return (c.prices -> 'upgrade_per_subject' ->> p_price_type)::int * greatest(p_subjects - p_current, 0);
  elsif p_kind = 'reentry' then
    return (c.prices ->> 'reentry_per_subject')::int * p_subjects;
  end if;
  raise exception 'unknown price kind %', p_kind using errcode = '22023';
end $$;

create or replace function cbt._op100_is_ultimate(p_user uuid) returns boolean
language plpgsql stable security definer set search_path = cbt, pg_temp as $$
begin
  return exists (select 1 from public.entitlements e where e.user_id = p_user
                 and e.resource_id in ('cohort-ultimate','ultimate')
                 and e.is_active and e.revoked_at is null and (e.expires_at is null or e.expires_at > now()));
end $$;

-- The Lagos day a new (or returning) student starts counting from.
create or replace function cbt._op100_first_day() returns date
language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare c cbt.op100_config := cbt._op100_cfg(); d date := cbt._op100_today();
begin
  if extract(hour from (cbt._op100_now() at time zone 'Africa/Lagos')) >= c.late_join_hour then d := d + 1; end if;
  return greatest(d, c.start_date);
end $$;

-- ───────────────────────── Enrolment ─────────────────────────
-- The one place enrolments change. kind: join | upgrade | reentry. Not callable by students.
create or replace function cbt._op100_enrol(p_user uuid, p_subjects text[], p_price_type text, p_amount int, p_kind text)
returns jsonb language plpgsql security definer set search_path = cbt, pg_temp as $$
declare e cbt.op100_enrolments; c cbt.op100_config := cbt._op100_cfg(); v_ids smallint[]; v_rules text;
begin
  if p_user is null then raise exception 'user required' using errcode = '22023'; end if;
  if cbt._op100_today() > c.end_date then raise exception 'Operation 100 has ended' using errcode = 'P0001'; end if;
  -- a website account may never have opened KAIRO yet
  insert into cbt.profiles (id, email, full_name)
  select u.id, u.email, coalesce(u.raw_user_meta_data ->> 'full_name', u.raw_user_meta_data ->> 'name', '')
  from auth.users u where u.id = p_user
  on conflict (id) do nothing;
  if not exists (select 1 from cbt.profiles where id = p_user) then raise exception 'unknown user' using errcode = 'P0002'; end if;
  select version into v_rules from cbt.op100_rule_acceptances where user_id = p_user order by accepted_at desc limit 1;
  if v_rules is null and p_price_type <> 'admin' then
    raise exception 'accept the rules first' using errcode = '42501';
  end if;
  select * into e from cbt.op100_enrolments where user_id = p_user for update;

  if p_kind = 'join' then
    if e.user_id is not null then raise exception 'already enrolled' using errcode = '23505'; end if;
    v_ids := cbt._op100_subject_ids(p_subjects);
    insert into cbt.op100_enrolments (user_id, subjects, price_type, amount_paid, joined_on, first_joined_on, rules_version)
    values (p_user, v_ids, p_price_type, coalesce(p_amount, 0), cbt._op100_first_day(), cbt._op100_first_day(),
            coalesce(v_rules, c.rules_version))
    returning * into e;

  elsif p_kind = 'upgrade' then
    if e.user_id is null then raise exception 'not enrolled' using errcode = 'P0002'; end if;
    v_ids := cbt._op100_subject_ids(array(select code from cbt.subjects where id = any(e.subjects)) || p_subjects);
    if cardinality(v_ids) <= cardinality(e.subjects) then raise exception 'no new subject' using errcode = '22023'; end if;
    update cbt.op100_enrolments set subjects = v_ids, amount_paid = amount_paid + coalesce(p_amount, 0),
           upgrades = upgrades + 1, updated_at = now()
    where user_id = p_user returning * into e;

  elsif p_kind = 'reentry' then
    if e.user_id is null then raise exception 'not enrolled' using errcode = 'P0002'; end if;
    if e.status not in ('removed','withdrawn') then raise exception 'still in the race' using errcode = '22023'; end if;
    update cbt.op100_enrolments set status = 'active', joined_on = cbt._op100_first_day(), removed_on = null,
           removal_reason = null, reentries = reentries + 1, amount_paid = amount_paid + coalesce(p_amount, 0),
           rules_version = coalesce(v_rules, rules_version), updated_at = now()
    where user_id = p_user returning * into e;
  else
    raise exception 'unknown enrolment kind %', p_kind using errcode = '22023';
  end if;

  insert into cbt.audit_log (actor, action, entity, entity_id, diff)
  values (auth.uid(), 'op100_' || p_kind, 'op100_enrolment', p_user::text,
          jsonb_build_object('subjects', p_subjects, 'price_type', p_price_type, 'amount', p_amount));
  return cbt._op100_enrolment_json(e);
end $$;
revoke execute on function cbt._op100_enrol(uuid, text[], text, int, text) from public, anon, authenticated;

create or replace function cbt._op100_enrolment_json(e cbt.op100_enrolments) returns jsonb
language sql stable security definer set search_path = cbt, pg_temp as $$
  select jsonb_build_object(
    'status', e.status, 'tier', cbt._op100_tier(cardinality(e.subjects)),
    'subjects', (select jsonb_agg(s.code order by array_position(e.subjects, s.id)) from cbt.subjects s where s.id = any(e.subjects)),
    'price_type', e.price_type, 'joined_on', e.joined_on, 'first_joined_on', e.first_joined_on,
    'removed_on', e.removed_on, 'removal_reason', e.removal_reason, 'reentries', e.reentries) $$;

-- Website (service role) after a verified Paystack payment. The amount is recorded, never trusted for access rules.
create or replace function cbt.op100_enrol_paid(p_user uuid, p_kind text, p_subjects text[], p_price_type text, p_amount int)
returns jsonb language plpgsql security definer set search_path = cbt, pg_temp as $$
begin
  if coalesce(current_setting('request.jwt.claim.role', true), '') <> 'service_role' and current_user not in ('postgres','service_role') then
    raise exception 'service role only' using errcode = '42501';
  end if;
  if p_price_type not in ('member','public') then raise exception 'bad price type' using errcode = '22023'; end if;
  return cbt._op100_enrol(p_user, p_subjects, p_price_type, p_amount, p_kind);
end $$;
revoke execute on function cbt.op100_enrol_paid(uuid, text, text[], text, int) from public, anon, authenticated;
grant execute on function cbt.op100_enrol_paid(uuid, text, text[], text, int) to service_role;

-- Student ticks every rule. p_rules = the list of rule ids ticked; all of the current version must be there.
create or replace function cbt.op100_accept_rules(p_rules jsonb)
returns jsonb language plpgsql security definer set search_path = cbt, pg_temp as $$
declare uid uuid := auth.uid(); c cbt.op100_config := cbt._op100_cfg();
        required text[] := array['daily','misses','catchup','removal','speed','excuses','outages','late','removal_means','reentry','classes'];
begin
  if uid is null or cbt.is_guest() then raise exception 'sign in first' using errcode = '28000'; end if;
  perform cbt.ensure_profile();
  if jsonb_typeof(p_rules) <> 'array' or exists (select 1 from unnest(required) r where not p_rules ? r) then
    raise exception 'tick every rule to continue' using errcode = '22023';
  end if;
  insert into cbt.op100_rule_acceptances (user_id, version, rules) values (uid, c.rules_version, p_rules);
  return jsonb_build_object('accepted', true, 'version', c.rules_version);
end $$;

-- Ultimate students join free.
create or replace function cbt.op100_join_free(p_subjects text[])
returns jsonb language plpgsql security definer set search_path = cbt, pg_temp as $$
declare uid uuid := auth.uid();
begin
  if uid is null or cbt.is_guest() then raise exception 'sign in first' using errcode = '28000'; end if;
  if not cbt._op100_is_ultimate(uid) then raise exception 'free entry is for Ultimate students' using errcode = '42501'; end if;
  if exists (select 1 from cbt.op100_enrolments where user_id = uid) then
    if cardinality(p_subjects) > (select cardinality(subjects) from cbt.op100_enrolments where user_id = uid) then
      return cbt._op100_enrol(uid, p_subjects, 'ultimate', 0, 'upgrade');
    end if;
    return cbt._op100_enrol(uid, p_subjects, 'ultimate', 0, 'reentry');
  end if;
  return cbt._op100_enrol(uid, p_subjects, 'ultimate', 0, 'join');
end $$;

-- ───────────────────────── Daily set builder ─────────────────────────
-- Picks p_n questions of one subject for a student: unseen in Operation 100 first (class topic order before
-- exam mode, mixed after), then Review questions (wrong answers first, then least recently seen).
create or replace function cbt._op100_pick(p_user uuid, p_subject smallint, p_n int, p_mixed boolean, p_exclude uuid[])
returns table (question_id uuid, version int, is_review boolean)
language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
#variable_conflict use_column
declare c cbt.op100_config := cbt._op100_cfg();
begin
  return query
  with seen as (
    select aq.question_id as qid, max(d.day) as last_seen,
           bool_or(exists (select 1 from cbt.attempt_answers aa join cbt.attempts t on t.id = aa.attempt_id
                           where t.assessment_id = d.assessment_id and t.user_id = p_user and t.status = 'final'
                             and aa.question_id = aq.question_id and aa.is_correct is not true)) as wrong
    from cbt.op100_days d join cbt.assessment_questions aq on aq.assessment_id = d.assessment_id
    where d.user_id = p_user
    group by aq.question_id
  ), eligible as (
    select q.id, q.version, coalesce(o.position, 9999) as pos
    from cbt.questions q
    left join cbt.topic_order o on o.topic_id = q.topic_id
    where q.status = 'published' and q.subject_id = p_subject
      and (q.topic_id is null or not (q.topic_id = any(c.excluded_topics)))
      and exists (select 1 from cbt.question_keys k where k.question_id = q.id)
      and not exists (select 1 from cbt.question_reports r where r.question_id = q.id and r.status = 'open')
      and not (q.id = any(p_exclude))
  ), fresh as (
    select e.id, e.version, false as is_review,
           row_number() over (order by case when p_mixed then 0 else e.pos end, md5(e.id::text || p_user::text)) as rk
    from eligible e where not exists (select 1 from seen s where s.qid = e.id)
  ), review as (
    select e.id, e.version, true as is_review,
           row_number() over (order by (not s.wrong), s.last_seen, md5(e.id::text || p_user::text)) as rk
    from eligible e join seen s on s.qid = e.id
  )
  select f.id, f.version, f.is_review from fresh f where f.rk <= p_n
  union all
  select r.id, r.version, r.is_review from review r
  where r.rk <= p_n - (select count(*) from fresh f2 where f2.rk <= p_n);
end $$;
revoke execute on function cbt._op100_pick(uuid, smallint, int, boolean, uuid[]) from public, anon, authenticated;

-- Builds (or returns) a student's set for a day.
create or replace function cbt._op100_build_day(p_user uuid, p_day date)
returns cbt.op100_days language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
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
          null, (p_day + time '06:00') at time zone 'Africa/Lagos', null, 'after_submit',
          false, false, 'live', p_user, true)
  returning id into v_a;

  foreach v_sid in array e.subjects loop
    i := i + 1;
    v_count := case when v_mock then case when (select code from cbt.subjects where id = v_sid) = 'ENG' then 60 else 40 end
                    else v_each + case when i <= v_extra then 1 else 0 end end;
    for r in select * from cbt._op100_pick(p_user, v_sid, v_count, v_no >= c.exam_mode_day or v_mock, v_picked) loop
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

-- Cron, 05:30 Lagos: build today's set for every active student, so sets are ready when they open at 06:00.
create or replace function cbt.op100_build_all(p_day date default null)
returns int language plpgsql security definer set search_path = cbt, pg_temp as $$
declare v_day date := coalesce(p_day, cbt._op100_today()); n int := 0; r record;
begin
  for r in select user_id from cbt.op100_enrolments where status = 'active' and joined_on <= v_day loop
    begin
      perform cbt._op100_build_day(r.user_id, v_day); n := n + 1;
    exception when others then
      insert into cbt.audit_log (action, entity, entity_id, diff)
      values ('op100_build_failed', 'op100_enrolment', r.user_id::text, jsonb_build_object('day', v_day, 'error', sqlerrm));
    end;
  end loop;
  return n;
end $$;
revoke execute on function cbt.op100_build_all(date) from public, anon, authenticated;

-- ───────────────────────── Completion ─────────────────────────
-- Called when an attempt on an Operation 100 set becomes final. Only a fully answered set counts.
create or replace function cbt._op100_on_final(p_attempt uuid)
returns void language plpgsql security definer set search_path = cbt, pg_temp as $$
declare
  t cbt.attempts; d cbt.op100_days; e cbt.op100_enrolments; c cbt.op100_config := cbt._op100_cfg();
  v_answered int; v_time numeric; v_at timestamptz; v_deadline timestamptz;
begin
  select * into t from cbt.attempts where id = p_attempt;
  select * into d from cbt.op100_days where assessment_id = t.assessment_id;
  if d.user_id is null or d.user_id <> t.user_id or t.status <> 'final' then return; end if;
  select * into e from cbt.op100_enrolments where user_id = d.user_id;
  if e.status <> 'active' or d.day < e.joined_on then return; end if;
  select count(*) filter (where selected_option is not null), sum(time_ms) / 1000.0
    into v_answered, v_time from cbt.attempt_answers where attempt_id = t.id;
  if v_answered < coalesce(t.total, d.total) then return; end if;           -- not the whole set
  v_at := cbt._op100_now();                          -- the trigger runs at submit time
  v_deadline := cbt._op100_day_end(cbt._op100_week_start(d.day) + 6
                                   + case when d.excuse_status = 'approved' then 7 else 0 end);
  if v_at > v_deadline then return; end if;                                 -- too late to count
  if d.completed_at is not null and not d.voided then
    -- already counted: keep the first completion, remember the best score
    update cbt.op100_days set score = greatest(score, t.score) where user_id = d.user_id and day = d.day;
    return;
  end if;
  v_time := greatest(coalesce(nullif(t.duration_sec, 0)::numeric, v_time, 0), 0);
  update cbt.op100_days set
    completed_at = v_at, on_time = v_at <= cbt._op100_day_end(d.day), attempt_id = t.id,
    score = t.score, total = t.total, avg_sec = round(v_time / greatest(v_answered, 1), 1),
    flagged = (v_time / greatest(v_answered, 1)) < c.speed_flag_sec, voided = false
  where user_id = d.user_id and day = d.day;
end $$;
revoke execute on function cbt._op100_on_final(uuid) from public, anon, authenticated;

create or replace function cbt._op100_attempt_trigger() returns trigger
language plpgsql security definer set search_path = cbt, pg_temp as $$
begin
  if new.status = 'final' and (tg_op = 'INSERT' or old.status is distinct from 'final')
     and exists (select 1 from cbt.op100_days where assessment_id = new.assessment_id) then
    perform cbt._op100_on_final(new.id);
  end if;
  return null;
end $$;

create or replace trigger op100_attempt_final after insert or update of status on cbt.attempts
  for each row execute function cbt._op100_attempt_trigger();

-- ───────────────────────── Rules engine ─────────────────────────
create or replace function cbt._op100_remove(p_user uuid, p_reason text, p_status text default 'removed')
returns void language plpgsql security definer set search_path = cbt, pg_temp as $$
begin
  update cbt.op100_enrolments set status = p_status, removed_on = cbt._op100_today(), removal_reason = p_reason, updated_at = now()
  where user_id = p_user and status = 'active';
  if found then
    insert into cbt.audit_log (action, entity, entity_id, diff)
    values ('op100_' || p_status, 'op100_enrolment', p_user::text, jsonb_build_object('reason', p_reason));
  end if;
end $$;
revoke execute on function cbt._op100_remove(uuid, text, text) from public, anon, authenticated;

-- Misses this week up to and including p_upto (a day not finished on time, not excused, from the join day).
create or replace function cbt._op100_week_misses(p_user uuid, p_upto date)
returns int language sql stable security definer set search_path = cbt, pg_temp as $$
  select count(*)::int from cbt.op100_days d join cbt.op100_enrolments e on e.user_id = d.user_id
  where d.user_id = p_user and d.day between greatest(cbt._op100_week_start(p_upto), e.joined_on) and p_upto
    and not d.on_time and d.excuse_status is distinct from 'approved' and d.excuse_status is distinct from 'pending' $$;

-- Applies the rules for one student as of the end of day p_day.
create or replace function cbt._op100_evaluate(p_user uuid, p_day date)
returns text language plpgsql security definer set search_path = cbt, pg_temp as $$
declare e cbt.op100_enrolments; c cbt.op100_config := cbt._op100_cfg(); ws date := cbt._op100_week_start(p_day); x date;
begin
  select * into e from cbt.op100_enrolments where user_id = p_user;
  if e.status <> 'active' or p_day < e.joined_on then return 'skip'; end if;
  -- every counting day of this week so far has a row (a student who never opened a day still missed it)
  for x in select generate_series(greatest(ws, e.joined_on), p_day, interval '1 day')::date loop
    insert into cbt.op100_days (user_id, day, day_no) values (p_user, x, x - c.start_date + 1) on conflict do nothing;
  end loop;
  if cbt._op100_week_misses(p_user, p_day) > c.week_miss_limit then
    perform cbt._op100_remove(p_user, 'missed_3_days_in_a_week'); return 'removed';
  end if;
  if extract(isodow from p_day) = 7 then
    if exists (select 1 from cbt.op100_days d where d.user_id = p_user and d.day between greatest(ws, e.joined_on) and p_day
               and d.completed_at is null and d.excuse_status is distinct from 'approved' and d.excuse_status is distinct from 'pending') then
      perform cbt._op100_remove(p_user, 'unfinished_set_at_sunday_deadline'); return 'removed';
    end if;
    if exists (select 1 from cbt.op100_days d where d.user_id = p_user and d.day between greatest(ws - 7, e.joined_on) and ws - 1
               and d.completed_at is null and d.excuse_status = 'approved') then
      perform cbt._op100_remove(p_user, 'excused_set_not_finished'); return 'removed';
    end if;
  end if;
  if p_day >= c.end_date then
    update cbt.op100_enrolments set status = 'finished', updated_at = now() where user_id = p_user and status = 'active';
    return 'finished';
  end if;
  return 'ok';
end $$;
revoke execute on function cbt._op100_evaluate(uuid, date) from public, anon, authenticated;

-- Cron, 00:05 Lagos: rules for the day that just ended.
create or replace function cbt.op100_nightly(p_today date default null)
returns jsonb language plpgsql security definer set search_path = cbt, pg_temp as $$
declare v_day date := coalesce(p_today, cbt._op100_today()) - 1; r record; v text; n_removed int := 0; n int := 0;
begin
  if v_day < (cbt._op100_cfg()).start_date then return jsonb_build_object('day', v_day, 'skipped', true); end if;
  for r in select user_id from cbt.op100_enrolments where status = 'active' and joined_on <= v_day loop
    v := cbt._op100_evaluate(r.user_id, v_day); n := n + 1;
    if v = 'removed' then n_removed := n_removed + 1; end if;
  end loop;
  return jsonb_build_object('day', v_day, 'checked', n, 'removed', n_removed);
end $$;
revoke execute on function cbt.op100_nightly(date) from public, anon, authenticated;

-- ───────────────────────── Student API ─────────────────────────
create or replace function cbt._op100_counter() returns jsonb
language sql stable security definer set search_path = cbt, pg_temp as $$
  select jsonb_build_object(
    'day_no', greatest(least(cbt._op100_today() - c.start_date + 1, c.end_date - c.start_date + 1), 0),
    'days_total', c.end_date - c.start_date + 1,
    'days_to_utme', c.utme_date - cbt._op100_today(),
    'utme_date', c.utme_date, 'start_date', c.start_date, 'end_date', c.end_date,
    'started', (select count(*) from cbt.op100_enrolments),
    'still_in', (select count(*) from cbt.op100_enrolments where status in ('active','finished')),
    'by_tier', (select coalesce(jsonb_object_agg(tier, n), '{}') from (
        select cbt._op100_tier(cardinality(subjects)) tier, count(*) n from cbt.op100_enrolments
        where status in ('active','finished') group by 1) x))
  from cbt.op100_config c where c.id $$;

-- Landing data for any signed-in user (guests too): dates, prices, counter, and the caller's own state.
create or replace function cbt.op100_info()
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare uid uuid := auth.uid(); c cbt.op100_config := cbt._op100_cfg(); e cbt.op100_enrolments;
begin
  select * into e from cbt.op100_enrolments where user_id = uid;
  return jsonb_build_object(
    'counter', cbt._op100_counter(), 'prices', c.prices, 'mock_dates', c.mock_dates, 'rules_version', c.rules_version,
    'me', case when e.user_id is null then null else cbt._op100_enrolment_json(e) end,
    'member', uid is not null and cbt._is_paid_student(uid),
    'ultimate', uid is not null and cbt._op100_is_ultimate(uid),
    'rules_accepted', uid is not null and exists (select 1 from cbt.op100_rule_acceptances a where a.user_id = uid and a.version = c.rules_version));
end $$;

create or replace function cbt._op100_day_json(d cbt.op100_days) returns jsonb
language sql stable security definer set search_path = cbt, pg_temp as $$
  select jsonb_build_object('day', d.day, 'day_no', d.day_no, 'assessment_id', d.assessment_id, 'is_mock', d.is_mock,
    'opens_at', (d.day + time '06:00') at time zone 'Africa/Lagos', 'deadline', cbt._op100_day_end(d.day),
    'catch_up_until', cbt._op100_day_end(cbt._op100_week_start(d.day) + 6 + case when d.excuse_status = 'approved' then 7 else 0 end),
    'completed', d.completed_at is not null, 'on_time', d.on_time, 'score', d.score, 'total', d.total,
    'review_count', cardinality(d.review_ids), 'excuse', d.excuse_status, 'voided', d.voided,
    'in_progress_attempt', (select t.id from cbt.attempts t where t.assessment_id = d.assessment_id and t.user_id = d.user_id
                            and t.status = 'in_progress' order by t.started_at desc limit 1)) $$;

-- The home screen: today's set (built on demand), sets to catch up, week status, excuses left, counter.
create or replace function cbt.op100_today()
returns jsonb language plpgsql volatile security definer set search_path = cbt, pg_temp as $$
declare
  uid uuid := auth.uid(); c cbt.op100_config := cbt._op100_cfg(); e cbt.op100_enrolments; d cbt.op100_days;
  v_today date := cbt._op100_today(); ws date := cbt._op100_week_start(cbt._op100_today()); x date; v_catch jsonb := '[]';
begin
  if uid is null then raise exception 'not signed in' using errcode = '28000'; end if;
  select * into e from cbt.op100_enrolments where user_id = uid;
  if e.user_id is null then return jsonb_build_object('enrolled', false, 'counter', cbt._op100_counter()); end if;
  if e.status = 'active' and v_today between greatest(e.joined_on, c.start_date) and c.end_date then
    d := cbt._op100_build_day(uid, v_today);
    -- missed sets this week (and excused ones from last week) are built so they can be caught up
    for x in select dd.day from cbt.op100_days dd
             where dd.user_id = uid and dd.completed_at is null and dd.day < v_today and dd.day >= e.joined_on
               and (dd.day >= ws or (dd.day >= ws - 7 and dd.excuse_status = 'approved'))
             order by dd.day loop
      v_catch := v_catch || cbt._op100_day_json(cbt._op100_build_day(uid, x));
    end loop;
    -- days this week the student never opened
    for x in select g::date from generate_series(greatest(ws, e.joined_on), v_today - 1, interval '1 day') g
             where not exists (select 1 from cbt.op100_days dd where dd.user_id = uid and dd.day = g::date) loop
      v_catch := v_catch || cbt._op100_day_json(cbt._op100_build_day(uid, x));
    end loop;
  end if;
  return jsonb_build_object(
    'enrolled', true, 'me', cbt._op100_enrolment_json(e), 'counter', cbt._op100_counter(),
    'today', case when d.user_id is null then null else cbt._op100_day_json(d) end,
    'catch_up', v_catch,
    'week', (select coalesce(jsonb_agg(jsonb_build_object('day', dd.day, 'day_no', dd.day_no, 'completed', dd.completed_at is not null,
                                                          'on_time', dd.on_time, 'excuse', dd.excuse_status) order by dd.day), '[]')
             from cbt.op100_days dd where dd.user_id = uid and dd.day between ws and ws + 6),
    'misses_this_week', case when v_today > ws then cbt._op100_week_misses(uid, v_today - 1) else 0 end,
    'miss_limit', c.week_miss_limit,
    'excuses_left', c.excuse_limit - (select count(*) from cbt.op100_excuses x2 where x2.user_id = uid and x2.status in ('pending','approved')),
    'streak', cbt._op100_streak(uid),
    'days_done', (select count(*) from cbt.op100_days dd where dd.user_id = uid and dd.completed_at is not null),
    'questions_answered', (select coalesce(sum(dd.total), 0) from cbt.op100_days dd where dd.user_id = uid and dd.completed_at is not null));
end $$;

-- Current on-time streak in days (today counts once it is done).
create or replace function cbt._op100_streak(p_user uuid) returns int
language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare n int := 0; x date := cbt._op100_today();
begin
  if not exists (select 1 from cbt.op100_days where user_id = p_user and day = x and on_time) then x := x - 1; end if;
  while exists (select 1 from cbt.op100_days where user_id = p_user and day = x and on_time) loop
    n := n + 1; x := x - 1;
  end loop;
  return n;
end $$;

-- After-set report: score by subject, strongest and weakest topics, links to the matching TECHMED books.
create or replace function cbt.op100_day_report(p_day date)
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare uid uuid := auth.uid(); d cbt.op100_days; v_attempt uuid;
begin
  select * into d from cbt.op100_days where user_id = uid and day = p_day;
  if d.user_id is null then raise exception 'no set for that day' using errcode = 'P0002'; end if;
  v_attempt := coalesce(d.attempt_id, (select t.id from cbt.attempts t where t.assessment_id = d.assessment_id and t.user_id = uid
                                       and t.status = 'final' order by t.server_received_at desc limit 1));
  if v_attempt is null then raise exception 'finish the set first' using errcode = 'P0002'; end if;
  return jsonb_build_object(
    'day', cbt._op100_day_json(d), 'attempt_id', v_attempt,
    'subjects', (select coalesce(jsonb_agg(jsonb_build_object('subject', s.code, 'name', s.name, 'correct', x.correct, 'total', x.total)
                                            order by s.code <> 'ENG', s.code), '[]')
                 from (select q.subject_id, count(*) filter (where aa.is_correct) correct, count(*) total
                       from cbt.attempt_answers aa join cbt.questions q on q.id = aa.question_id
                       where aa.attempt_id = v_attempt group by q.subject_id) x join cbt.subjects s on s.id = x.subject_id),
    'topics', (select coalesce(jsonb_agg(jsonb_build_object(
                  'topic_id', x.topic_id, 'topic', tp.name, 'subject', s.code, 'correct', x.correct, 'total', x.total,
                  'pct', round(100.0 * x.correct / x.total),
                  'resource', case when r.topic_id is null then null else jsonb_build_object(
                      'title', r.title, 'url', r.url, 'read_url', 'https://techmedng.com/library/read/' || r.resource_id,
                      'owned', exists (select 1 from public.entitlements en where en.user_id = uid and en.resource_id = r.resource_id
                                       and en.is_active and en.revoked_at is null and (en.expires_at is null or en.expires_at > now()))) end)
                  order by (1.0 * x.correct / x.total), x.total desc), '[]')
               from (select v.topic_id, count(*) filter (where aa.is_correct) correct, count(*) total
                     from cbt.attempt_answers aa join cbt.question_versions v on v.question_id = aa.question_id and v.version = aa.question_version
                     where aa.attempt_id = v_attempt and v.topic_id is not null group by v.topic_id having count(*) >= 2) x
               join cbt.topics tp on tp.id = x.topic_id join cbt.subjects s on s.id = tp.subject_id
               left join cbt.op100_topic_resources r on r.topic_id = x.topic_id),
    'review_ids', to_jsonb(d.review_ids));
end $$;

-- Leaderboards inside the caller's own tier. kind: today | overall | streak
create or replace function cbt.op100_leaderboard(p_kind text default 'today', p_limit int default 20)
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare uid uuid := auth.uid(); e cbt.op100_enrolments; v_tier int; v_day date := cbt._op100_today();
begin
  select * into e from cbt.op100_enrolments where user_id = uid;
  if e.user_id is null and not cbt.is_staff() then raise exception 'join Operation 100 to see the leaderboard' using errcode = '42501'; end if;
  v_tier := coalesce(cardinality(e.subjects), 4);
  return jsonb_build_object('tier', cbt._op100_tier(v_tier), 'kind', p_kind, 'rows', (
    select coalesce(jsonb_agg(row_to_json(z)::jsonb order by z.rank), '[]') from (
      select rank() over (order by y.k1 desc, y.k2 desc, y.k3) as rank, y.name, y.value, y.detail, y.user_id = uid as me
      from (
        select en.user_id, cbt._first_name(p.full_name) as name,
               case p_kind when 'today' then dd.score::numeric when 'streak' then cbt._op100_streak(en.user_id)
                    else (select coalesce(sum(x.score), 0) from cbt.op100_days x where x.user_id = en.user_id and x.completed_at is not null) end as value,
               case p_kind when 'today' then dd.score::text || '/' || dd.total::text
                    when 'streak' then cbt._op100_streak(en.user_id)::text || ' days'
                    else (select count(*) from cbt.op100_days x where x.user_id = en.user_id and x.on_time)::text || ' days on time' end as detail,
               case p_kind when 'today' then dd.score::numeric when 'streak' then cbt._op100_streak(en.user_id)
                    else (select coalesce(sum(x.score), 0) from cbt.op100_days x where x.user_id = en.user_id and x.completed_at is not null) end as k1,
               case p_kind when 'overall' then (select count(*) from cbt.op100_days x where x.user_id = en.user_id and x.on_time)
                    else (select coalesce(sum(x.score), 0) from cbt.op100_days x where x.user_id = en.user_id and x.completed_at is not null) end as k2,
               coalesce(dd.completed_at, 'infinity') as k3
        from cbt.op100_enrolments en join cbt.profiles p on p.id = en.user_id
        left join cbt.op100_days dd on dd.user_id = en.user_id and dd.day = v_day and dd.completed_at is not null
        where en.status in ('active','finished') and cardinality(en.subjects) = v_tier
          and (p_kind <> 'today' or dd.user_id is not null)
      ) y
      order by 1 limit greatest(least(p_limit, 100), 1)) z));
end $$;

-- Excuse request: on the day or the day after. A 4th request withdraws the student.
create or replace function cbt.op100_request_excuse(p_day date, p_reason text, p_note text default null)
returns jsonb language plpgsql security definer set search_path = cbt, pg_temp as $$
declare uid uuid := auth.uid(); c cbt.op100_config := cbt._op100_cfg(); e cbt.op100_enrolments; v_used int;
begin
  select * into e from cbt.op100_enrolments where user_id = uid for update;
  if e.user_id is null or e.status <> 'active' then raise exception 'not in the race' using errcode = '42501'; end if;
  if p_day not between greatest(cbt._op100_today() - 1, e.joined_on) and cbt._op100_today() then
    raise exception 'excuses must be sent on the day or the day after' using errcode = '22023';
  end if;
  if p_reason not in ('illness','school_exam','family_emergency','other') then raise exception 'choose a reason' using errcode = '22023'; end if;
  if exists (select 1 from cbt.op100_excuses where user_id = uid and day = p_day) then
    raise exception 'already sent for that day' using errcode = '23505';
  end if;
  select count(*) into v_used from cbt.op100_excuses where user_id = uid and status in ('pending','approved');
  if v_used >= c.excuse_limit then
    perform cbt._op100_remove(uid, 'excuse_limit_reached', 'withdrawn');
    return jsonb_build_object('withdrawn', true);
  end if;
  insert into cbt.op100_excuses (user_id, day, reason, note) values (uid, p_day, p_reason, nullif(btrim(p_note), ''));
  insert into cbt.op100_days (user_id, day, day_no, excuse_status, excuse_source)
  values (uid, p_day, p_day - c.start_date + 1, 'pending', 'student')
  on conflict (user_id, day) do update set excuse_status = 'pending', excuse_source = 'student';
  return jsonb_build_object('sent', true, 'excuses_left', c.excuse_limit - v_used - 1);
end $$;

-- ───────────────────────── Founder API ─────────────────────────
create or replace function cbt.op100_admin_overview()
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare v_today date := cbt._op100_today();
begin
  perform cbt._require_admin();
  return jsonb_build_object(
    'counter', cbt._op100_counter(),
    'by_status', (select coalesce(jsonb_object_agg(status, n), '{}') from (select status, count(*) n from cbt.op100_enrolments group by 1) x),
    'by_price', (select coalesce(jsonb_object_agg(price_type, jsonb_build_object('students', n, 'naira', s)), '{}')
                 from (select price_type, count(*) n, sum(amount_paid) s from cbt.op100_enrolments group by 1) x),
    'today_done', (select count(*) from cbt.op100_days where day = v_today and completed_at is not null),
    'today_due', (select count(*) from cbt.op100_enrolments where status = 'active' and joined_on <= v_today),
    'pending_excuses', (select count(*) from cbt.op100_excuses where status = 'pending'),
    'flags_7d', (select count(*) from cbt.op100_days where flagged and not voided and day > v_today - 7),
    'removed_by_reason', (select coalesce(jsonb_object_agg(removal_reason, n), '{}') from
                          (select removal_reason, count(*) n from cbt.op100_enrolments where removal_reason is not null group by 1) x));
end $$;

create or replace function cbt.op100_admin_excuses(p_status text default 'pending')
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
begin
  perform cbt._require_admin();
  return (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', p.full_name, 'phone', p.phone, 'email', p.email,
            'day', x.day, 'reason', x.reason, 'note', x.note, 'status', x.status, 'created_at', x.created_at,
            'used', (select count(*) from cbt.op100_excuses y where y.user_id = x.user_id and y.status in ('pending','approved')))
            order by x.created_at), '[]')
          from cbt.op100_excuses x join cbt.profiles p on p.id = x.user_id where x.status = p_status);
end $$;

create or replace function cbt.op100_admin_decide_excuse(p_id bigint, p_approve boolean, p_note text default null)
returns jsonb language plpgsql security definer set search_path = cbt, pg_temp as $$
declare x cbt.op100_excuses; v text := 'ok';
begin
  perform cbt._require_admin();
  update cbt.op100_excuses set status = case when p_approve then 'approved' else 'declined' end, decided_by = auth.uid(),
         decided_at = now(), decision_note = p_note
  where id = p_id and status = 'pending' returning * into x;
  if x.id is null then raise exception 'no pending excuse with that id' using errcode = 'P0002'; end if;
  update cbt.op100_days set excuse_status = x.status where user_id = x.user_id and day = x.day;
  -- a decline may break a rule that was waiting on it
  if not p_approve and x.day < cbt._op100_today() then
    v := cbt._op100_evaluate(x.user_id, least(cbt._op100_week_start(x.day) + 6, cbt._op100_today() - 1));
  end if;
  return jsonb_build_object('status', x.status, 'rules', v);
end $$;

-- Whole cohort excused for a day (a KAIRO outage). Does not count against anyone's 3 excuses.
create or replace function cbt.op100_admin_outage(p_day date)
returns int language plpgsql security definer set search_path = cbt, pg_temp as $$
declare c cbt.op100_config := cbt._op100_cfg(); n int;
begin
  perform cbt._require_admin();
  insert into cbt.op100_days (user_id, day, day_no, excuse_status, excuse_source)
  select user_id, p_day, p_day - c.start_date + 1, 'approved', 'outage' from cbt.op100_enrolments
  where status = 'active' and joined_on <= p_day
  on conflict (user_id, day) do update set excuse_status = 'approved', excuse_source = 'outage'
    where op100_days.completed_at is null;
  get diagnostics n = row_count;
  insert into cbt.audit_log (actor, action, entity, entity_id, diff) values (auth.uid(), 'op100_outage', 'op100_day', p_day::text, jsonb_build_object('students', n));
  return n;
end $$;

create or replace function cbt.op100_admin_flags(p_days int default 7)
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
begin
  perform cbt._require_admin();
  return (select coalesce(jsonb_agg(jsonb_build_object('user_id', d.user_id, 'name', p.full_name, 'phone', p.phone, 'day', d.day,
            'day_no', d.day_no, 'avg_sec', d.avg_sec, 'score', d.score, 'total', d.total,
            'flags_total', (select count(*) from cbt.op100_days z where z.user_id = d.user_id and z.flagged))
            order by d.day desc, d.avg_sec), '[]')
          from cbt.op100_days d join cbt.profiles p on p.id = d.user_id
          where d.flagged and not d.voided and d.day > cbt._op100_today() - greatest(p_days, 1));
end $$;

-- Founder voids a day (e.g. a speed-run pattern): it stops counting and must be redone before the week's deadline.
create or replace function cbt.op100_admin_void(p_user uuid, p_day date, p_note text default null)
returns jsonb language plpgsql security definer set search_path = cbt, pg_temp as $$
begin
  perform cbt._require_admin();
  update cbt.op100_days set completed_at = null, on_time = false, voided = true where user_id = p_user and day = p_day;
  if not found then raise exception 'no such day' using errcode = 'P0002'; end if;
  insert into cbt.audit_log (actor, action, entity, entity_id, diff)
  values (auth.uid(), 'op100_void', 'op100_day', p_user::text, jsonb_build_object('day', p_day, 'note', p_note));
  return jsonb_build_object('voided', true);
end $$;

-- Founder enrols someone by email (admin grant, scholarship, or a payment fixed by hand).
create or replace function cbt.op100_admin_enrol(p_email text, p_subjects text[], p_kind text default 'join')
returns jsonb language plpgsql security definer set search_path = cbt, pg_temp as $$
declare v_user uuid;
begin
  perform cbt._require_admin();
  select id into v_user from cbt.profiles where lower(email) = lower(btrim(p_email)) limit 1;
  if v_user is null then select id into v_user from auth.users where lower(email) = lower(btrim(p_email)) limit 1; end if;
  if v_user is null then raise exception 'no account with that email' using errcode = 'P0002'; end if;
  return cbt._op100_enrol(v_user, p_subjects, 'admin', 0, p_kind);
end $$;

-- Daily spotlight for the community manager's post: top 5 per tier for a day, and the longest streaks.
create or replace function cbt.op100_spotlight(p_day date default null)
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare v_day date := coalesce(p_day, cbt._op100_today() - 1);
begin
  if not cbt.is_staff() and cbt.my_role()::text <> 'tutor' then raise exception 'staff only' using errcode = '42501'; end if;
  return jsonb_build_object('day', v_day, 'day_no', v_day - (cbt._op100_cfg()).start_date + 1, 'counter', cbt._op100_counter(),
    'tiers', (select coalesce(jsonb_object_agg(tier, rows), '{}') from (
      select cbt._op100_tier(n) tier,
             jsonb_build_object(
               'top', (select coalesce(jsonb_agg(jsonb_build_object('name', cbt._first_name(p.full_name), 'score', d.score, 'total', d.total)
                                                 order by d.score desc, d.completed_at), '[]')
                       from (select * from cbt.op100_days d0 join cbt.op100_enrolments e0 using (user_id)
                             where d0.day = v_day and d0.on_time and e0.status in ('active','finished') and cardinality(e0.subjects) = n
                             order by d0.score desc, d0.completed_at limit 5) d join cbt.profiles p on p.id = d.user_id),
               'streaks', (select coalesce(jsonb_agg(jsonb_build_object('name', s.name, 'days', s.streak) order by s.streak desc), '[]')
                           from (select cbt._first_name(p.full_name) name, cbt._op100_streak(e1.user_id) streak
                                 from cbt.op100_enrolments e1 join cbt.profiles p on p.id = e1.user_id
                                 where e1.status = 'active' and cardinality(e1.subjects) = n
                                 order by 2 desc limit 5) s where s.streak > 0),
               'on_time', (select count(*) from cbt.op100_days d2 join cbt.op100_enrolments e2 using (user_id)
                           where d2.day = v_day and d2.on_time and cardinality(e2.subjects) = n)) rows
      from generate_series(1, 4) n) t));
end $$;

-- ───────────────────────── Grants ─────────────────────────
do $$ declare f text; begin
  foreach f in array array[
    'cbt.op100_info()', 'cbt.op100_today()', 'cbt.op100_accept_rules(jsonb)', 'cbt.op100_join_free(text[])',
    'cbt.op100_day_report(date)', 'cbt.op100_leaderboard(text, integer)', 'cbt.op100_request_excuse(date, text, text)',
    'cbt.op100_price(text, text, integer, integer)',
    'cbt.op100_admin_overview()', 'cbt.op100_admin_excuses(text)', 'cbt.op100_admin_decide_excuse(bigint, boolean, text)',
    'cbt.op100_admin_outage(date)', 'cbt.op100_admin_flags(integer)', 'cbt.op100_admin_void(uuid, date, text)',
    'cbt.op100_admin_enrol(text, text[], text)', 'cbt.op100_spotlight(date)'] loop
    execute format('revoke execute on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated, service_role', f);
  end loop;
  foreach f in array array[
    'cbt._op100_cfg()', 'cbt._op100_subject_ids(text[])', 'cbt._op100_is_ultimate(uuid)', 'cbt._op100_first_day()',
    'cbt._op100_enrolment_json(cbt.op100_enrolments)', 'cbt._op100_week_misses(uuid, date)', 'cbt._op100_counter()',
    'cbt._op100_day_json(cbt.op100_days)', 'cbt._op100_streak(uuid)', 'cbt._op100_attempt_trigger()'] loop
    execute format('revoke execute on function %s from public, anon, authenticated', f);
  end loop;
end $$;
grant execute on function cbt.op100_build_all(date), cbt.op100_nightly(date) to service_role;

-- ───────────────────────── Schedule ─────────────────────────
select cron.schedule('op100-build',   '30 4 * * *', 'select cbt.op100_build_all()');   -- 05:30 Lagos
select cron.schedule('op100-nightly', '5 23 * * *', 'select cbt.op100_nightly()');     -- 00:05 Lagos

-- JIT made one subject pick take ~1.1 s on the live bank (34 ms without it).
alter function cbt._op100_pick(uuid, smallint, int, boolean, uuid[]) set jit = off;
alter function cbt._op100_build_day(uuid, date) set jit = off;
alter function cbt.op100_today() set jit = off;
alter function cbt.op100_leaderboard(text, integer) set jit = off;
alter function cbt.op100_day_report(date) set jit = off;
alter function cbt.op100_spotlight(date) set jit = off;
alter function cbt.op100_build_all(date) set jit = off;
alter function cbt._op100_on_final(uuid) set jit = off;
