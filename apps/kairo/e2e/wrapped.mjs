// KAIRO Wrapped story at phone (360×740) and tablet (1280×800) sizes against a mocked Supabase.
// Steps through every slide of a full-tier story and a starter-tier story, checks there are no page errors, saves a screenshot per slide.
// Usage: start `npx vite --port 5199` in apps/kairo, then `node e2e/wrapped.mjs [outdir]`.
import { createRequire } from 'node:module';
import { mkdirSync } from 'node:fs';
const require = createRequire(import.meta.url);
const { chromium } = require('playwright');
const BASE = process.env.BASE || 'http://localhost:5199';
const OUT = process.argv[2] || 'e2e/out/wrapped';
mkdirSync(OUT, { recursive: true });
const UID = '00000000-0000-0000-0000-0000000000aa';
const user = { id: UID, aud: 'authenticated', role: 'authenticated', email: 'student@example.com', user_metadata: { full_name: 'Ada Obi' }, app_metadata: { provider: 'email' } };
const session = { access_token: 'test', token_type: 'bearer', expires_in: 3600, expires_at: Math.floor(Date.now() / 1000) + 3600, refresh_token: 'r', user };
let failures = 0;
const check = (ok, msg) => { console.log(`${ok ? 'ok  ' : 'FAIL'} ${msg}`); if (!ok) failures++; };

const days = 34, cal = Array.from({ length: days }, (_, i) => (i % 9 === 4 ? 0 : i === 11 || i === 20 ? 2 : 1));
const hours = Array.from({ length: 24 }, (_, h) => (h >= 20 || h <= 1 ? 40 + (h === 22 ? 60 : 10) : h >= 7 && h <= 17 ? 8 : 2));
const FULL = {
  v: 2, season: 'wrapped-2026', kind: 'wrapped', title: 'KAIRO Wrapped 2026', period_start: '2026-11-18', period_end: '2026-12-21', utme_date: '2027-04-17',
  tier: 'full', full_threshold: 50, name: 'Ada Obi', joined_on: '2026-11-18', days_in: 34, questions: 1240, correct: 868, accuracy: 70, minutes: 1630, quizzes: 58,
  active_days: 27, longest_streak: 12, streak_saves: 2, calendar: cal, calendar_start: '2026-11-18',
  builder: { played: 21, best_score: 19, best_total: 20, fastest_full_sec: 312, avg_pct: 74, beat_pct: 82 },
  subjects: [{ code: 'MTH', name: 'Mathematics', answered: 410, correct: 312, pct: 76 }, { code: 'ENG', name: 'English', answered: 380, correct: 266, pct: 70 },
    { code: 'PHY', name: 'Physics', answered: 260, correct: 172, pct: 66 }, { code: 'CHM', name: 'Chemistry', answered: 190, correct: 118, pct: 62 }],
  best_topic: { id: 21, name: 'Logarithms', subject: 'MTH', answered: 64, pct: 91 }, boss_topic: { id: 11, name: 'Concord', subject: 'ENG', answered: 48, pct: 41 }, topics_covered: 37,
  hours, peak_hour: 22, late_pct: 58, early_pct: 4, time_of_day: 'night', mocks: 3, mock_best: 281, referrals: 2, badges: 9, best_week_rank: 14, op100_days: 6,
  acc_first: 52, acc_last: 78, top_pct: 8, type: 'grinder', type_share: 12,
  first: { at: '2026-11-18T21:14:00Z', subject: 'English', topic: 'Lexis and structure', ok: false },
  weeks: [{ start: '2026-11-16', n: 120 }, { start: '2026-11-23', n: 210 }, { start: '2026-11-30', n: 180 }, { start: '2026-12-07', n: 340 }, { start: '2026-12-14', n: 300 }, { start: '2026-12-21', n: 90 }],
  best_day: { day: '2026-12-09', n: 142 }, mistakes_fixed: 117,
  toughest: { stem_html: '<p>If log<sub>2</sub>(x − 1) + log<sub>2</sub>(x + 1) = 3, find x.</p>', subject: 'MTH', topic: 'Logarithms', pct: 23, takers: 418 },
  community: { students: 4812, questions: 1932000 }, rf_best: 412, bosses_beaten: 3, built_at: new Date().toISOString(),
};
const STARTER = { ...FULL, tier: 'starter', top_pct: null, streak_saves: 0, questions: 31, correct: 19, accuracy: 61, minutes: 40, quizzes: 3, active_days: 3, longest_streak: 2, type: 'rising', type_share: null,
  weeks: [{ start: '2026-12-14', n: 31 }], mistakes_fixed: 2, toughest: null, rf_best: null, bosses_beaten: 0, builder: { ...FULL.builder, played: 1 } };

async function run(name, viewport, data, mobile) {
  const browser = await chromium.launch({ args: ['--autoplay-policy=no-user-gesture-required'] });
  const ctx = await browser.newContext({ viewport, deviceScaleFactor: 1, hasTouch: mobile, isMobile: mobile });
  await ctx.addInitScript(([s]) => { localStorage.setItem('sb-unbgborbhxzsotaieiun-auth-token', JSON.stringify(s)); localStorage.setItem('kairo-ref-banner', 'dismissed');
    // count every note KAIRO starts, to check the music plays and the mute button silences it
    window.__notes = 0; const st = OscillatorNode.prototype.start; OscillatorNode.prototype.start = function (...a) { window.__notes++; return st.apply(this, a); }; }, [session]);
  await ctx.route('https://kxoz58eb.apicdn.sanity.io/**', (r) => r.fulfill({ contentType: 'application/json', body: '{"result":null}' }));
  await ctx.route('https://unbgborbhxzsotaieiun.supabase.co/**', (route) => {
    const p = new URL(route.request().url()).pathname;
    const json = (b) => route.fulfill({ contentType: 'application/json', body: JSON.stringify(b) });
    if (p.startsWith('/auth/v1/user')) return json(user);
    if (p.endsWith('/rpc/ensure_profile')) return json({ id: UID, full_name: 'Ada Obi', email: user.email, phone: null, exam_year: 2027, subjects: [1, 2, 3, 4], track: 'engineering' });
    if (p.endsWith('/rpc/my_wrapped')) return json({ status: 'live', season: 'wrapped-2026', data, share_code: 'ab12cd', ref_code: 'ADA1' });
    if (p.endsWith('/rpc/wrapped_status')) return json({ live: { key: 'wrapped-2026', kind: 'wrapped', title: 'KAIRO Wrapped 2026', live_until: '2027-01-04', opened: true }, next: null, admin: false });
    return json(null);
  });
  const page = await ctx.newPage();
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));
  await page.goto(`${BASE}/wrapped`);
  await page.locator('.wr-bars').waitFor({ timeout: 15000 });
  const total = await page.locator('.wr-bars i').count();
  // pause the clock so each screenshot is the settled slide
  await page.keyboard.press('Space');
  for (let i = 0; i < total; i++) {
    await page.waitForTimeout(1300);
    await page.screenshot({ path: `${OUT}/${name}-${String(i + 1).padStart(2, '0')}.png` });
    const overflow = await page.locator('.wr-body').evaluate((el) => el.scrollHeight - el.clientHeight);
    check(overflow <= 2, `${name} slide ${i + 1}/${total} fits without scrolling (${overflow}px over)`);
    if (i < total - 1) await page.keyboard.press('ArrowRight');
  }
  const notes = await page.evaluate(() => window.__notes);
  check(notes > 50, `${name}: music and sounds played (${notes} notes)`);
  await page.getByRole('button', { name: /Sound on/ }).click();
  await page.waitForTimeout(600);
  const before = await page.evaluate(() => window.__notes);
  await page.keyboard.press('ArrowLeft'); await page.waitForTimeout(1500);
  check(await page.evaluate(() => window.__notes) === before, `${name}: muted means silent`);
  check(await page.evaluate(() => localStorage.getItem('kairo-sound')) === 'off', `${name}: mute is remembered`);
  check(errors.length === 0, `${name}: no page errors ${errors.join(' | ')}`);
  await browser.close();
  return total;
}
const n1 = await run('phone', { width: 360, height: 740 }, FULL, true);
check(n1 >= 14, `full story has ${n1} slides`);
await run('tablet', { width: 1280, height: 800 }, FULL, false);
const n3 = await run('starter', { width: 360, height: 740 }, STARTER, true);
check(n3 >= 6 && n3 < n1, `starter story is shorter (${n3} slides)`);
console.log(failures ? `${failures} failure(s)` : 'all passed');
process.exit(failures ? 1 : 0);
