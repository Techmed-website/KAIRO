-- Operation 100: fixes from the logic review (4 Dec 2026). No table, column or function is dropped; every function
-- keeps its signature. Founder decisions (4 Dec 2026): an approved excuse reinstates a student the rules removed for
-- that day; KAIRO outage days need no make-up; mocks keep the UTME format (English 60, others 40) for every tier.
--
--  1. Retaking a finished set no longer raises its score. The first full submission counts (it was greatest(), so a
--     second go after reading the explanations put 100/100 on the leaderboard).
--  2. A timed UTME mock counts when the timer ran out, even with questions left blank. Before, a student who did not
--     answer all 180 in 2 hours got a miss.
--  3. No join or re-entry whose first day would fall after Day 100 (paying at or after 10 pm on 14 Mar).
--  4. Member and Ultimate checks match the website's op100-pay: an active plan found by user id OR by the account's
--     email. Before, a plan linked only by email showed the public price (but charged the member price), and an
--     Ultimate student linked by email was told "free" by op100-pay and then refused by op100_join_free.
--  5. op100_today builds catch-up sets oldest first, then today, so topics keep their class order.
--  6. An excuse cannot be spent on a day already done on time.
--  7. The leaderboard also returns the caller's own row when they are outside the top N. New index for looking up
--     attempts by set (that table grows to ~100k rows during the race).
--     Timed on 1,000 Diamond students x 60 days: leaderboard 60-80 ms, set builder ~14 ms per subject, so the
--     builder, streak and spotlight are left as they were.
--  8. op100_home(): a read-only summary for the Home card, so opening Home never builds sets.
--  9. Excuse after an automatic removal: a student removed at 00:05 for missing a day may still send the "day after"
--     excuse for that day. If the founder approves it, the student is reinstated: the days spent waiting, today included,
--     are excused (no make-up, not one of their 3; today's set can still be done) and the rules are re-checked for the
--     removal day.
-- 10. Outage days (op100_admin_outage) need no make-up: they are not offered for catch-up, never trigger
--     "excused_set_not_finished", and do not break a streak.

-- ───────────────────────── 7. Index ─────────────────────────
create index if not exists attempts_assessment_user on cbt.attempts (assessment_id, user_id);

-- ───────────────────────── 4. Member / Ultimate ─────────────────────────
create or replace function cbt._op100_plan_holder(p_user uuid, p_ultimate_only boolean) returns boolean
language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare v_email text := (select lower(btrim(email)) from auth.users where id = p_user);
begin
  return exists (
    select 1 from public.entitlements e
    where (e.user_id = p_user or (v_email is not null and lower(e.customer_email) = v_email))
      and e.is_active and e.revoked_at is null and (e.expires_at is null or e.expires_at > now())
      and case when p_ultimate_only then e.resource_id in ('cohort-ultimate', 'ultimate') else e.resource_id like 'cohort-%' end);
end $$;
revoke execute on function cbt._op100_plan_holder(uuid, boolean) from public, anon, authenticated;

create or replace function cbt._op100_is_ultimate(p_user uuid) returns boolean
language sql stable security definer set search_path = cbt, pg_temp as $$ select cbt._op100_plan_holder(p_user, true) $$;

create or replace function cbt.op100_info()
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare uid uuid := auth.uid(); c cbt.op100_config := cbt._op100_cfg(); e cbt.op100_enrolments;
begin
  select * into e from cbt.op100_enrolments where user_id = uid;
  return jsonb_build_object(
    'counter', cbt._op100_counter(), 'prices', c.prices, 'mock_dates', c.mock_dates, 'rules_version', c.rules_version,
    'me', case when e.user_id is null then null else cbt._op100_enrolment_json(e) end,
    'member', uid is not null and cbt._op100_plan_holder(uid, false),
    'ultimate', uid is not null and cbt._op100_plan_holder(uid, true),
    'rules_accepted', uid is not null and exists (select 1 from cbt.op100_rule_acceptances a where a.user_id = uid and a.version = c.rules_version));
end $$;

-- ───────────────────────── 3. No enrolment that would start after Day 100 ─────────────────────────
create or replace function cbt._op100_enrol(p_user uuid, p_subjects text[], p_price_type text, p_amount int, p_kind text)
returns jsonb language plpgsql security definer set search_path = cbt, pg_temp as $$
declare e cbt.op100_enrolments; c cbt.op100_config := cbt._op100_cfg(); v_ids smallint[]; v_rules text;
begin
  if p_user is null then raise exception 'user required' using errcode = '22023'; end if;
  if cbt._op100_today() > c.end_date then raise exception 'Operation 100 has ended' using errcode = 'P0001'; end if;
  if p_kind in ('join', 'reentry') and cbt._op100_first_day() > c.end_date then
    raise exception 'Operation 100 has ended' using errcode = 'P0001';
  end if;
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

-- ───────────────────────── 1 + 2. Completion ─────────────────────────
create or replace function cbt._op100_on_final(p_attempt uuid)
returns void language plpgsql security definer set search_path = cbt, pg_temp as $$
declare
  t cbt.attempts; d cbt.op100_days; e cbt.op100_enrolments; c cbt.op100_config := cbt._op100_cfg();
  v_answered int; v_time numeric; v_at timestamptz; v_deadline timestamptz; v_limit int; v_timed_out boolean := false;
begin
  select * into t from cbt.attempts where id = p_attempt;
  select * into d from cbt.op100_days where assessment_id = t.assessment_id;
  if d.user_id is null or d.user_id <> t.user_id or t.status <> 'final' then return; end if;
  select * into e from cbt.op100_enrolments where user_id = d.user_id;
  if e.status <> 'active' or d.day < e.joined_on then return; end if;
  if d.completed_at is not null and not d.voided then return; end if;        -- the first full submission counts
  select count(*) filter (where selected_option is not null), sum(time_ms) / 1000.0
    into v_answered, v_time from cbt.attempt_answers where attempt_id = t.id;
  if d.is_mock then                                                         -- a timed mock counts once the timer ran out
    select time_limit_sec into v_limit from cbt.assessments where id = t.assessment_id;
    v_timed_out := v_limit > 0 and (coalesce(t.duration_sec, 0) >= v_limit - 60
                                    or (t.deadline_at is not null and coalesce(t.server_received_at, now()) >= t.deadline_at - interval '60 seconds'));
  end if;
  if v_answered < coalesce(t.total, d.total) and not v_timed_out then return; end if;   -- not the whole set
  v_at := cbt._op100_now();                          -- the trigger runs at submit time
  v_deadline := cbt._op100_day_end(cbt._op100_week_start(d.day) + 6
                                   + case when d.excuse_status = 'approved' then 7 else 0 end);
  if v_at > v_deadline then return; end if;                                 -- too late to count
  v_time := greatest(coalesce(nullif(t.duration_sec, 0)::numeric, v_time, 0), 0);
  update cbt.op100_days set
    completed_at = v_at, on_time = v_at <= cbt._op100_day_end(d.day), attempt_id = t.id,
    score = t.score, total = t.total, avg_sec = round(v_time / greatest(v_answered, 1), 1),
    flagged = (v_time / greatest(v_answered, 1)) < c.speed_flag_sec, voided = false
  where user_id = d.user_id and day = d.day;
end $$;
revoke execute on function cbt._op100_on_final(uuid) from public, anon, authenticated;

-- ───────────────────────── 7. Leaderboard: the caller's own row too ─────────────────────────
-- Same ranking as before; rows beyond p_limit are dropped except the caller's, so a student ranked 240th still sees it.
create or replace function cbt.op100_leaderboard(p_kind text default 'today', p_limit int default 20)
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare uid uuid := auth.uid(); e cbt.op100_enrolments; v_tier int; v_day date := cbt._op100_today();
        v_limit int := greatest(least(coalesce(p_limit, 20), 100), 1);
begin
  select * into e from cbt.op100_enrolments where user_id = uid;
  if e.user_id is null and not cbt.is_staff() then raise exception 'join Operation 100 to see the leaderboard' using errcode = '42501'; end if;
  if p_kind not in ('today', 'overall', 'streak') then raise exception 'unknown leaderboard' using errcode = '22023'; end if;
  v_tier := coalesce(cardinality(e.subjects), 4);
  return jsonb_build_object('tier', cbt._op100_tier(v_tier), 'kind', p_kind, 'rows', (
    select coalesce(jsonb_agg(jsonb_build_object('rank', z.rank, 'name', z.name, 'value', z.value, 'detail', z.detail, 'me', z.me) order by z.rn), '[]') from (
      select rank() over w as rank, row_number() over w as rn, y.name, y.value, y.detail, y.user_id = uid as me
      from (
        select b.user_id, b.name,
               case p_kind when 'today' then b.today_score::numeric when 'streak' then b.streak else b.total_score end as value,
               case p_kind when 'today' then b.today_score::text || '/' || b.today_total::text
                    when 'streak' then b.streak::text || ' days'
                    else b.days_on_time::text || ' days on time' end as detail,
               case p_kind when 'overall' then b.days_on_time else b.total_score end as k2,
               b.k3
        from (
          select en.user_id, cbt._first_name(p.full_name) as name,
                 case when p_kind = 'streak' then cbt._op100_streak(en.user_id) end as streak,
                 (select coalesce(sum(x.score) filter (where x.completed_at is not null), 0) from cbt.op100_days x where x.user_id = en.user_id) as total_score,
                 (select count(*) filter (where x.on_time) from cbt.op100_days x where x.user_id = en.user_id) as days_on_time,
                 dd.score as today_score, dd.total as today_total, coalesce(dd.completed_at, 'infinity') as k3
          from cbt.op100_enrolments en join cbt.profiles p on p.id = en.user_id
          left join cbt.op100_days dd on dd.user_id = en.user_id and dd.day = v_day and dd.completed_at is not null
          where en.status in ('active','finished') and cardinality(en.subjects) = v_tier
            and (p_kind <> 'today' or dd.user_id is not null)
          offset 0
        ) b
      ) y
      window w as (order by y.value desc, y.k2 desc, y.k3)
    ) z where z.rn <= v_limit or z.me));
end $$;

-- ───────────────────────── 5. Today: catch-up sets oldest first, then today ─────────────────────────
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
    -- missed sets this week (days never opened included) and excused ones from last week, oldest first
    for x in select g::date from generate_series(greatest(ws, e.joined_on, c.start_date), v_today - 1, interval '1 day') g
             where not exists (select 1 from cbt.op100_days dd where dd.user_id = uid and dd.day = g::date
                               and (dd.completed_at is not null or (dd.excuse_status = 'approved' and dd.excuse_source = 'outage')))
             union
             select dd.day from cbt.op100_days dd
             where dd.user_id = uid and dd.completed_at is null and dd.day >= greatest(ws - 7, e.joined_on) and dd.day < ws
               and dd.excuse_status = 'approved' and dd.excuse_source is distinct from 'outage'
             order by 1 loop
      v_catch := v_catch || cbt._op100_day_json(cbt._op100_build_day(uid, x));
    end loop;
    d := cbt._op100_build_day(uid, v_today);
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

-- ───────────────────────── 8. Home card: read only ─────────────────────────
create or replace function cbt.op100_home()
returns jsonb language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare uid uuid := auth.uid(); e cbt.op100_enrolments; d cbt.op100_days; v_today date := cbt._op100_today();
        ws date := cbt._op100_week_start(cbt._op100_today());
begin
  if uid is null then raise exception 'not signed in' using errcode = '28000'; end if;
  select * into e from cbt.op100_enrolments where user_id = uid;
  if e.user_id is null then return jsonb_build_object('me', null, 'counter', cbt._op100_counter()); end if;
  select * into d from cbt.op100_days where user_id = uid and day = v_today;
  return jsonb_build_object(
    'me', cbt._op100_enrolment_json(e), 'counter', cbt._op100_counter(),
    'today', case when e.status <> 'active' or v_today < e.joined_on then null
                  else jsonb_build_object('day_no', v_today - (cbt._op100_cfg()).start_date + 1, 'completed', d.completed_at is not null,
                                          'score', d.score, 'total', coalesce(d.total, (cbt._op100_cfg()).daily_total)) end,
    'catch_up', case when e.status <> 'active' then 0 else (
        select count(*) from generate_series(greatest(ws, e.joined_on), v_today - 1, interval '1 day') g
        where not exists (select 1 from cbt.op100_days dd where dd.user_id = uid and dd.day = g::date
                          and (dd.completed_at is not null or (dd.excuse_status = 'approved' and dd.excuse_source = 'outage')))) end,
    'streak', cbt._op100_streak(uid));
end $$;

-- ───────────────────────── 6. Excuses ─────────────────────────
create or replace function cbt.op100_request_excuse(p_day date, p_reason text, p_note text default null)
returns jsonb language plpgsql security definer set search_path = cbt, pg_temp as $$
declare uid uuid := auth.uid(); c cbt.op100_config := cbt._op100_cfg(); e cbt.op100_enrolments; v_used int;
begin
  select * into e from cbt.op100_enrolments where user_id = uid for update;
  -- removed at 00:05 for missing a day: the "day after" excuse for that day is still allowed (approval reinstates)
  if e.status = 'removed' and e.removal_reason in ('missed_3_days_in_a_week', 'unfinished_set_at_sunday_deadline')
     and p_day = e.removed_on - 1 then
    null;
  elsif e.user_id is null or e.status <> 'active' then
    raise exception 'not in the race' using errcode = '42501';
  end if;
  if p_day not between greatest(cbt._op100_today() - 1, e.joined_on) and cbt._op100_today() then
    raise exception 'excuses must be sent on the day or the day after' using errcode = '22023';
  end if;
  if p_reason not in ('illness','school_exam','family_emergency','other') then raise exception 'choose a reason' using errcode = '22023'; end if;
  if exists (select 1 from cbt.op100_days where user_id = uid and day = p_day and on_time) then
    raise exception 'that day is already done on time, so it needs no excuse' using errcode = '22023';
  end if;
  if exists (select 1 from cbt.op100_excuses where user_id = uid and day = p_day) then
    raise exception 'already sent for that day' using errcode = '23505';
  end if;
  select count(*) into v_used from cbt.op100_excuses where user_id = uid and status in ('pending','approved');
  if v_used >= c.excuse_limit and e.status <> 'active' then
    raise exception 'you have no excuses left' using errcode = '22023';
  end if;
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

-- ───────────────────────── 10. Rules engine: outage days need no make-up ─────────────────────────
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
               and d.completed_at is null and d.excuse_status = 'approved' and d.excuse_source is distinct from 'outage') then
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

-- Streak: an outage day neither counts nor breaks it.
create or replace function cbt._op100_streak(p_user uuid) returns int
language plpgsql stable security definer set search_path = cbt, pg_temp as $$
declare n int := 0; x date := cbt._op100_today(); v_start date := (cbt._op100_cfg()).start_date; r cbt.op100_days;
begin
  if not exists (select 1 from cbt.op100_days where user_id = p_user and day = x and on_time) then x := x - 1; end if;
  while x >= v_start loop
    select * into r from cbt.op100_days where user_id = p_user and day = x;
    if r.on_time then n := n + 1;
    elsif not (r.excuse_status = 'approved' and r.excuse_source = 'outage') or r.user_id is null then exit;
    end if;
    x := x - 1;
  end loop;
  return n;
end $$;
revoke execute on function cbt._op100_streak(uuid) from public, anon, authenticated;

-- ───────────────────────── 9. Founder decides an excuse; approval reinstates ─────────────────────────
create or replace function cbt.op100_admin_decide_excuse(p_id bigint, p_approve boolean, p_note text default null)
returns jsonb language plpgsql security definer set search_path = cbt, pg_temp as $$
declare x cbt.op100_excuses; e cbt.op100_enrolments; c cbt.op100_config := cbt._op100_cfg(); v text := 'ok';
        v_today date := cbt._op100_today(); v_reinstated boolean := false;
begin
  perform cbt._require_admin();
  update cbt.op100_excuses set status = case when p_approve then 'approved' else 'declined' end, decided_by = auth.uid(),
         decided_at = now(), decision_note = p_note
  where id = p_id and status = 'pending' returning * into x;
  if x.id is null then raise exception 'no pending excuse with that id' using errcode = 'P0002'; end if;
  update cbt.op100_days set excuse_status = x.status where user_id = x.user_id and day = x.day;
  select * into e from cbt.op100_enrolments where user_id = x.user_id for update;

  if p_approve and e.status = 'removed' and e.removal_reason in ('missed_3_days_in_a_week', 'unfinished_set_at_sunday_deadline')
     and x.day = e.removed_on - 1 then
    -- back in the race; the days spent waiting for this decision need no make-up and use none of their 3 excuses
    update cbt.op100_enrolments set status = 'active', removed_on = null, removal_reason = null, updated_at = now()
    where user_id = x.user_id;
    insert into cbt.op100_days (user_id, day, day_no, excuse_status, excuse_source)
    select x.user_id, g::date, g::date - c.start_date + 1, 'approved', 'outage'
    from generate_series(e.removed_on, least(v_today, c.end_date), interval '1 day') g
    on conflict (user_id, day) do update set excuse_status = 'approved', excuse_source = 'outage' where op100_days.completed_at is null;
    insert into cbt.audit_log (actor, action, entity, entity_id, diff)
    values (auth.uid(), 'op100_reinstated', 'op100_enrolment', x.user_id::text,
            jsonb_build_object('excuse', x.id, 'day', x.day, 'was', e.removal_reason));
    v_reinstated := true;
    v := cbt._op100_evaluate(x.user_id, x.day);          -- the rules again for the removal day, now excused
  elsif not p_approve and e.status = 'active' and x.day < v_today then
    -- a decline may break a rule that was waiting on it
    v := cbt._op100_evaluate(x.user_id, least(cbt._op100_week_start(x.day) + 6, v_today - 1));
  end if;
  return jsonb_build_object('status', x.status, 'rules', v, 'reinstated', v_reinstated);
end $$;

-- ───────────────────────── Grants and JIT ─────────────────────────
revoke execute on function cbt.op100_home() from public, anon;
grant execute on function cbt.op100_home() to authenticated, service_role;
revoke execute on function cbt._op100_is_ultimate(uuid) from public, anon, authenticated;
alter function cbt.op100_today() set jit = off;
alter function cbt.op100_leaderboard(text, integer) set jit = off;
alter function cbt._op100_on_final(uuid) set jit = off;
alter function cbt.op100_home() set jit = off;
