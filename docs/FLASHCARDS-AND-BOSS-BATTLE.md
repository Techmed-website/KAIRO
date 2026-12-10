# Flashcards and Boss Battle

Both live under **Practice → Game modes**. Neither uses AI, and neither adds a new kind of question: they reuse the question bank and its TECHMED explanations.

## Flashcards (`/flashcards`, `/flashcards/go`)
- **Decks:** *Due today* (cards whose review date has come), *My mistakes* (questions the student got wrong and has not yet carded), and *By subject / topic*.
- **A card:** the question on the front. The options show by themselves when the question needs them ("Which of the following…", blanks, stress, odd one out…); otherwise the student answers in their head and can tap *Stuck? Show options*. The back shows the right answer, the student's last wrong pick, the Concept, the TECHMED TIP and the full steps.
- **Spacing (Leitner):** boxes 1–5, next review after 1, 3, 7, 16, 35 days. *I knew it* moves a card up a box; *Not yet* sends it back to box 1 and repeats it once in the same session.
- **Cost:** one table, `cbt.flash_cards` (one small row per student per card). A session is 2 calls: `flash_deck` to load 20 cards and `flash_save` to save the ratings (also saved every 10 cards and when leaving). Ratings that fail to send are kept on the phone and sent next time.
- **Fairness:** answers to live ranked papers (daily quiz, challenges, events, Operation 100) and to the student's unfinished practice never appear on cards (`cbt._flash_blocked`).
- **Not rewarded:** cards earn no XP and do not count for the streak, because a rating cannot be checked.

## Boss Battle (`/play/boss`, runs at `/rf/:id`)
- A topic is the boss. Each right answer is a hit; the boss has `rf_config.boss_hp` HP (10). The student has 3 lives, 2 free skips and the Rapid Fire clock.
- KAIRO suggests the 3 weakest topics (5+ answers, under 70%, the student's own subjects first). Any topic with 20+ questions can be fought.
- Built on the Rapid Fire engine: `create_rapid_fire({mode:'boss', topic})`, scored on the server by `rf_move`, the answer key never on the phone. Questions come from that one topic, unseen ones first.
- Boss runs count for streak, XP and topic stats like any practice, but **not** for the Rapid Fire board. No share card or challenge link yet.
- The result screen offers *Rematch*, *Revise this topic with flashcards*, and every mistake with its explanation.

## Founder dashboard
Features `flashcards` and `boss_battle` appear in the feature table (page views and attempts).

## Tests
- Database: `supabase/drafts/tests/45_flashcards_boss_test.sql`.
- Screens: `apps/kairo/e2e/bossflash.mjs` (start `npx vite --port 5199` in `apps/kairo` first).
