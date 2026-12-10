import { useEffect, useMemo, useState } from 'react';
import { Link, useLocation, useNavigate, useParams } from 'react-router-dom';
import { useAuth } from '../../lib/auth';
import { sfx } from '../../lib/sound';
import { startPractice } from '../../lib/session';
import { subjectName } from '../../lib/subjects';
import { friendlyError } from '../../lib/supabase';
import { Spinner, toast } from '../../ui/components';
import { IcBolt, IcChevronDown, IcLock, IcShare, IcTrophy } from '../../ui/icons';
import { Options, Stem, Tutor, whyNotFor } from '../cbt/Question';
import { GuestSignup } from '../onboarding/GuestSignup';
import { deckUrl } from '../flashcards/api';
import { endLine, loadResult, loadReviewItems, markDone, newBoss, newRun, secs, type Move, type ReviewItem, type RfResult } from './api';
import { shareRfCard } from './share';
import '../cbt/cbt.css';
import './rapidfire.css';

type Group = 'w' | 't' | 'try' | 's';
const GROUPS: { key: Group; label: string; lead: string }[] = [
  { key: 'w', label: 'Wrong', lead: 'Read why. This is where the marks are hiding.' },
  { key: 't', label: 'Out of time', lead: 'You ran out of clock. See the quick way to the answer.' },
  { key: 'try', label: 'Skips worth trying', lead: 'You usually get these topics right (60% or more). Trust yourself next time.' },
  { key: 's', label: 'Other skips', lead: 'Good skips are part of exam technique. Here is how to crack them.' },
];

/** /rf/:id/result: the score, the record, the head-to-head, the share card, then every mistake with its explanation. */
export default function RapidFireResult() {
  const { id = '' } = useParams();
  const nav = useNavigate();
  const { session } = useAuth();
  const guest = !!session?.user?.is_anonymous;
  const loc = useLocation();
  const [r, setR] = useState<RfResult | null>(null);
  const [items, setItems] = useState<ReviewItem[] | null>(null);
  const [err, setErr] = useState('');
  const [busy, setBusy] = useState('');
  const [open, setOpen] = useState<string | null>(null);

  useEffect(() => {
    loadResult(id).then((x) => {
      if (!x) { setErr('This run could not be found.'); return; }
      if (!x.ended) { nav(`/rf/${id}`, { replace: true }); return; }
      setR(x); markDone(id, x);
      // Straight after a run (not when opened again later): a fanfare for a record or a beaten boss, three soft notes for a lost fight.
      if ((loc.state as { fresh?: boolean } | null)?.fresh) {
        if (x.end_reason === 'defeated' || x.is_record) sfx.victory(); else if (x.mode === 'boss' || x.end_reason === 'lives') sfx.over();
      }
    }).catch((e) => setErr(friendlyError(e)));
    loadReviewItems(id).then(setItems).catch(() => setItems([]));
  }, [id, nav]); // eslint-disable-line react-hooks/exhaustive-deps

  const byGroup = useMemo(() => {
    const out: Record<Group, { m: Move; it: ReviewItem }[]> = { w: [], t: [], try: [], s: [] };
    if (!r || !items) return out;
    const byId = new Map(items.map((it) => [it.question_id, it]));
    for (const m of r.moves) {
      const it = byId.get(m.q);
      if (!it || m.o === 'c') continue;
      const g: Group = m.o === 's' ? (r.should_try.includes(m.q) ? 'try' : 's') : m.o;
      out[g].push({ m, it });
    }
    return out;
  }, [r, items]);

  if (err) return <div className="page stack"><p className="card error">{err}</p><Link to="/play/rapid-fire" className="btn">Back to Rapid Fire</Link></div>;
  if (!r) return <Spinner label="Adding up your run" />;

  const answered = r.correct + r.wrong;
  const url = `${location.origin}/rf/c/${id}`;
  const share = async () => {
    setBusy('share');
    try { await shareRfCard({ points: r.points, level: r.level, correct: r.correct, avgSec: secs(r.avg_correct_ms), streak: r.best_streak, record: r.is_record, paper: r.mode === 'paper', url, name: r.name.split(' ')[0] }); }
    catch { toast('Could not make the picture. Copy the link instead.'); }
    setBusy('');
  };
  const boss = r.mode === 'boss';
  const again = async () => {
    setBusy('again');
    try { nav(`/rf/${boss && r.boss_topic ? await newBoss(r.boss_topic) : await newRun(r.subjects, r.mode)}`); } catch (e) { toast(friendlyError(e)); setBusy(''); }
  };
  const retry = async () => {
    setBusy('retry');
    try { nav(`/cbt/${await startPractice({ mode: 'retry', attempt_id: id, feedback: 'instant' })}`); }
    catch (e) { toast(friendlyError(e)); setBusy(''); }
  };
  let firstOpenUsed = false; // guests: the first explanation is free, the rest need an account

  return (
    <div className="page stack rf rf-result">
      <p className="eyebrow"><IcBolt width={14} height={14} aria-hidden="true" /> {boss ? `Boss Battle · ${r.boss_name ?? 'Topic'}` : `Rapid Fire${r.challenge_of ? ' challenge' : ''}`}</p>

      {boss ? (
        <section className={`boss-result ${r.end_reason === 'defeated' ? 'won' : ''}`}>
          <span className="big" aria-hidden="true">{r.end_reason === 'defeated' ? '🏆' : '👹'}</span>
          <h1>{r.end_reason === 'defeated' ? 'Boss defeated!' : 'The boss survived'}</h1>
          <p className="muted small">{endLine(r)}</p>
          {r.boss_hp != null && (
            <span className="boss-hp" role="meter" aria-label="Boss health left" aria-valuemin={0} aria-valuemax={r.boss_hp} aria-valuenow={r.boss_hp_left ?? 0}>
              <i style={{ width: `${((r.boss_hp_left ?? 0) / r.boss_hp) * 100}%` }} />
            </span>
          )}
          <p className="small"><b className="num">{r.points.toLocaleString()}</b> points</p>
        </section>
      ) : (
      <section className="rf-score">
        {r.is_record && <span className="rf-pill">New personal record!</span>}
        <b className="num">{r.points.toLocaleString()}</b>
        <span>points</span>
        <p className="muted small">{endLine(r)}</p>
        {!r.is_record && r.best_before != null && <p className="small">Your record: <b className="num">{r.best_before.toLocaleString()}</b>. {r.points >= r.best_before * 0.8 ? 'So close. Go again.' : 'Every run builds the speed.'}</p>}
      </section>
      )}

      {r.opponent && (
        <section className={`card rf-vs ${r.points > r.opponent.points ? 'win' : r.points < r.opponent.points ? 'lose' : ''}`}>
          <div><span className="muted small">You</span><b className="num">{r.points.toLocaleString()}</b></div>
          <span className="rf-vs-mid">vs</span>
          <div><span className="muted small">{r.opponent.name}</span><b className="num">{r.opponent.points.toLocaleString()}</b></div>
          <p className="small">{r.points > r.opponent.points ? `You beat ${r.opponent.name.split(' ')[0]}! Send it back and let them try again.` : r.points === r.opponent.points ? 'A tie! Same questions, same score.' : `${r.opponent.name.split(' ')[0]} wins this one. Read your mistakes below, then take your revenge.`}</p>
        </section>
      )}

      <div className="rf-grid num">
        <div><b>{r.level}</b><span>Level reached</span></div>
        <div><b>{r.correct}/{answered}</b><span>Right ({answered ? Math.round((100 * r.correct) / answered) : 0}%)</span></div>
        <div><b>{secs(r.avg_correct_ms)}</b><span>Per right answer</span></div>
        <div><b>{r.best_streak}</b><span>Best streak</span></div>
      </div>
      <p className="card small rf-pace">
        <b>UTME pace is 40 s a question.</b>{' '}
        {r.avg_correct_ms == null ? 'Get a few right to see your pace.'
          : r.avg_correct_ms <= 20000 ? 'Your right answers came in under half that. At this pace you would have time to come back to skipped questions in the real exam.'
          : r.avg_correct_ms <= 40000 ? 'You are on pace. Now push for more right answers in the first half of the clock.'
          : 'Keep training: speed comes from knowing the concept, and the explanations below show the fast way.'}
        {' '}In the real exam there is no penalty for a wrong answer, so never leave a blank: guess the last ones before time runs out.
      </p>

      {r.week && r.week.rank && <p className="card row"><IcTrophy aria-hidden="true" width={22} height={22} style={{ flex: "none", color: "var(--gold-ic)" }} /><span>You are <b className="num">#{r.week.rank}</b> of {r.week.participants} on this week’s Rapid Fire board.</span></p>}
      {!boss && !r.counts && !r.challenge_of && !guest && <p className="muted small">This run does not go on the board{r.end_reason === 'left' ? ' because you left the screen' : ''}.</p>}

      {r.challengers.length > 0 && (
        <section className="card stack-sm">
          <h3>Friends who took your challenge</h3>
          <ul className="rf-chal">{r.challengers.map((c, i) => <li key={i}><span>{c.name}</span><b className="num">{c.points.toLocaleString()}</b><span className="small">{c.beat ? 'beat you' : 'you won'}</span></li>)}</ul>
        </section>
      )}

      {boss ? (
      <div className="stack-sm">
        <button className="btn btn-primary btn-lg btn-block" onClick={again} disabled={!!busy}>{busy === 'again' ? 'Loading…' : r.end_reason === 'defeated' ? 'Fight it again' : 'Rematch'}</button>
        {r.boss_topic != null && r.subjects[0] && (
          <Link className="btn btn-block" to={deckUrl({ deck: 'subject', subject: r.subjects[0], topic: r.boss_topic })}>Revise {r.boss_name ?? 'this topic'} with flashcards</Link>
        )}
        <Link to="/play/boss" className="btn btn-block">All bosses</Link>
      </div>
      ) : (
      <div className="stack-sm">
        <button className="btn btn-accent btn-lg btn-block" onClick={share} disabled={!!busy}><IcShare /> {busy === 'share' ? 'Making your card…' : 'Share: beat my score'}</button>
        {!guest && <button className="btn btn-primary btn-block" onClick={again} disabled={!!busy}>{busy === 'again' ? 'Loading…' : 'Go again'}</button>}
        {!guest && <Link to="/play/rapid-fire" className="btn btn-block">Rapid Fire board</Link>}
      </div>
      )}

      {guest && (
        <GuestSignup id="guest-signup" source="result" attemptId={id} returnTo={`/rf/${id}/result`} onSaved={() => location.reload()}
          heading="Save your score and see every explanation"
          lead="Create your free account in 20 seconds: keep this run, get on the Rapid Fire board, read the full explanation for every question and keep a daily streak." />
      )}

      <section className="stack" aria-labelledby="rf-learn">
        <div>
          <h2 id="rf-learn">Learn from this run</h2>
          <p className="muted small">Each mistake opens the full TECHMED explanation: the concept, the steps, and why each wrong option is wrong.</p>
        </div>
        {!items ? <Spinner label="Loading explanations" /> : GROUPS.every((g) => !byGroup[g.key].length) ? (
          <p className="card muted">No mistakes to show. Clean run!</p>
        ) : GROUPS.filter((g) => byGroup[g.key].length).map((g) => (
          <div key={g.key} className="stack-sm">
            <h3 className="rf-h3">{g.label} <span className="badge num">{byGroup[g.key].length}</span></h3>
            <p className="muted small">{g.lead}</p>
            {byGroup[g.key].map(({ m, it }) => {
              const locked = guest && firstOpenUsed;
              if (guest && !firstOpenUsed) firstOpenUsed = true;
              const isOpen = open === m.q && !locked;
              const q = { ...it, id: it.question_id };
              return (
                <article key={m.q} className={`card rf-item ${isOpen ? 'open' : ''}`}>
                  <button className="rf-item-h" aria-expanded={isOpen} onClick={() => (locked ? document.getElementById('guest-signup')?.scrollIntoView({ behavior: 'smooth' }) : setOpen(isOpen ? null : m.q))}>
                    <span className="badge">{subjectName(it.subject)}</span>
                    <span className="grow small muted num">{secs(m.ms)}</span>
                    {locked ? <IcLock aria-label="Sign up to open" /> : <IcChevronDown style={{ transform: isOpen ? 'rotate(180deg)' : undefined }} />}
                  </button>
                  <Stem q={q} />
                  {isOpen && (
                    <>
                      <Options q={q} selected={it.selected} reveal whyNot={whyNotFor(q)} />
                      <Tutor q={q} selected={it.selected} />
                    </>
                  )}
                  {locked && <p className="small muted">Create your free account to open this explanation.</p>}
                </article>
              );
            })}
          </div>
        ))}
        {!guest && r.wrong > 0 && (
          <button className="btn btn-block" onClick={retry} disabled={!!busy}>{busy === 'retry' ? 'Loading…' : `Practise my ${r.wrong} wrong answer${r.wrong === 1 ? '' : 's'} again (no clock)`}</button>
        )}
      </section>
    </div>
  );
}
