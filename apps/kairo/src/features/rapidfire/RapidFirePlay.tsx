import { useCallback, useEffect, useRef, useState } from 'react';
import { useNavigate, useParams } from 'react-router-dom';
import { logFocusLoss, useIntegritySettings } from '../../lib/integrity';
import { subjectName } from '../../lib/subjects';
import { friendlyError } from '../../lib/supabase';
import type { OptionKey, PaperQuestion } from '../../lib/types';
import { Sheet, Spinner, toast } from '../../ui/components';
import { IcClose } from '../../ui/icons';
import { SoundButton } from '../../ui/SoundButton';
import { sfx } from '../../lib/sound';
import { Options, Stem } from '../cbt/Question';
import { begin, fetchMore, localPaper, markDone, quit, sendMove, type RfState } from './api';
import '../cbt/cbt.css';
import './rapidfire.css';

interface Pending { q: string; choice: OptionKey | null; skip: boolean; ms: number }
interface Verdict { o: 'c' | 'w' | 't' | 's'; gained: number; n: number }

/** How long the tapped option stays lit before the next question slides in (milliseconds). Also stops double taps. */
const TAP_MS = 160;
/** If this many answers are still on their way (very slow network), the clock pauses until they catch up. */
const MAX_AHEAD = 3;
/** Endless: fetch the next batch of questions when fewer than this many are left on the phone. */
const PREFETCH_AT = 15;

/**
 * /rf/:id: the run. One question at a time, each with its own countdown.
 *
 * It never waits for the network: the next question appears the moment you tap. Answers are sent to the server in the
 * background, one after another, and the server marks them (the answer key is never on the phone). Score, hearts and the
 * green/red flash update as each mark comes back, usually a split second later. Only if the network falls well behind
 * (or drops) does the clock pause, so a slow connection never costs the student time.
 */
export default function RapidFirePlay() {
  const { id = '' } = useParams();
  const nav = useNavigate();
  const integrity = useIntegritySettings();
  const [qs, setQs] = useState<PaperQuestion[] | null>(null);
  const [st, setSt] = useState<RfState | null>(null);
  const [cur, setCur] = useState(0);                     // index of the question on screen
  const [picked, setPicked] = useState<OptionKey | null>(null);
  const [behind, setBehind] = useState(0);               // answers not yet marked by the server
  const [queuedSkips, setQueuedSkips] = useState(0);
  const [offline, setOffline] = useState(false);
  const [ending, setEnding] = useState(false);
  const [verdict, setVerdict] = useState<Verdict | null>(null);
  const [banner, setBanner] = useState('');
  const [sheet, setSheet] = useState<'quit' | 'left' | null>(null);
  const [now, setNow] = useState(Date.now());

  const queue = useRef<Pending[]>([]);
  const sending = useRef(false);
  const done = useRef(false);
  const fetching = useRef(false);
  const qStart = useRef(Date.now());
  const pausedAt = useRef<number | null>(null);
  const lockUntil = useRef(0);
  const leaves = useRef(0);
  const verdictTimer = useRef<number>();

  const finish = useCallback(async (s: RfState) => {
    if (done.current) return;
    done.current = true; queue.current = []; setEnding(true);
    await markDone(id, s);
    nav(`/rf/${id}/result`, { replace: true, state: { fresh: true } });
  }, [id, nav]);

  // Load the questions (saved on the phone when the run started) and where the run really is (from the server).
  useEffect(() => {
    Promise.all([localPaper(id), begin(id)]).then(async ([paper, s]) => {
      if (!paper) { toast('This run was started on another phone. Start a new one here.'); nav('/play/rapid-fire', { replace: true }); return; }
      if (s.ended) { setSt(s); finish(s); return; }
      if (s.total > paper.length) paper = [...paper, ...await fetchMore(id, paper.length).catch(() => [])];
      setQs(paper); setSt(s); setCur(s.pos);
      qStart.current = Date.now() - (s.elapsed_ms ?? 0);
    }).catch((e) => { toast(friendlyError(e)); nav('/play/rapid-fire', { replace: true }); });
  }, [id]); // eslint-disable-line react-hooks/exhaustive-deps

  const showVerdict = (v: Verdict) => {
    setVerdict(v);
    window.clearTimeout(verdictTimer.current);
    verdictTimer.current = window.setTimeout(() => setVerdict(null), v.o === 'c' ? 700 : 1100);
  };

  const apply = useCallback((res: RfState) => {
    setSt(res);
    if (res.ended) { finish(res); return; }
    if (res.resync) {
      // The server and the phone disagree on which question is next (e.g. a page reload mid-send): follow the server.
      queue.current = []; setQueuedSkips(0); setCur(res.pos); setPicked(null);
      qStart.current = Date.now() - (res.elapsed_ms ?? 0);
      return;
    }
    if (res.outcome) {
      showVerdict({ o: res.outcome, gained: res.gained ?? 0, n: res.pos });
      if (res.outcome === 'c') { if (res.mode === 'boss') sfx.hit(res.streak); else sfx.correct(res.streak); }
      else if (res.outcome === 'w' || res.outcome === 't') sfx.wrong();
    }
    if (res.level_up) window.setTimeout(sfx.levelUp, 350);
    if (res.level_up) { setBanner(`Level ${res.level}! The clock is now ${res.clock_sec} s.`); setTimeout(() => setBanner(''), 2200); }
  }, [finish]);

  // Send waiting answers, strictly one after another (the server needs them in order).
  const pump = useCallback(async () => {
    if (sending.current || done.current) return;
    sending.current = true;
    try {
      while (queue.current.length && !done.current) {
        const p = queue.current[0];
        let res: RfState;
        try { res = await sendMove(id, p.q, p.choice, p.skip, p.ms); }
        catch { setOffline(true); return; }
        queue.current.shift();
        if (p.skip) setQueuedSkips((n) => Math.max(0, n - 1));
        setBehind(queue.current.length);
        apply(res);
      }
    } finally { sending.current = false; }
  }, [id, apply]);

  const retry = () => { setOffline(false); pump(); };

  const atEnd = !!qs && cur >= qs.length;
  const frozen = offline || behind >= MAX_AHEAD || atEnd || ending || !qs || !st;

  // Pausing the clock: when it starts again, the paused time is given back.
  useEffect(() => {
    if (frozen) { if (pausedAt.current == null) pausedAt.current = Date.now(); }
    else if (pausedAt.current != null) { qStart.current += Date.now() - pausedAt.current; pausedAt.current = null; }
  }, [frozen]);

  const move = useCallback((choice: OptionKey | null, skip: boolean) => {
    if (frozen || !qs || Date.now() < lockUntil.current) return;
    const q = qs[cur];
    if (!q) return;
    queue.current.push({ q: q.id, choice, skip, ms: Date.now() - qStart.current });
    if (skip) setQueuedSkips((n) => n + 1);
    setBehind(queue.current.length);
    setPicked(choice);
    if (choice) sfx.tap();
    lockUntil.current = Date.now() + TAP_MS;
    pump();
    window.setTimeout(() => { setCur((c) => c + 1); setPicked(null); qStart.current = Date.now(); }, choice ? TAP_MS : 0);
  }, [frozen, qs, cur, pump]);

  // Endless and Boss Battle: keep questions coming before they run out on the phone.
  useEffect(() => {
    if (!qs || !st || st.mode === 'paper' || fetching.current) return;
    if (qs.length - cur >= PREFETCH_AT || st.total <= qs.length) return;
    fetching.current = true;
    fetchMore(id, qs.length)
      .then((more) => { if (more.length) setQs((old) => old ? [...old, ...more.filter((m) => !old.some((o) => o.id === m.id))] : old); })
      .catch(() => {})
      .finally(() => { fetching.current = false; });
  }, [id, qs, st, cur]);

  // Reached the last question on the phone with nothing more to show: ask the server where things stand.
  useEffect(() => {
    if (!atEnd || behind > 0 || offline || done.current) return;
    const t = window.setTimeout(() => begin(id).then((s) => { setSt(s); if (s.ended) finish(s); }).catch(() => {}), 1500);
    return () => window.clearTimeout(t);
  }, [atEnd, behind, offline, id, finish]);

  // The clock. When it runs out, the question counts as out of time.
  const clockMs = (st?.clock_sec ?? 40) * 1000;
  const spent = (pausedAt.current ?? now) - qStart.current;
  const left = Math.max(0, clockMs - spent);
  useEffect(() => { const t = setInterval(() => setNow(Date.now()), 100); return () => clearInterval(t); }, []);
  useEffect(() => { if (!frozen && left <= 0) move(null, false); }, [frozen, left, move]);
  // The last five seconds tick, faster-sounding in the last three.
  const secLeft = Math.ceil(left / 1000);
  useEffect(() => { if (!frozen && secLeft > 0 && secLeft <= 5) sfx.tick(secLeft <= 3); }, [secLeft, frozen]);

  // Focus guard: leaving the screen is counted. At the limit the run ends and stays off the board.
  useEffect(() => {
    if (!integrity.focus_guard) return;
    const onVis = () => {
      if (done.current || !qs) return;
      if (document.visibilityState === 'hidden') {
        leaves.current += 1;
        const out = leaves.current >= integrity.max_leaves;
        logFocusLoss(id, out);
        if (out) quit(id, 'left').then(finish).catch(() => {});
      } else if (leaves.current < integrity.max_leaves) setSheet('left');
    };
    document.addEventListener('visibilitychange', onVis);
    return () => document.removeEventListener('visibilitychange', onVis);
  }, [id, integrity, finish, qs]);

  const endRun = async () => {
    setSheet(null); setEnding(true);
    // Let answers already tapped reach the server first (up to 6 seconds), so none are lost.
    for (let i = 0; i < 30 && queue.current.length && !done.current; i++) await new Promise((r) => setTimeout(r, 200));
    if (done.current) return;
    try { await finish(await quit(id, 'stopped')); } catch (e) { toast(friendlyError(e)); setEnding(false); }
  };

  if (!qs || !st) return <Spinner label="Getting your run ready" />;
  if (ending) return <Spinner label="Adding up your run" />;
  const q = qs[cur];
  if (!q) return <Spinner label={st.mode !== 'paper' && behind === 0 ? 'Loading more questions' : 'Adding up your run'} />;

  const pct = left / clockMs;
  const boss = st.mode === 'boss' && st.boss_hp ? { hp: st.boss_hp, left: Math.max(0, st.boss_hp_left ?? st.boss_hp) } : null;
  const toNext = st.next_level_at - st.correct;
  const skipsLeft = Math.max(0, st.skips_left - queuedSkips);

  return (
    <div className="rf-play" data-flash={verdict && verdict.o !== 's' ? verdict.o : undefined}>
      <header className="rf-top">
        <button className="icon-btn" aria-label="End run" onClick={() => setSheet('quit')}><IcClose /></button>
        {st.lives != null && st.lives_left != null ? (
          <span className="rf-lives" aria-label={`${st.lives_left} of ${st.lives} lives left`}>
            {Array.from({ length: st.lives }, (_, i) => <span key={i} className={i < st.lives_left! ? 'on' : ''}>♥</span>)}
          </span>
        ) : (
          <span className="rf-level num">{cur + 1}/{st.total}</span>
        )}
        <span className="rf-level num">Lv {st.level}</span>
        <b className="rf-points num" aria-label={`${st.points} points`}>{st.points.toLocaleString()}</b>
        <SoundButton />
      </header>
      {verdict && verdict.o !== 's' && <i className={`rf-glow ${verdict.o === 'c' ? 'c' : 'w'}`} key={`g${verdict.n}`} aria-hidden="true" />}

      <div className={`rf-clock ${pct < 0.15 ? 'red' : pct < 0.35 ? 'amber' : ''}`} role="timer" aria-label={`${Math.ceil(left / 1000)} seconds left`}>
        <span style={{ width: `${pct * 100}%` }} /><b className="num">{Math.ceil(left / 1000)}</b>
      </div>

      <div className="rf-meta small muted">
        <span className="num">Q{cur + 1}</span>
        <span>{subjectName(q.subject)}</span>
        <span className="num">{toNext > 0 && !boss ? `${toNext} to level ${st.level + 1}` : ''}</span>
        {st.streak >= 3 && <span className="rf-streak num">🔥 {st.streak} in a row</span>}
      </div>

      {boss && (
        <div className={`boss-bar ${verdict?.o === 'c' ? 'hit' : ''}`} key={boss ? `b${boss.left}` : undefined}
          role="meter" aria-label={`${st.boss_name ?? 'Boss'} health`} aria-valuemin={0} aria-valuemax={boss.hp} aria-valuenow={boss.left}>
          <span className="nm small">👹 {st.boss_name ?? 'Boss'}</span>
          <span className="boss-hp"><i style={{ width: `${(boss.left / boss.hp) * 100}%` }} /></span>
          <b className="num small">{boss.left}/{boss.hp}</b>
        </div>
      )}

      {banner && <p className="rf-banner" role="status">{banner}</p>}

      <article className="rf-q rf-slide" key={q.id}>
        <Stem q={q} />
        <Options q={q} selected={picked} reveal={false} onSelect={frozen ? undefined : (k) => move(k, false)} />
      </article>

      {offline ? (
        <div className="card rf-offline" role="alert">
          <p><b>No connection.</b> Your answers are kept and your clock is paused until they go through.</p>
          <button className="btn btn-accent btn-block" onClick={retry}>Try again</button>
        </div>
      ) : (
        <div className="rf-foot">
          <button className="btn grow" disabled={frozen || skipsLeft === 0} onClick={() => move(null, true)}>
            Skip ({skipsLeft} free)
          </button>
          {behind >= MAX_AHEAD
            ? <span className="rf-verdict small muted" role="status">Catching up…</span>
            : verdict && (
              <span className={`rf-verdict ${verdict.o}`} role="status" key={verdict.n}>
                {verdict.o === 'c' ? (boss ? `Hit! +${verdict.gained}` : `+${verdict.gained}`) : verdict.o === 'w' ? 'Wrong' : verdict.o === 't' ? 'Time up' : 'Skipped'}
              </span>
            )}
        </div>
      )}

      <Sheet open={sheet === 'quit'} onClose={() => setSheet(null)} label="End run">
        <div className="sheet-body stack-sm">
          <h3>End this run?</h3>
          <p className="muted">Your {st.points.toLocaleString()} points count. The clock keeps running while you decide.</p>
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
