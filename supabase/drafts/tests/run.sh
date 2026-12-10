#!/usr/bin/env bash
# Run the cbt behaviour tests against a throwaway database built from the real migrations.
# Usage: PGHOST=... PGPORT=... PGUSER=postgres supabase/drafts/tests/run.sh
#   SCHEMA_FILE=path.sql  test only that file (old behaviour, engine tests only)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
mig="$here/../../migrations"
db="cbt_test_$$"
createdb "$db"
trap 'dropdb --if-exists "$db"' EXIT
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/00_supabase_stub.sql"
if [ -n "${SCHEMA_FILE:-}" ]; then
  psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$SCHEMA_FILE"
  psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/01_engine_test.sql"
  exit 0
fi
# Every cbt migration from the schema onwards, in order (the final drop of temporary loaders included).
for f in $(ls "$mig"/202611[1-3][0-9]*_cbt_*.sql "$mig"/2026120[0-9]*_cbt_*.sql "$mig"/202612[1-3][0-9]*_cbt_*.sql 2>/dev/null | sort -u); do
  psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$f"
done
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/01_engine_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/02_practice_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/03_app_support_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/04_leaderboard_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/05_leaderboard_scores_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/06_explanation_pipeline_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/07_review_predict_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/08_paper_rankings_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/09_daily_takeover_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/10_public_quizzes_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/11_daily_builder_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/12_runner_support_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/13_admin_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/14_kairo_push_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/15_quiz_hub_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/16_study_plan_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/17_streaks_badges_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/18_analysis_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/19_quiz_reliability_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/20_home_dashboard_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/21_xp_levels_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/22_founder_intelligence_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -c "select cbt.prune_events()" >/dev/null
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/23_referrals_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/24_notifications_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/25_attendance_recaps_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/26_student_voice_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/27_giveaway_mocks_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/28_recaps_all_roles_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/29_prediction_inputs_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/30_operation_100_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/31_op100_admin_access_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/32_hide_admins_from_boards_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/33_speed_heavy_screens_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/34_op100_timer_history_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/35_streak_protection_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/36_op100_fairer_rules_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/37_exam_integrity_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/38_public_reviews_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/39_wrapped_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/40_no_repeats_one_passage_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/41_paste_quiz_questions_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/42_class_only_quizzes_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/43_storage_tidy_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/44_op100_midnight_open_test.sql"
psql -q -v ON_ERROR_STOP=1 -d "$db" -f "$here/45_flashcards_boss_test.sql"
