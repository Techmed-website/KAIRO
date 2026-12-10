# Rapid Fire: plain-English guide

Built 10 Dec 2026. A game mode that trains UTME pace without rewarding guessing.

## What the student sees

- **Where:** Practice tab, top: **Game modes, Rapid Fire**. Home is unchanged.
- **The run:** one question at a time, each with its own countdown.
  - Starts at **40 s a question** (UTME pace: 180 questions in 2 hours).
  - Every **10 right answers = level up**, and the clock drops **3 s** (never below 15 s).
  - **Points for a right answer = (10 + up to 10 for speed) × level.** A wrong answer scores nothing. An answer tapped in under 1.5 s scores nothing either (no spam-tapping).
  - **3 lives.** A wrong answer or running out of time costs one. **2 free skips** per run.
  - The run ends when the lives are gone, or after **180 questions** ("You went the full distance: a whole UTME paper").
  - Subjects: the student picks 1, 2, 3 or 4.
- **After the run:** score, new-record badge, level, accuracy, speed per right answer, compared with the 40 s UTME pace. Below that, **Learn from this run**:
  - wrong answers, out-of-time answers, and **"skips worth trying"** (skipped questions in topics where the student is usually 60%+ right);
  - each one opens the full explanation (concept, steps, why each option is wrong, TECHMED TIP);
  - a button to **practise the wrong answers again** with no clock.
- **Share:** a square picture for WhatsApp status, plus a **"beat my score" link** (`/rf/c/...`).
  - The friend gets **the same questions in the same order**, even as a guest with no account (one free run, the same rule as shared quizzes).
  - Afterwards both sides see "You vs Ada".
- **Board:** a weekly and all-time **Rapid Fire board**: each student's best run.

## How it fits the habit loop

- A finished run (5+ answers) **counts for the streak**, like any practice session.
- **XP:** the usual answer XP (same daily cap and 1.5 s rule as everywhere), plus **+5 XP for each level climbed** on the best run of the day, at most **+40 a day**. The further you go, the more you earn, and it can't be farmed.
- The daily Builder quiz and Operation 100 are untouched.

## Fairness (why the board can be trusted)

- The answer key is **never on the phone** during a run. Each answer goes to the server, which marks it and keeps score, lives, level and clock (table `cbt.rf_runs`).
- An answer that arrives after its clock ran out counts as out of time, even if it was right.
- The focus guard applies. Leaving the screen 3 times ends the run, and that run stays off the board.
- Off the board: challenge runs (they are head-to-head), guests, runs ended by leaving the screen, and runs where the phone's timing disagrees badly with the server's clock.
- A modified app cannot rewrite answers through the normal submit: for Rapid Fire, a submit can only end the run.

## Changing the rules (no code)

Supabase → Table editor → schema `cbt` → table **`rf_config`** (one row). Edit a number and the next run uses it:

| Column | Now | Meaning |
|---|---|---|
| lives | 3 | misses allowed |
| free_skips | 2 | skips that cost nothing |
| start_clock_sec | 40 | level 1 clock |
| clock_step_sec | 3 | how much faster each level |
| min_clock_sec | 15 | the clock never goes below this |
| correct_per_level | 10 | right answers per level |
| base_points / fast_bonus_points | 10 / 10 | points per right answer, and the speed bonus |
| xp_per_level / xp_day_cap | 5 / 40 | bonus XP |
| run_length | 180 | questions in a run |

(The rules text on the Rapid Fire screen reads these numbers too. The challenge page's short rules line is plain text in `Challenge.tsx`.)

## Files (for tweaking with Gemini)

- `apps/kairo/src/features/rapidfire/`
  - `RapidFireHome.tsx`: intro, record, subject picker, board
  - `RapidFirePlay.tsx`: the run
  - `RapidFireResult.tsx`: result and Learn from this run
  - `Challenge.tsx`: the "beat my score" page
  - `share.ts`: the WhatsApp picture and message
  - `GameModes.tsx`: the card on the Practice tab
  - `api.ts`: server calls
  - `rapidfire.css`: looks
- Database: `supabase/migrations/20261210115900_cbt_rapid_fire_type.sql`, `20261210120000_cbt_rapid_fire.sql`, `20261210121000_cbt_rapid_fire_submit_guard.sql` (already applied to MAIN).
- Test: `apps/kairo/e2e/rapidfire.mjs` (phone-size run against a fake server).
- Founder dashboard: Rapid Fire shows as its own feature ("Rapid Fire").

---

## Launch copy

### WhatsApp (groups and broadcast)

> ⚡ *NEW ON KAIRO: RAPID FIRE*
>
> Builders, let's talk about pace.
>
> In UTME you get about *40 seconds a question*. Our data says most of you are not slow on single questions. The real problem is keeping your pace for a full paper.
>
> So we built a game for it. 🔥
>
> ✅ One question at a time, against the clock
> ✅ Every 10 right answers, you level up and the clock gets faster
> ✅ Right *and* fast scores big. Wrong scores *nothing*, so guessing won't help you here
> ✅ 3 lives, 2 free skips. Learn when to skip
> ✅ After every run, *every mistake comes with the full explanation*: the concept, the steps, and why each wrong option is wrong
>
> Then send your score to your friends. They get *the same questions*. Same clock. No excuses. 😄
>
> Weekly Rapid Fire board is live. How far can you go?
>
> 👉 kairo.techmedng.com → Practice → Rapid Fire
>
> Free. Like everything on KAIRO.
> _Think Smart. Perform Elite._

### WhatsApp status (short)

> ⚡ RAPID FIRE is live on KAIRO.
> 40 seconds a question. Faster every level. Wrong answers score nothing.
> Beat my score 👇
> kairo.techmedng.com

### Facebook

> ⚡ Introducing RAPID FIRE on KAIRO, free.
>
> UTME gives you about 40 seconds per question, 180 questions in 2 hours. Many students don't fail because the questions are too hard. They fail because they lose their pace halfway through the paper.
>
> Rapid Fire trains that pace:
> • One question at a time, against the clock
> • Level up every 10 right answers, and the clock gets faster
> • Speed only counts when you're right. Wrong answers score zero, so guessing gets you nowhere
> • 3 lives and 2 free skips, so you learn when to move on
> • After every run, each mistake comes with a full, step-by-step explanation
>
> "Free" doesn't mean "anyhow". Every question in KAIRO has been checked, and every answer shows its working. You don't have to trust us. Read the explanation and see for yourself.
>
> Challenge a friend: they get the exact same questions, on the same clock. Then check the weekly Rapid Fire board.
>
> 👉 kairo.techmedng.com (Practice → Rapid Fire)
>
> #UTME2027 #JAMB2027 #TECHMED #KAIRO

**Timing tip:** your busiest hours are 7 to 10 AM. Post the WhatsApp message around 7:30 AM, after the daily Builder quiz goes live, and the status at 9 PM (your second peak).
