import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { Link, useNavigate, useParams } from 'react-router-dom';
import { friendlyError } from '../../lib/supabase';
import { Spinner, toast } from '../../ui/components';
import { copyText } from '../op100/share';
import { loadMyWrapped, shareUrl, wrappedEvent, type MyWrapped, type WrappedData } from './api';
import { C, daysTo, dateLong, fmt, hourLabel, mins, TYPES, typeTitle } from './copy';
import { bestSubject, shareWrapped } from './shareCard';
import './wrapped.css';

const SLIDE_MS = 7000;
type Tone = 'navy' | 'gold' | 'light' | 'blue';
interface Slide { key: string; tone: Tone; body: ReactNode }

/** /wrapped (and /wrapped/:season): the student's story, tap through like a WhatsApp status. */
export default function Wrapped() {
  const { season } = useParams();
  const nav = useNavigate();
  const [w, setW] = useState<MyWrapped | null>(null);
  const [err, setErr] = useState('');
  useEffect(() => { loadMyWrapped(season).then(setW).catch((e) => setErr(friendlyError(e))); }, [season]);

  if (err) return <Shell onClose={() => nav('/')}><div className="wr-msg"><h1>Could not open your story</h1><p>{err}</p></div></Shell>;
  if (!w) return <Spinner label="Opening your story" />;
  if (w.status === 'sign_in') return <Shell onClose={() => nav('/')}><div className="wr-msg"><h1>Sign in to see your story</h1><Link className="btn btn-accent" to="/signin">Sign in</Link></div></Shell>;
  if (w.status === 'none') return <Shell onClose={() => nav('/')}><div className="wr-msg"><h1>No story yet</h1><p>Keep practising. Your story will be here when it drops.</p></div></Shell>;
  if (w.status === 'not_yet' || w.status === 'ended') return (
    <Shell onClose={() => nav('/')}>
      <div className="wr-msg">
        <p className="wr-eyebrow">{w.title}</p>
        {w.status === 'not_yet'
          ? <><h1>Drops {dateLong(w.live_from.slice(0, 10))}</h1><p>Every question you answer before then is part of your story. Make it a good one.</p></>
          : <><h1>This story has ended</h1><p>The next one is the UTME Season Recap. Keep building.</p></>}
        <Link className="btn btn-accent" to="/practice">Practise now</Link>
      </div>
    </Shell>
  );
  if (w.status === 'empty') return (
    <Shell onClose={() => nav('/')}>
      <div className="wr-msg">
        <p className="wr-eyebrow">{w.title}</p>
        <h1>{C.emptyTitle(w.name)}</h1><p>{C.emptySub}</p>
        <Link className="btn btn-accent" to="/quizzes">Play today’s Builder quiz</Link>
      </div>
    </Shell>
  );
  if (w.status !== 'live' && w.status !== 'preview') return null;
  const story = w as Extract<MyWrapped, { status: 'live' | 'preview' }>;
  if (!story.data) return <Shell onClose={() => nav('/')}><div className="wr-msg"><h1>No story yet</h1></div></Shell>;
  return <Story d={story.data} code={story.share_code} refCode={story.ref_code ?? null} preview={story.status === 'preview'} />;
}

function Shell({ children, onClose }: { children: ReactNode; onClose: () => void }) {
  return (
    <div className="wr wr-navy">
      <button className="wr-close" aria-label="Close" onClick={onClose}>×</button>
      {children}
    </div>
  );
}

function Story({ d, code, refCode, preview }: { d: WrappedData; code: string | null; refCode: string | null; preview: boolean }) {
  const nav = useNavigate();
  const slides = useMemo(() => buildSlides(d, code, refCode), [d, code, refCode]);
  const [i, setI] = useState(0);
  const [paused, setPaused] = useState(false);
  const [t, setT] = useState(0);
  const holdAt = useRef(0);
  const last = slides.length - 1;

  useEffect(() => { if (!preview) wrappedEvent(d.season, 'viewed'); }, [d.season, preview]);
  useEffect(() => { if (i === last && !preview) wrappedEvent(d.season, 'completed'); }, [i, last, d.season, preview]);
  const go = useCallback((n: number) => { setT(0); setI((cur) => Math.max(0, Math.min(last, cur + n))); }, [last]);

  // auto-advance (never past the last slide)
  useEffect(() => {
    if (paused || i === last) return;
    const id = setInterval(() => setT((x) => x + 100), 100);
    return () => clearInterval(id);
  }, [paused, i, last]);
  useEffect(() => { if (t >= SLIDE_MS) go(1); }, [t, go]);
  useEffect(() => {
    const k = (e: KeyboardEvent) => { if (e.key === 'ArrowRight' || e.key === ' ') go(1); else if (e.key === 'ArrowLeft') go(-1); else if (e.key === 'Escape') nav('/'); };
    window.addEventListener('keydown', k); return () => window.removeEventListener('keydown', k);
  }, [go, nav]);

  const s = slides[i];
  const onDown = () => { holdAt.current = Date.now(); setPaused(true); };
  const onUp = (side: 'l' | 'r') => {
    const held = Date.now() - holdAt.current > 350;
    setPaused(false);
    if (!held) go(side === 'l' ? -1 : 1);
  };
  return (
    <div className={`wr wr-${s.tone}`} role="region" aria-roledescription="story" aria-label={d.title}>
      <div className="wr-bars" aria-hidden="true">
        {slides.map((x, n) => <i key={x.key}><b style={{ width: n < i ? '100%' : n === i ? `${Math.min(100, (t / SLIDE_MS) * 100)}%` : '0%' }} /></i>)}
      </div>
      <div className="wr-top">
        <span className="wr-brand">KAIRO{preview ? ' · preview (only you see this)' : ''}</span>
        <button className="wr-close" aria-label="Close your story" onClick={() => nav('/')}>×</button>
      </div>
      <div className="wr-body" key={s.key} aria-live="polite">{s.body}</div>
      {i < last && (
        <>
          <button className="wr-tap wr-tap-l" aria-label="Previous" onPointerDown={onDown} onPointerUp={() => onUp('l')} onPointerLeave={() => setPaused(false)} />
          <button className="wr-tap wr-tap-r" aria-label="Next" onPointerDown={onDown} onPointerUp={() => onUp('r')} onPointerLeave={() => setPaused(false)} />
        </>
      )}
      {i === last && i > 0 && <button className="wr-back" onClick={() => go(-1)} aria-label="Previous slide">‹ Back</button>}
    </div>
  );
}

// ───────────────────────── the slides ─────────────────────────
function buildSlides(d: WrappedData, code: string | null, refCode: string | null): Slide[] {
  const out: Slide[] = [];
  const days = daysTo(d.utme_date);
  out.push({ key: 'cover', tone: 'navy', body: (
    <div className="wr-center">
      <p className="wr-eyebrow">{C.eyebrow(d)}</p>
      <h1 className="wr-h1">{C.coverTitle(d)}</h1>
      <p className="wr-sub">{C.coverSub(d)}</p>
      <p className="wr-hint">Tap to start</p>
    </div>) });

  if (d.tier === 'starter') {
    out.push({ key: 'first', tone: 'gold', body: (
      <div className="wr-center">
        <p className="wr-lead">Your first numbers</p>
        <div className="wr-grid">
          <Stat big={fmt(d.questions)} small="questions" /><Stat big={`${d.accuracy}%`} small="correct" />
          <Stat big={String(d.active_days)} small={d.active_days === 1 ? 'day' : 'days'} /><Stat big={mins(d.minutes)} small="studying" />
        </div>
        <p className="wr-sub">{C.starterLine}</p>
      </div>) });
    if (d.kind === 'wrapped') out.push({ key: 'goal', tone: 'light', body: (
      <div className="wr-center">
        <p className="wr-eyebrow wr-eyebrow-dark">Your next chapter</p>
        <h2 className="wr-h2">Unlock your full story</h2>
        <p className="wr-sub">{C.starterGoal(300)}</p>
        <div className="wr-meter" role="img" aria-label={`${d.questions} of 300 questions`}><b style={{ width: `${Math.min(100, (d.questions / 300) * 100)}%` }} /></div>
        <p className="wr-small">{fmt(d.questions)} / 300</p>
        <Link className="btn btn-primary btn-block wr-cta" to="/quizzes">Play today’s Builder quiz</Link>
      </div>) });
  } else {
    out.push({ key: 'volume', tone: 'gold', body: (
      <div className="wr-center">
        <p className="wr-lead">You answered</p>
        <div className="wr-giant">{fmt(d.questions)}</div>
        <p className="wr-h3">questions.</p>
        <div className="wr-card wr-card-dark">{C.papers(d.questions)}</div>
        <div className="wr-row"><Stat big={mins(d.minutes)} small="time studying" /><Stat big={String(d.quizzes)} small="quizzes and tests" /></div>
      </div>) });
    out.push({ key: 'habit', tone: 'light', body: (
      <div className="wr-center">
        <p className="wr-lead wr-lead-dark">You showed up on</p>
        <div className="wr-big">{d.active_days} day{d.active_days === 1 ? '' : 's'}</div>
        <div className="wr-cal" role="img" aria-label={`Practised on ${d.active_days} days`}>
          {d.calendar.map((c, n) => <i key={n} className={`c${c}`} />)}
        </div>
        <ul className="wr-legend"><li><i className="c1" />Practised</li><li><i className="c2" />Streak saved</li><li><i className="c0" />Missed</li></ul>
        <div className="wr-row"><Stat big={String(d.longest_streak)} small="longest streak (days)" light /><Stat big={String(d.streak_saves)} small="streak saves" light /></div>
        <p className="wr-sub wr-sub-dark">{C.habitLine(d)}</p>
      </div>) });
    out.push({ key: 'builder', tone: 'blue', body: d.builder.played > 0 ? (
      <div className="wr-center">
        <p className="wr-eyebrow">The 6 AM Builder</p>
        <h2 className="wr-h2">You played {d.builder.played} Builder quiz{d.builder.played === 1 ? '' : 'zes'}.</h2>
        <div className="wr-list">
          {d.builder.best_score != null && <Row label="Best score" value={`${d.builder.best_score}/${d.builder.best_total ?? 10}`} />}
          {d.builder.fastest_full_sec != null && <Row label="Fastest perfect score" value={`${Math.floor(d.builder.fastest_full_sec / 60)}:${String(d.builder.fastest_full_sec % 60).padStart(2, '0')}`} />}
          {d.builder.avg_pct != null && <Row label="Average score" value={`${d.builder.avg_pct}%`} />}
        </div>
        <p className="wr-small">{C.builderBeat(d.builder.beat_pct)}</p>
      </div>) : (
      <div className="wr-center">
        <p className="wr-eyebrow">The 6 AM Builder</p>
        <h2 className="wr-h2">Your missing habit</h2>
        <p className="wr-sub">{C.builderNone}</p>
        <Link className="btn btn-accent btn-block wr-cta" to="/quizzes">Play today’s Builder quiz</Link>
      </div>) });
    if (d.subjects.length) {
      const best = bestSubject(d);
      const top = d.subjects.find((x) => x.name === best) ?? d.subjects[0];
      out.push({ key: 'subjects', tone: 'navy', body: (
        <div className="wr-center">
          <p className="wr-lead">Your strongest subject</p>
          <div className="wr-big wr-gold">{best}</div>
          <p className="wr-sub">{top.pct}% correct across {fmt(top.answered)} questions</p>
          <div className="wr-bars-h">
            {d.subjects.slice(0, 4).map((x) => (
              <div key={x.code}><span><b>{x.name}</b><em>{x.pct}% · {fmt(x.answered)}</em></span><i><b style={{ width: `${x.pct}%` }} className={x.name === best ? 'on' : ''} /></i></div>
            ))}
          </div>
          <p className="wr-small">{C.growth(d)}</p>
        </div>) });
    }
    out.push({ key: 'topics', tone: 'light', body: d.best_topic ? (
      <div className="wr-center">
        <div className="wr-card wr-card-dark">
          <p className="wr-eyebrow">Topic you own</p>
          <h3 className="wr-h3">{d.best_topic.name}</h3>
          <p className="wr-small">{d.best_topic.pct}% correct · {d.best_topic.answered} questions</p>
        </div>
        {d.boss_topic && d.boss_topic.id !== d.best_topic.id && (
          <div className="wr-card wr-card-boss">
            <p className="wr-eyebrow wr-eyebrow-dark">Your 2027 boss fight</p>
            <h3 className="wr-h3">{d.boss_topic.name}</h3>
            <p className="wr-small wr-dark">{d.boss_topic.pct}% correct · {d.boss_topic.answered} questions</p>
            <p className="wr-sub wr-sub-dark">{C.bossLine}</p>
            <Link className="btn btn-accent btn-block" to={`/practice/${d.boss_topic.subject}/topics`}>Practise {d.boss_topic.name}</Link>
          </div>
        )}
      </div>) : (
      <div className="wr-center"><h2 className="wr-h2 wr-dark">Your topics</h2><p className="wr-sub wr-sub-dark">{C.noTopics}</p>
        <Link className="btn btn-primary btn-block wr-cta" to="/practice">Practise a topic</Link></div>) });
    if (d.peak_hour != null) {
      const max = Math.max(1, ...d.hours);
      out.push({ key: 'time', tone: 'navy', body: (
        <div className="wr-center">
          <p className="wr-lead">Your power hour</p>
          <div className="wr-giant wr-gold">{hourLabel(d.peak_hour)}</div>
          <div className="wr-hours" aria-hidden="true">
            {d.hours.slice(5).concat(d.hours.slice(0, 5)).map((n, k) => <i key={k} style={{ height: `${Math.max(3, (n / max) * 100)}%` }} className={(k + 5) % 24 === d.peak_hour ? 'on' : ''} />)}
          </div>
          <div className="wr-axis"><span>5 AM</span><span>11 AM</span><span>5 PM</span><span>11 PM</span></div>
          <p className="wr-sub">{C.timeLine(d)}</p>
        </div>) });
    }
    out.push({ key: 'rank', tone: 'gold', body: (
      <div className="wr-center">
        <p className="wr-lead">Out of every KAIRO student, you are in the</p>
        <div className="wr-giant">Top {d.top_pct ?? 100}%</div>
        <p className="wr-h3">{C.rankSub}</p>
        <div className="wr-grid">
          <Stat big={d.best_week_rank ? `#${d.best_week_rank}` : '–'} small="best weekly rank" dark />
          <Stat big={String(d.badges)} small="badges earned" dark />
          <Stat big={String(d.mocks)} small="CBT mocks" dark />
          <Stat big={String(d.referrals)} small="friends you brought" dark />
        </div>
      </div>) });
  }

  const tc = TYPES[d.type] ?? TYPES.rising;
  out.push({ key: 'type', tone: 'blue', body: (
    <div className="wr-center wr-mid">
      <div className="wr-medal" aria-hidden="true">★</div>
      <p className="wr-eyebrow">Your {d.kind === 'season' ? 'season' : '2026'} type</p>
      <h2 className="wr-h1">{typeTitle(d.type, d.time_of_day)}</h2>
      <p className="wr-sub">{tc.line}</p>
      <p className="wr-identity">{tc.identity}</p>
      <p className="wr-small">{C.typeShare(d.type_share)}</p>
    </div>) });

  out.push({ key: 'move', tone: 'navy', body: (
    <div className="wr-center">
      <p className="wr-lead">{C.moveTitle(d)}</p>
      <div className="wr-giant wr-gold">{days}</div>
      <p className="wr-h3">day{days === 1 ? '' : 's'} to the UTME.</p>
      <p className="wr-sub">{C.movePace(d, days)}</p>
      <div className="wr-actions">
        <Link className="btn btn-accent btn-block" to="/planner">Plan my next {Math.min(days, 30)} days</Link>
        {d.op100_days > 0
          ? <Link className="btn btn-block wr-ghost" to="/op100">Back to Operation 100</Link>
          : <Link className="btn btn-block wr-ghost" to="/op100">Join Operation 100</Link>}
      </div>
    </div>) });

  out.push({ key: 'share', tone: 'navy', body: <ShareSlide d={d} code={code} refCode={refCode} /> });
  return out;
}

function ShareSlide({ d, code, refCode }: { d: WrappedData; code: string | null; refCode: string | null }) {
  const [busy, setBusy] = useState(false);
  const url = code ? shareUrl(code, refCode) : `${location.origin}/welcome`;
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
      <p className="wr-eyebrow">Your card</p>
      <div className="wr-sharecard" aria-label="Your share card">
        <p className="wr-eyebrow">{d.title}</p>
        <p className="wr-small">{d.name ? `${d.name}’s type` : 'My type'}</p>
        <h3 className="wr-h3 wr-gold">{typeTitle(d.type, d.time_of_day)}</h3>
        <div className="wr-grid wr-grid-sm">
          <Stat big={fmt(d.questions)} small="questions" /><Stat big={String(d.active_days)} small="days" />
          <Stat big={d.top_pct ? `Top ${d.top_pct}%` : `${d.accuracy}%`} small={d.top_pct ? 'on KAIRO' : 'accuracy'} />
          <Stat big={bestSubject(d) ?? '–'} small="best subject" />
        </div>
      </div>
      <div className="wr-actions">
        <button className="btn btn-accent btn-block" disabled={busy} onClick={share}>{busy ? 'Making your card…' : 'Share to WhatsApp Status'}</button>
        {code && <button className="btn btn-block wr-ghost" onClick={async () => { if (await copyText(url)) { toast('Link copied'); wrappedEvent(d.season, 'shared'); } }}>Copy my link</button>}
        <Link className="btn btn-block wr-ghost" to="/referrals">Invite friends to KAIRO</Link>
      </div>
      <p className="wr-small">Friends who join through your link count as your referrals.</p>
    </div>
  );
}

function Stat({ big, small, light, dark }: { big: string; small: string; light?: boolean; dark?: boolean }) {
  return <div className={`wr-stat${light ? ' light' : ''}${dark ? ' dark' : ''}`}><b>{big}</b><span>{small}</span></div>;
}
function Row({ label, value }: { label: string; value: string }) {
  return <div className="wr-li"><span>{label}</span><b>{value}</b></div>;
}
