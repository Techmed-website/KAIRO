import { useEffect, useMemo, useState } from 'react';
import { Link, useNavigate, useSearchParams } from 'react-router-dom';
import { startAssessment } from '../../lib/session';
import { db } from '../../lib/db';
import { useCached } from '../../lib/cache';
import { useAuth } from '../../lib/auth';
import { friendlyError } from '../../lib/supabase';
import { subjectName } from '../../lib/subjects';
import type { SubjectCode } from '../../lib/types';
import { SUBJECT_ICONS } from '../../ui/subjectIcons';
import { Sheet, Tabs, toast } from '../../ui/components';
import { IcBack, IcCheck, IcCheckCircle, IcFlame, IcLock, IcTrophy, IcX } from '../../ui/icons';
import {
  acceptRules, checkout, COMMUNITY_URL, joinFree, loadBoard, loadInfo, loadMyDays, loadToday, naira, SET_MINUTES, TIMED_FROM, REASONS, REMOVAL_TEXT, requestExcuse, RULE_CHANGES, RULES, WARNING_TEXT,
  shortDate, TIER_LABEL, tierFor, timeLagos, type BoardRow, type Day, type Info, type Tier, type Today,
} from './api';
import { ShareDay } from './ShareDay';
import './op100.css';

const ALL = ['ENG', 'MTH', 'PHY', 'CHM', 'BIO'];
const UTME_START = new Date('2027-03-15T08:30:00+01:00').getTime();

/** Operation 100: join, today's set, catch-up, the week, the race and the tier leaderboard. */
export default function Op100() {
  // Both calls start together (they used to run one after the other), and the last saved copy shows at once, so
  // the screen is never blank on a slow connection; offline it keeps working from that copy.
  const { profile } = useAuth();
  const infoQ = useCached('op100:info', loadInfo);
  const todayQ = useCached('op100:today', loadToday);
  const reload = () => { infoQ.reload(); todayQ.reload(); };
  const info = infoQ.data;
  const today = todayQ.data?.enrolled ? todayQ.data : null;
  const isAdmin = profile?.role === 'admin';

  if (!info) {
    if (infoQ.error) return (
      <div className="page op"><section className="card stack-sm">
        <p>{navigator.onLine ? friendlyError(infoQ.error) : 'Operation 100 needs data the first time. Connect once and it will open offline after that.'}</p>
        <button className="btn btn-primary" onClick={reload}>Try again</button>
      </section></div>);
    return <div className="page op"><div className="skeleton" style={{ height: 200 }} /><div className="skeleton" style={{ height: 320 }} /></div>;
  }

  const stale = !!(infoQ.error || todayQ.error);
  return (
    <div className="page op">
      <nav className="crumbs-lite row-between"><Link to="/" className="icon-btn" aria-label="Back home"><IcBack /></Link>
        {isAdmin && <Link to="/op100/admin" className="btn btn-sm">Founder desk</Link>}</nav>
      {stale && <p className="op-stale small" role="status">You are offline or the network is slow, so this is the last saved view. <button className="link-btn" onClick={reload}>Refresh</button></p>}
      <Hero info={info} />
      {!info.me ? <Join info={info} onDone={reload} />
        : info.me.status === 'active' && today ? <Race info={info} t={today} onChange={reload} />
        : info.me.status === 'finished' ? <Finished info={info} />
        : info.me.status !== 'active' ? <Out info={info} />
        : todayQ.error ? <section className="card stack-sm"><p>Your sets need a connection the first time.</p><button className="btn btn-primary" onClick={reload}>Try again</button></section>
        : <div className="skeleton" style={{ height: 240 }} />}
    </div>
  );
}

function useNow(ms = 1000) {
  const [now, setNow] = useState(Date.now());
  useEffect(() => { const t = setInterval(() => setNow(Date.now()), ms); return () => clearInterval(t); }, [ms]);
  return now;
}

/** One compact row: days to UTME plus a ticking h:m:s, so the hero never fills the first screen. */
function Countdown() {
  const left = Math.max(0, UTME_START - useNow());
  const d = Math.floor(left / 86400000), h = Math.floor(left / 3600000) % 24, m = Math.floor(left / 60000) % 60, s = Math.floor(left / 1000) % 60;
  const pad = (n: number) => String(n).padStart(2, '0');
  return (
    <p className="op-count num" role="timer" aria-label={`${d} days to UTME`}>
      <b>{d}</b> days <span aria-hidden="true">{pad(h)}:{pad(m)}:{pad(s)}</span> to UTME
    </p>
  );
}

function Hero({ info }: { info: Info }) {
  const c = info.counter;
  return (
    <header className="op-hero">
      <p className="op-kicker">OPERATION 100 · UTME 2027</p>
      <h1>10,000 questions. 100 days.</h1>
      <Countdown />
      <p className="op-race num">
        {c.day_no > 0 ? <>Day {c.day_no} of {c.days_total} · </> : <>Day 1 is Sat 5 Dec · </>}
        {c.started > 0 ? <>{c.still_in.toLocaleString()} of {c.started.toLocaleString()} still in</> : <>be among the first in</>}
      </p>
    </header>
  );
}

// ───────────────────────── Join: subjects → rules → pay ─────────────────────────
const SPLIT: Record<number, string> = { 1: '100 a day', 2: '50 each', 3: '34 / 33 / 33', 4: '25 each' };
const STEPS = ['Subjects', 'Rules', 'Pay'] as const;

/** The day this student's race would start if they paid now (6 pm or later = tomorrow, matching the server's
 *  late_join_hour of 18 since 8 Dec; never before Day 1). */
function startDay(info: Info) {
  const now = new Date();
  const hour = Number(now.toLocaleString('en-GB', { hour: '2-digit', hour12: false, timeZone: 'Africa/Lagos' }));
  const d = new Date(now.getTime() + (hour >= 18 ? 86400000 : 0)).toLocaleDateString('en-CA', { timeZone: 'Africa/Lagos' });
  return d < info.counter.start_date ? info.counter.start_date : d;
}

function Join({ info, onDone }: { info: Info; onDone: () => void }) {
  const [step, setStep] = useState(0);
  // The website's tier cards link here with ?tier=1..4: Diamond keeps the usual four, a smaller tier starts empty.
  const asked = Number(useSearchParams()[0].get('tier')) || 4;
  const [subjects, setSubjects] = useState<string[]>(asked >= 1 && asked < 4 ? [] : ['ENG', 'PHY', 'CHM', 'BIO']);
  const [agreed, setAgreed] = useState(false);
  const [busy, setBusy] = useState(false);
  const priceType = info.member ? 'member' : 'public';
  const price = (k: number) => info.prices[priceType][String(k)];
  const free = info.ultimate || !!info.admin;
  const n = subjects.length;
  const tier = tierFor(n || 1);
  const toggle = (c: string) => setSubjects((s) => (s.includes(c) ? s.filter((x) => x !== c) : s.length < 4 ? [...s, c] : s));
  const go = (i: number) => { setStep(i); window.scrollTo({ top: 0 }); };

  const join = async () => {
    setBusy(true);
    try {
      await acceptRules(RULES.map((r) => r.id));
      if (free) { await joinFree(subjects); toast(info.admin ? 'Admin access: you are in, free. You see what students see.' : 'You are in. Welcome to Operation 100.'); onDone(); return; }
      const r = await checkout('join', subjects);
      if (r.free) { await joinFree(subjects); onDone(); return; }
      location.href = r.authorization_url!;
    } catch (e) { toast(friendlyError(e)); setBusy(false); }
  };

  return (
    <>
      <ol className="op-steps" aria-label="Joining steps">
        {STEPS.map((label, i) => (
          <li key={label} className={i === step ? 'now' : i < step ? 'done' : ''} aria-current={i === step ? 'step' : undefined}>
            <span className="num">{i < step ? <IcCheck aria-hidden="true" /> : i + 1}</span>{label}
          </li>
        ))}
      </ol>

      {step === 0 && (
        <section className="card op-step" aria-labelledby="h-subj">
          <div>
            <h2 id="h-subj">Choose your subjects</h2>
            <p className="small muted">{asked < 4 && !subjects.length ? `Pick ${asked} subject${asked > 1 ? 's' : ''} for ${TIER_LABEL[tierFor(asked)]}. ` : 'Up to 4. '}It is always 100 questions a day in total.</p>
          </div>
          <div className="op-subjects" role="group" aria-label="Subjects">
            {ALL.map((c) => {
              const on = subjects.includes(c), Icon = SUBJECT_ICONS[c as SubjectCode];
              return (
                <button key={c} type="button" className={`op-subj s-${c.toLowerCase()}${on ? ' on' : ''}`} aria-pressed={on}
                  disabled={!on && n >= 4} onClick={() => toggle(c)}>
                  <span className="op-subj-ic"><Icon aria-hidden="true" /></span>
                  <span className="grow">{subjectName(c)}</span>
                  <span className="op-box">{on && <IcCheck aria-hidden="true" />}</span>
                </button>
              );
            })}
          </div>
          {n >= 4 && <p className="small muted">Four is the most. Untick one to swap it.</p>}

          <div className={`op-sum t-${tier}`} aria-live="polite">
            {n ? <>
              <div className="grow"><b>{TIER_LABEL[tier]}</b><span className="small num">{n} subject{n > 1 ? 's' : ''} · {SPLIT[n]}{n > 1 ? ' a day' : ''}</span></div>
              <b className="num op-price">{free ? 'Free' : naira(price(n))}</b>
            </> : <span className="small">Choose at least one subject.</span>}
          </div>
          {!free && n > 0 && n < 4 && (
            <p className="op-nudge small">Diamond (all four) gets the full 180-question UTME mock for {naira(price(4) - price(n))} more.</p>
          )}
          <p className="small muted">
            {info.admin ? 'Admin account: Operation 100 is free for you, with the same daily sets, rules and leaderboard as students.'
              : info.ultimate ? 'You are on TECHMED Ultimate: Operation 100 is free for you.'
              : info.member ? 'TECHMED paid class student price applied.'
              : <>TECHMED paid class students pay {naira(info.prices.member['4'])} for all four. <a className="gold-link" href="https://techmedng.com/utme-2027" target="_blank" rel="noopener">See the classes</a></>}
          </p>
          <button className="btn btn-primary btn-lg btn-block" disabled={!n} onClick={() => go(1)}>{n ? `Continue · ${TIER_LABEL[tier]} ${free ? 'free' : naira(price(n))}` : 'Choose a subject'}</button>

          <details className="op-how">
            <summary>How Operation 100 works</summary>
            <ul className="op-list small">
              <li>Past JAMB questions in your class topic order, then mixed exam-mode sets from Day 71.</li>
              <li>After every set: your score, weakest topics and an explanation for every question.</li>
              <li>Full UTME mocks on 12 Dec, 9 Jan, 13 Feb, 6 Mar and 13 Mar replace that day’s set.</li>
              <li>A leaderboard for your tier and a daily spotlight for students who show up on time.</li>
            </ul>
          </details>
        </section>
      )}

      {step === 1 && (
        <section className="card op-step" aria-labelledby="h-rules">
          <div>
            <h2 id="h-rules">The rules</h2>
            <p className="small muted">You get a warning first in your first 7 days. After that, removal is automatic. Read all {RULES.length}.</p>
          </div>
          <ol className="op-rules">
            {RULES.map((r) => (
              <li key={r.id} className="op-rule"><b>{r.title}</b><span className="small">{r.text}</span></li>
            ))}
          </ol>
          <label className={`op-agree${agreed ? ' on' : ''}`}>
            <input type="checkbox" checked={agreed} onChange={(e) => setAgreed(e.target.checked)} />
            <span>I have read all {RULES.length} rules and I accept them.</span>
          </label>
          <button className="btn btn-primary btn-lg btn-block" disabled={!agreed} onClick={() => go(2)}>{free ? 'Continue' : 'Continue to payment'}</button>
          <button className="btn btn-ghost btn-block" onClick={() => go(0)}>Back to subjects</button>
        </section>
      )}

      {step === 2 && (
        <section className="card op-step" aria-labelledby="h-pay">
          <h2 id="h-pay">Your place in the race</h2>
          <dl className="op-dl">
            <div><dt>Tier</dt><dd><span className={`op-badge t-${tier}`}><IcTrophy aria-hidden="true" />{TIER_LABEL[tier]}</span></dd></div>
            <div><dt>Subjects</dt><dd>{subjects.map(subjectName).join(', ')}</dd></div>
            <div><dt>Every day</dt><dd className="num">100 questions{n > 1 ? ` (${SPLIT[n]})` : ''}</dd></div>
            <div><dt>You start</dt><dd>{shortDate(startDay(info))}, 12:00 midnight</dd></div>
            <div className="op-total"><dt>Total</dt><dd className="num">{free ? 'Free' : naira(price(n))}</dd></div>
          </dl>
          <button className="btn btn-accent btn-lg btn-block" disabled={busy} onClick={join}>
            {busy ? 'Please wait…' : free ? 'Join free' : `Pay ${naira(price(n))} and join`}
          </button>
          {!free && <p className="small muted center-text"><IcLock aria-hidden="true" className="op-inline-ic" /> Secure Paystack checkout: card, transfer or USSD. No refunds.</p>}
          <button className="btn btn-ghost btn-block" disabled={busy} onClick={() => go(0)}>Change subjects</button>
        </section>
      )}
    </>
  );
}

// ───────────────────────── In the race ─────────────────────────
function Race({ info, t, onChange }: { info: Info; t: Today; onChange: () => void }) {
  const me = info.me!;
  const nav = useNavigate();
  const [excuse, setExcuse] = useState(false);
  const [upgrade, setUpgrade] = useState(false);

  const open = async (d: Day) => {
    if (!d.assessment_id) return;
    if (Date.now() < new Date(d.opens_at).getTime()) return toast(`Day ${d.day_no} opens at ${timeLagos(d.opens_at)}.`);
    // Already on this phone (saved for offline, or started earlier): open it straight away, with or without data.
    const local = await localAttempt(d.assessment_id);
    if (local && (!navigator.onLine || local.status === 'in_progress')) return nav(`/cbt/${local.id}`);
    try { nav(`/cbt/${await startAssessment(d.assessment_id, `Operation 100 · Day ${d.day_no}`)}`); }
    catch (e) {
      if (local) return nav(`/cbt/${local.id}`);
      toast(friendlyError(e));
    }
  };

  const catchUp = t.catch_up ?? [];
  const misses = t.misses_this_week ?? 0, limit = t.miss_limit ?? 2;
  const protectedNow = !!t.protected_until && todayLagos() <= t.protected_until;
  return (
    <>
      {t.rules_current === false && <RulesChanged onAccepted={onChange} />}
      {t.warning && (
        <section className="card op-warning" role="status" aria-labelledby="h-warn">
          <h2 id="h-warn">Warning for {shortDate(t.warning.day)}</h2>
          <p className="small">{WARNING_TEXT[t.warning.reason] ?? 'A rule was broken.'} You are still in the race{protectedNow ? `, because breaking a rule only gives a warning until ${shortDate(t.protected_until!)}` : ''}. From then on, the same thing removes you automatically.</p>
          <p className="small"><b>What to do now:</b> clear every set under Catch up, and finish each new day's set on its own day.</p>
        </section>
      )}
      {t.today ? <TodayCard d={t.today} onOpen={open} onChange={onChange} />
        : <section className="card op-today"><p className="eyebrow">Your race</p><h2>Starts {shortDate(me.joined_on)}</h2><p className="small muted">Your first set opens at 12:00 midnight that day.</p></section>}

      {!!catchUp.length && (
        <section className="card op-catch" aria-labelledby="h-catch">
          <div>
            <h2 id="h-catch">Catch up: {catchUp.length} set{catchUp.length > 1 ? 's' : ''}</h2>
            <p className="small">Each one stays open until {catchUp.length ? shortDate(catchUp[0].catch_up_until.slice(0, 10)) : 'Sunday'}, 11:59 pm. Finishing it clears the miss. Do them early, not all on Sunday.</p>
          </div>
          {catchUp.map((d) => (
            <div key={d.day} className="op-catch-row">
              <div className="grow"><b>Day {d.day_no} · {shortDate(d.day)}</b>
                <span className="small muted num">{d.excuse === 'pending' ? 'Excuse waiting for approval' : `${d.total ?? 100} questions${d.in_progress_attempt ? ' · started' : ''}`}</span></div>
              <button className="btn btn-sm btn-primary" onClick={() => open(d)}>{d.in_progress_attempt ? 'Continue' : 'Start'}</button>
            </div>
          ))}
        </section>
      )}

      <section className="card op-me op-stats num" aria-label="Your race">
          <div className={`t-${me.tier}`}><b><IcTrophy aria-hidden="true" />{TIER_LABEL[me.tier]}</b><span>your tier</span></div>
          <div><b><IcFlame aria-hidden="true" className="op-flame" />{t.streak ?? 0}</b><span>day streak</span></div>
          <div><b>{t.days_done ?? 0}</b><span>days done</span></div>
          <div><b>{(t.questions_answered ?? 0).toLocaleString()}</b><span>questions</span></div>
      </section>

      <a className="card op-community" href={COMMUNITY_URL} target="_blank" rel="noopener noreferrer">
        <div className="grow"><b>Join the Operation 100 WhatsApp group</b><span className="small muted">Study with everyone still in the race.</span></div>
        <span className="btn btn-sm btn-primary">Join</span>
      </a>

      <section className="card op-step" aria-labelledby="h-week">
        <div className="row-between"><h2 id="h-week">This week</h2>
          <span className={`op-pill num${misses >= limit ? ' bad' : misses ? ' warn' : ''}`}>{misses} of {limit} misses used</span></div>
        <div className="op-week">
          {(t.week ?? []).map((w) => {
            const state = w.on_time ? 'ok' : w.completed ? 'late' : w.excuse === 'approved' ? 'exc' : w.day < todayLagos() ? 'miss' : '';
            return (
              <div key={w.day} className={`op-wd${w.day === todayLagos() ? ' today' : ''}`}>
                <span className="small muted">{new Date(`${w.day}T12:00:00+01:00`).toLocaleDateString('en-NG', { weekday: 'narrow' })}</span>
                <span className={`op-dot ${state}`} aria-label={`${shortDate(w.day)}: ${STATE_LABEL[state]}`}>{state === 'ok' ? <IcCheck aria-hidden="true" /> : state === 'miss' ? <IcX aria-hidden="true" /> : null}</span>
              </div>
            );
          })}
        </div>
        <ul className="op-legend small muted">
          <li><i className="op-dot ok" />On time</li><li><i className="op-dot late" />Caught up (no miss)</li><li><i className="op-dot miss" />Missed</li><li><i className="op-dot exc" />Excused</li>
        </ul>
        <div className="op-actions">
          <button className="btn" onClick={() => setExcuse(true)} disabled={(t.excuses_left ?? 0) <= 0}>Send an excuse <span className="muted num">· {t.excuses_left ?? 0} left</span></button>
          {me.subjects.length < 4 && <button className="btn" onClick={() => setUpgrade(true)}>Add a subject</button>}
        </div>
      </section>

      <MyDays />
      <Board tier={me.tier} />
      <ExcuseSheet open={excuse} onClose={() => setExcuse(false)} onSent={onChange} />
      <UpgradeSheet open={upgrade} onClose={() => setUpgrade(false)} info={info} />
    </>
  );
}

/** Shown to students already in the race until they accept the current rules version. */
function RulesChanged({ onAccepted }: { onAccepted: () => void }) {
  const [busy, setBusy] = useState(false);
  const [open, setOpen] = useState(false);
  const accept = async () => {
    setBusy(true);
    try { await acceptRules(RULES.map((r) => r.id)); toast('Thanks. You are on the new rules.'); onAccepted(); }
    catch (e) { toast(friendlyError(e)); }
    finally { setBusy(false); }
  };
  return (
    <section className="card op-rules-changed" aria-labelledby="h-rules-new">
      <p className="eyebrow">Updated 8 Dec</p>
      <h2 id="h-rules-new">The rules are now fairer</h2>
      <ul className="small">{RULE_CHANGES.map((c) => <li key={c}>{c}</li>)}</ul>
      {open && (
        <ol className="op-rules">
          {RULES.map((r) => <li key={r.id} className="op-rule"><b>{r.title}</b><span className="small">{r.text}</span></li>)}
        </ol>
      )}
      <div className="op-actions">
        <button className="btn" onClick={() => setOpen(!open)}>{open ? 'Hide the full rules' : 'Read all the rules'}</button>
        <button className="btn btn-primary" disabled={busy} onClick={accept}>I understand</button>
      </div>
    </section>
  );
}

const STATE_LABEL: Record<string, string> = { ok: 'done on time', late: 'caught up, miss cleared', exc: 'excused', miss: 'missed', '': 'not yet' };
const todayLagos = () => new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Lagos' });

function timeLeft(iso: string, now: number) {
  const ms = Math.max(0, new Date(iso).getTime() - now);
  const h = Math.floor(ms / 3600000), m = Math.floor(ms / 60000) % 60;
  return h ? `${h}h ${m}m` : `${m} min`;
}

/** The one thing to do today: first on the screen, one full-width button. */
function TodayCard({ d, onOpen, onChange }: { d: Day; onOpen: (d: Day) => void; onChange: () => void }) {
  const now = useNow(30000);
  const locked = now < new Date(d.opens_at).getTime();
  const tag = <p className="eyebrow">Today · Day {d.day_no}{d.is_mock ? ' · UTME mock' : ''}</p>;
  if (d.completed) return (
    <section className={`card op-today done${d.on_time ? '' : ' late'}`}>
      {tag}
      <h2 className="num">{d.score}/{d.total} <span className="op-tick"><IcCheckCircle aria-hidden="true" />{d.on_time ? 'Done on time' : 'Caught up'}</span></h2>
      <p className="small muted">{d.on_time ? 'One more day in the race. Tomorrow’s set opens at 12:00 midnight.' : 'Caught up. The miss is cleared.'}</p>
      <ShareDay day={d.day} />
      <Link className="btn btn-block" to={`/op100/day/${d.day}`}>See your report</Link>
    </section>
  );
  return (
    <section className="card op-today">
      {tag}
      <h2 className="num">{d.total ?? 100} questions{!d.is_mock && d.day >= TIMED_FROM ? ` · ${SET_MINUTES} minutes` : ''}</h2>
      {!d.is_mock && d.day >= TIMED_FROM && !d.completed && (
        <p className="op-timer-note small"><b>The clock starts when you tap Start</b> and does not stop. Answer at least {Math.ceil((d.total ?? 100) * 0.7)} of {d.total ?? 100} within {SET_MINUTES} minutes for the set to count. Blanks score as wrong. Stay on the KAIRO screen until you submit.</p>
      )}
      <p className="small muted">
        {d.excuse === 'pending' ? 'Excuse sent, waiting for approval. '
          : locked ? `Opens at ${timeLagos(d.opens_at)}. `
          : <>Submit by 11:59 pm · <b className="op-left num">{timeLeft(d.deadline, now)} left</b> </>}
        {d.review_count > 0 ? `Includes ${d.review_count} Review questions.` : ''}
      </p>
      <button className="btn btn-accent btn-lg btn-block" disabled={locked} onClick={() => onOpen(d)}>
        {locked ? <><IcLock aria-hidden="true" /> Opens {timeLagos(d.opens_at)}</> : d.in_progress_attempt ? `Continue Day ${d.day_no}` : `Start Day ${d.day_no}`}
      </button>
      {!locked && !d.is_mock && <SaveOffline d={d} onSaved={onChange} />}
    </section>
  );
}

/** Every race day so far, newest first: score, on time or missed, the report and a share button. */
function MyDays() {
  const q = useCached('op100:mydays', loadMyDays);
  const [all, setAll] = useState(false);
  const rows = q.data ?? null;
  useEffect(() => {
    if (rows && location.hash === '#days') document.getElementById('days')?.scrollIntoView({ behavior: 'smooth', block: 'start' });
  }, [rows]);
  if (!rows) return q.error ? null : <div className="skeleton" style={{ height: 120 }} />;
  if (!rows.length) return null;
  const shown = all ? rows : rows.slice(0, 7);
  const done = rows.filter((r) => r.completed);
  const avg = done.length ? Math.round(done.reduce((a, r) => a + (100 * (r.score ?? 0)) / (r.total || 100), 0) / done.length) : null;
  const best = done.reduce((a, r) => Math.max(a, r.score ?? 0), 0);
  return (
    <section className="card op-step" id="days" aria-labelledby="h-days">
      <div className="row-between"><h2 id="h-days">Your days</h2>
        <span className="small muted num">{done.length} done{avg != null ? ` · avg ${avg}% · best ${best}` : ''}</span></div>
      <ul className="op-days">
        {shown.map((r) => {
          const state = r.voided ? 'Voided' : r.on_time ? 'On time' : r.completed ? 'Caught up' : r.excuse === 'approved' ? 'Excused'
            : r.excuse === 'pending' ? 'Excuse pending' : r.day === todayLagos() ? 'Today' : 'Missed';
          const cls = r.on_time ? 'ok' : r.completed ? 'late' : r.excuse === 'approved' ? 'exc' : r.day === todayLagos() ? '' : 'miss';
          return (
            <li key={r.day} className="op-day-row">
              <span className={`op-dot ${cls}`} aria-hidden="true">{cls === 'ok' ? <IcCheck /> : cls === 'miss' ? <IcX /> : null}</span>
              <Link className="grow" to={`/op100/day/${r.day}`}>
                <b>Day {r.day_no}{r.is_mock ? ' · Mock' : ''}</b>
                <span className="small muted num">{shortDate(r.day)} · {state}</span>
              </Link>
              {r.completed && <b className="num">{r.score}/{r.total}</b>}
              {r.completed && <ShareDay day={r.day} compact />}
            </li>
          );
        })}
      </ul>
      {rows.length > 7 && <button className="btn btn-ghost btn-sm btn-block" onClick={() => setAll((x) => !x)}>{all ? 'Show fewer' : `Show all ${rows.length} days`}</button>}
    </section>
  );
}

function Board({ tier }: { tier: Tier }) {
  const [kind, setKind] = useState<'today' | 'overall' | 'streak'>('today');
  const q = useCached(`op100:board:${kind}`, () => loadBoard(kind));
  const rows: BoardRow[] | null = q.data ? q.data.rows : q.error ? [] : null;
  return (
    <section className="card stack-sm" aria-labelledby="h-board">
      <h2 id="h-board">{TIER_LABEL[tier]} leaderboard</h2>
      <Tabs value={kind} onChange={setKind} label="Leaderboard" items={[{ value: 'today', label: 'Today' }, { value: 'overall', label: 'Overall' }, { value: 'streak', label: 'Streak' }]} />
      {rows === null ? <div className="skeleton" style={{ height: 120 }} />
        : !rows.length ? <p className="small muted">{kind === 'today' ? 'Nobody has finished today\'s set yet. Be first.' : 'No one here yet.'}</p>
        : <ol className="op-board">{rows.map((r, i) => (
            <li key={i} className={r.me ? 'me' : ''}><span className="num">{r.rank}</span><b>{r.name}{r.me ? ' (you)' : ''}</b><span className="num small">{r.detail}</span></li>
          ))}</ol>}
    </section>
  );
}

function ExcuseSheet({ open, onClose, onSent, onlyDay }: { open: boolean; onClose: () => void; onSent: () => void; onlyDay?: string }) {
  const t = todayLagos();
  const y = new Date(Date.now() - 86400000).toLocaleDateString('en-CA', { timeZone: 'Africa/Lagos' });
  const [day, setDay] = useState(onlyDay ?? t);
  const [reason, setReason] = useState('illness');
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);
  const send = async () => {
    setBusy(true);
    try {
      const r = await requestExcuse(day, reason, note);
      toast(r.withdrawn ? 'That was a 4th excuse, so you have been withdrawn from the race.'
        : onlyDay ? 'Excuse sent. If it is approved, you are back in the race.' : 'Excuse sent. The founder will review it.');
      onClose(); onSent();
    } catch (e) { toast(friendlyError(e)); } finally { setBusy(false); }
  };
  return (
    <Sheet open={open} onClose={onClose} label="Send an excuse">
      <div className="sheet-body stack-sm">
        <h3>Send an excuse</h3>
        <p className="small muted">For illness, a school exam or a family emergency. 3 excuses at most; a 4th request withdraws you.</p>
        {onlyDay ? <p className="small"><b>For {shortDate(onlyDay)}.</b> If the founder approves it, you are back in the race.</p> : (
          <div className="chip-row">
            <button className="chip" aria-pressed={day === t} onClick={() => setDay(t)}>Today</button>
            <button className="chip" aria-pressed={day === y} onClick={() => setDay(y)}>Yesterday</button>
          </div>)}
        <div className="chip-row">{REASONS.map((r) => <button key={r.id} className="chip" aria-pressed={reason === r.id} onClick={() => setReason(r.id)}>{r.label}</button>)}</div>
        <textarea className="input" rows={3} maxLength={500} placeholder="A short note (optional)" value={note} onChange={(e) => setNote(e.target.value)} />
        <button className="btn btn-accent btn-block" disabled={busy} onClick={send}>{busy ? 'Sending…' : 'Send excuse'}</button>
      </div>
    </Sheet>
  );
}

function UpgradeSheet({ open, onClose, info }: { open: boolean; onClose: () => void; info: Info }) {
  const me = info.me!;
  const missing = ALL.filter((c) => !me.subjects.includes(c));
  const [add, setAdd] = useState<string[]>([]);
  const [busy, setBusy] = useState(false);
  const priceType = info.member ? 'member' : 'public';
  const cost = useMemo(() => add.length * info.prices.upgrade_per_subject[priceType], [add, info, priceType]);
  const go = async () => {
    setBusy(true);
    try {
      if (info.ultimate || info.admin) { await joinFree([...me.subjects, ...add]); location.reload(); return; }
      const r = await checkout('upgrade', add);
      if (r.authorization_url) location.href = r.authorization_url;
    } catch (e) { toast(friendlyError(e)); setBusy(false); }
  };
  return (
    <Sheet open={open} onClose={onClose} label="Add a subject">
      <div className="sheet-body stack-sm">
        <h3>Add a subject</h3>
        <p className="small muted">Your 100 a day is re-split across all your subjects from tomorrow, and you move up a tier.</p>
        <div className="op-subjects">
          {missing.map((c) => (
            <button key={c} className={`op-subj${add.includes(c) ? ' on' : ''}`} disabled={!add.includes(c) && me.subjects.length + add.length >= 4}
              onClick={() => setAdd((a) => (a.includes(c) ? a.filter((x) => x !== c) : [...a, c]))}>{subjectName(c)}</button>
          ))}
        </div>
        <button className="btn btn-accent btn-block" disabled={busy || !add.length} onClick={go}>
          {busy ? 'Please wait…' : info.ultimate || info.admin ? 'Add free' : `Pay ${naira(cost)} and add`}
        </button>
      </div>
    </Sheet>
  );
}

// ───────────────────────── Out / finished ─────────────────────────
const RULE_REMOVALS = ['missed_3_days_in_a_week', 'unfinished_set_at_sunday_deadline'];

function Out({ info }: { info: Info }) {
  const me = info.me!;
  const [busy, setBusy] = useState(false);
  const [excuse, setExcuse] = useState(false);
  const [sent, setSent] = useState(false);
  // Removed at 00:05 today for yesterday: the "day after" excuse for yesterday is still open, and approval reinstates.
  const removalDay = me.removed_on ? new Date(new Date(`${me.removed_on}T12:00:00+01:00`).getTime() - 86400000).toLocaleDateString('en-CA', { timeZone: 'Africa/Lagos' }) : '';
  const canExcuse = me.status === 'removed' && RULE_REMOVALS.includes(me.removal_reason ?? '') && me.removed_on === todayLagos();
  const cost = me.subjects.length * info.prices.reentry_per_subject;
  const back = async () => {
    setBusy(true);
    try {
      if (info.ultimate || info.admin) { await joinFree(me.subjects); location.reload(); return; }
      const r = await checkout('reentry', me.subjects);
      if (r.authorization_url) location.href = r.authorization_url;
    } catch (e) { toast(friendlyError(e)); setBusy(false); }
  };
  return (
    <section className="card stack-sm op-out">
      <h2>You are out of the race</h2>
      <p>{REMOVAL_TEXT[me.removal_reason ?? ''] ?? 'You left the race.'}{me.removed_on ? ` (${shortDate(me.removed_on)})` : ''}</p>
      {canExcuse && (
        <div className="op-nudge small stack-sm">
          <p><b>Were you ill, writing a school exam or dealing with a family emergency on {shortDate(removalDay)}?</b> Send an excuse today. If the founder approves it, you are back in the race without paying.</p>
          <button className="btn btn-sm" disabled={sent} onClick={() => setExcuse(true)}>{sent ? 'Excuse sent, waiting for approval' : `Send an excuse for ${shortDate(removalDay)}`}</button>
        </div>
      )}
      <p className="small muted">Your past results are safe. Come back now and you start from today; the days you missed are not added.</p>
      <button className="btn btn-accent btn-block" disabled={busy} onClick={back}>
        {busy ? 'Please wait…' : info.ultimate || info.admin ? 'Re-enter free' : `Re-enter · ${naira(cost)} (${naira(info.prices.reentry_per_subject)} per subject)`}
      </button>
      {!info.member && !info.ultimate && (
        <p className="small">Need more structure than daily practice? <a className="gold-link" href="https://techmedng.com/utme-2027" target="_blank" rel="noopener">TECHMED classes</a> teach every topic live.</p>
      )}
      {canExcuse && <ExcuseSheet open={excuse} onClose={() => setExcuse(false)} onSent={() => setSent(true)} onlyDay={removalDay} />}
    </section>
  );
}

function Finished({ info }: { info: Info }) {
  return (
    <section className="card stack-sm op-out">
      <h2>You finished Operation 100</h2>
      <p>{info.counter.still_in} students made it to Day 100. You are one of them. Go and write that exam.</p>
    </section>
  );
}

/** The attempt for this set already on the phone, if any (newest first). */
async function localAttempt(assessmentId: string) {
  const list = await db.attempts.where('status').equals('in_progress').toArray();
  return list.filter((a) => a.assessment_id === assessmentId).sort((a, b) => b.updated_at - a.updated_at)[0];
}

/**
 * Save today's set on the phone while there is data, so it can be answered later without data (on the bus, with
 * the data off at night). Answers stay on the phone and are sent automatically as soon as there is a connection.
 * Daily sets are untimed, so saving early costs nothing. The set counts when the server receives it, so the
 * student is told to reconnect before 11:59 pm.
 */
function SaveOffline({ d, onSaved }: { d: Day; onSaved: () => void }) {
  const [saved, setSaved] = useState<boolean | null>(null);
  const [busy, setBusy] = useState(false);
  useEffect(() => { if (d.assessment_id) localAttempt(d.assessment_id).then((a) => setSaved(!!a)); }, [d.assessment_id]);
  if (saved === null || !d.assessment_id) return null;
  if (saved) return <p className="small muted op-offline-ok"><IcCheck aria-hidden="true" className="op-inline-ic" /> Saved on this phone: you can answer it without data. Connect before 11:59 pm so it is sent in time.</p>;
  const save = async () => {
    setBusy(true);
    try {
      await startAssessment(d.assessment_id!, `Operation 100 · Day ${d.day_no}`);
      const paper = await db.papers.get(d.assessment_id!);           // diagrams: the service worker keeps them
      const imgs = [...new Set((paper?.questions ?? []).map((q) => q.media_url).filter((u): u is string => !!u && u.startsWith('/qimg/')))];
      await Promise.all(imgs.map((u) => fetch(u).catch(() => null)));
      await import('../../lib/render').then((m) => m.warmMath()).catch(() => {}); // maths fonts for offline
      setSaved(true); onSaved();
      toast('Saved. You can answer today’s set without data.');
    } catch (e) { toast(friendlyError(e)); } finally { setBusy(false); }
  };
  return <button className="btn btn-ghost btn-block" disabled={busy || !navigator.onLine} onClick={save}>{busy ? 'Saving…' : 'Save for offline (answer without data)'}</button>;
}
