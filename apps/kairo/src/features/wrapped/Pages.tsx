import { useEffect, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { useAuth } from '../../lib/auth';
import { captureReferral } from '../../lib/referral';
import { Spinner } from '../../ui/components';
import { loadFounderRecap, loadPublicWrapped, loadWrappedStatus, type PublicWrapped, type WrappedStatus } from './api';
import { dateLong, fmt, hourLabel, TYPES, typeTitle } from './copy';
import './wrapped.css';

/** /w/:code: what a friend sees from a shared Wrapped link. First name and headline numbers only. */
export function PublicWrappedPage() {
  const { code = '' } = useParams();
  const [p, setP] = useState<PublicWrapped | null | undefined>(undefined);
  useEffect(() => { loadPublicWrapped(code).then(setP).catch(() => setP(null)); }, [code]);
  useEffect(() => { if (p?.ref_code) captureReferral(p.ref_code).catch(() => {}); }, [p?.ref_code]);
  if (p === undefined) return <Spinner />;
  const days = p ? Math.max(0, Math.ceil((new Date(`${p.utme_date}T08:00:00+01:00`).getTime() - Date.now()) / 864e5)) : 0;
  return (
    <main className="wr-public">
      <div className="wr-center">
        <p className="wr-brand">KAIRO · Free JAMB CBT practice</p>
        {!p ? (
          <><h1 className="wr-h2">This story is no longer available</h1><p className="wr-sub">But yours can start today.</p></>
        ) : (
          <>
            <p className="wr-eyebrow">{p.title}</p>
            <p className="wr-sub">{p.name || 'A KAIRO student'}’s type</p>
            <h1 className="wr-h1 wr-gold">{typeTitle(p.type, p.time_of_day)}</h1>
            <p className="wr-sub">{TYPES[p.type]?.line}</p>
            <div className="wr-grid">
              <div className="wr-stat"><b>{fmt(p.questions)}</b><span>questions answered</span></div>
              <div className="wr-stat"><b>{p.active_days}</b><span>days showed up</span></div>
              <div className="wr-stat"><b>{p.longest_streak}</b><span>best streak (days)</span></div>
              <div className="wr-stat"><b>{p.top_pct ? `Top ${p.top_pct}%` : (p.best_subject ?? '–')}</b><span>{p.top_pct ? 'on KAIRO' : 'best subject'}</span></div>
            </div>
            <p className="wr-sub">{p.name || 'They'} {p.kind === 'season' ? 'trained for UTME 2027 on KAIRO.' : `is preparing for UTME 2027 on KAIRO. ${days} days to go.`} Can you match these numbers before March?</p>
          </>
        )}
        <div className="wr-actions">
          <Link className="btn btn-accent btn-block" to={p?.ref_code ? `/r/${encodeURIComponent(p.ref_code)}` : '/welcome'}>Start free on KAIRO</Link>
          <Link className="btn btn-block wr-ghost" to="/quizzes">Try today’s Builder quiz first</Link>
        </div>
        <p className="wr-small">13,000+ JAMB past questions, a daily quiz and a leaderboard. No activation code, no PIN.</p>
      </div>
    </main>
  );
}

/** Home: the banner while a story is live; a teaser in the two weeks before; a preview link for the founder. */
export function HomeWrappedBanner() {
  const { session } = useAuth();
  const [s, setS] = useState<WrappedStatus | null>(null);
  useEffect(() => { if (session && !session.user.is_anonymous) loadWrappedStatus().then(setS).catch(() => {}); }, [session]);
  if (!s) return null;
  if (s.live) return (
    <Link to="/wrapped" className="wr-banner">
      <span className="wr-eyebrow">{s.live.opened ? 'Your story' : 'New'} · until {dateLong(s.live.live_until.slice(0, 10))}</span>
      <h3>{s.live.opened ? `Watch your ${s.live.title} again` : `Your ${s.live.title} is ready`}</h3>
      <p>{s.live.kind === 'season' ? 'Your whole UTME season in one story: your numbers, your type, your growth.' : 'Your questions, your streak, your topics and your 2026 type, in one story.'}</p>
      <span className="btn btn-accent btn-sm">{s.live.opened ? 'Open it' : 'Open my story'}</span>
    </Link>
  );
  if (s.next) {
    const daysAway = Math.ceil((new Date(s.next.live_from).getTime() - Date.now()) / 864e5);
    if (s.admin) return (
      <Link to="/wrapped" className="wr-banner">
        <span className="wr-eyebrow">Founder preview · students see it {dateLong(s.next.live_from.slice(0, 10))}</span>
        <h3>Preview {s.next.title} with your real numbers</h3>
        <span className="btn btn-accent btn-sm">Preview</span>
      </Link>
    );
    if (daysAway <= 14) return (
      <Link to="/practice" className="wr-banner">
        <span className="wr-eyebrow">Coming {dateLong(s.next.live_from.slice(0, 10))}</span>
        <h3>{s.next.title} drops in {daysAway} day{daysAway === 1 ? '' : 's'}</h3>
        <p>Every question you answer before then is part of your story. Make it one worth sharing.</p>
        <span className="btn btn-accent btn-sm">Add to my story</span>
      </Link>
    );
  }
  return null;
}

type FR = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any
/** /founder/wrapped: the founder's own recap of the platform (stored at build time; a live preview before that). */
export default function FounderWrapped() {
  const [season, setSeason] = useState<string>('wrapped-2026');
  const [d, setD] = useState<FR | null>(null);
  const [err, setErr] = useState('');
  useEffect(() => { setD(null); setErr(''); loadFounderRecap(season).then(setD).catch((e) => setErr(String((e as Error).message ?? e))); }, [season]);
  const K = ({ v, l }: { v: unknown; l: string }) => <div className="fi-k"><b>{typeof v === 'number' ? fmt(v) : String(v ?? '–')}</b><span>{l}</span></div>;
  return (
    <section className="stack wr-founder">
      <div className="row-between wrap">
        <h2>Founder recap</h2>
        <div className="row wrap">
          <button className={`chip ${season === 'wrapped-2026' ? 'chip-on' : ''}`} onClick={() => setSeason('wrapped-2026')}>Wrapped 2026</button>
          <button className={`chip ${season === 'season-2027' ? 'chip-on' : ''}`} onClick={() => setSeason('season-2027')}>UTME Season</button>
          <Link className="btn btn-sm" to={`/wrapped/${season}`}>Preview my story</Link>
        </div>
      </div>
      {err && <p className="muted">{err}</p>}
      {!d && !err ? <Spinner /> : d && (
        <>
          <p className="muted small">{d.title} · {d.period_start} to {d.period_end} · {d.stored ? 'final numbers (built)' : 'live preview: updates until the build'}</p>
          <div className="fi-grid">
            <K v={d.students_active} l="students practised" /><K v={d.new_signups} l="new sign-ups" />
            <K v={d.questions} l="questions answered" /><K v={`${d.accuracy ?? 0}%`} l="average accuracy" />
            <K v={d.hours} l="hours of study" /><K v={d.papers} l="papers submitted" />
            <K v={d.builder_plays} l="Builder quiz plays" /><K v={d.builder_players} l="Builder players" />
            <K v={d.mocks} l="CBT mocks" /><K v={d.streak_saves} l="streaks saved" />
            <K v={d.referrals_activated} l="referrals activated" /><K v={d.reviews?.avg ? `${d.reviews.avg}★ (${d.reviews.rated})` : '–'} l="student rating" />
            <K v={d.students_50_plus} l="students with 50+ questions" /><K v={d.students_1000_plus} l="students with 1,000+" />
            <K v={d.median_questions} l="median questions per student" /><K v={hourLabel(d.peak_hour)} l="busiest hour" />
            <K v={d.op100?.still_in != null ? `${d.op100.still_in}/${d.op100.enrolled}` : '–'} l="Operation 100 still in" />
            <K v={d.wrapped?.stories} l="stories built" /><K v={d.wrapped?.viewed} l="stories opened" /><K v={d.wrapped?.shares} l="stories shared" />
          </div>
          {d.busiest_day && <p className="small">Busiest day: <b>{dateLong(d.busiest_day.day)}</b> with {fmt(d.busiest_day.questions)} questions. Most Builder players in a day: <b>{d.builder_best_day?.players ?? '–'}</b>.</p>}
          <div className="grid-2">
            <div className="card stack-sm"><h3>Top 10 students (questions)</h3>
              <ol>{(d.top_students ?? []).map((s: FR, n: number) => <li key={n}>{s.name} · {fmt(s.questions)}</li>)}</ol></div>
            <div className="card stack-sm"><h3>Hardest topics (200+ answers)</h3>
              <ol>{(d.hardest_topics ?? []).map((t: FR, n: number) => <li key={n}>{t.name} ({t.subject}) · {t.pct}%</li>)}</ol>
              <h3>Subjects</h3>
              <ol>{(d.subjects ?? []).map((t: FR, n: number) => <li key={n}>{t.name} · {fmt(t.answered)} · {t.pct}%</li>)}</ol></div>
          </div>
          {d.types && Object.keys(d.types).length > 0 && (
            <div className="card stack-sm"><h3>Student types</h3>
              <ol>{Object.entries(d.types as Record<string, number>).sort((a, b) => b[1] - a[1]).map(([t, n]) => <li key={t}>{TYPES[t as keyof typeof TYPES]?.title ?? t}: {n}</li>)}</ol></div>
          )}
        </>
      )}
    </section>
  );
}
