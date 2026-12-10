// Rapid Fire end to end at 360×740 against a mocked Supabase that plays by the same rules as cbt.rf_move.
// Practice tab → Game modes → Rapid Fire → Endless run (answers move on instantly, more questions load mid-run, lives end it)
// → result with explanations → Full paper mode (no lives) → challenge link as a guest. The mock server answers slowly (DELAY ms)
// to prove the game never waits for the network.
// Usage: start `npx vite --port 5199` in apps/kairo, then `node e2e/rapidfire.mjs [outdir]`.
import { createRequire } from 'node:module';
import { readFileSync, mkdirSync } from 'node:fs';
const require = createRequire(import.meta.url);
const { chromium } = require('playwright');
const BASE = process.env.BASE || 'http://localhost:5199';
const OUT = process.argv[2] || 'e2e/out';
const SCALE = Number(process.env.SCALE || 1);
mkdirSync(OUT, { recursive: true });
const fx = JSON.parse(readFileSync(new URL('./fixtures.json', import.meta.url)));
// Rapid Fire uses no comprehension passages; repeat the 5 plain questions to make a longer run.
const plain = fx.questions.filter((q) => !q.passage_html);
const QS = [...plain, ...plain.map((q) => ({ ...q, id: q.id.slice(0, -4) + 'ffff' }))].map((q, i) => ({ ...q, position: i + 1 }));
const KEY = Object.fromEntries(QS.map((q) => [q.id, q.correct_option]));
const UID = '00000000-0000-0000-0000-0000000000aa';
const user = { id: UID, aud: 'authenticated', role: 'authenticated', email: 'student@example.com', user_metadata: { full_name: 'Ada Obi' }, app_metadata: { provider: 'email' } };
const session = { access_token: 'test', token_type: 'bearer', expires_in: 3600, expires_at: Math.floor(Date.now() / 1000) + 3600, refresh_token: 'r', user };
const RULES = { lives: 3, free_skips: 2, start_clock_sec: 40, clock_step_sec: 3, min_clock_sec: 15, correct_per_level: 2, base_points: 10, fast_bonus_points: 10, xp_per_level: 5, xp_day_cap: 40, run_length: 180, batch_size: 60 };
const DELAY = Number(process.env.DELAY || 350);
const FIRST = 6; // questions sent at the start; the rest arrive through rf_questions mid-run
const ATT = 'c0000000-0000-0000-0000-0000000000a1';
let run = null; let mode = 'endless'; const moves = []; let failures = 0;
const check = (ok, msg) => { console.log(`${ok ? 'ok  ' : 'FAIL'} ${msg}`); if (!ok) failures++; };

function state(extra = {}) {
  const r = run;
  return { attempt_id: r.id, mode, pos: r.pos, total: QS.length, correct: r.correct, wrong: r.wrong, timeouts: r.timeouts, skips: r.skips,
    skips_left: RULES.free_skips - r.skips, lives: mode === 'paper' ? null : 3, lives_left: mode === 'paper' ? null : 3 - r.wrong - r.timeouts, points: r.points, level: r.level,
    clock_sec: Math.max(15, 40 - 3 * (r.level - 1)), next_level_at: r.level * RULES.correct_per_level, streak: r.streak, best_streak: r.best,
    fast: r.correct, avg_correct_ms: r.correct ? 4200 : null, elapsed_ms: r.ended ? null : 0, ended: r.ended, end_reason: r.ended ? r.reason : null,
    counts: true, challenge_of: null, subjects: ['ENG', 'MTH', 'PHY', 'CHM'], ...extra };
}

const browser = await chromium.launch();
const ctx = await browser.newContext({ viewport: { width: 360, height: 740 }, deviceScaleFactor: SCALE, hasTouch: true, isMobile: true });
await ctx.addInitScript(([s]) => { if (!location.pathname.startsWith('/rf/c/')) localStorage.setItem('sb-unbgborbhxzsotaieiun-auth-token', JSON.stringify(s)); localStorage.setItem('kairo-ref-banner', 'dismissed'); }, [session]);
await ctx.route('https://kxoz58eb.apicdn.sanity.io/**', (route) => route.fulfill({ contentType: 'application/json', body: '{"result":null}' }));
await ctx.route('https://unbgborbhxzsotaieiun.supabase.co/**', async (route) => {
  const req = route.request(), p = new URL(req.url()).pathname;
  const json = (b, status = 200) => route.fulfill({ status, contentType: 'application/json', body: JSON.stringify(b) });
  const body = () => req.postDataJSON() ?? {};
  if (p.startsWith('/auth/v1/user')) return json(user);
  if (p.startsWith('/auth/v1/signup')) return json({ ...session, user: { ...user, id: 'guest', is_anonymous: true } });
  if (p.endsWith('/rpc/ensure_profile')) return json({ id: UID, full_name: 'Ada Obi', email: user.email, phone: null, exam_year: 2027, subjects: [1, 2, 3, 4], track: 'engineering' });
  if (p.endsWith('/subjects')) return json([{ id: 1, code: 'ENG' }, { id: 2, code: 'MTH' }, { id: 3, code: 'PHY' }, { id: 4, code: 'CHM' }, { id: 5, code: 'BIO' }]);
  if (p.endsWith('/rpc/catalog')) return json({ subjects: [] });
  if (p.endsWith('/rpc/rf_home')) return json({ rules: { ...RULES, correct_per_level: 10 }, // real rule on the page; the mock levels up every 2 to keep the test short
    best_all: 412, best_week: 300, best_level: 4, runs: 6, best_paper: null, best_paper_correct: null, last_subjects: null, unfinished: null,
    board: { participants: 23, rows: [], me: { rank: 5, points: 300, level: 3 } } });
  if (p.endsWith('/rpc/rf_board')) return json({ participants: 23, rows: [
    { rank: 1, name: 'Tijani A.', points: 1840, level: 7, correct: 61, is_me: false }, { rank: 2, name: 'Moyinoluwa I.', points: 1512, level: 6, correct: 55, is_me: false },
    { rank: 3, name: 'Chinedu O.', points: 990, level: 5, correct: 41, is_me: false }, { rank: 4, name: 'Esther O.', points: 640, level: 4, correct: 30, is_me: false },
    { rank: 5, name: 'Ada O.', points: 300, level: 3, correct: 22, is_me: true }], me: { rank: 5, points: 300, level: 3 } });
  if (p.endsWith('/rpc/create_rapid_fire')) { mode = body().p?.mode ?? 'endless'; run = null; moves.length = 0; }
  if (p.endsWith('/rpc/create_rapid_fire')) return json({ assessment_id: 'a0000000-0000-0000-0000-0000000000f1', question_count: QS.length, title: 'Rapid Fire' });
  if (p.endsWith('/rpc/start_attempt')) return json({ attempt: { id: ATT, started_at: new Date().toISOString(), deadline_at: null, shuffle_seed: null }, resumed: false, server_now: new Date().toISOString() });
  if (p.endsWith('/rpc/get_paper')) return json({ assessment: { id: 'a0000000-0000-0000-0000-0000000000f1', type: 'rapid_fire', title: 'Rapid Fire', time_limit_sec: null, answers_visibility: 'after_submit', ranked: false }, questions: QS.slice(0, FIRST).map(({ correct_option, explanation_html, ...q }) => q) });
  if (p.endsWith('/rpc/rf_questions')) return json(QS.filter((q) => q.position > body().p_after).map(({ correct_option, explanation_html, ...q }) => q));
  if (p.endsWith('/rpc/rf_begin')) { run ??= { id: ATT, pos: 0, correct: 0, wrong: 0, timeouts: 0, skips: 0, points: 0, level: 1, streak: 0, best: 0, ended: false }; return json(state()); }
  if (p.endsWith('/rpc/rf_move')) {
    await new Promise((res) => setTimeout(res, DELAY));
    const b = body(); const q = QS[run.pos];
    if (b.p_question !== q.id) return json(state({ outcome: null, resync: true }));
    let o; let pts = 0; const lvl = run.level;
    if (b.p_skip && run.skips < 2) { o = 's'; run.skips++; }
    else if (!b.p_choice) { o = 't'; run.timeouts++; run.streak = 0; }
    else if (b.p_choice === KEY[q.id]) { o = 'c'; run.correct++; pts = 19 * run.level; run.points += pts; run.streak++; run.best = Math.max(run.best, run.streak); run.level = 1 + Math.floor(run.correct / 2); }
    else { o = 'w'; run.wrong++; run.streak = 0; }
    moves.push({ q: q.id, o, ms: Math.min(b.p_time_ms, 40000), pts, sel: b.p_choice });
    run.pos++;
    if (mode === 'endless' && run.wrong + run.timeouts >= 3) { run.ended = true; run.reason = 'lives'; } else if (run.pos >= QS.length) { run.ended = true; run.reason = 'finished'; }
    return json(state({ outcome: o, gained: pts, level_up: run.level > lvl }));
  }
  if (p.endsWith('/rpc/rf_quit')) { run.ended = true; run.reason = body().p_reason; return json(state()); }
  if (p.endsWith('/rpc/rf_result')) return json({ ...state(), moves: moves.map(({ sel, ...m }) => m), name: 'Ada O.', best_before: 412, is_record: run.points > 412,
    week: { rank: 5, participants: 23, best: 300 }, should_try: moves.filter((m) => m.o === 's').slice(0, 1).map((m) => m.q), opponent: null,
    challengers: [{ name: 'Kemi A.', points: 120, beat: false }] });
  if (p.endsWith('/rpc/get_review')) return json({ attempt: {}, items: moves.map((m) => { const q = QS.find((x) => x.id === m.q); return { ...q, question_id: q.id, selected: m.sel ?? null, is_correct: m.o === 'c' }; }) });
  if (p.endsWith('/rpc/rf_challenge_card')) return json({ attempt_id: ATT, name: 'Ada', points: 266, level: 2, correct: 12, pos: 16, best_streak: 12, subjects: ['ENG', 'MTH'], ended: true, avg_correct_ms: 5000, players: 3 });
  if (p.endsWith('/rpc/integrity_settings')) return json({ focus_guard: true, max_leaves: 3 });
  if (p.endsWith('/attempts')) return json([], 200);
  return json(null);
});

const page = await ctx.newPage();
const errors = [];
page.on('pageerror', (e) => errors.push(e.message));
const shot = (n) => page.screenshot({ path: `${OUT}/${n}.png`, fullPage: false });

// 1. Practice tab: the Game modes card
await page.goto(`${BASE}/practice`);
await page.getByRole('link', { name: /Rapid Fire/ }).waitFor();
check(await page.getByRole('heading', { name: 'Game modes' }).isVisible(), 'Practice tab shows Game modes');
await shot('rf-1-practice');

// 2. Rapid Fire home
await page.getByRole('link', { name: /Rapid Fire/ }).click();
await page.getByRole('heading', { name: 'Rapid Fire', exact: true }).waitFor();
check(await page.getByText('412').first().isVisible(), 'home shows the personal record');
await shot('rf-2-home');
await page.getByRole('button', { name: 'Start Endless run' }).scrollIntoViewIfNeeded();
await page.screenshot({ path: `${OUT}/rf-2b-home-board.png`, fullPage: true });

// 3. The run: right, right (level up), skip, wrong, right ×4 (past the first 6: more load mid-run), wrong, wrong → out of lives
await page.getByRole('button', { name: 'Start Endless run' }).click();
await page.getByRole('timer').waitFor();
await shot('rf-3-play');
let qi = 0; // question number on screen (0-based); the phone runs ahead of the server
const answer = async (right) => {
  // On a very slow network the game pauses ("Catching up…") once 3 answers are waiting; tap only when it is live again.
  await page.waitForFunction((n) => document.querySelector('.rf-meta span')?.textContent === `Q${n}` && !document.body.textContent.includes('Catching up'), qi + 1, { timeout: 10000 });
  const q = QS[qi]; const k = right ? KEY[q.id] : ['A', 'B', 'C', 'D'].find((x) => x !== KEY[q.id]);
  await page.locator('.opt').filter({ has: page.locator('.opt-k', { hasText: new RegExp(`^${k}$`) }) }).first().click();
  qi++;
};
await answer(true);
const t0 = Date.now();
await page.waitForFunction(() => document.querySelector('.rf-meta span')?.textContent === 'Q2', null, { timeout: 2000 });
const waited = Date.now() - t0;
check(waited < DELAY && run.pos === 0, `next question shows before the server replies (${waited} ms, server takes ${DELAY} ms)`);
await page.waitForTimeout(DELAY + 200);
check(run.correct === 1, 'a right answer is marked right by the server');
await answer(true);
await page.getByText(/Level 2!/).waitFor({ timeout: 3000 }).then(() => check(true, 'level-up banner shows'), () => check(false, 'level-up banner shows'));
await shot('rf-4-levelup');
await page.getByRole('button', { name: /Skip \(2 free\)/ }).click(); qi++;
await page.getByRole('button', { name: /Skip \(1 free\)/ }).waitFor();
await page.waitForTimeout(DELAY + 200);
check(run.skips === 1, 'skip is free and counted');
await answer(false);
await page.waitForTimeout(DELAY + 300);
check(await page.locator('.rf-lives .on').count() === 2, 'a wrong answer costs a life');
await shot('rf-5-lifelost');
for (let i = 0; i < 4; i++) await answer(true);
check(qi === 8 && run.pos <= 8, `questions past the first ${FIRST} loaded mid-run (now on Q${qi + 1})`);
await answer(false);
await answer(false);
await page.waitForURL(/\/rf\/.*\/result/, { timeout: 8000 });
check(true, 'out of lives ends the run and opens the result');

// 4. Result
await page.getByText('Learn from this run').waitFor();
await shot('rf-6-result');
check(await page.getByText(/Out of lives at question 10/).isVisible(), 'result says why the run ended');
check(await page.getByRole('heading', { name: /Wrong/ }).isVisible(), 'wrong answers listed for learning');
check(await page.getByRole('heading', { name: /Skips worth trying/ }).isVisible(), 'skips worth trying listed');
await page.locator('.rf-item-h').first().click();
await page.locator('.tutor').first().waitFor();
check(true, 'tapping a mistake opens its full explanation');
await page.locator('.rf-item.open').scrollIntoViewIfNeeded();
await shot('rf-7-explanation');
await page.screenshot({ path: `${OUT}/rf-6b-result-full.png`, fullPage: true });

// 5. Full paper mode: no hearts, a question counter instead, and it keeps going after mistakes
await page.goto(`${BASE}/play/rapid-fire`);
await page.getByRole('button', { name: /Full paper/ }).click();
await page.getByRole('button', { name: 'Start 180-question paper' }).click();
await page.getByRole('timer').waitFor();
check(await page.locator('.rf-lives').count() === 0 && await page.getByText(`1/${QS.length}`).isVisible(), 'Full paper shows a counter, no lives');
qi = 0;
for (let i = 0; i < 4; i++) await answer(false);
await page.waitForTimeout(DELAY * 4 + 400);
check(!run.ended && run.wrong === 4, 'Full paper keeps going after 4 wrong answers');
await shot('rf-9-paper');

// 6. Challenge link as a guest (fresh browser, signed out)
const g = await browser.newContext({ viewport: { width: 360, height: 740 }, deviceScaleFactor: SCALE, hasTouch: true, isMobile: true });
const gp = await g.newPage();
await g.route('https://unbgborbhxzsotaieiun.supabase.co/**', async (route) => {
  const p = new URL(route.request().url()).pathname;
  if (p.endsWith('/rpc/rf_challenge_card')) return route.fulfill({ contentType: 'application/json', body: JSON.stringify({ attempt_id: ATT, name: 'Ada', points: 266, level: 2, correct: 12, pos: 16, best_streak: 12, subjects: ['ENG', 'MTH'], ended: true, avg_correct_ms: 5000, players: 3 }) });
  return route.fulfill({ contentType: 'application/json', body: 'null' });
});
await gp.goto(`${BASE}/rf/c/${ATT}`);
await gp.getByRole('heading', { name: /Ada scored 266/ }).waitFor();
check(await gp.getByRole('button', { name: /Take Ada's challenge/ }).isVisible(), 'guest sees the challenge with a start button');
await gp.screenshot({ path: `${OUT}/rf-8-challenge.png` });

check(errors.length === 0, `no page errors${errors.length ? ': ' + errors.join(' | ') : ''}`);
await browser.close();
console.log(failures ? `${failures} check(s) failed` : 'all Rapid Fire checks passed');
process.exit(failures ? 1 : 0);
