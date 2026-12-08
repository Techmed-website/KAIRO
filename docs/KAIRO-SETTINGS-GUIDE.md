# KAIRO settings guide (no coding needed)

Written 8 Dec 2026 for Wisdom (founder). Everything below can be changed by you, by hand, in a few minutes.
If you use an AI helper (Gemini, ChatGPT, a free Claude chat), paste the relevant section to it together with
what you want to change.

## How to change a setting in the database

1. Go to supabase.com → your project **MAIN** → **Table Editor**.
2. At the top left, switch the schema from `public` to **`cbt`**.
3. Open the table named below, double-click the cell, type the new value, press Enter, then **Save**.

The change works at once. No deploy, no code.

---

## 1. KAIRO Wrapped and the UTME Season Recap — table `recap_seasons`

One row per story. Two rows exist:

| key | What it is | Builds (automatic) | Students see it |
|---|---|---|---|
| `wrapped-2026` | KAIRO Wrapped 2026 | 22 Dec, 00:15 | 22 Dec 06:00 → 4 Jan 23:59 |
| `season-2027` | UTME 2027 Season Recap | 10 Mar, 00:15 | 10 Mar 06:00 → 31 Mar 23:59 |

Columns you can change:

- `title`: the name students see.
- `period_start`, `period_end`: which days of practice count (format `2026-12-21`).
- `build_at`: when KAIRO works out everyone's story. Leave it after `period_end` and before `live_from`.
- `live_from`, `live_until`: when students can open it. Format: `2026-12-22 06:00:00+01` (the `+01` means Lagos time).
- `full_threshold`: questions needed for the full 10-slide story (fewer gets the short "first chapter" story).
- `public_share`: `false` turns off the public share pages.
- `enabled`: `false` hides that story completely.
- `built_at`: filled in by KAIRO when the build finishes. **To rebuild everyone's story**, clear this cell (set it
  to NULL) and set `build_at` to a time in the past: within 15 minutes KAIRO builds again.

You can preview your own story any time before launch: open KAIRO as the founder, Home shows "Founder preview",
or go to **kairo.techmedng.com/wrapped**. Your platform recap is at **Founder → Wrapped & Recap**.

On launch morning the 6 AM push to every student announces the story automatically.

**Next year:** add a new row (copy `wrapped-2026`, change the key to `wrapped-2027` and the dates).

### Changing the words students read

All Wrapped wording is in one file: `apps/kairo/src/features/wrapped/copy.tsx` in the KAIRO repository
(GitHub → Techmed-website/KAIRO → branch `ccr-03fba2de-mk3oq7`). Edit the text between the quotes and leave the
`${...}` parts unchanged. Saving the file on that branch on GitHub deploys it automatically in a few minutes.

The 8 student types (The Builder, The Grinder, The Sharpshooter, The Marathoner, The Comeback Kid, The Explorer,
The Recruiter, The Rising Star) are at the top of that file.

---

## 2. Operation 100 rules — table `op100_config`

| Column | Now | Meaning |
|---|---|---|
| `min_answered_pct` | 70 | A submitted set counts when at least this % of it was answered (blanks score as wrong). |
| `timeout_min_pct` | 50 | If the 60-minute clock runs out, the set counts when at least this % was answered. |
| `caught_up_counts_as_miss` | false | `true` = a set caught up later in the week still counts as a miss (the old, strict rule). |
| `soft_until` | 2026-12-20 | Until this date, breaking a rule gives everyone a **warning** instead of removal. |
| `new_member_grace_days` | 7 | Each student's first N days in the race: warnings instead of removal. |
| `join_week_rolls_over` | true | Students who join mid-week get until the next Sunday for that week's sets. |
| `late_join_hour` | 18 | Joining from this hour (Lagos) starts the race the next day. |
| `week_miss_limit` | 2 | More open misses than this in one week breaks the rule. |
| `speed_flag_sec` | 10 | Sets averaging under this many seconds a question are flagged for review. |

The rules text students read is in `apps/kairo/src/features/op100/api.ts` (the `RULES` list) and on the website in
`web/src/pages/operation-100.astro`. If you change a number above, change the matching sentence there too.

---

## 3. Exam integrity ("lose focus") — table `integrity_config`

| Column | Now | Meaning |
|---|---|---|
| `focus_guard` | true | `false` turns the leave-the-screen guard off everywhere. |
| `max_leaves` | 3 | Leaving the exam screen this many times submits the paper. |
| `min_answer_ms` | 1500 | Answers faster than this (milliseconds) earn no KAIRO points. |
| `mock_min_sec_per_answer` | 5 | A CBT mock earns its bonus only if it took at least this many seconds per answer. |

Guarded papers: CBT mocks, the daily Builder quiz, challenges, Operation 100 sets and anything ranked.
Who left the screen is recorded in table `attempt_focus` (`leaves`, `auto_submitted`).
An Operation 100 set submitted for leaving the screen is flagged for your review.

---

## 4. Reviews and ratings — table `voice_settings`

| Column | Now | Meaning |
|---|---|---|
| `auto_publish` | true | Reviews go live at once. `false` = every review waits for you again. |
| `great_quiz_pct` | 80 | A Builder quiz or challenge at this score or above asks the student for stars / a review. |

Reviews with a link, or a phone number or email that KAIRO removed, still wait for you.
To hide a review: **Founder → Student Voice**.

---

## Where things live (for any developer or AI helper)

- App: GitHub `Techmed-website/KAIRO`, folder `apps/kairo`, live branch **`ccr-03fba2de-mk3oq7`** (never `main`).
  A push to that branch deploys kairo.techmedng.com.
- Database: Supabase project `unbgborbhxzsotaieiun`, schema `cbt`. Changes go in `supabase/migrations`, with a test
  in `supabase/drafts/tests` (run `supabase/drafts/tests/run.sh`).
- Website: GitHub `Techmed-website/techmed-website-`, branch `main`.
- The 8 Dec 2026 work: migrations `20261208100000` to `20261208140000`.
