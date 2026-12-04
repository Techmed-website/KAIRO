-- Admins (the founder) never appear on any student-facing board.
-- The founder takes part like a student (Operation 100, daily quizzes, practice) to feel the experience, but
-- students must not see the founder on a leaderboard, in the Operation 100 spotlight, in the "still in the race"
-- counter, or among giveaway winners. Admin rows are left out of the ranking itself, so no student's rank moves.
--
-- Several of these functions changed on the live database after their last migration here, so this migration does
-- not restate them: it edits each function's CURRENT definition in place, and fails (changing nothing) if an edit
-- does not find its spot. Re-running it is harmless (an edit already made is skipped).
-- No destructive statements.

create or replace function cbt._board_hidden(p_user uuid) returns boolean
language sql stable set search_path = cbt, pg_temp as
$$ select exists (select 1 from cbt.profiles hp where hp.id = p_user and hp.role = 'admin') $$;
revoke execute on function cbt._board_hidden(uuid) from public, anon, authenticated;

create or replace function pg_temp.patch(p_fn regprocedure, p_pattern text, p_replace text, p_marker text)
returns void language plpgsql as $$
declare d text := pg_get_functiondef(p_fn); n int;
begin
  if position(p_marker in d) > 0 then return; end if;            -- already patched
  n := regexp_count(d, p_pattern);
  if n = 0 then raise exception 'hide admins: % has no match for %', p_fn, p_pattern; end if;
  execute regexp_replace(d, p_pattern, p_replace, 'g');
end $$;

-- Quiz boards (daily quiz, challenges, shared quiz page, website top 10, "your rank"): every ranked-attempt filter.
select pg_temp.patch('cbt.leaderboard(uuid,integer)'::regprocedure,
  't\.counts_for_rank and t\.status = ''final''', 't.counts_for_rank and t.status = ''final'' and not cbt._board_hidden(t.user_id)', '_board_hidden');
select pg_temp.patch('cbt.public_leaderboard(uuid,integer)'::regprocedure,
  't\.counts_for_rank and t\.status = ''final''', 't.counts_for_rank and t.status = ''final'' and not cbt._board_hidden(t.user_id)', '_board_hidden');
select pg_temp.patch('cbt.quiz_page(uuid,integer)'::regprocedure,
  't\.counts_for_rank and t\.status = ''final''', 't.counts_for_rank and t.status = ''final'' and not cbt._board_hidden(t.user_id)', '_board_hidden');
select pg_temp.patch('cbt._my_quiz(uuid)'::regprocedure,
  't\.counts_for_rank and t\.status = ''final''', 't.counts_for_rank and t.status = ''final'' and not cbt._board_hidden(t.user_id)', '_board_hidden');

-- Ranks tab: score board (mocks and papers) and XP board, plus the "best weekly rank" badge.
select pg_temp.patch('cbt.board(text,integer,text,integer)'::regprocedure,
  'from best b join cbt\.profiles p on p\.id = b\.user_id', 'from best b join cbt.profiles p on p.id = b.user_id and p.role is distinct from ''admin''', 'is distinct from ''admin''');
select pg_temp.patch('cbt._xp_board(uuid,text,integer,timestamp with time zone)'::regprocedure,
  'ev as \(select \* from cbt\._xp_events\(null\) where at <= p_now\)', 'ev as (select * from cbt._xp_events(null) where at <= p_now and not cbt._board_hidden(user_id))', '_board_hidden');
select pg_temp.patch('cbt._best_week_rank(uuid,timestamp with time zone)'::regprocedure,
  'from cbt\._xp_events\(null\) where at < cbt\.week_start\(p_now\)\)', 'from cbt._xp_events(null) where at < cbt.week_start(p_now) and not cbt._board_hidden(user_id))', '_board_hidden');

-- Giveaway mocks: leaderboard, player count and winners.
select pg_temp.patch('cbt._event_ranked(uuid)'::regprocedure,
  'and not e\.flagged', 'and not e.flagged and not cbt._board_hidden(e.user_id)', '_board_hidden');

-- Operation 100: tier leaderboards, the daily spotlight and the race counter.
select pg_temp.patch('cbt.op100_leaderboard(text,integer)'::regprocedure,
  'where en\.status in \(''active'',''finished''\) and cardinality\(en\.subjects\) = v_tier',
  'where en.status in (''active'',''finished'') and cardinality(en.subjects) = v_tier and not cbt._board_hidden(en.user_id)', '_board_hidden');
select pg_temp.patch('cbt.op100_spotlight(date)'::regprocedure,
  'cardinality\((e[012])\.subjects\) = n', 'cardinality(\1.subjects) = n and not cbt._board_hidden(\1.user_id)', '_board_hidden');
select pg_temp.patch('cbt._op100_counter()'::regprocedure,
  'from cbt\.op100_enrolments\s+where status', 'from cbt.op100_enrolments where not cbt._board_hidden(user_id) and status', '_board_hidden(user_id) and status');
select pg_temp.patch('cbt._op100_counter()'::regprocedure,
  'from cbt\.op100_enrolments\)', 'from cbt.op100_enrolments where not cbt._board_hidden(user_id))', '_board_hidden(user_id))');
