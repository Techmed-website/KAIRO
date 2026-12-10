// Flashcards and Boss Battle at 360×740 against a mocked Supabase.
// Practice tab → Game modes (3 cards) → Flashcards home → a mistakes deck (flip, rate, saved in one call) →
// Boss Battle home (suggested boss from topic accuracy) → a fight (HP bar drops on each right answer) → boss defeated result.
// Usage: start `npx vite --port 5199` in apps/kairo, then `node e2e/bossflash.mjs [outdir]`.
import { createRequire } from 'node:module';
import { readFileSync, mkdirSync } from 'node:fs';
const require = createRequire(import.meta.url);
const { chromium } = require('playwright');
const BASE = process.env.BASE || 'http://localhost:5199';
const OUT = process.argv[2] || 'e2e/out';
const SCALE = Number(process.env.SCALE || 1);
mkdirSync(OUT, { recursive: true });
const fx = JSON.parse(readFileSync(new URL('./fixtures.json', import.meta.url)));
const plain = fx.questions.filter((q) => !q.passage_html);
const EXPL = '<p><b>Concept:</b> Read the whole sentence before choosing.</p><p><b>Steps:</b> 1. Find the subject. 2. Match the verb.</p><p><b>TECHMED TIP:</b> Cover the options and answer first, then look.</p>';
const QS = [...plain, ...plain.map((q) => ({ ...q, id: q.id.slice(0, -4) + 'ffff' }))].map((q, i) => ({ ...q, position: i + 1, explanation_html: q.explanation_html ?? EXPL }));
const KEY = Object.fromEntries(QS.map((q) => [q.id, q.correct_option]));
const UID = '00000000-0000-0000-0000-0000000000aa';
const user = { id: UID, aud: 'authenticated', role: 'authenticated', email: 'student@example.com', user_metadata: { full_name: 'Ada Obi' }, app_metadata: { provider: 'email' } };
const session = { access_token: 'test', token_type: 'bearer', expires_in: 3600, expires_at: Math.floor(Date.now() / 1000) + 3600, refresh_token: 'r', user };
const RULES = { lives: 3, free_skips: 2, start_clock_sec: 40, clock_step_sec: 3, min_clock_sec: 15, correct_per_level: 10, base_points: 10, fast_bonus_points: 10, xp_per_level: 5, xp_day_cap: 40, run_length: 180, batch_size: 60, boss_hp: 4 };
const ATT = 'c0000000-0000-0000-0000-0000000000b1';
const TOPIC = { id: 11, name: 'Concord' };
let run = null; const moves = []; let failures = 0; const saves = [];
const check = (ok, msg) => { console.log(`${ok ? 'ok  ' : 'FAIL'} ${msg}`); if (!ok) failures++; };
const state = (extra = {}) => ({ attempt_id: ATT, mode: 'boss', pos: run.pos, total: QS.length, correct: run.correct, wrong: run.wrong, timeouts: 0, skips: 0,
  skips_left: 2, lives: 3, lives_left: 3 - run.wrong, points: run.points, level: 1, clock_sec: 40, next_level_at: 10, streak: run.correct, best_streak: run.correct,
  fast: run.correct, avg_correct_ms: run.correct ? 4200 : null, elapsed_ms: run.ended ? null : 0, ended: run.ended, end_reason: run.ended ? run.reason : null,
  counts: false, challenge_of: null, subjects: ['ENG'], boss_hp: RULES.boss_hp, boss_hp_left: RULES.boss_hp - run.correct, boss_topic: TOPIC.id, boss_name: TOPIC.name, ...extra });
const card = (q, i) => ({ id: q.id, subject: q.subject, topic_id: TOPIC.id, topic: TOPIC.name, year: q.year, source: null, stem_html: q.stem_html, options: q.options,
  media_url: null, correct_option: q.correct_option, explanation_html: q.explanation_html, box: i === 0 ? 2 : null, my_pick: ['A', 'B', 'C', 'D'].find((k) => k !== q.correct_option) });

const browser = await chromium.launch();
const ctx = await browser.newContext({ viewport: { width: 360, height: 740 }, deviceScaleFactor: SCALE, hasTouch: true, isMobile: true });
await ctx.addInitScript(([s]) => { localStorage.setItem('sb-unbgborbhxzsotaieiun-auth-token', JSON.stringify(s)); localStorage.setItem('kairo-ref-banner', 'dismissed'); }, [session]);
await ctx.route('https://kxoz58eb.apicdn.sanity.io/**', (route) => route.fulfill({ contentType: 'application/json', body: '{"result":null}' }));
await ctx.route('https://unbgborbhxzsotaieiun.supabase.co/**', async (route) => {
  const req = route.request(), p = new URL(req.url()).pathname;
  const json = (b, status = 200) => route.fulfill({ status, contentType: 'application/json', body: JSON.stringify(b) });
  const body = () => req.postDataJSON() ?? {};
  if (p.startsWith('/auth/v1/user')) return json(user);
  if (p.endsWith('/rpc/ensure_profile')) return json({ id: UID, full_name: 'Ada Obi', email: user.email, phone: null, exam_year: 2027, subjects: [1, 2, 3, 4], track: 'engineering' });
  if (p.endsWith('/subjects')) return json([{ id: 1, code: 'ENG' }, { id: 2, code: 'MTH' }, { id: 3, code: 'PHY' }, { id: 4, code: 'CHM' }, { id: 5, code: 'BIO' }]);
  if (p.endsWith('/rpc/catalog')) return json({ subjects: [
    { code: 'ENG', name: 'English', count: 900, years: null, topics: [{ id: 11, name: 'Concord', count: 120 }, { id: 12, name: 'Lexis and structure', count: 300 }, { id: 13, name: 'Oral forms', count: 15 }] },
    { code: 'MTH', name: 'Mathematics', count: 800, years: null, topics: [{ id: 21, name: 'Logarithms', count: 80 }, { id: 22, name: 'Probability', count: 60 }] }] });
  if (p.endsWith('/topic_stats')) return json([{ topic_id: 11, attempted: 14, correct: 5, last_attempt_at: null }, { topic_id: 21, attempted: 9, correct: 5, last_attempt_at: null }, { topic_id: 12, attempted: 30, correct: 27, last_attempt_at: null }]);
  if (p.endsWith('/rpc/rf_home')) return json({ rules: RULES, best_all: 412, best_week: 300, best_level: 4, runs: 6, best_paper: null, best_paper_correct: null, last_subjects: null, unfinished: null,
    board: { participants: 23, rows: [], me: null }, bosses_beaten: 1, bosses: [{ topic_id: 22, name: 'Probability', subject: 'MTH', beaten: true, fights: 2, best_hits: 4, last_at: new Date().toISOString() }], flash_due: 12 });
  if (p.endsWith('/rpc/flash_home')) return json({ due: 12, total: 40, known: 9, reviewed_today: 0, mistakes: 37 });
  if (p.endsWith('/rpc/flash_deck')) return json({ cards: QS.slice(0, 3).map(card) });
  if (p.endsWith('/rpc/flash_save')) { saves.push(body().p?.results ?? []); return json({ due: 9, total: 43, known: 10, reviewed_today: 3, mistakes: 35, saved: 3 }); }
  if (p.endsWith('/rpc/create_rapid_fire')) { run = null; moves.length = 0; check(body().p?.mode === 'boss' && body().p?.topic === TOPIC.id, 'fight starts a boss run on the chosen topic'); return json({ assessment_id: 'a0000000-0000-0000-0000-0000000000f2', question_count: 30, title: 'Boss Battle: Concord' }); }
  if (p.endsWith('/rpc/start_attempt')) return json({ attempt: { id: ATT, started_at: new Date().toISOString(), deadline_at: null, shuffle_seed: null }, resumed: false, server_now: new Date().toISOString() });
  if (p.endsWith('/rpc/get_paper')) return json({ assessment: { id: 'a0000000-0000-0000-0000-0000000000f2', type: 'rapid_fire', title: 'Boss Battle: Concord', time_limit_sec: null, answers_visibility: 'after_submit', ranked: false }, questions: QS.map(({ correct_option, explanation_html, ...q }) => q) });
  if (p.endsWith('/rpc/rf_questions')) return json([]);
  if (p.endsWith('/rpc/rf_begin')) { run ??= { pos: 0, correct: 0, wrong: 0, points: 0, ended: false }; return json(state()); }
  if (p.endsWith('/rpc/rf_move')) {
    await new Promise((res) => setTimeout(res, 150));
    const b = body(); const q = QS[run.pos];
    let o = 'w', pts = 0;
    if (b.p_choice === KEY[q.id]) { o = 'c'; run.correct++; pts = 20; run.points += pts; } else run.wrong++;
    moves.push({ q: q.id, o, ms: 4000, pts, sel: b.p_choice }); run.pos++;
    if (run.correct >= RULES.boss_hp) { run.ended = true; run.reason = 'defeated'; } else if (run.wrong >= 3) { run.ended = true; run.reason = 'lives'; }
    return json(state({ outcome: o, gained: pts }));
  }
  if (p.endsWith('/rpc/rf_result')) return json({ ...state(), moves: moves.map(({ sel, ...m }) => m), name: 'Ada O.', best_before: null, is_record: false, week: null, should_try: [], opponent: null, challengers: [] });
  if (p.endsWith('/rpc/get_review')) return json({ attempt: {}, items: moves.map((m) => { const q = QS.find((x) => x.id === m.q); return { ...q, question_id: q.id, selected: m.sel ?? null, is_correct: m.o === 'c' }; }) });
  if (p.endsWith('/rpc/integrity_settings')) return json({ focus_guard: true, max_leaves: 3 });
  if (p.endsWith('/attempts')) return json([], 200);
  return json(null);
});

const page = await ctx.newPage();
const errors = [];
page.on('pageerror', (e) => errors.push(e.message));
const shot = (n, full = false) => page.screenshot({ path: `${OUT}/${n}.png`, fullPage: full });

// 1. Practice tab: three game cards
await page.goto(`${BASE}/practice`);
await page.getByRole('link', { name: /Boss Battle/ }).waitFor();
check(await page.getByText('12 cards due today').waitFor({ timeout: 5000 }).then(() => true, () => false), 'Flashcards card shows cards due');
check(await page.getByText('Bosses beaten: 1').waitFor({ timeout: 5000 }).then(() => true, () => false), 'Boss card shows bosses beaten');
await page.getByRole('heading', { name: 'Game modes' }).scrollIntoViewIfNeeded();
await shot('bf-1-practice');

// 2. Flashcards home and a mistakes deck
await page.getByRole('link', { name: /Flashcards/ }).click();
await page.getByText(/My mistakes/).first().waitFor();
await shot('bf-2-flash-home');
await page.screenshot({ path: `${OUT}/bf-2b-flash-home-full.png`, fullPage: true });
await page.getByRole('link', { name: /My mistakes/ }).first().click();
await page.getByRole('button', { name: /I knew it|Show answer|Flip|Show options/ }).first().waitFor();
await shot('bf-3-card-front');
const flip = page.getByRole('button', { name: /Show answer|Flip/ }).first();
if (await flip.count()) await flip.click(); else await page.locator('.opt').first().click();
await page.getByRole('button', { name: 'I knew it' }).waitFor();
await shot('bf-4-card-back');
await page.screenshot({ path: `${OUT}/bf-4b-card-back-full.png`, fullPage: true });
await page.getByRole('button', { name: 'Not yet' }).click();
for (let i = 0; i < 3; i++) {
  const f = page.getByRole('button', { name: /Show answer|Flip/ }).first();
  await f.or(page.getByRole('button', { name: /Another 20/ })).first().waitFor();
  if (await page.getByRole('button', { name: /Another 20/ }).count()) break;
  await f.click();
  await page.getByRole('button', { name: 'I knew it' }).click();
}
await page.getByRole('button', { name: /Another 20/ }).waitFor({ timeout: 5000 }).then(() => check(true, 'deck ends with a summary'), () => check(false, 'deck ends with a summary'));
await page.waitForTimeout(300);
check(saves.length === 1 && saves[0].length === 3, `ratings saved in one call (${saves.map((s) => s.length).join(',')})`);
await shot('bf-5-flash-done');

// 3. Boss Battle home
await page.goto(`${BASE}/play/boss`);
await page.getByText('Concord').first().waitFor();
await shot('bf-6-boss-home');
await page.screenshot({ path: `${OUT}/bf-6b-boss-home-full.png`, fullPage: true });
check(await page.locator('.boss-card').filter({ hasText: 'Concord' }).count() === 1, 'weakest topic is suggested as a boss');
check(await page.getByText('Oral forms').count() === 0, 'topics with too few questions are not offered');

// 4. The fight
await page.locator('.boss-card').filter({ hasText: 'Concord' }).click();
await page.getByRole('meter').waitFor();
check(await page.getByText('4/4').isVisible(), 'boss starts at full HP');
await shot('bf-7-fight');
const tap = async (i, right) => {
  await page.waitForFunction((n) => document.querySelector('.rf-meta span')?.textContent === `Q${n}`, i + 1, { timeout: 8000 });
  const k = right ? KEY[QS[i].id] : ['A', 'B', 'C', 'D'].find((x) => x !== KEY[QS[i].id]);
  await page.locator('.opt').filter({ has: page.locator('.opt-k', { hasText: new RegExp(`^${k}$`) }) }).first().click();
};
await tap(0, true); await tap(1, false);
await page.waitForTimeout(500);
check(await page.getByText('3/4').isVisible(), 'a right answer takes 1 HP off the boss');
await shot('bf-8-fight-hit');
await tap(2, true); await tap(3, true); await tap(4, true);
await page.waitForURL(/\/rf\/.*\/result/, { timeout: 8000 });
await page.getByRole('heading', { name: 'Boss defeated!' }).waitFor();
check(await page.getByRole('link', { name: /Revise Concord with flashcards/ }).isVisible(), 'result links to flashcards for the topic');
check(await page.getByRole('button', { name: /Share/ }).count() === 0, 'no share card on boss results');
await shot('bf-9-result');
await page.screenshot({ path: `${OUT}/bf-9b-result-full.png`, fullPage: true });

check(errors.length === 0, `no page errors${errors.length ? ': ' + errors.join(' | ') : ''}`);
await browser.close();
console.log(failures ? `${failures} check(s) failed` : 'all Flashcards and Boss Battle checks passed');
process.exit(failures ? 1 : 0);
