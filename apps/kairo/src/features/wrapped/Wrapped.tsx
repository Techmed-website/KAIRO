import { useCallback, useEffect, useMemo, useRef, useState, type CSSProperties, type ReactNode } from 'react';
import { Link, useNavigate, useParams } from 'react-router-dom';
import { Rich } from '../../lib/render';
import { friendlyError } from '../../lib/supabase';
import { music, sfx, unlockSound } from '../../lib/sound';
import { Spinner, toast } from '../../ui/components';
import { SoundButton } from '../../ui/SoundButton';
import { copyText } from '../op100/share';
import { loadMyWrapped, shareUrl, wrappedEvent, type MyWrapped, type WrappedData } from './api';
import { C, daysTo, dateLong, fmt, hourLabel, mins, shortDate, TYPES, traits, typeTitle } from './copy';
import { bestSubject, shareWrapped } from './shareCard';
import './wrapped.css';

/**
 * /wrapped (and /wrapped/:season): the student's year as a story, told in chapters.
 * Tap right or left (or the arrows on a big screen), hold to pause. On a phone it fills the screen; on a tablet or
 * laptop it sits in a phone-shaped frame in the middle, like a story should.
 */
type Tone = 'navy' | 'gold' | 'cream' | 'blue' | 'green' | 'plum' | 'night' | 'ink';
interface Slide { key: string; tone: Tone; ms?: number; body: ReactNode }
const DEFAULT_MS = 7000;

export default function Wrapped() {
  const { season } = useParams();
  const nav = useNavigate();
  const [w, setW] = useState<MyWrapped | null>(null);
  const [err, setErr] = useState('');
  useEffect(() => { loadMyWrapped(season).then(setW).catch((e) => setErr(friendlyError(e))); }, [season]);
  const close = () => nav('/');

  if (err) return <Message onClose={close}><h1>Could not open your story</h1><p>{err}</p></Message>;
  if (!w) return <Spinner label="Opening your story" />;
  if (w.status === 'sign_in') return <Message onClose={close}><h1>Sign in to see your story</h1><Link className="btn btn-accent" to="/signin">Sign in</Link></Message>;
  if (w.status === 'none') return <Message onClose={close}><h1>No story yet</h1><p>Keep practising. Your story will be here when it drops.</p></Message>;
  if (w.status === 'not_yet' || w.status === 'ended') return (
    <Message onClose={close}>
      <p className="wr-eyebrow">{w.title}</p>
      {w.status === 'not_yet'
        ? <><h1>Drops {dateLong(w.live_from.slice(0, 10))}</h1><p>Every question you answer before then is part of your story. Make it a good one.</p></>
        : <><h1>This story has ended</h1><p>The next one is the UTME Season Recap. Keep building.</p></>}
      <Link className="btn btn-accent" to="/practice">Practise now</Link>
    </Message>
  );
  if (w.status === 'empty') return (
    <Message onClose={close}>
      <p className="wr-eyebrow">{w.title}</p>
      <h1>{C.emptyTitle(w.name)}</h1><p>{C.emptySub}</p>
      <Link className="btn btn-accent" to="/quizzes">Play today’s Builder quiz</Link>
    </Message>
  );
  if (w.status !== 'live' && w.status !== 'preview') return null;
  if (!w.data) return <Message onClose={close}><h1>No story yet</h1></Message>;
  return <Story d={w.data} code={w.share_code} refCode={w.ref_code ?? null} preview={w.status === 'preview'} />;
}

function Message({ children, onClose }: { children: ReactNode; onClose: () => void }) {
  return (
    <div className="wr-stage" data-tone="navy">
      <div className="wr wr-navy">
        <div className="wr-top"><span className="wr-brand">KAIRO</span><button className="wr-icon" aria-label="Close" onClick={onClose}>✕</button></div>
        <div className="wr-msg">{children}</div>
      </div>
    </div>
  );
}

// ───────────────────────── the player ─────────────────────────
/** The music for each slide: 0 a soft pad … 3 the full beat. Dark slides close the filter; the suspense slide builds. */
const CUES: Record<string, number> = { cover: 1, first: 1, 'first-numbers': 2, volume: 2, climb: 3, habit: 2, builder: 3, subjects: 3, growth: 3,
  toughest: 1, topics: 2, time: 1, rank: 3, suspense: 0, type: 3, goal: 2, move: 2, share: 2 };
const CONFETTI = Array.from({ length: 34 }, (_, n) => ({
  '--x': `${(n * 37) % 100}%`, '--d': `${(n % 7) * 0.09}s`, '--r': `${(n * 53) % 360}deg`, '--dx': `${((n * 29) % 60) - 30}px`, '--t': `${2.4 + (n % 5) * 0.3}s`,
  '--c': ['#c9a227', '#f8f9fa', '#ecc64a', '#6fb6e8', '#9ff0cf'][n % 5] }) as CSSProperties);

function Story({ d, code, refCode, preview }: { d: WrappedData; code: string | null; refCode: string | null; preview: boolean }) {
  const nav = useNavigate();
  const slides = useMemo(() => buildSlides(d, code, refCode), [d, code, refCode]);
  const [i, setI] = useState(0);
  const [held, setHeld] = useState(false);
  const [paused, setPaused] = useState(false);
  const [t, setT] = useState(0);
  const [sharing, setSharing] = useState(false);
  const downAt = useRef(0);
  const last = slides.length - 1;
  const s = slides[i];
  const ms = s.ms ?? DEFAULT_MS;
  const url = code ? shareUrl(code, refCode) : `${location.origin}/welcome`;
  const prevTone = useRef(s.tone);
  const [fromTone, setFromTone] = useState<string | null>(null);
  useEffect(() => {
    if (prevTone.current !== s.tone) setFromTone(prevTone.current);
    prevTone.current = s.tone;
    // Sound: each slide sets how full the music is; the reveal gets its own moment.
    music.play(CUES[s.key] ?? 2, { dark: s.tone === 'night' || s.key === 'toughest', rise: s.key === 'suspense' });
    if (s.key === 'type') sfx.reveal(); else if (i > 0) sfx.swish();
  }, [i]); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => () => music.stop(), []);

  useEffect(() => { if (!preview) wrappedEvent(d.season, 'viewed'); }, [d.season, preview]);
  useEffect(() => { if (i === last && !preview) wrappedEvent(d.season, 'completed'); }, [i, last, d.season, preview]);
  const go = useCallback((n: number) => { setT(0); setI((cur) => Math.max(0, Math.min(last, cur + n))); }, [last]);

  const stopped = held || paused || sharing || i === last;
  useEffect(() => {
    if (stopped) return;
    const id = setInterval(() => setT((x) => x + 100), 100);
    return () => clearInterval(id);
  }, [stopped, i]);
  useEffect(() => { if (t >= ms) go(1); }, [t, ms, go]);
  useEffect(() => {
    const k = (e: KeyboardEvent) => {
      if (e.key === 'ArrowRight') go(1); else if (e.key === 'ArrowLeft') go(-1);
      else if (e.key === ' ') { e.preventDefault(); setPaused((p) => !p); } else if (e.key === 'Escape') nav('/');
    };
    window.addEventListener('keydown', k); return () => window.removeEventListener('keydown', k);
  }, [go, nav]);

  const share = async () => {
    setSharing(true);
    try {
      const r = await shareWrapped(d, url);
      if (r !== 'cancelled' && code) wrappedEvent(d.season, 'shared');
      if (r === 'copied') toast('Image saved and caption copied. Post it on your WhatsApp Status.');
    } finally { setSharing(false); }
  };
  const onDown = () => { downAt.current = Date.now(); setHeld(true); };
  const onUp = (side: 'l' | 'r') => {
    const long = Date.now() - downAt.current > 300;
    setHeld(false);
    if (!long) go(side === 'l' ? -1 : 1);
  };

  return (
    <div className="wr-stage" data-tone={s.tone} onPointerDownCapture={unlockSound}>
      {i > 0 && <button className="wr-arrow wr-arrow-l" aria-label="Previous" onClick={() => go(-1)}>‹</button>}
      <div className={`wr wr-${s.tone}`} role="region" aria-roledescription="story" aria-label={d.title}>
        {fromTone && fromTone !== s.tone && <div className={`wr wr-prev wr-${fromTone}`} key={`p${i}`} aria-hidden="true" />}
        {s.key === 'type' && <div className="wr-confetti" aria-hidden="true">{CONFETTI.map((st, n) => <i key={n} style={st} />)}</div>}
        <div className="wr-bars" aria-hidden="true">
          {slides.map((x, n) => <i key={x.key}><b style={{ width: n < i ? '100%' : n === i ? `${i === last ? 100 : Math.min(100, (t / ms) * 100)}%` : '0%' }} /></i>)}
        </div>
        <div className="wr-top">
          <span className="wr-brand">KAIRO WRAPPED{preview ? ' · preview' : ''}</span>
          <span className="wr-tools">
            {i < last && <button className="wr-icon" aria-label={paused ? 'Play' : 'Pause'} onClick={() => setPaused((p) => !p)}>{paused ? '▶' : '❚❚'}</button>}
            <SoundButton className="wr-icon" />
            <button className="wr-icon" aria-label="Share my story" onClick={share} disabled={sharing}>↗</button>
            <button className="wr-icon" aria-label="Close your story" onClick={() => nav('/')}>✕</button>
          </span>
        </div>
        <div className="wr-body" key={s.key} aria-live="polite">{s.body}</div>
        {i < last && (
          <>
            <button className="wr-tap wr-tap-l" aria-label="Previous" onPointerDown={onDown} onPointerUp={() => onUp('l')} onPointerLeave={() => setHeld(false)} onContextMenu={(e) => e.preventDefault()} />
            <button className="wr-tap wr-tap-r" aria-label="Next" onPointerDown={onDown} onPointerUp={() => onUp('r')} onPointerLeave={() => setHeld(false)} onContextMenu={(e) => e.preventDefault()} />
          </>
        )}
        {i === last && i > 0 && <button className="wr-back" onClick={() => go(-1)}>‹ Back</button>}
        {preview && i === 0 && <p className="wr-preview-note">Founder preview with your real numbers. Students see theirs when it goes live.</p>}
      </div>
      {i < last && <button className="wr-arrow wr-arrow-r" aria-label="Next" onClick={() => go(1)}>›</button>}
    </div>
  );
}

// ───────────────────────── pieces ─────────────────────────
/** A number that counts up when its slide appears (shown at once for people who prefer less motion). */
function Count({ to, format = fmt, ms = 1100 }: { to: number; format?: (n: number) => string; ms?: number }) {
  const [n, setN] = useState(() => (matchMedia('(prefers-reduced-motion: reduce)').matches ? to : 0));
  useEffect(() => {
    if (matchMedia('(prefers-reduced-motion: reduce)').matches) { setN(to); return; }
    let raf = 0; const t0 = performance.now();
    const tick = (now: number) => {
      const p = Math.min(1, (now - t0) / ms);
      setN(Math.round(to * (1 - Math.pow(1 - p, 3))));
      if (p < 1) raf = requestAnimationFrame(tick);
    };
    raf = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(raf);
  }, [to, ms]);
  return <>{format(n)}</>;
}
const Stat = ({ big, small }: { big: ReactNode; small: string }) => <div className="wr-stat"><b>{big}</b><span>{small}</span></div>;
const Row = ({ label, value }: { label: string; value: string }) => <div className="wr-li"><span>{label}</span><b>{value}</b></div>;
const Kicker = ({ children }: { children: ReactNode }) => <p className="wr-eyebrow">{children}</p>;
const Deco = ({ text }: { text: string }) => <span className="wr-deco" aria-hidden="true">{text}</span>;

/** The calendar, Monday to Sunday, so each row is a real week. */
function Calendar({ d }: { d: WrappedData }) {
  const start = d.calendar_start ?? addDays(d.period_end, -(d.calendar.length - 1));
  const offset = (new Date(`${start}T12:00:00+01:00`).getDay() + 6) % 7;
  const cells: (number | null)[] = [...Array(offset).fill(null), ...d.calendar];
  return (
    <div className="wr-cal-wrap">
      <div className="wr-cal wr-cal-head" aria-hidden="true">{['M', 'T', 'W', 'T', 'F', 'S', 'S'].map((x, n) => <span key={n}>{x}</span>)}</div>
      <div className="wr-cal" role="img" aria-label={`Practised on ${d.active_days} of ${d.days_in} days`}>
        {cells.map((c, n) => <i key={n} className={c == null ? 'blank' : `c${c}`} style={{ '--n': n } as CSSProperties} />)}
      </div>
      <ul className="wr-legend"><li><i className="c1" />Practised</li><li><i className="c2" />Streak saved</li><li><i className="c0" />Missed</li></ul>
    </div>
  );
}
const addDays = (iso: string, n: number) => { const x = new Date(`${iso}T12:00:00+01:00`); x.setDate(x.getDate() + n); return x.toISOString().slice(0, 10); };

// ───────────────────────── the chapters ─────────────────────────
function buildSlides(d: WrappedData, code: string | null, refCode: string | null): Slide[] {
  const out: Slide[] = [];
  const days = daysTo(d.utme_date);
  const best = bestSubject(d);
  const full = d.tier === 'full';

  // Cover
  out.push({ key: 'cover', tone: 'navy', ms: 6000, body: (
    <div className="wr-center">
      <Deco text={d.kind === 'season' ? '2027' : '2026'} />
      <Kicker>{C.eyebrow(d)}</Kicker>
      <h1 className="wr-h1">{d.name ? `${d.name}.` : 'Hey.'}</h1>
      <p className="wr-h3 wr-soft">{C.coverKicker(d)}</p>
      <p className="wr-sub">{fmt(d.days_in)} days · {fmt(d.questions)} questions · one story</p>
      <p className="wr-hint">Tap to begin  →</p>
    </div>) });

  // Chapter 1: day one
  out.push({ key: 'first', tone: 'cream', body: (
    <div className="wr-center">
      <Kicker>Chapter 1 · Day one</Kicker>
      <h2 className="wr-h2">{C.firstTitle(d)}</h2>
      <p className="wr-lead">{C.firstLine(d)}</p>
      {d.first && <p className={`wr-verdict ${d.first.ok ? 'ok' : 'no'}`}>{d.first.ok ? '✓' : '✗'} {C.firstResult(d.first.ok)}</p>}
    </div>) });

  if (!full) {
    out.push({ key: 'first-numbers', tone: 'gold', body: (
      <div className="wr-center">
        <Kicker>Your first numbers</Kicker>
        <div className="wr-grid">
          <Stat big={<Count to={d.questions} />} small="questions" /><Stat big={`${d.accuracy}%`} small="correct" />
          <Stat big={String(d.active_days)} small={d.active_days === 1 ? 'day' : 'days'} /><Stat big={mins(d.minutes)} small="studying" />
        </div>
        <p className="wr-sub">{C.starterLine}</p>
      </div>) });
  } else {
    // Volume
    out.push({ key: 'volume', tone: 'gold', body: (
      <div className="wr-center">
        <p className="wr-lead">{C.sinceThen}</p>
        <div className="wr-giant"><Count to={d.questions} /></div>
        <p className="wr-h3">questions.</p>
        <div className="wr-card wr-card-ink">{C.papers(d.questions)}</div>
        <div className="wr-row"><Stat big={mins(d.minutes)} small="of focused study" /><Stat big={<Count to={d.quizzes} />} small="quizzes and tests" /></div>
      </div>) });

    // Chapter 2: the climb
    const weeks = (d.weeks ?? []).filter((x, n, a) => n < a.length - 1 || x.n > 0 || a.length === 1);
    if (weeks.length >= 2) {
      const max = Math.max(1, ...weeks.map((x) => x.n));
      const top = weeks.reduce((a, x) => (x.n > a.n ? x : a), weeks[0]);
      out.push({ key: 'climb', tone: 'blue', body: (
        <div className="wr-center">
          <Kicker>Chapter 2 · The climb</Kicker>
          <h2 className="wr-h2">{C.climbTitle(weeks)}</h2>
          <div className="wr-weeks" role="img" aria-label={weeks.map((x) => `${shortDate(x.start)}: ${x.n} questions`).join(', ')}>
            {weeks.map((x, n) => (
              <div key={x.start} className={x === top ? 'on' : ''} style={{ '--n': n } as CSSProperties}>
                <em>{x.n ? fmt(x.n) : ''}</em><i style={{ height: `${Math.max(4, (x.n / max) * 100)}%` }} /><span>{shortDate(x.start)}</span>
              </div>
            ))}
          </div>
          <p className="wr-small">Questions per week, from the week you joined.</p>
          {d.best_day && <p className="wr-sub">{C.bestDay(d.best_day)}</p>}
        </div>) });
    }

    // Habit
    out.push({ key: 'habit', tone: 'cream', body: (
      <div className="wr-center">
        <Kicker>The habit</Kicker>
        <h2 className="wr-h2">{C.showedUp(d)}</h2>
        <Calendar d={d} />
        <div className="wr-row"><Stat big={String(d.longest_streak)} small="days, longest streak" /><Stat big={String(d.streak_saves)} small={d.streak_saves === 1 ? 'streak save' : 'streak saves'} /></div>
        <p className="wr-sub">{C.habitLine(d)}</p>
      </div>) });

    // Builder
    out.push({ key: 'builder', tone: 'navy', body: d.builder.played > 0 ? (
      <div className="wr-center">
        <Kicker>The daily Builder</Kicker>
        <h2 className="wr-h2">You played <span className="wr-gold"><Count to={d.builder.played} /></span> Builder quiz{d.builder.played === 1 ? '' : 'zes'}.</h2>
        <div className="wr-list">
          {d.builder.best_score != null && <Row label="Best score" value={`${d.builder.best_score}/${d.builder.best_total ?? 10}`} />}
          {d.builder.fastest_full_sec != null && <Row label="Fastest perfect score" value={`${Math.floor(d.builder.fastest_full_sec / 60)}:${String(d.builder.fastest_full_sec % 60).padStart(2, '0')}`} />}
          {d.builder.avg_pct != null && <Row label="Average score" value={`${d.builder.avg_pct}%`} />}
        </div>
        {d.builder.beat_pct != null && <p className="wr-sub">{C.builderBeat(d.builder.beat_pct)}</p>}
      </div>) : (
      <div className="wr-center">
        <Kicker>The daily Builder</Kicker>
        <h2 className="wr-h2">Your missing habit</h2>
        <p className="wr-sub">{C.builderNone}</p>
        <Link className="btn btn-accent btn-block wr-cta" to="/quizzes">Play today’s Builder quiz</Link>
      </div>) });

    // Subjects
    if (d.subjects.length) {
      const top = d.subjects.find((x) => x.name === best) ?? d.subjects[0];
      out.push({ key: 'subjects', tone: 'navy', body: (
        <div className="wr-center">
          <p className="wr-lead">Your strongest subject</p>
          <div className="wr-big wr-gold">{best}</div>
          <p className="wr-sub">{top.pct}% correct across {fmt(top.answered)} questions</p>
          <div className="wr-bars-h">
            {d.subjects.slice(0, 4).map((x, n) => (
              <div key={x.code} style={{ '--n': n } as CSSProperties}>
                <span><b>{x.name}</b><em>{x.pct}% · {fmt(x.answered)}</em></span><i><b style={{ width: `${x.pct}%` }} className={x.name === best ? 'on' : ''} /></i>
              </div>
            ))}
          </div>
        </div>) });
    }

    // Chapter 3: you got better
    const fixed = d.mistakes_fixed ?? 0;
    const hasMove = d.acc_first != null && d.acc_last != null;
    if (fixed > 0 || (hasMove && d.acc_last! - d.acc_first! >= 3)) {
      out.push({ key: 'growth', tone: 'green', body: (
        <div className="wr-center">
          <Kicker>Chapter 3 · You got better</Kicker>
          {fixed > 0 ? (
            <>
              <div className="wr-giant"><Count to={fixed} /></div>
              <p className="wr-h3">{C.growthTitle(fixed)}</p>
              <p className="wr-sub">{C.growthLine}</p>
            </>
          ) : <h2 className="wr-h2">Your answers got sharper.</h2>}
          {hasMove && (
            <div className="wr-move" role="img" aria-label={C.accMove(d.acc_first!, d.acc_last!)}>
              <div><b>{d.acc_first}%</b><span>your first quarter</span></div>
              <i aria-hidden="true">→</i>
              <div className="on"><b>{d.acc_last}%</b><span>your last quarter</span></div>
            </div>
          )}
        </div>) });
    }

    // The toughest question
    if (d.toughest) {
      const tq = d.toughest;
      out.push({ key: 'toughest', tone: 'plum', ms: 10000, body: (
        <div className="wr-center">
          <Kicker>{C.toughKicker}</Kicker>
          <blockquote className="wr-quote"><Rich html={tq.stem_html} className="rich" /><cite>{[tq.subject, tq.topic].filter(Boolean).join(' · ')}</cite></blockquote>
          <p className="wr-lead">{C.toughLine(tq)}</p>
          <p className="wr-giant wr-gold">{C.toughYou}</p>
        </div>) });
    }

    // Topics: the one you own and your boss
    out.push({ key: 'topics', tone: 'cream', body: d.best_topic ? (
      <div className="wr-center">
        <div className="wr-card wr-card-ink">
          <Kicker>Topic you own</Kicker>
          <h3 className="wr-h3">{d.best_topic.name}</h3>
          <p className="wr-small">{d.best_topic.pct}% correct · {d.best_topic.answered} questions</p>
        </div>
        {d.boss_topic && d.boss_topic.id !== d.best_topic.id && (
          <div className="wr-card wr-card-boss">
            <Kicker>{C.bossFight}</Kicker>
            <h3 className="wr-h3">{d.boss_topic.name}</h3>
            <p className="wr-small">{d.boss_topic.pct}% correct · {d.boss_topic.answered} questions</p>
            <p className="wr-sub">{C.bossLine}</p>
            <Link className="btn btn-accent btn-block" to="/play/boss">{C.bossCta(d.boss_topic.name)}</Link>
          </div>
        )}
      </div>) : (
      <div className="wr-center"><Kicker>Your topics</Kicker><h2 className="wr-h2">Still mapping your strengths</h2><p className="wr-sub">{C.noTopics}</p>
        <Link className="btn btn-primary btn-block wr-cta" to="/practice">Practise a topic</Link></div>) });

    // Power hour
    if (d.peak_hour != null) {
      const max = Math.max(1, ...d.hours);
      const tone: Tone = d.time_of_day === 'morning' ? 'gold' : 'night';
      out.push({ key: 'time', tone, body: (
        <div className="wr-center">
          <p className="wr-lead">Your power hour</p>
          <div className="wr-giant">{hourLabel(d.peak_hour)}</div>
          <div className="wr-hours" aria-hidden="true">
            {d.hours.map((n, k) => <i key={k} style={{ height: `${Math.max(3, (n / max) * 100)}%`, '--n': k } as CSSProperties} className={k === d.peak_hour ? 'on' : ''} />)}
          </div>
          <div className="wr-axis"><span>12 AM</span><span>6 AM</span><span>12 PM</span><span>6 PM</span><span>11 PM</span></div>
          <p className="wr-sub">{C.timeLine(d)}</p>
        </div>) });
    }

    // Chapter 4: the community and your rank
    const arena: [string, string][] = [];
    if (d.best_week_rank) arena.push([`#${d.best_week_rank}`, 'best weekly rank']);
    if (d.rf_best) arena.push([fmt(d.rf_best), 'Rapid Fire record']);
    if (d.bosses_beaten) arena.push([String(d.bosses_beaten), d.bosses_beaten === 1 ? 'boss defeated' : 'bosses defeated']);
    if (d.badges) arena.push([String(d.badges), d.badges === 1 ? 'badge earned' : 'badges earned']);
    if (d.mocks) arena.push([String(d.mocks), d.mocks === 1 ? 'full CBT mock' : 'full CBT mocks']);
    if (d.op100_days) arena.push([String(d.op100_days), 'Operation 100 sets']);
    if (d.referrals) arena.push([String(d.referrals), d.referrals === 1 ? 'friend you brought' : 'friends you brought']);
    out.push({ key: 'rank', tone: 'gold', body: (
      <div className="wr-center">
        <Kicker>Chapter 4 · {C.communityKicker}</Kicker>
        {d.community && <p className="wr-lead">{C.community(d.community)}</p>}
        <p className="wr-lead">Out of all of them, you were in the</p>
        <div className="wr-giant">Top {d.top_pct ?? 100}%</div>
        <p className="wr-sub">{C.rankLine(d.top_pct)}</p>
        {arena.length > 0 && <div className="wr-grid">{arena.slice(0, 4).map(([b, s]) => <Stat key={s} big={b} small={s} />)}</div>}
      </div>) });
  }

  // The reveal: a beat of suspense, then the type
  const tc = TYPES[d.type] ?? TYPES.rising;
  const tr = traits(d);
  out.push({ key: 'suspense', tone: 'ink', ms: 3600, body: (
    <div className="wr-center wr-mid">
      <p className="wr-h2">{C.suspense1}</p>
      <p className="wr-sub">{C.suspense2(d.questions)}</p>
      <span className="wr-dots" aria-hidden="true"><i /><i /><i /></span>
    </div>) });
  out.push({ key: 'type', tone: 'blue', ms: 9000, body: (
    <div className="wr-center wr-mid wr-reveal">
      <div className="wr-medal" aria-hidden="true"><span>★</span></div>
      <Kicker>Your {d.kind === 'season' ? 'season' : '2026'} type</Kicker>
      <h2 className="wr-h1">{typeTitle(d.type, d.time_of_day)}</h2>
      <p className="wr-sub">{tc.line}</p>
      {tr.length > 0 && <ul className="wr-traits">{tr.map((x) => <li key={x}>{x}</li>)}</ul>}
      <p className="wr-identity">{tc.identity}</p>
      {d.type_share ? <p className="wr-small">{C.typeShare(d.type_share)}</p> : null}
    </div>) });

  // A note for March
  if (!full && d.kind === 'wrapped') {
    out.push({ key: 'goal', tone: 'cream', body: (
      <div className="wr-center">
        <Kicker>Your next chapter</Kicker>
        <h2 className="wr-h2">Unlock your full story</h2>
        <p className="wr-sub">{C.starterGoal(300)}</p>
        <div className="wr-meter" role="img" aria-label={`${d.questions} of 300 questions`}><b style={{ width: `${Math.min(100, (d.questions / 300) * 100)}%` }} /></div>
        <p className="wr-small">{fmt(d.questions)} / 300</p>
        <Link className="btn btn-primary btn-block wr-cta" to="/quizzes">Play today’s Builder quiz</Link>
      </div>) });
  }
  out.push({ key: 'move', tone: 'navy', body: (
    <div className="wr-center">
      <Kicker>{C.noteTitle(d)}</Kicker>
      <div className="wr-giant wr-gold"><Count to={days} /></div>
      <p className="wr-h3">day{days === 1 ? '' : 's'} to the UTME.</p>
      <p className="wr-sub">{C.movePace(d, days)}</p>
      <div className="wr-actions">
        <Link className="btn btn-accent btn-block" to="/planner">Plan my next {Math.min(days, 30)} days</Link>
        {d.boss_topic && full ? <Link className="btn btn-block wr-ghost" to="/play/boss">Fight my boss: {d.boss_topic.name}</Link> : null}
        <Link className="btn btn-block wr-ghost" to="/op100">{d.op100_days > 0 ? 'Back to Operation 100' : 'Join Operation 100'}</Link>
      </div>
    </div>) });

  out.push({ key: 'share', tone: 'navy', body: <ShareSlide d={d} code={code} refCode={refCode} /> });
  return out;
}

function ShareSlide({ d, code, refCode }: { d: WrappedData; code: string | null; refCode: string | null }) {
  const [busy, setBusy] = useState(false);
  const url = code ? shareUrl(code, refCode) : `${location.origin}/welcome`;
  const best = bestSubject(d);
  const share = async () => {
    setBusy(true);
    try {
      const r = await shareWrapped(d, url);
      if (r !== 'cancelled' && code) wrappedEvent(d.season, 'shared');
      if (r === 'copied') toast('Image saved and caption copied. Post it on your WhatsApp Status.');
    } finally { setBusy(false); }
  };
  return (
    <div className="wr-center">
      <p className="wr-eyebrow wr-mid-text">That’s a wrap. Show them.</p>
      <div className="wr-sharecard" aria-label="Your share card">
        <div className="wr-sc-top"><span>KAIRO</span><em>{d.title}</em></div>
        <p className="wr-small">{d.name ? `${d.name}’s type` : 'My type'}</p>
        <h3 className="wr-sc-type">{typeTitle(d.type, d.time_of_day)}</h3>
        {traits(d).length > 0 && <ul className="wr-traits wr-traits-sm">{traits(d).map((x) => <li key={x}>{x}</li>)}</ul>}
        <div className="wr-grid wr-grid-sm">
          <Stat big={fmt(d.questions)} small="questions" /><Stat big={String(d.active_days)} small="days showed up" />
          <Stat big={d.top_pct ? `Top ${d.top_pct}%` : `${d.accuracy}%`} small={d.top_pct ? 'on KAIRO' : 'accuracy'} />
          <Stat big={best ?? `${d.longest_streak} days`} small={best ? 'best subject' : 'best streak'} />
        </div>
        {d.peak_hour != null && <p className="wr-small">Power hour: <b>{hourLabel(d.peak_hour)}</b></p>}
      </div>
      <div className="wr-actions">
        <button className="btn btn-accent btn-block" disabled={busy} onClick={share}>{busy ? 'Making your card…' : 'Share to WhatsApp Status'}</button>
        {code && <button className="btn btn-block wr-ghost" onClick={async () => { if (await copyText(url)) { toast('Link copied'); wrappedEvent(d.season, 'shared'); } }}>Copy my link</button>}
      </div>
      <p className="wr-small wr-mid-text">Friends who join through your link count as your referrals.</p>
    </div>
  );
}
