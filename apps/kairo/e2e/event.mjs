// Giveaway mock end to end at 360×740 against a mocked Supabase, as a guest with no account:
// landing → WhatsApp validation → start (anonymous session + event_start) → CBT (tab switch logged) → submit → result
// (rank, message, share) → review with promo lines → public leaderboard. Then the editor screens as staff.
// Usage: start `npx vite --port 5199` in apps/kairo, then `node e2e/event.mjs [outdir]`.
import { createRequire } from 'node:module';
import { readFileSync, mkdirSync } from 'node:fs';
const require = createRequire(import.meta.url);
const { chromium } = require('playwright');
const BASE = process.env.BASE || 'http://localhost:5199';
const OUT = process.argv[2] || 'e2e/out';
mkdirSync(OUT, { recursive: true });
const fx = JSON.parse(readFileSync(new URL('./fixtures.json', import.meta.url)));
const EV = 'e0000000-0000-0000-0000-0000000000e1';
const GUEST = '00000000-0000-0000-0000-0000000000a1';
const guestUser = { id: GUEST, aud: 'authenticated', role: 'authenticated', email: '', is_anonymous: true, user_metadata: {}, app_metadata: { provider: 'anonymous' } };
const guestSession = { access_token: 'guest', token_type: 'bearer', expires_in: 3600, expires_at: Math.floor(Date.now() / 1000) + 3600, refresh_token: 'r', user: guestUser };
const questions = fx.questions.filter((q) => ['ENG', 'PHY', 'CHM'].includes(q.subject)).map((q, i) => ({ ...q, position: i + 1 }));
const cfg = {
  v: 1, instructions_html: 'Winners announced tonight at 7:30 PM: https://t.me/+example',
  prize_config: [{ place: 1, amount: 2000, type: 'airtime' }, { place: 2, amount: 1500, type: 'airtime' }, { place: 3, amount: 1000, type: 'airtime' }, { place: 4, amount: 1000, type: 'airtime' }, { place: 5, amount: 500, type: 'airtime' }],
  promo_lines: ['🆓 Practise questions like this free every day on KAIRO: kairo.techmedng.com', '🎓 Classes start Monday. WhatsApp "DISCOUNT" to 07044255045.'],
  links: { orientation: 'https://t.me/+example' }, show_leaderboard: true,
};
const card = {
  id: EV, slug: 'giveaway-2026-11-29', title: '🎁 TECHMED GIVEAWAY MOCK | UTME 2027 | English • Chemistry • Physics', type: 'challenge', status: 'live',
  description: 'Top 5 win airtime (₦6,000 in total).\nTechMed UTME 2027 classes start Monday 30 Nov. 20% off every plan until 7 Dec. WhatsApp "DISCOUNT" to 07044255045.\nShare with every UTME 2027 candidate!',
  question_count: questions.length, time_limit_sec: 1800, opens_at: new Date(Date.now() - 3600e3).toISOString(), closes_at: new Date(Date.now() + 5 * 3600e3).toISOString(),
  guests_allowed: true, prize_text: 'Top 5 win airtime: ₦2,000 · ₦1,500 · ₦1,000 · ₦1,000 · ₦500', max_winners: 5, players: 87, is_event: true, require_phone: true, attempts_allowed: 1,
  event: cfg, sections: [{ name: 'Use of English', draw_count: 2, subject_code: 'ENG' }, { name: 'Chemistry', draw_count: 2, subject_code: 'CHM' }, { name: 'Physics', draw_count: 1, subject_code: 'PHY' }],
  entries: 90, event_url: 'https://kairo.techmedng.com/event/giveaway-2026-11-29',
};
const starts = [], tabSwitches = [], submits = [];
let failures = 0;
const check = (ok, msg) => { console.log(`${ok ? 'ok  ' : 'FAIL'} ${msg}`); if (!ok) failures++; };
const browser = await chromium.launch();

async function mock(ctx, { staff = false } = {}) {
  await ctx.route('https://kxoz58eb.apicdn.sanity.io/**', (r) => r.fulfill({ contentType: 'application/json', body: '{"result":null}' }));
  await ctx.route('https://unbgborbhxzsotaieiun.supabase.co/**', async (route) => {
    const req = route.request(), p = new URL(req.url()).pathname;
    const json = (b, status = 200) => route.fulfill({ status, contentType: 'application/json', body: JSON.stringify(b) });
    if (p.startsWith('/auth/v1/signup')) return json(guestSession);
    if (p.startsWith('/auth/v1/user')) return json(staff ? { ...guestUser, is_anonymous: false, email: 'w@example.com' } : guestUser);
    if (p.endsWith('/rpc/ensure_profile')) return json({ id: GUEST, full_name: staff ? 'Wisdom' : '', role: staff ? 'admin' : 'student', exam_year: 2027, subjects: [1, 2, 3, 4] });
    if (p.endsWith('/rpc/public_quiz')) return json(card);
    if (p.endsWith('/rpc/event_start')) {
      const b = req.postDataJSON(); starts.push(b);
      if (b.p_phone === '08031234567') return json({ code: '23505', message: 'this WhatsApp number has already taken this mock (one attempt per number)' }, 409);
      return json({ attempt: { id: b.p_attempt, started_at: new Date().toISOString(), deadline_at: new Date(Date.now() + 1800e3).toISOString(), shuffle_seed: null }, resumed: false, server_now: new Date().toISOString(), answers: [], entry: { display_name: b.p_name, phone_masked: '0806****890' } });
    }
    if (p.endsWith('/rpc/get_paper')) return json({ assessment: { id: EV, type: 'challenge', title: card.title, time_limit_sec: 1800, answers_visibility: 'after_submit', ranked: true, shuffle_questions: false, require_phone: true, event_config: cfg, slug: card.slug },
      questions: questions.map(({ correct_option, explanation_html, ...q }) => q) });
    if (p.endsWith('/rpc/save_answers')) return json({ saved: 1 });
    if (p.endsWith('/rpc/event_tab_switch')) { tabSwitches.push(req.postDataJSON()); return json(1); }
    if (p.endsWith('/rpc/submit_attempt')) {
      const b = req.postDataJSON(); submits.push(b.p);
      const sc = b.p.answers.filter((a) => questions.find((q) => q.id === a.question_id)?.correct_option === a.selected).length;
      return json({ status: 'final', score: sc, total: questions.length, already_received: false, reject_reason: null, duration_sec: 412 });
    }
    if (p.endsWith('/rpc/get_review')) return json({ attempt: { score: 3, total: questions.length, duration_sec: 412, submitted_at: new Date().toISOString(), assessment_id: EV }, answers_revealed: true,
      items: questions.map((q, i) => ({ ...q, question_id: q.id, selected: submits[0]?.answers.find((a) => a.question_id === q.id)?.selected ?? null, flagged: false, promo: cfg.promo_lines[i % 2] })) });
    if (p.endsWith('/rpc/event_result')) return json({ assessment_id: EV, slug: card.slug, title: card.title, status: 'final', reject_reason: null, score: 3, total: questions.length, pct: 60,
      duration_sec: 412, rank: 4, players: 88, band: 'neutral', message_html: '💪 Not bad at all! You\'re closer than you think. WhatsApp "DISCOUNT" to 07044255045 for 20% off TechMed classes.',
      prize: { place: 4, amount: 1000, type: 'airtime' }, prizes: cfg.prize_config, closes_at: card.closes_at, closed: false, flagged: false, display_name: 'Chiamaka Obi', phone_masked: '0806****890',
      links: cfg.links, share_text: null, show_leaderboard: true, event_url: card.event_url });
    if (p.endsWith('/rpc/event_leaderboard')) return json({ title: card.title, slug: card.slug, status: 'live', opens_at: card.opens_at, closes_at: card.closes_at, prizes: cfg.prize_config, players: 88,
      rows: ['Tobi', 'Esther', 'Musa', 'Chiamaka', 'Ifeoma', 'Kunle'].map((name, i) => ({ rank: i + 1, name, phone: `080${i}****12${i}`, score: 5 - Math.floor(i / 2), total: 5, duration_sec: 300 + i * 40, is_me: i === 3 })) });
    if (p.endsWith('/rpc/admin_event_list')) return json([{ id: EV, title: card.title, slug: card.slug, status: 'live', opens_at: card.opens_at, closes_at: card.closes_at, paper_size: 40, pool: 100, entries: 90, finished: 88, event_url: card.event_url }]);
    if (p.endsWith('/rpc/admin_event_detail')) return json({ event: { id: EV, title: card.title, slug: card.slug, description: card.description, status: 'live', opens_at: card.opens_at, closes_at: card.closes_at, time_limit_sec: 1800,
        attempts_allowed: 1, require_phone: true, guests_allowed: true, featured: false, answers_visibility: 'after_submit', prize_text: card.prize_text, caption: '🎁 TECHMED GIVEAWAY MOCK…', event_config: cfg, paper_size: 40,
        has_attempts: true, event_url: card.event_url, leaderboard_url: card.event_url + '/leaderboard' }, issues: [],
      sections: [{ id: 's1', name: 'Use of English', draw_count: 14, sort_order: 1, subject: 'ENG', pool: 34 }, { id: 's2', name: 'Chemistry', draw_count: 13, sort_order: 2, subject: 'CHM', pool: 33 }, { id: 's3', name: 'Physics', draw_count: 13, sort_order: 3, subject: 'PHY', pool: 33 }],
      questions: questions.map((q, i) => ({ id: q.id, position: i + 1, section: { ENG: 'Use of English', CHM: 'Chemistry', PHY: 'Physics' }[q.subject], subject: q.subject, source: 'techmed_event', year: null,
        stem: q.stem_html.replace(/<[^>]+>/g, '').slice(0, 120), options: q.options, correct: q.correct_option, explanation: q.explanation_html ?? 'Because…', promo: null, promo_shown: cfg.promo_lines[i % 2] })) });
    if (p.endsWith('/rpc/admin_event_stats')) return json({ status: 'live', entries: 90, finished: 88, in_progress: 2, completion_rate: 97.8, avg_score: 21.4, avg_pct: 53.5, top_score: 37, avg_duration_sec: 1380,
      flagged: 1, with_tab_switches: 12, guests: 71, sections: [{ name: 'Use of English', answered: 1200, correct: 700, accuracy: 58.3 }, { name: 'Chemistry', answered: 1100, correct: 520, accuracy: 47.3 }, { name: 'Physics', answered: 1100, correct: 560, accuracy: 50.9 }] });
    if (p.endsWith('/rpc/admin_event_winners')) return json({ closed: false, top: 5, winners: ['Tobi Ade', 'Esther Okon', 'Musa Bello', 'Chiamaka Obi', 'Ifeoma Nwosu'].map((name, i) => ({ rank: i + 1, attempt_id: 'w' + i, name,
        phone: `0803000000${i}`, phone_masked: `0803****00${i}`, email: null, guest: i % 2 === 0, score: 37 - i, total: 40, duration_sec: 900 + i * 60, submitted_at: null, tab_switches: i === 2 ? 3 : 0,
        prize: cfg.prize_config[i], paid_at: i === 0 ? new Date().toISOString() : null })), flagged: [{ attempt_id: 'f1', name: 'Same Phone', phone: '08099999999', score: 39, total: 40, duration_sec: 400, reason: 'same device, different WhatsApp numbers' }] });
    if (p.endsWith('/rpc/my_progress')) return json({ streak: { current: 1, best: 1, today: true, days: 1, week: [false, false, false, false, false, false, true] }, questions: 5, correct: 3, daily_quizzes: 0, quizzes: 1, xp: null, new: [], badges: [] });
    if (p.includes('/rest/v1/')) return json([]);
    return json(null);
  });
}

// ── Student (guest, no account) ──
const ctx = await browser.newContext({ viewport: { width: 360, height: 740 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true });
await mock(ctx);
const page = await ctx.newPage();
const errors = [];
page.on('pageerror', (e) => errors.push(e.message));
await page.goto(`${BASE}/event/${card.slug}`);
await page.getByRole('heading', { name: /TECHMED GIVEAWAY MOCK/ }).waitFor();
check(await page.getByText('₦6,000 total').isVisible(), 'landing: prize table with total');
check(await page.getByText('Closes in').isVisible(), 'landing: countdown to closing');
check(await page.getByRole('link', { name: 'Share on WhatsApp' }).getAttribute('href').then((h) => h.startsWith('https://wa.me/?text=') && h.includes('event%2Fgiveaway-2026-11-29')), 'landing: WhatsApp share with the event link');
check(await page.getByRole('link', { name: '07044255045' }).first().getAttribute('href').then((h) => h === 'https://wa.me/2347044255045'), 'description: the DISCOUNT number opens WhatsApp');
const scroll = await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth);
check(scroll, 'landing: no sideways scroll at 360 px');
await page.screenshot({ path: `${OUT}/event-1-landing.png`, fullPage: true });

await page.getByRole('button', { name: 'Start the mock' }).click();
check(await page.getByText('Enter your name.').isVisible() && await page.getByText(/Enter a Nigerian number/).isVisible(), 'form: name and WhatsApp number required');
check(starts.length === 0, 'form: nothing sent while invalid');
await page.getByLabel('Your name').fill('Chiamaka Obi');
await page.getByLabel('Your WhatsApp number').fill('0803 123 4567');
await page.getByRole('button', { name: 'Start the mock' }).click();
await page.getByText(/already taken this mock/).waitFor();
check(true, 'form: a number that already played is refused with a clear message');
await page.getByLabel('Your WhatsApp number').fill('+234 806 123 4890');
await page.getByRole('button', { name: 'Start the mock' }).click();
await page.waitForURL(/\/cbt\//);
check(starts.at(-1)?.p_phone === '08061234890' && starts.at(-1)?.p_name === 'Chiamaka Obi', 'start: number normalised (+234 → 0…) and sent with the name');
await page.screenshot({ path: `${OUT}/event-2-cbt.png` });



await page.locator('.opt').first().waitFor();
// Leaving the page is logged.
await page.evaluate(() => { Object.defineProperty(document, 'visibilityState', { value: 'hidden', configurable: true }); document.dispatchEvent(new Event('visibilitychange')); });
await page.evaluate(() => { Object.defineProperty(document, 'visibilityState', { value: 'visible', configurable: true }); });
await page.waitForTimeout(300);
check(tabSwitches.length === 1, 'cbt: leaving the page is logged once');
for (let i = 0; i < questions.length; i++) {
  await page.locator('.opt').nth(i % 2).click();
  await page.keyboard.press('n');
}
await page.keyboard.press('s');
await page.getByRole('button', { name: 'Submit now' }).click();
await page.waitForURL(/\/result\//);
await page.getByText('Your position so far of 88').waitFor({ timeout: 10000 });
check(true, 'result: rank among all entries (guest included)');
check(await page.getByText(/On course for ₦1,000/).isVisible(), 'result: provisional prize');
check(await page.getByText(/Not bad at all/).isVisible(), 'result: TECHMED neutral message with the DISCOUNT call to action');
check(await page.getByRole('button', { name: 'Share my score' }).isVisible(), 'result: share-my-score card');
check(await page.getByRole('link', { name: /Review answers/ }).isVisible(), 'result: a guest can open the review on a giveaway');
check(await page.getByText('Save your result to a free KAIRO account').isVisible(), 'result: optional sign-up hook');
await page.screenshot({ path: `${OUT}/event-3-result.png`, fullPage: true });

await page.getByRole('link', { name: /Review answers/ }).click();
await page.waitForURL(/\/review\//);
await page.locator('.tutor-promo').first().waitFor({ timeout: 10000 });
check(await page.locator('.tutor-promo').first().innerText().then((t) => /KAIRO|DISCOUNT/.test(t)), 'review: explanation carries a promo line');
await page.screenshot({ path: `${OUT}/event-4-review.png`, fullPage: true });

await page.goto(`${BASE}/event/${card.slug}/leaderboard`);
await page.getByText('Chiamaka (you)').waitFor();
check(await page.getByText('0803****123').isVisible(), 'leaderboard: first names and masked numbers');
await page.screenshot({ path: `${OUT}/event-5-leaderboard.png`, fullPage: true });
check(errors.length === 0, `no page errors${errors.length ? ': ' + errors.join(' | ') : ''}`);
await ctx.close();

// ── Editor (staff) ──
const sctx = await browser.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, hasTouch: true, isMobile: true });
await sctx.addInitScript(([s]) => { localStorage.setItem('sb-unbgborbhxzsotaieiun-auth-token', JSON.stringify(s)); }, [{ ...guestSession, user: { ...guestUser, is_anonymous: false, email: 'w@example.com' } }]);
await mock(sctx, { staff: true });
const sp = await sctx.newPage();
await sp.goto(`${BASE}/editor/events`);
await sp.getByText('New giveaway mock').waitFor();
check(await sp.getByText(/90 entries · 88 finished/).waitFor({ timeout: 8000 }).then(() => true, () => false), 'editor: event list with entries');
await sp.goto(`${BASE}/editor/events/${EV}`);
await sp.getByRole('heading', { name: 'Prizes' }).waitFor();
check(await sp.getByText(/Students have started/).isVisible(), 'editor: locked fields explained once students start');
await sp.screenshot({ path: `${OUT}/event-6-editor-settings.png`, fullPage: true });
await sp.getByRole('tab', { name: /Questions/ }).click();
check(await sp.getByText('pool 34').isVisible(), 'editor: sections show pool vs draw');
await sp.getByRole('tab', { name: 'Results' }).click();
await sp.getByText('Current top (5)').waitFor();
check(await sp.getByRole('button', { name: 'Mark paid' }).first().isVisible() && await sp.getByText('Paid ✓').isVisible(), 'editor: winners with mark paid');
check(await sp.getByText('Flagged (not ranked)').isVisible(), 'editor: flagged entries listed apart');
await sp.screenshot({ path: `${OUT}/event-7-editor-results.png`, fullPage: true });
await browser.close();
console.log(failures ? `${failures} FAILED` : 'ALL EVENT CHECKS PASSED');
process.exit(failures ? 1 : 0);
