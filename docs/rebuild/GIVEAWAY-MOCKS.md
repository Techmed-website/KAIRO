# Giveaway mocks on KAIRO (replaces the QuizBoot giveaway)

Built 29 Nov 2026. Migration `supabase/migrations/20261129120000_cbt_giveaway_mocks.sql`, tests
`supabase/drafts/tests/27_giveaway_mocks_test.sql`, Edge Function `supabase/functions/kairo-admin`, app code
`apps/kairo/src/features/event/`, e2e `apps/kairo/e2e/event.mjs`.

## What students get
- `kairo.techmedng.com/event/<slug>`: cover, prize table, countdown, description, Start. Name + WhatsApp number, no account
  (a guest session is made on Start). **One attempt per WhatsApp number** (+234 / 234 / 0 forms are the same number).
- Their own random paper: `draw_count` questions per section from the pool, grouped by section. Keys never reach the phone
  before submitting. Timer = time limit, cut at the closing time. Leaving the page is logged.
- Result: score, position among all entries (guests included), provisional prize, the pass/neutral/fail message, Share my
  score card (WhatsApp status), leaderboard, optional "save to a free KAIRO account". Review with explanations; every
  explanation ends with a promo line (rotating, or fixed per question). Guests may review giveaways (not other quizzes).
- `/event/<slug>/leaderboard`: first names + masked numbers (`0803****567`), refreshes every 30 s.

## Rules enforced on the server
- Opens and closes by itself: `cbt.events_tick()` every minute (scheduled → live → closed), and the first student after
  the opening time opens it too. Starts after closing are refused.
- Marking only on the server, against the attempt's own paper. An event submit more than 60 s after the deadline is marked
  on the answers the server saved before time ran out (not rejected). Unsubmitted attempts are finished 2 min after time.
- Ranking: score, then shorter time, then earlier submission. Flagged entries are not ranked. Two different numbers from
  the same device are flagged automatically ("same device, different WhatsApp numbers"); staff clear or confirm flags.
- After the first student starts: time limit, attempts, phone rule, sections and questions are locked (Duplicate to change).
  Times, prizes, messages, promo lines and explanations stay editable. **Promo lines are applied when shown, so editing
  them once updates every explanation.**
- Event-only questions are stored unpublished (`source = 'techmed_event'`, status `reviewed`): never in normal practice.

## Running one
**In the app (staff):** `/editor/events` → New giveaway mock (title, opens, closes) → Settings (prizes, description,
instructions, promo lines, result messages, live-announcement link) → Questions (sections + draw counts; paste/upload CSV
or JSON, or add random explained bank questions) → Publish (blocked until every section has enough questions and every
question has an explanation) → Results (live stats, winners with full/masked numbers, Mark paid, flags, CSV of everyone).

**API (for Claude or tools):** `https://unbgborbhxzsotaieiun.supabase.co/functions/v1/kairo-admin`, header
`x-api-key: <KAIRO_ADMIN_API_KEY>` (Edge Function secret). Routes are listed at the top of `kairo-admin/index.ts`.
One call creates everything:
```json
POST /events/import
{ "event": { "title": "🎁 TECHMED GIVEAWAY MOCK | UTME 2027 | English • Chemistry • Physics", "slug": "giveaway-2026-12-06",
    "opens_at": "2026-12-06T08:00:00+01:00", "closes_at": "2026-12-06T19:00:00+01:00", "time_limit_sec": 1800, "attempts_allowed": 1,
    "description": "…prizes, times, DISCOUNT offer, share call…", "instructions_html": "Winners announced tonight at 7:30 PM: https://t.me/…",
    "prize_config": [{"place":1,"amount":2000,"type":"airtime"},{"place":2,"amount":1500,"type":"airtime"},{"place":3,"amount":1000,"type":"airtime"},{"place":4,"amount":1000,"type":"airtime"},{"place":5,"amount":500,"type":"airtime"}],
    "result_messages": {"pass":{"min_pct":70,"html":"🔥 Omo, you're sharp! …"},"neutral":{"min_pct":40,"html":"💪 Not bad at all! …"},"fail":{"html":"Don't feel bad. …"}},
    "promo_lines": ["🎓 Classes start Monday. 20% off till 7th Dec. WhatsApp \"DISCOUNT\" to 07044255045.", "🆓 Practise questions like this free every day on KAIRO: kairo.techmedng.com"],
    "links": {"orientation": "https://t.me/…"} },
  "sections": [
    { "name": "Use of English", "subject": "ENG", "draw_count": 14, "questions": [ {"stem":"…","options":["…","…","…","…"],"correct":"B","explanation":"…"} ] },
    { "name": "Chemistry", "subject": "CHM", "draw_count": 13, "questions": [ … ] },
    { "name": "Physics", "subject": "PHY", "draw_count": 13, "questions": [ {"question_id":"<bank uuid>"} ] } ],
  "publish": true }
```
Then `GET /events/:id/stats`, `GET /events/:id/winners?top=5`, `GET /events/:id/attempts.csv`, `POST /attempts/:id/paid`.

**SQL (Supabase connector / SQL editor, as postgres):** the same functions, e.g.
`select cbt.admin_event_save('{…}'::jsonb)`, `cbt.admin_event_sections(id, '[…]')`,
`cbt.admin_event_add_questions(id, 'Chemistry', '[…]')` (≤ 100 per call), `cbt.admin_event_publish(id)`,
`cbt.admin_event_winners(id)`, `cbt.admin_event_entries(id)`.

CSV import columns (KAIRO bank style): `section, subject, question, option_a … option_e, correct_answer, explanation, promo`.

## Not built yet (spec 3.7)
Referral bonus attempts, OneSignal/Resend "giveaway is live" blasts, lead-list view by weak section (the CSV already has
per-section scores), sync to the TECHMED dashboard.
