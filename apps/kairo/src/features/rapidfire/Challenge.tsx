import { useEffect, useState } from 'react';
import { Link, useNavigate, useParams } from 'react-router-dom';
import { useAuth } from '../../lib/auth';
import { subjectName } from '../../lib/subjects';
import { friendlyError, supabase } from '../../lib/supabase';
import { Logo, Spinner } from '../../ui/components';
import { IcBolt } from '../../ui/icons';
import { rememberReturn } from '../daily/returnTo';
import { guestFinishedCount } from '../../lib/guest';
import { GuestSignup } from '../onboarding/GuestSignup';
import { acceptChallenge, loadCard, secs, type ChallengeCard } from './api';
import './rapidfire.css';

/**
 * /rf/c/:id: the "beat my score" link. Anyone can open it. A friend without an account plays as a guest (one free run),
 * on the same questions in the same order, then sees how they compare and is invited to sign up.
 */
export default function Challenge() {
  const { id = '' } = useParams();
  const nav = useNavigate();
  const { session, loading } = useAuth();
  const [c, setC] = useState<ChallengeCard | null | undefined>(undefined);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState('');

  const [guestUsed, setGuestUsed] = useState(false);
  const isGuest = !!session?.user?.is_anonymous;
  useEffect(() => { loadCard(id).then(setC).catch(() => setC(null)); }, [id]);
  // Guests get one free run (same rule as shared quizzes); after that, a free account.
  useEffect(() => { if (isGuest) guestFinishedCount().then((n) => setGuestUsed(n >= 1)); else setGuestUsed(false); }, [isGuest]);

  const start = async () => {
    setBusy(true); setErr('');
    try {
      if (!session) {
        const { error } = await supabase.auth.signInAnonymously();
        if (error) { rememberReturn(`/rf/c/${id}`); nav('/signin', { state: { from: `/rf/c/${id}`, mode: 'signup' } }); return; }
      }
      nav(`/rf/${await acceptChallenge(id)}`, { replace: true });
    } catch (e) {
      const code = (e as { code?: string }).code;
      setErr(code === '23505' ? 'You have already taken this challenge.' : friendlyError(e));
      setBusy(false);
    }
  };

  if (c === undefined || loading) return <Spinner label="Opening the challenge" />;
  if (!c) return (
    <div className="page no-nav stack">
      <h1>This challenge could not open</h1>
      <p className="card">The link may be wrong. You can still play your own Rapid Fire run.</p>
      <Link className="btn btn-primary btn-block" to="/play/rapid-fire">Play Rapid Fire</Link>
    </div>
  );
  const first = c.name.split(' ')[0];

  return (
    <div className="page no-nav stack rf">
      <Link to={session ? '/' : '/welcome'} className="brand-row" aria-label="KAIRO home"><Logo height={26} /></Link>
      <section className="rf-hero">
        <span className="rf-hero-ic" aria-hidden="true"><IcBolt /></span>
        <p className="eyebrow">Rapid Fire challenge</p>
        <h1>{first} scored {c.points.toLocaleString()}. Can you beat it?</h1>
        <div className="rf-stats num">
          <div><b>{c.level}</b><span>Level</span></div>
          <div><b>{c.correct}</b><span>Right</span></div>
          <div><b>{secs(c.avg_correct_ms)}</b><span>Per answer</span></div>
        </div>
        <p className="small">{c.subjects.map((s) => subjectName(s)).join(' · ')}</p>
      </section>
      <ul className="card rf-rules">
        <li>The <b>same questions</b> {first} got, in the same order. Fair fight.</li>
        <li>40 seconds a question, getting faster as you level up. Right and fast scores most; wrong scores nothing.</li>
        {c.mode === 'paper'
          ? <li>A full {c.pos}-question paper, no lives, 2 free skips. Leaving the screen counts against you.</li>
          : <li>3 lives and 2 free skips. Leaving the screen counts against you.</li>}
        <li>After the run: your score against {first}'s, and the full explanation for your mistakes.</li>
      </ul>
      {err && <p className="error" role="alert">{err}</p>}
      {guestUsed ? (
        <GuestSignup id="guest-gate" source="gate" returnTo={`/rf/c/${id}`} onSaved={() => setGuestUsed(false)}
          heading={`Create your free account to take ${first}'s challenge`}
          lead="You have used your free guest run. Sign up in 20 seconds to play, get on the board and read every explanation." />
      ) : <button className="btn btn-accent btn-lg btn-block" onClick={start} disabled={busy}>{busy ? 'Loading the questions…' : `Take ${first}'s challenge`}</button>}
      {!session && <p className="muted small rf-center">Free. No account needed for your first run.</p>}
      {c.players > 0 && <p className="muted small rf-center">{c.players} {c.players === 1 ? 'friend has' : 'friends have'} taken this challenge.</p>}
    </div>
  );
}
