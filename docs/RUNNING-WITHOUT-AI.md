# Running TECHMED and KAIRO without an AI tool

Written 9 Dec 2026 at the end of the build. Everything below works from a phone or laptop with the normal dashboards.
No code, no AI. Keep this page bookmarked.

## 1. What runs by itself (you do nothing)

| What | When (Lagos) | Where it lives |
|---|---|---|
| Daily Builder Quiz built and published | 04:30, watchdog 05:00 | Supabase cron `techmed-daily-quiz-build` |
| Morning, midday, evening, late and last-call pushes | 06:00 – 22:45 | `kairo-push-*`, `techmed-push-*` |
| Operation 100: nightly rules, daily sets (open at midnight), reminders 8 pm / 10 pm / 10:50 pm | 00:00, 00:02, 20:00–22:50 | `op100-*`, `kairo-op100-*` |
| Streaks, weekly and monthly recaps, lifecycle and renewal emails | nightly / Mondays / 1st of month | `kairo-streak-nightly`, `kairo-recap-*`, `*-emails` |
| Payments → access (classes, Operation 100, e-books) | instantly | Paystack webhook → Edge Functions `pay-webhook`, `paystack-webhook` |
| Unfinished quizzes submitted when time runs out | every 10 min | `kairo-finish-expired-attempts` |
| New explanations for questions that lack them | 4 times a day | GitHub Actions "KAIRO explanations" (free Google Gemini key) |
| Website rebuild for new Sanity content | 05:50 | GitHub Actions `sanity-rebuild` (website repo) |
| Database backup | 03:17 | GitHub Actions "Nightly database backup" (after the one-time setup in section 4) |

Check that they ran: Supabase → Integrations → Cron → Jobs (green = succeeded). An occasional "job startup timeout"
is harmless; the next run catches up.

## 2. Weekly 10-minute check (Sunday evening)

1. **KAIRO founder screen** (`kairo.techmedng.com/founder`): users, active students, Operation 100 overview.
2. **Supabase → Reports / Usage**: database size. Free plan limit is **500 MB**. At 9 Dec it was 175 MB. A nightly
   clean-up (`kairo-storage-tidy`, see section 6) keeps growth to roughly 2–3 MB a day, enough to reach UTME on the free
   plan. Write the number down each Sunday. **If it passes 400 MB**, either shorten the keep-days in `cbt` →
   `founder_settings` (`page_views_keep_days`, `practice_list_keep_days`, minimum 7 and 14) or turn on Pro for that
   month only (section 6). At 500 MB the free plan stops new writes and KAIRO stops saving answers.
3. **GitHub → KAIRO → Actions**: the backup and explanation runs are green. A red explanation run now and then is fine.
4. **Operation 100 founder desk** (`/op100/admin`): approve or refuse excuse requests, look at flagged speed-runs.
5. **Paystack dashboard**: payments match enrolments. A paid order that did not enrol shows in the founder desk
   with a Retry button.

## 3. Everyday jobs, step by step

**Weekly or monthly quiz for class students**
1. `kairo.techmedng.com/editor/quizzes` → New quiz → choose **Weekly quiz** or **Monthly mock**.
2. In "Questions", open **Paste questions from tutors** → **Copy the format for tutors** → send it on WhatsApp.
3. Paste what each tutor sends back (one subject per paste). Fix any line KAIRO lists in red, then **Add**.
4. Rules: time limit, opening and closing time. **TECHMED paid class students only** is on by default for these
   types: everyone sees the quiz, only students with an active class plan can take it, and others get a button to
   the pricing page. Their access opens by itself once they pay.
5. **Publish now** or set an opening time to schedule it. Share the link it gives you.
6. Afterwards: the quiz page shows the leaderboard; Results → download CSV for prizes.

**Giveaway mock**: `/editor/events` (paste CSV or JSON there; same idea).

**Enrol or upgrade a student by hand** (cash, bank transfer): website admin → grant access, or for Operation 100
the founder desk → enrol by email.

**A student reports a wrong answer**: `/editor` → reports. Fix the key; past attempts keep the key they were
marked with.

**Change a date**
- UTME day, Operation 100 end date, mock days: Supabase → Table Editor → schema `cbt` → `op100_config` → edit the
  row → Save. (If JAMB moves the exam, change `utme_date` and `end_date`. The Home countdown follows.)
- Last day of the "TECHMED live classes" push (now 14 Mar 2027; set an earlier date to stop it sooner): `cbt` → `founder_settings` → `classes_push_until`.
- Exam-integrity strictness: `cbt` → `integrity_config`. Student reviews: `cbt` → `voice_settings`.
  Referrals on/off: `cbt` → `referral_settings`.

**Run the explanation writer now**: GitHub → KAIRO → Actions → "KAIRO explanations" → Run workflow →
action `run`, limit `100`, dry run unticked.

## 4. One-time setup still to do

1. **Backups** (free plan has none):
   Supabase → Connect → copy the **Session pooler** connection string and put your database password in it →
   GitHub → KAIRO → Settings → Secrets and variables → Actions → New repository secret → name `SUPABASE_DB_URL`.
   Then Actions → "Nightly database backup" → Run workflow once and check it is green.
   Each night's file stays 14 days under that run's **Artifacts**.
   *Restore* (only in an emergency, ideally with a developer): download the `.dump` file, then
   `pg_restore --clean --if-exists --no-owner -d "<connection string>" techmed-YYYY-MM-DD.dump`.
2. **Leaked-password protection**: Supabase → Authentication → Settings → turn on (if your plan offers it).

## 5. If something breaks

| You see | Do this |
|---|---|
| No daily quiz by 06:00 | Supabase → SQL editor → `select cbt.build_daily_quiz();` → Run. |
| Operation 100 set missing for everyone | SQL editor → `select cbt.op100_build_all(current_date);` |
| A whole day lost to an outage | Founder desk → declare outage for that day (nobody is penalised). |
| Paid but no access | Founder desk / website admin → retry the order or grant access by email. |
| KAIRO screens blank for everyone | Supabase status page and Cloudflare status page; if the database is "read-only", you hit the 500 MB limit → upgrade. |
| Pushes stopped | OneSignal dashboard → app "Kairo" → Delivery. Cron jobs `kairo-push-*` should be green. |
| Emails failing | `cbt.mail_log` in Table Editor shows the error; a "daily sending limit" error clears the next day. |

## 6. Costs and limits (Dec 2026)

| Service | Plan | Limit that matters | When to act |
|---|---|---|---|
| Supabase (database, logins, functions) | **Free** | 500 MB database, no backups (the GitHub nightly backup covers this) | Stay free. The nightly clean-up removes page-view tracking after 30 days, practice sessions never started after 7 days, and the saved question list of ordinary practice sessions finished 30+ days ago (scores, answers, stats, Operation 100, quizzes and mocks are kept; old sessions can still be reviewed). Only if the size passes ~400 MB anyway: Pro is $25 a month and can be turned on for just the busy months (e.g. Feb–Mar) and turned off after UTME. |
| Cloudflare (KAIRO and website hosting) | Free | static files unlimited | nothing |
| GitHub | Free | Actions minutes for private repos | backups and explanations use well under the free minutes |
| Google Gemini (explanations) | Free key | daily request cap | runs pause when the cap is hit and resume next run |
| OneSignal (push) | Free | — | nothing |
| Resend (email) | current plan | daily sending cap (hit once by the 9 Dec announcement to 600 people) | big announcements: send in two halves on two days |
| Paystack | per transaction | — | nothing |
| Domain techmedng.com | yearly | renewal date at your registrar | keep auto-renew on |

You do **not** need Claude or any AI subscription for anything on this page. You would need a developer (or AI
again) only to build new features or change how something works. Content, quizzes, dates, enrolments and
everyday operations are all yours.

## 7. Where the technical notes are

- `docs/OPERATION-100-HANDOVER.md` (this repo) and `docs/HANDOVER.md`: how everything is built, for a future developer.
- Database changes: `supabase/migrations/` (in date order). Tests: `supabase/drafts/tests/run.sh`.
