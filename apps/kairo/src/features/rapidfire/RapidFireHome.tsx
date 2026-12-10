import { useEffect, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { useAuth } from '../../lib/auth';
import { friendlyError } from '../../lib/supabase';
import type { SubjectCode } from '../../lib/types';
import { Spinner, Tabs, toast } from '../../ui/components';
import { IcBack, IcBolt, IcTrophy } from '../../ui/icons';
import { SUBJECT_ICONS } from '../../ui/subjectIcons';
import { loadBoard, loadHome, newRun, type Board, type RfHome } from './api';
import { BoardList } from './BoardList';
import './rapidfire.css';

const ORDER: SubjectCode[] = ['ENG', 'MTH', 'PHY', 'CHM', 'BIO'];
const NAMES: Record<SubjectCode, string> = { ENG: 'English', MTH: 'Maths', PHY: 'Physics', CHM: 'Chemistry', BIO: 'Biology' };

/** /play/rapid-fire: what Rapid Fire is, your record, pick subjects, go. The weekly board sits underneath. */
export default function RapidFireHome() {
  const nav = useNavigate();
  const { subjectCodes } = useAuth();
  const [home, setHome] = useState<RfHome | null>(null);
  const [err, setErr] = useState('');
  const [picked, setPicked] = useState<SubjectCode[] | null>(null);
  const [busy, setBusy] = useState(false);
  const [period, setPeriod] = useState<'week' | 'all'>('week');
  const [board, setBoard] = useState<Board | null>(null);

  useEffect(() => {
    loadHome().then((h) => {
      setHome(h);
      // Default: the subjects of your last run, else your UTME subjects.
      setPicked((p) => p ?? (h.last_subjects?.length ? h.last_subjects : subjectCodes.length ? subjectCodes : ['ENG']));
    }).catch((e) => setErr(friendlyError(e)));
  }, []); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { setBoard(null); loadBoard(period).then(setBoard).catch(() => setBoard({ participants: 0, rows: [], me: null })); }, [period]);

  const toggle = (c: SubjectCode) => setPicked((p) => {
    const cur = p ?? [];
    if (cur.includes(c)) return cur.length > 1 ? cur.filter((x) => x !== c) : cur; // at least one subject
    return cur.length >= 4 ? cur : [...cur, c];                                      // at most four (like UTME)
  });

  const go = async () => {
    if (!picked?.length) return;
    setBusy(true);
    try { nav(`/rf/${await newRun(picked)}`); }
    catch (e) { toast(friendlyError(e)); setBusy(false); }
  };

  if (err) return <div className="page"><p className="card error">{err}</p></div>;
  if (!home || !picked) return <Spinner label="Loading Rapid Fire" />;
  const r = home.rules;

  return (
    <div className="page stack rf">
      <div className="row"><Link to="/practice" className="icon-btn" aria-label="Back to Practice"><IcBack /></Link><p className="eyebrow grow">Game mode</p></div>

      <section className="rf-hero">
        <span className="rf-hero-ic" aria-hidden="true"><IcBolt /></span>
        <h1>Rapid Fire</h1>
        <p>How far can you go? One question at a time, against the clock. Speed scores, but only when you are right.</p>
        <div className="rf-stats num">
          <div><b>{home.best_all ?? '–'}</b><span>Your record</span></div>
          <div><b>{home.best_level ?? '–'}</b><span>Best level</span></div>
          <div><b>{home.board.me ? `#${home.board.me.rank}` : '–'}</b><span>This week</span></div>
        </div>
      </section>

      {home.unfinished && (
        <Link to={`/rf/${home.unfinished}`} className="btn btn-block">You have a run going. Continue it (the clock kept running)</Link>
      )}

      <section className="card stack-sm">
        <h2 className="rf-h2">How it works</h2>
        <ul className="rf-rules">
          <li><b>{r.start_clock_sec} seconds</b> a question to start: real UTME pace. Every {r.correct_per_level} right answers, you level up and the clock drops by {r.clock_step_sec} s.</li>
          <li><b>Right and fast</b> scores most. Points are multiplied by your level. A wrong answer scores nothing.</li>
          <li><b>{r.lives} lives.</b> A wrong answer or running out of time costs one. You get {r.free_skips} free skips, so use them on the hard ones.</li>
          <li><b>Every mistake teaches.</b> After the run you get the full explanation for each one.</li>
          <li>Go all {r.run_length} questions and you have done a full UTME paper.</li>
        </ul>
      </section>

      <section className="stack-sm" aria-labelledby="rf-subj">
        <h2 id="rf-subj" className="rf-h2">Your subjects <span className="muted small">(pick 1 to 4)</span></h2>
        <div className="pick-grid">
          {ORDER.map((c) => {
            const I = SUBJECT_ICONS[c];
            return (
              <button key={c} type="button" className={`pick s-${c}`} aria-pressed={picked.includes(c)} onClick={() => toggle(c)}>
                <I aria-hidden="true" />{NAMES[c]}
              </button>
            );
          })}
        </div>
      </section>

      <button className="btn btn-accent btn-lg btn-block" onClick={go} disabled={busy}>
        {busy ? 'Loading your questions…' : 'Start Rapid Fire'}
      </button>
      <p className="muted small rf-center">Needs internet while you play. Leaving the screen counts against you.</p>

      <section className="stack-sm" aria-labelledby="rf-board">
        <div className="sec-head"><h2 id="rf-board"><IcTrophy aria-hidden="true" width={18} height={18} /> Rapid Fire board</h2></div>
        <Tabs value={period} onChange={setPeriod} label="Board period" items={[{ value: 'week', label: 'This week' }, { value: 'all', label: 'All time' }]} />
        {board ? <BoardList board={board} /> : <Spinner label="Loading the board" />}
        <p className="muted small">Your best run counts. Your own runs only (challenges are head-to-head). Runs where you left the screen do not count.</p>
      </section>
    </div>
  );
}
