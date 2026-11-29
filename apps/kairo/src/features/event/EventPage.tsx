import { useEffect, useState } from 'react';
import { Link, useNavigate, useParams } from 'react-router-dom';
import { useAuth } from '../../lib/auth';
import { db } from '../../lib/db';
import { startAssessment } from '../../lib/session';
import { friendlyError, supabase } from '../../lib/supabase';
import { Logo, Spinner } from '../../ui/components';
import { EventText } from './EventText';
import { eventState, fmtCountdown, lagosTime, loadEvent, naira, normPhone, ordinal, shareLink, useCountdown, type EventCard } from './data';
import './event.css';

const SAVED = 'kairo-event-entry';

/**
 * /event/:slug — a TECHMED giveaway mock. Landing (prizes, countdown, rules, share) → name + WhatsApp number → the CBT
 * screen. No account needed (a guest session is made on Start); one attempt per WhatsApp number, checked on the server.
 */
export default function EventPage() {
  const { slug = '' } = useParams();
  const nav = useNavigate();
  const { session, profile, loading } = useAuth();
  const [card, setCard] = useState<EventCard | null | undefined>(undefined);
  const [err, setErr] = useState('');
  const [name, setName] = useState('');
  const [phone, setPhone] = useState('');
  const [touched, setTouched] = useState(false);
  const [busy, setBusy] = useState(false);
  const [resume, setResume] = useState<{ id: string; status: string } | null>(null);

  useEffect(() => {
    loadEvent(slug).then((c) => setCard(c && c.is_event ? c : null)).catch((e) => { setErr(friendlyError(e)); setCard(null); });
    try {
      const s = JSON.parse(localStorage.getItem(SAVED) ?? '{}') as { name?: string; phone?: string };
      if (s.name) setName(s.name); if (s.phone) setPhone(s.phone);
    } catch { /* nothing saved */ }
  }, [slug]);
  useEffect(() => { if (profile?.full_name && !name) setName(profile.full_name); }, [profile?.full_name]); // eslint-disable-line react-hooks/exhaustive-deps
  // Already taken (or started) on this phone: offer to continue or see the result.
  useEffect(() => {
    if (!card) return;
    db.attempts.where('assessment_id').equals(card.id).toArray()
      .then((list) => { const a = list.sort((x, y) => y.updated_at - x.updated_at)[0]; setResume(a ? { id: a.id, status: a.status } : null); })
      .catch(() => {});
  }, [card]);

  const toOpen = useCountdown(card?.opens_at && Date.parse(card.opens_at) > Date.now() ? card.opens_at : null);
  const toClose = useCountdown(card?.closes_at ?? null);
  // Reload the card the moment it opens, so the Start button appears without a refresh.
  useEffect(() => { if (toOpen === 0) loadEvent(slug).then((c) => c && setCard(c)).catch(() => {}); }, [toOpen, slug]);

  if (card === undefined || loading) return <Spinner label="Opening the giveaway" />;
  if (!card) return (
    <div className="page no-nav stack ev">
      <Link to="/welcome" className="brand-row" aria-label="KAIRO home"><Logo height={26} /></Link>
      <h1>This giveaway could not open</h1>
      <p className="card error">{err || 'The link may be wrong, or the giveaway was removed.'}</p>
      <Link className="btn btn-primary btn-block" to="/welcome">Practise free on KAIRO</Link>
    </div>
  );

  const state = eventState(card);
  const cfg = card.event ?? {};
  const prizes = [...(cfg.prize_config ?? [])].sort((a, b) => a.place - b.place);
  const total = prizes.reduce((s, p) => s + (Number(p.amount) || 0), 0);
  const mins = card.time_limit_sec ? Math.round(card.time_limit_sec / 60) : null;
  const share = shareLink(card);
  const phoneOk = normPhone(phone);
  const nameOk = name.trim().length >= 2;

  const start = async () => {
    setTouched(true);
    if (!phoneOk || !nameOk) return;
    setBusy(true); setErr('');
    try {
      try { localStorage.setItem(SAVED, JSON.stringify({ name: name.trim(), phone })); } catch { /* private mode */ }
      if (!session) {
        const { error } = await supabase.auth.signInAnonymously();
        if (error) throw new Error('Could not start right now. Check your data and try again.');
      }
      const attempt = await startAssessment(card.id, card.title, undefined, { phone: phoneOk, name: name.trim() });
      nav(`/cbt/${attempt}`, { replace: true });
    } catch (e) {
      const m = e instanceof Error && !(e as { code?: string }).code ? e.message : friendlyError(e);
      setErr(/already taken|one attempt/i.test(m) ? 'This WhatsApp number has already taken this mock. One attempt per number.'
        : /not open/i.test(m) ? 'This giveaway is not open right now.' : /already attempted/i.test(m) ? 'You have already taken this mock on this account.' : m);
      setBusy(false);
    }
  };

  return (
    <div className="page no-nav ev">
      <Link to={session && !session.user.is_anonymous ? '/' : '/welcome'} className="brand-row" aria-label="KAIRO home"><Logo height={26} /></Link>

      <section className="ev-hero" style={cfg.cover_image_url ? { backgroundImage: `linear-gradient(180deg, rgba(1,39,72,.55), rgba(1,39,72,.95)), url(${cfg.cover_image_url})` } : undefined}>
        <p className="eyebrow">TECHMED GIVEAWAY MOCK</p>
        <h1>{card.title.replace(/^🎁\s*/, '')}</h1>
        <div className="ev-chips">
          <span>{card.question_count} questions</span>
          {mins && <span>{mins} minutes</span>}
          {card.attempts_allowed === 1 && <span>1 attempt</span>}
          <span>Free</span>
        </div>
        {state === 'upcoming' && toOpen != null && (
          <p className="ev-clock" role="timer" aria-live="off"><small>Opens in</small><b className="num">{fmtCountdown(toOpen)}</b><small>{lagosTime(card.opens_at)}</small></p>
        )}
        {state === 'live' && toClose != null && (
          <p className="ev-clock live" role="timer" aria-live="off"><small>Closes in</small><b className="num">{fmtCountdown(toClose)}</b><small>{lagosTime(card.closes_at)}</small></p>
        )}
        {state === 'closed' && <p className="ev-clock"><small>This giveaway has closed</small><b>{card.players ? `${card.players} took part` : 'Thanks for playing'}</b></p>}
      </section>

      {prizes.length > 0 && (
        <section className="ev-prizes" aria-labelledby="ev-p">
          <h2 id="ev-p">🏆 Prizes{total > 0 ? <small> · {naira(total)} total</small> : null}</h2>
          <ol>
            {prizes.map((p) => (
              <li key={p.place} className={p.place <= 3 ? `top p${p.place}` : ''}>
                <span className="ev-place">{ordinal(p.place)}</span>
                <b className="num">{naira(Number(p.amount))}</b>
                <small>{p.type ?? 'prize'}</small>
              </li>
            ))}
          </ol>
          <p className="muted small">Ranked by score, then fastest finish. One prize per WhatsApp number.</p>
        </section>
      )}

      {card.description && <EventText value={card.description} className="card ev-desc" />}

      {state === 'live' && (resume ? (
        <div className="ev-form card">
          {resume.status === 'in_progress'
            ? <><p><b>You have started this mock.</b> Your timer is still running.</p><button className="btn btn-accent btn-lg btn-block" onClick={() => nav(`/cbt/${resume.id}`)}>Continue my mock</button></>
            : <><p><b>You have taken this mock.</b> One attempt per WhatsApp number.</p><button className="btn btn-accent btn-lg btn-block" onClick={() => nav(`/result/${resume.id}`)}>See my result</button></>}
        </div>
      ) : (
        <form className="ev-form card" onSubmit={(e) => { e.preventDefault(); start(); }} noValidate>
          <h2>Enter to win</h2>
          <div className="field">
            <label htmlFor="ev-name">Your name</label>
            <input id="ev-name" className="input" autoComplete="name" value={name} onChange={(e) => setName(e.target.value)} placeholder="e.g. Chiamaka Obi" maxLength={80}
              aria-invalid={touched && !nameOk} />
            {touched && !nameOk && <small className="error">Enter your name.</small>}
          </div>
          <div className="field">
            <label htmlFor="ev-phone">Your WhatsApp number</label>
            <input id="ev-phone" className="input" type="tel" inputMode="tel" autoComplete="tel" value={phone} onChange={(e) => setPhone(e.target.value)}
              placeholder="0803 123 4567" aria-invalid={touched && !phoneOk} aria-describedby="ev-phone-h" />
            <small id="ev-phone-h" className={touched && !phoneOk ? 'error' : 'muted'}>
              {touched && !phoneOk ? 'Enter a Nigerian number, e.g. 0803 123 4567 or +234 803 123 4567.' : 'This is how we contact you for your prize. One attempt per number.'}
            </small>
          </div>
          <ul className="ev-rules">
            {mins && <li>{mins} minutes from when you tap Start. The timer keeps running if you leave.</li>}
            <li>Your answers save as you go. Lost network? Open this link again to carry on.</li>
            <li>You can go back to earlier questions. Leaving the page is recorded.</li>
            <li>Score, correct answers and explanations right after you submit.</li>
          </ul>
          {cfg.instructions_html && <EventText value={cfg.instructions_html} className="ev-instr small" />}
          {err && <p className="error" role="alert">{err}</p>}
          <button className="btn btn-accent btn-lg btn-block" disabled={busy}>{busy ? 'Starting…' : 'Start the mock'}</button>
          {!session && <p className="muted small ev-note">No sign-up needed. You can save your result to a free KAIRO account at the end.</p>}
        </form>
      ))}
      {state === 'upcoming' && <p className="card ev-note">Come back when it opens. Set a reminder and share the link with your friends now.</p>}

      <div className="ev-actions">
        <a className="btn btn-block ev-wa" href={share.wa} target="_blank" rel="noopener noreferrer">Share on WhatsApp</a>
        {cfg.show_leaderboard !== false && <Link className="btn btn-ghost btn-block" to={`/event/${card.slug}/leaderboard`}>Leaderboard{card.players ? ` · ${card.players} so far` : ''}</Link>}
        {cfg.links?.orientation && <a className="btn btn-ghost btn-block" href={cfg.links.orientation} target="_blank" rel="noopener noreferrer">Join the live announcement</a>}
      </div>
      <p className="ev-foot muted small">Practise questions like these free every day on <Link to="/welcome">KAIRO</Link>. Think Smart. Perform Elite.</p>
    </div>
  );
}
