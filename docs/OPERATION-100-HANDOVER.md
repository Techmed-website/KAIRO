# Operation 100 (UTME 2027): build handover (3 Dec 2026)

Plan and founder decisions: doc "Operation 100 — UTME 2027 Launch Plan" https://claude.ai/artifact/QZDzir4TPkiWRudSfKQWNK

## Where things live
- KAIRO: this repo, app in `apps/kairo`. Live branch `ccr-03fba2de-mk3oq7` (never rebase). Branch → PR into it → merge = deploy. PR check: `kairo-app-check`.
- Website: `Techmed-website/techmed-website-`, Astro in `web/`. Merge to `main` = deploy. PR check: `web-build-check`.
- DB: Supabase `unbgborbhxzsotaieiun`, schema `cbt`. No DROP/DELETE/TRUNCATE (the MCP confirmation times out on the founder's phone).
- SQL tests: `supabase/drafts/tests/run.sh` (`pg_ctlcluster 16 main start`). Suite 30 = 68 checks, passing. npm is blocked in Claude sessions: typecheck/build through the PR checks.

## Built and live
- Migrations (applied): `20261203150000_cbt_operation_100.sql`, `20261203170000_cbt_op100_checkout.sql`, `20261203190000_cbt_op100_late_join_22.sql`.
- `cbt.op100_config`: dates, mocks, prices, limits, `late_join_hour = 22`, novel topic excluded.
- Tables: `op100_enrolments`, `op100_days`, `op100_excuses`, `op100_rule_acceptances`, `op100_topic_resources`, `op100_orders`.
- Daily sets = personal `cbt.assessments` (normal runner/review/topic_stats). `_op100_build_day`: 100 split evenly, next unseen in `topic_order`, mixed from Day 71, "Review" questions (wrong first) when a subject runs out, UTME-format timed mocks on mock dates.
- Trigger on `cbt.attempts` marks a day done when the whole set is submitted; `on_time` = same Lagos day; speed-runs (<10 s/question) flagged only.
- `op100_nightly` (cron 00:05 Lagos): caught-up set still a miss; 3rd miss in a week = removed; unfinished set at Sunday deadline = removed. Excuses: founder approves, max 3, 4th request withdraws; outage excuses don't count. `op100-build` cron 05:30.
- Student RPCs: `op100_info`, `op100_today`, `op100_accept_rules`, `op100_join_free`, `op100_day_report`, `op100_leaderboard`, `op100_request_excuse`, `op100_order_status`. Founder: `op100_admin_*`, `op100_spotlight`. JIT off on heavy functions (1.1 s → 34 ms).
- Payments: Edge Function `op100-pay` (website repo `supabase/functions/op100-pay`, deployed) prices on the server (member if active `cohort-*`, free for Ultimate), writes `cbt.op100_orders` + pending `public.orders` (`operation-100`), starts Paystack, returns to `/op100/return`. pay-verify/pay-webhook mark paid; trigger `op100_order_paid` enrols (failures kept for `op100_admin_retry_order`). No `public.products` row for `operation-100`: the grant RPC logs a harmless error.
- Screens (`apps/kairo/src/features/op100/`): `Op100.tsx` (/op100), `Report.tsx` (/op100/day/:day), `PayReturn.tsx` (/op100/return), `Admin.tsx` (/op100/admin), `HomeOp100Card.tsx`, `api.ts` (RPCs + rule text; rule ids must match `op100_accept_rules`).
- Website: `web/src/pages/operation-100.astro` (indexed landing page).

## The next chat's job (founder: UI unusable, logic needs review)
1. Redo the `/op100` UI/UX on a real phone. `.page` is a block layout (no flex/grid gap). PR #77 removed the sticky Join bar that covered the cards and fixed the giant Home-card arrow. Consider a stepped Join: subjects → rules → pay.
2. Review the logic: `op100_today` builds catch-up sets on every call (also from the Home card); leaderboard calls `_op100_streak` per row; edge cases (upgrade mid-day, re-entry, mock day for 1–2 subject students, excuse for a day not yet built).
3. Test one real payment end to end.
4. Later: WhatsApp community link on the welcome screen (founder supplies it), removal push/email.

## Founder decisions to keep
- Member ₦1,000/2,000/2,500/3,000 · public ₦1,500/3,000/4,500/5,000 (1–4 subjects) · Ultimate free.
- Upgrade ₦1,000 per subject (public ₦1,500), deliberately dearer than Diamond upfront. Re-entry ₦1,000 per subject.
- Diamond 4 / Gold 3 / Silver 2 / Bronze 1; each tier sees only its own leaderboard.
- Registration open until UTME day; joining at or after 10 pm starts the next day.
- Maths short of new questions is fine (Review fills the gap).

## Speed, offline and admin access (4 Dec 2026)
- **Why screens went blank:** sign-in waited for a token refresh over the network before showing anything; requests had no time limit; most screens (Operation 100 included) fetched everything fresh on every visit, and Operation 100 ran its two calls one after the other. Server timings were fine (op100_* 45–110 ms average).
- `lib/auth.tsx`: the saved session and profile are read from storage at once (no network), so a returning student sees the app immediately; the refresh runs in the background. 8 s safety cap on the first-visit spinner.
- `lib/supabase.ts`: every request has a 15 s limit (Edge Functions/payments 30 s); timeouts read as "offline".
- `lib/cache.ts`: `useCached` / `cachedFetch` / `readCache` / `writeCache`: last good answer shown at once, per account, refreshed in the background; 20 s overall deadline per screen load (supabase-js keeps retrying a refresh on a dead line). Cleared on sign-out. Used by Op100 (info, today, boards), the Home Op100 card, Home progress / daily quiz / bank count.
- Op100: "Save for offline" on today's set (not mocks) starts the attempt and stores the paper, diagrams and maths fonts on the phone; opening a saved set works with no data, and answers are sent automatically when back online. A set counts when the server receives it, so students are told to reconnect before 11:59 pm.
- Admin: migration `20261204150000_cbt_op100_admin_access.sql` (applied): `op100_join_free` lets `cbt.is_admin()` join, upgrade and re-enter free (price_type `admin`); `op100_info.admin`. App skips payment for admins, shows "Founder desk" on /op100, an admin desk on Home (`features/home/AdminDesk.tsx`), and hides referral prompts/review requests for staff. SQL suite 31 (9 checks) passes.
- Known: suite 30 fails at "the 05:30 job builds today's sets" on the current code, before and after this change (not investigated here).
