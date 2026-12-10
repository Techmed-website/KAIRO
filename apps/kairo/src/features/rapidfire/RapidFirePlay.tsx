import { useCallback, useEffect, useRef, useState } from 'react';
import { useNavigate, useParams } from 'react-router-dom';
import { logFocusLoss, useIntegritySettings } from '../../lib/integrity';
import { subjectName } from '../../lib/subjects';
import { friendlyError } from '../../lib/supabase';
import type { OptionKey, PaperQuestion } from '../../lib/types';
import { Sheet, Spinner, toast } from '../../ui/components';
import { IcClose } from '../../ui/icons';
import { Options, Stem } from '../cbt/Question';
import { begin, localPaper, markDone, quit, sendMove, type RfState } from './api';
import '../cbt/cbt.css';
import './rapidfire.css';

type Phase = 'loading' | 'play' | 'sending' | 'flash' | 'offline' | 'ending';
interface Pending { q: string; choice: OptionKey | null; skip: boolean; ms: number }

/** How long the right/wrong flash shows before the next question (milliseconds). */
const FLASH_MS = { c: 350, w: 800, t: 800, s: 250 } as const;

/**
 * /rf/:id: the run. One question at a time with its own countdown. Each answer goes to the server, which says right or
 * wrong and keeps score, lives and level. The next question's clock only starts once that answer has been received, so a
 * slow network never costs the student time.
 */
export default function RapidFirePlay() {
  const { id = '' } = useParams();
  const nav = useNavigate();
  const integrity = useIntegritySettings();
  const [qs, setQs] = useState<PaperQuestion[] | null>(null);
  const [st, setSt] = useState<RfState | null>(null);
  const [showPos, setShowPos] = useState(0);           // index of the question on screen
  const [phase, setPhase] = useState<Phase>('loading');
  const [picked, setPicked] = useState<OptionKey | null>(null);
  const [flash, setFlash] = useState<RfState['outcome']>(null);
  const [banner, setBanner] = useState('');
  const [sheet, setSheet] = useState<'quit' | 'left' | null>(null);
  const [now, setNow] = useState(Date.now());
  const qStart = useRef(Date.now());
  const pending = useRef<Pending | null>(null);
  const phaseRef = useRef<Phase>('loading');
  const leaves = useRef(0);
  phaseRef.current = phase;

  const finish = useCallback(async (s: RfState) => {
    setPhase('ending');
    await markDone(id, s);
    nav(`/rf/${id}/result`, { replace: true });
  }, [id, nav]);

  const startQuestion = (pos: number, elapsed = 0) => {
    setShowPos(pos); setPicked(null); setFlash(null);
    qStart.current = Date.now() - elapsed;
    setPhase('play');
  };

  // Load the questions (saved on the phone when the run started) and where the run really is (from the server).
  useEffect(() => {
    Promise.all([localPaper(id), begin(id)]).then(([paper, s]) => {
      if (!paper) { toast('This run was started on another phone. Start a new one here.'); nav('/play/rapid-fire', { replace: true }); return; }
      setQs(paper); setSt(s);
      if (s.ended) { finish(s); return; }
      startQuestion(s.pos, s.elapsed_ms ?? 0);
    }).catch((e) => { toast(friendlyError(e)); nav('/play/rapid-fire', { replace: true }); });
  }, [id]); // eslint-disable-line react-hooks/exhaustive-deps

  const apply = useCallback((res: RfState) => {
    setSt(res);
    if (res.resync || !res.outcome) {
      if (res.ended) { finish(res); return; }
      startQuestion(res.pos, res.elapsed_ms ?? 0); return;
    }
    if (res.level_up) { setBanner(`Level ${res.level}! The clock is now ${res.clock_sec} s.`); setTimeout(() => setBanner(''), 2200); }
    setFlash(res.outcome); setPhase('flash');
    setTimeout(() => { if (res.ended) finish(res); else startQuestion(res.pos); }, FLASH_MS[res.outcome]);
  }, [finish]);

  const send = useCallback(async () => {
    const p = pending.current;
    if (!p) return;
    setPhase('sending');
    try { apply(await sendMove(id, p.q, p.choice, p.skip, p.ms)); pending.current = null; }
    catch { setPhase('offline'); }
  }, [id, apply]);

  const move = useCallback((choice: OptionKey | null, skip: boolean) => {
    if (phaseRef.current !== 'play' || !qs) return;
    pending.current = { q: qs[showPos].id, choice, skip, ms: Date.now() - qStart.current };
    setPicked(choice);
    send();
  }, [qs, showPos, send]);

  // The clock. When it runs out, the question counts as out of time.
  const clockMs = (st?.clock_sec ?? 40) * 1000;
  // While an answer is on its way, the clock on screen freezes at the moment the student tapped.
  const spent = phase === 'play' ? now - qStart.current : pending.current?.ms ?? now - qStart.current;
  const left = Math.max(0, clockMs - spent);
  useEffect(() => { const t = setInterval(() => setNow(Date.now()), 100); return () => clearInterval(t); }, []);
  useEffect(() => { if (phase === 'play' && left <= 0) move(null, false); }, [phase, left, move]);

  // Focus guard: leaving the screen is counted. At the limit the run ends and stays off the board.
  useEffect(() => {
    if (!integrity.focus_guard) return;
    const onVis = () => {
      const live = ['play', 'sending', 'flash', 'offline'].includes(phaseRef.current);
      if (!live) return;
      if (document.visibilityState === 'hidden') {
        leaves.current += 1;
        const out = leaves.current >= integrity.max_leaves;
        logFocusLoss(id, out);
        if (out) quit(id, 'left').then(finish).catch(() => {});
      } else if (leaves.current < integrity.max_leaves) setSheet('left');
    };
    document.addEventListener('visibilitychange', onVis);
    return () => document.removeEventListener('visibilitychange', onVis);
  }, [id, integrity, finish]);

  const endRun = async () => {
    setSheet(null); setPhase('ending');
    try { await finish(await quit(id, 'stopped')); } catch (e) { toast(friendlyError(e)); setPhase('play'); }
  };

  if (!qs || !st || phase === 'loading') return <Spinner label="Getting your run ready" />;
  if (phase === 'ending') return <Spinner label="Adding up your run" />;
  const q = qs[showPos];
  if (!q) return <Spinner label="Adding up your run" />;
  const pct = left / clockMs;
  const toNext = st.next_level_at - st.correct;

  return (
    <div className="rf-play" data-flash={flash ?? undefined}>
      <header className="rf-top">
        <button className="icon-btn" aria-label="End run" onClick={() => setSheet('quit')}><IcClose /></button>
        <span className="rf-lives" aria-label={`${st.lives_left} of ${st.lives} lives left`}>
          {Array.from({ length: st.lives }, (_, i) => <span key={i} className={i < st.lives_left ? 'on' : ''}>♥</span>)}
        </span>
        <span className="rf-level num">Lv {st.level}</span>
        <b className="rf-points num" aria-label={`${st.points} points`}>{st.points.toLocaleString()}</b>
      </header>

      <div className={`rf-clock ${pct < 0.15 ? 'red' : pct < 0.35 ? 'amber' : ''}`} role="timer" aria-label={`${Math.ceil(left / 1000)} seconds left`}>
        <span style={{ width: `${pct * 100}%` }} /><b className="num">{Math.ceil(left / 1000)}</b>
      </div>

      <div className="rf-meta small muted">
        <span className="num">Q{showPos + 1}</span>
        <span>{subjectName(q.subject)}</span>
        <span className="num">{toNext > 0 ? `${toNext} to level ${st.level + 1}` : ''}</span>
        {st.streak >= 3 && <span className="rf-streak num">🔥 {st.streak} in a row</span>}
      </div>

      {banner && <p className="rf-banner" role="status">{banner}</p>}

      <article className="rf-q">
        <Stem q={q} />
        <Options q={q} selected={picked} reveal={false} onSelect={phase === 'play' ? (k) => move(k, false) : undefined} />
      </article>

      {phase === 'offline' ? (
        <div className="card rf-offline" role="alert">
          <p><b>No connection.</b> Your answer is kept and your time is frozen until it goes through.</p>
          <button className="btn btn-accent btn-block" onClick={send}>Try again</button>
        </div>
      ) : (
        <div className="rf-foot">
          <button className="btn grow" disabled={phase !== 'play' || st.skips_left === 0} onClick={() => move(null, true)}>
            Skip ({st.skips_left} free)
          </button>
          {flash && <span className={`rf-verdict ${flash}`} role="status">{flash === 'c' ? `+${st.gained ?? 0}` : flash === 'w' ? 'Wrong' : flash === 't' ? 'Time up' : 'Skipped'}</span>}
        </div>
      )}

      <Sheet open={sheet === 'quit'} onClose={() => setSheet(null)} label="End run">
        <div className="sheet-body stack-sm">
          <h3>End this run?</h3>
          <p className="muted">Your {st.points} points count. The clock keeps running while you decide.</p>
          <button className="btn btn-primary btn-block" onClick={endRun}>End run and see my result</button>
          <button className="btn btn-block" onClick={() => setSheet(null)}>Keep going</button>
        </div>
      </Sheet>
      <Sheet open={sheet === 'left'} onClose={() => setSheet(null)} label="You left the run">
        <div className="sheet-body stack-sm">
          <h3>You left the screen</h3>
          <p className="muted">That is {leaves.current} of {integrity.max_leaves}. At {integrity.max_leaves}, the run ends and does not go on the board. The clock did not stop.</p>
          <button className="btn btn-primary btn-block" onClick={() => setSheet(null)}>Back to my run</button>
        </div>
      </Sheet>
    </div>
  );
}
