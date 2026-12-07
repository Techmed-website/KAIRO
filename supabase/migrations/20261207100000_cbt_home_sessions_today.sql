-- Home redesign (7 Dec 2026): "today's goal" is 2 sessions. Students who finish 2+ sessions on a day come back far
-- more (69-75% within a week vs 23-48% for one session, Nov-Dec cohorts), so Home counts today's sessions.
-- my_progress().streak gains sessions_today (finished attempts today, Lagos time). Nothing else changes.

create or replace function cbt.my_progress()
returns jsonb language plpgsql security definer set search_path = cbt, pg_temp as $$
declare uid uuid := auth.uid(); v_new text[]; s jsonb; f jsonb; v_daily int; v_repair jsonb; v_earned int; v_sessions int;
begin
  if uid is null then return null; end if;
  v_repair := cbt._streak_repair(uid);          -- may repair yesterday (2 sessions finished today)
  v_earned := cbt._award_freezes(uid);
  v_new := cbt.award_badges(uid);
  select count(*) into v_sessions from cbt.attempts t
   where t.user_id = uid and t.status = 'final' and t.server_received_at is not null
     and cbt._attempt_day(t) = (now() at time zone 'Africa/Lagos')::date;
  s := cbt._streak(uid) || jsonb_build_object('repair', v_repair, 'sessions_today', v_sessions);
  f := cbt._badge_facts(uid);
  select count(distinct t.assessment_id) into v_daily from cbt.attempts t join cbt.assessments a on a.id = t.assessment_id
   where t.user_id = uid and t.status = 'final' and a.type = 'daily_quiz';
  return jsonb_build_object(
    'streak', s,
    'freeze_earned', v_earned,
    'questions', (f ->> 'answered')::int,
    'correct', (f ->> 'correct')::int,
    'daily_quizzes', v_daily,
    'quizzes', (select count(*) from cbt.attempts t where t.user_id = uid and t.status = 'final'),
    'xp', cbt._xp_summary(uid),
    'new', to_jsonb(v_new),
    'badges', (select jsonb_agg(jsonb_build_object(
        'code', b.code, 'title', b.title, 'description', b.description, 'icon', b.icon, 'goal', b.goal, 'category', b.category,
        'earned_at', ub.earned_at,
        'progress', case b.code
          when 'first_quiz' then least((s ->> 'days')::int, 1)
          when 'streak_3' then least((s ->> 'best')::int, 3) when 'streak_7' then least((s ->> 'best')::int, 7)
          when 'streak_14' then least((s ->> 'best')::int, 14) when 'streak_30' then least((s ->> 'best')::int, 30)
          when 'streak_60' then least((s ->> 'best')::int, 60) when 'streak_100' then least((s ->> 'best')::int, 100)
          when 'daily_7' then least(v_daily, 7) when 'daily_30' then least(v_daily, 30)
          when 'questions_100' then least((f ->> 'answered')::int, 100) when 'questions_500' then least((f ->> 'answered')::int, 500)
          when 'questions_1000' then least((f ->> 'answered')::int, 1000) when 'questions_5000' then least((f ->> 'answered')::int, 5000)
          when 'mocks_5' then least((f ->> 'mocks')::int, 5) when 'mocks_10' then least((f ->> 'mocks')::int, 10)
          when 'mocks_25' then least((f ->> 'mocks')::int, 25)
          when 'all_subjects' then least((f ->> 'subjects')::int, 5) when 'topics_25' then least((f ->> 'topics')::int, 25) end)
        order by b.sort)
      from cbt.badges b left join cbt.user_badges ub on ub.badge_code = b.code and ub.user_id = uid));
end $$;
