import { useEffect, useMemo, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { startAssessment } from '../../lib/session';
import { friendlyError } from '../../lib/supabase';
import { subjectName } from '../../lib/subjects';
import { Sheet, Tabs, toast } from '../../ui/components';
import { IcBack, IcCheck, IcFlame, IcLock, IcTrophy } from '../../ui/icons';
import {
  acceptRules, checkout, joinFree, loadBoard, loadInfo, loadToday, naira, REASONS, REMOVAL_TEXT, requestExcuse, RULES,
  shortDate, TIER_LABEL, tierFor, timeLagos, type BoardRow, type Day, type Info, type Tier, type Today,
} from './api';
import './op100.css';

const ALL = ['ENG', 'MTH', 'PHY', 'CHM', 'BIO'];
const UTME_START = new Date('2027-03-15T08:30:00+01:00').getTime();

/** Operation 100: join, today's set, catch-up, the week, the race and the tier leaderboard. */
export default function Op100() {
  const [info, setInfo] = useState<Info | null | undefined>(undefined);
  const [today, setToday] = useState<Today | null>(null);
  const [err, setErr] = useState('');
  const reload = () => {
    loadInfo().then(async (i) => {
      setInfo(i);
      if (i.me) setToday(await loadToday());
    }).catch((e) => { setErr(friendlyError(e)); setInfo((x) => x ?? null); });
  };
  useEffect(reload, []);

  if (info === undefined) return <div className="page op"><div className="skeleton" style={{ height: 200 }} /><div className="skeleton" style={{ height: 320 }} /></div>;
  if (!info) return <div className="page op"><p className="card">{err || 'Operation 100 opens when you are online.'}</p></div>;

  return (
    <div className="page op">
      <nav className="crumbs-lite"><Link to="/" className="icon-btn" aria-label="Back home"><IcBack /></Link></nav>
      <Hero info={info} />
      {!info.me ? <Join info={info} onDone={reload} />
        : info.me.status === 'active' && today ? <Race info={info} t={today} onChange={reload} />
        : info.me.status === 'finished' ? <Finished info={info} />
        : info.me.status !== 'active' ? <Out info={info} /> : <div className="skeleton" style={{ height: 240 }} />}
    </div>
  );
}

function Countdown() {
  const [now, setNow] = useState(Date.now());
  useEffect(() => { const t = setInterval(() => setNow(Date.now()), 1000); return () => clearInterval(t); }, []);
  const left = Math.max(0, UTME_START - now);
  const d = Math.floor(left / 86400000), h = Math.floor(left / 3600000) % 24, m = Math.floor(left / 60000) % 60, s = Math.floor(left / 1000) % 60;
  const pad = (n: number) => String(n).padStart(2, '0');
  return (
    <div className="op-count" role="timer" aria-label={`${d} days to UTME`}>
      <div><b className="num">{d}</b><span>days</span></div>
      <div><b className="num">{pad(h)}</b><span>hrs</span></div>
      <div><b className="num">{pad(m)}</b><span>min</span></div>
      <div><b className="num">{pad(s)}</b><span>sec</span></div>
    </div>
  );
}

function Hero({ info }: { info: Info }) {
  const c = info.counter;
  return (
    <header className="op-hero">
      <p className="op-kicker">OPERATION 100 · UTME 2027</p>
      <h1>10,000 questions. 100 days.</h1>
      <p className="op-sub">Not everyone will make it to Day 100.</p>
      <Countdown />
      <p className="op-race num">
        {c.day_no > 0 ? <>Day {c.day_no} of {c.days_total} · </> : <>Day 1 is Sat 5 Dec · </>}
        {c.started > 0 ? <>{c.still_in} of {c.started} still in the race</> : <>be among the first in</>}
      </p>
    </header>
  );
}

// ───────────────────────── Join ─────────────────────────
function Join({ info, onDone }: { info: Info; onDone: () => void }) {
  const [subjects, setSubjects] = useState<string[]>(['ENG', 'PHY', 'CHM', 'BIO']);
  const [ticked, setTicked] = useState<Set<string>>(new Set());
  const [busy, setBusy] = useState(false);
  const priceType = info.member ? 'member' : 'public';
  const price = (n: number) => info.prices[priceType][String(n)];
  const n = subjects.length;
  const allTicked = RULES.every((r) => ticked.has(r.id));
  const toggle = (c: string) => setSubjects((s) => (s.includes(c) ? s.filter((x) => x !== c) : s.length < 4 ? [...s, c] : s));
  const tick = (id: string) => setTicked((s) => { const x = new Set(s); if (x.has(id)) x.delete(id); else x.add(id); return x; });

  const join = async () => {
    if (!n) return toast('Choose at least one subject.');
    if (!allTicked) return toast('Tick every rule to continue.');
    setBusy(true);
    try {
      await acceptRules(RULES.map((r) => r.id));
      if (info.ultimate) { await joinFree(subjects); toast('You are in. Welcome to Operation 100.'); onDone(); return; }
      const r = await checkout('join', subjects);
      if (r.free) { await joinFree(subjects); onDone(); return; }
      location.href = r.authorization_url!;
    } catch (e) { toast(friendlyError(e)); setBusy(false); }
  };

  return (
    <>
      <section className="card stack-sm" aria-labelledby="h-how">
        <h2 id="h-how">How it works</h2>
        <ul className="op-list">
          <li><b>Exactly 100 questions a day</b>, whether you take 1 subject or 4. Never 300.</li>
          <li>Past JAMB questions in your class topic order, then mixed exam-mode sets from Day 71.</li>
          <li>After every set you see your score, strongest and weakest topics, and the explanation for every question.</li>
          <li>Full UTME mock on 12 Dec, 9 Jan, 13 Feb, 6 Mar and 13 Mar. It replaces that day's set.</li>
          <li>A leaderboard for your tier, a daily spotlight, and recognition for everyone who shows up on time.</li>
        </ul>
      </section>

      <section className="card stack-sm" aria-labelledby="h-subj">
        <h2 id="h-subj">Choose your subjects</h2>
        <div className="op-subjects">
          {ALL.map((c) => (
            <button key={c} type="button" className={`op-subj${subjects.includes(c) ? ' on' : ''}`} aria-pressed={subjects.includes(c)} onClick={() => toggle(c)}>
              {subjects.includes(c) && <IcCheck aria-hidden="true" />}{subjectName(c)}
            </button>
          ))}
        </div>
        {n > 0 && <p className="op-split small muted num">{n} subject{n > 1 ? 's' : ''} → {n === 4 ? '25 each' : n === 3 ? '34 + 33 + 33' : n === 2 ? '50 each' : '100'} a day</p>}
        <div className="op-tiers">
          {[4, 3, 2, 1].map((k) => (
            <div key={k} className={`op-tier t-${tierFor(k)}${n === k ? ' on' : ''}`}>
              <b>{TIER_LABEL[tierFor(k)]}</b><span>{k} subject{k > 1 ? 's' : ''}</span>
              <span className="num">{info.ultimate ? 'Free' : naira(price(k))}</span>
            </div>
          ))}
        </div>
        {!info.ultimate && n > 0 && n < 4 && (
          <p className="op-nudge small">Diamond (all four) is the full 10,000, the full UTME mock and the top leaderboard, for only {naira(price(4) - price(n))} more.</p>
        )}
        <p className="small muted">
          {info.ultimate ? 'You are on TECHMED Ultimate: Operation 100 is free for you.'
            : info.member ? 'TECHMED class price applied.'
            : <>TECHMED class students pay less ({naira(info.prices.member['4'])} for all four). <a className="gold-link" href="https://techmedng.com/utme-2027" target="_blank" rel="noopener">See the classes</a></>}
        </p>
      </section>

      <section className="card stack-sm" aria-labelledby="h-rules">
        <h2 id="h-rules">The rules (tick each one)</h2>
        {RULES.map((r) => (
          <label key={r.id} className={`op-rule${ticked.has(r.id) ? ' on' : ''}`}>
            <input type="checkbox" checked={ticked.has(r.id)} onChange={() => tick(r.id)} />
            <span><b>{r.title}</b><span className="small muted">{r.text}</span></span>
          </label>
        ))}
      </section>

      <div className="op-cta">
        <button className="btn btn-accent btn-lg btn-block" disabled={busy || !n || !allTicked} onClick={join}>
          {busy ? 'Please wait…' : info.ultimate ? 'Join free' : `Join ${TIER_LABEL[tierFor(n || 1)]} · ${naira(price(n || 1))}`}
        </button>
        {!allTicked && <p className="small muted center">Tick all {RULES.length} rules to continue.</p>}
      </div>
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
    try { nav(`/cbt/${await startAssessment(d.assessment_id, `Operation 100 · Day ${d.day_no}`)}`); }
    catch (e) { toast(friendlyError(e)); }
  };

  return (
    <>
      <section className="op-me">
        <span className={`op-badge t-${me.tier}`}><IcTrophy aria-hidden="true" />{TIER_LABEL[me.tier]}</span>
        <div className="op-stats num">
          <div><b>{t.streak ?? 0}</b><span><IcFlame aria-hidden="true" /> streak</span></div>
          <div><b>{t.days_done ?? 0}</b><span>days done</span></div>
          <div><b>{(t.questions_answered ?? 0).toLocaleString()}</b><span>questions</span></div>
        </div>
      </section>

      {t.today && <DayCard d={t.today} label="Today" onOpen={open} />}
      {!t.today && <p className="card">Your race starts on {shortDate(me.joined_on)}. Day 1 sets open at 6:00 am.</p>}

      {!!t.catch_up?.length && (
        <section className="stack-sm" aria-labelledby="h-catch">
          <h2 id="h-catch" className="op-h2">Catch up</h2>
          {t.catch_up.map((d) => <DayCard key={d.day} d={d} label={shortDate(d.day)} onOpen={open} catchUp />)}
        </section>
      )}

      <section className="card stack-sm" aria-labelledby="h-week">
        <div className="row-between"><h2 id="h-week">This week</h2>
          <span className={`small num ${(t.misses_this_week ?? 0) >= (t.miss_limit ?? 2) ? 'op-warn' : 'muted'}`}>{t.misses_this_week ?? 0} of {t.miss_limit ?? 2} misses used</span></div>
        <div className="op-week">
          {(t.week ?? []).map((w) => (
            <div key={w.day} className={`op-dot ${w.on_time ? 'ok' : w.completed ? 'late' : w.excuse === 'approved' ? 'exc' : w.day < todayLagos() ? 'miss' : ''}`}>
              <span>{new Date(`${w.day}T12:00:00+01:00`).toLocaleDateString('en-NG', { weekday: 'narrow' })}</span>
            </div>
          ))}
        </div>
        <p className="small muted">Green on time · amber caught up (still a miss) · red missed · blue excused. Missed sets close Sunday 11:59 pm.</p>
        <div className="row op-actions">
          <button className="btn btn-sm" onClick={() => setExcuse(true)} disabled={(t.excuses_left ?? 0) <= 0}>Send an excuse ({t.excuses_left ?? 0} left)</button>
          {me.subjects.length < 4 && <button className="btn btn-sm" onClick={() => setUpgrade(true)}>Add a subject</button>}
        </div>
      </section>

      <Board tier={me.tier} />
      <ExcuseSheet open={excuse} onClose={() => setExcuse(false)} onSent={onChange} />
      <UpgradeSheet open={upgrade} onClose={() => setUpgrade(false)} info={info} />
    </>
  );
}

const todayLagos = () => new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Lagos' });

function DayCard({ d, label, onOpen, catchUp }: { d: Day; label: string; onOpen: (d: Day) => void; catchUp?: boolean }) {
  const locked = Date.now() < new Date(d.opens_at).getTime();
  return (
    <section className={`card op-day${d.completed ? ' done' : ''}`}>
      <div className="grow">
        <p className="eyebrow">{label} · Day {d.day_no}{d.is_mock ? ' · UTME mock' : ''}</p>
        <h3 className="num">{d.completed ? `${d.score}/${d.total}${d.on_time ? '' : ' · caught up'}` : `${d.total ?? 100} questions`}</h3>
        <p className="small muted">
          {d.completed ? (d.on_time ? 'Done on time.' : 'Cleared, but counted as a miss.')
            : d.excuse === 'pending' ? 'Excuse sent, waiting for approval.'
            : locked ? `Opens at ${timeLagos(d.opens_at)}.`
            : catchUp ? `Finish by ${shortDate(d.catch_up_until.slice(0, 10))} 11:59 pm.` : 'Answer every question and submit by 11:59 pm.'}
          {d.review_count > 0 && !d.completed ? ` Includes ${d.review_count} Review questions.` : ''}
        </p>
      </div>
      {d.completed
        ? <Link className="btn btn-sm" to={`/op100/day/${d.day}`}>See report</Link>
        : <button className="btn btn-accent" disabled={locked} onClick={() => onOpen(d)}>{locked ? <IcLock aria-hidden="true" /> : d.in_progress_attempt ? 'Continue' : 'Start'}</button>}
    </section>
  );
}

function Board({ tier }: { tier: Tier }) {
  const [kind, setKind] = useState<'today' | 'overall' | 'streak'>('today');
  const [rows, setRows] = useState<BoardRow[] | null>(null);
  useEffect(() => { setRows(null); loadBoard(kind).then((b) => setRows(b.rows)).catch(() => setRows([])); }, [kind]);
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

function ExcuseSheet({ open, onClose, onSent }: { open: boolean; onClose: () => void; onSent: () => void }) {
  const t = todayLagos();
  const y = new Date(Date.now() - 86400000).toLocaleDateString('en-CA', { timeZone: 'Africa/Lagos' });
  const [day, setDay] = useState(t);
  const [reason, setReason] = useState('illness');
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);
  const send = async () => {
    setBusy(true);
    try {
      const r = await requestExcuse(day, reason, note);
      toast(r.withdrawn ? 'That was a 4th excuse, so you have been withdrawn from the race.' : 'Excuse sent. The founder will review it.');
      onClose(); onSent();
    } catch (e) { toast(friendlyError(e)); } finally { setBusy(false); }
  };
  return (
    <Sheet open={open} onClose={onClose} label="Send an excuse">
      <div className="sheet-body stack-sm">
        <h3>Send an excuse</h3>
        <p className="small muted">For illness, a school exam or a family emergency. 3 excuses at most; a 4th request withdraws you.</p>
        <div className="chip-row">
          <button className="chip" aria-pressed={day === t} onClick={() => setDay(t)}>Today</button>
          <button className="chip" aria-pressed={day === y} onClick={() => setDay(y)}>Yesterday</button>
        </div>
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
      if (info.ultimate) { await joinFree([...me.subjects, ...add]); location.reload(); return; }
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
          {busy ? 'Please wait…' : info.ultimate ? 'Add free' : `Pay ${naira(cost)} and add`}
        </button>
      </div>
    </Sheet>
  );
}

// ───────────────────────── Out / finished ─────────────────────────
function Out({ info }: { info: Info }) {
  const me = info.me!;
  const [busy, setBusy] = useState(false);
  const cost = me.subjects.length * info.prices.reentry_per_subject;
  const back = async () => {
    setBusy(true);
    try {
      if (info.ultimate) { await joinFree(me.subjects); location.reload(); return; }
      const r = await checkout('reentry', me.subjects);
      if (r.authorization_url) location.href = r.authorization_url;
    } catch (e) { toast(friendlyError(e)); setBusy(false); }
  };
  return (
    <section className="card stack-sm op-out">
      <h2>You are out of the race</h2>
      <p>{REMOVAL_TEXT[me.removal_reason ?? ''] ?? 'You left the race.'}{me.removed_on ? ` (${shortDate(me.removed_on)})` : ''}</p>
      <p className="small muted">Your past results are safe. Come back now and you start from today; the days you missed are not added.</p>
      <button className="btn btn-accent btn-block" disabled={busy} onClick={back}>
        {busy ? 'Please wait…' : info.ultimate ? 'Re-enter free' : `Re-enter · ${naira(cost)} (${naira(info.prices.reentry_per_subject)} per subject)`}
      </button>
      {!info.member && !info.ultimate && (
        <p className="small">Need more structure than daily practice? <a className="gold-link" href="https://techmedng.com/utme-2027" target="_blank" rel="noopener">TECHMED classes</a> teach every topic live.</p>
      )}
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
