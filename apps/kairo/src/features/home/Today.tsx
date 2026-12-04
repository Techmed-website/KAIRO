import { useEffect, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { kvGet } from '../../lib/db';
import { predictScore, MIN_PRACTICE, type Prediction, type PredictionInputs } from '../../lib/predict';
import { startPractice } from '../../lib/session';
import { subjectName } from '../../lib/subjects';
import { friendlyError } from '../../lib/supabase';
import type { SubjectCode } from '../../lib/types';
import { toast } from '../../ui/components';
import { loadTopics, type Topic } from '../performance/Performance';
import { myTopicStats } from '../practice/common';
import { cachedFetch, readCache, rpcData } from '../../lib/cache';

interface Due { due: number; upcoming: number; by_subject: { code: SubjectCode; due: number }[] }

/** What to do today: review what you missed, fix your weakest topic, and where your mocks put you. */
export function Today() {
  const nav = useNavigate();
  const [due, setDue] = useState<Due | null>(() => readCache<Due>('home:due')?.value ?? null);
  const [weak, setWeak] = useState<(Topic & { pct: number; attempted: number }) | null>(null);
  const [pred, setPred] = useState<Prediction | null>(() => { const c = readCache<PredictionInputs | null>('home:pred'); return c ? predictScore(c.value) : null; });
  const [target, setTarget] = useState<number | undefined>();
  const [busy, setBusy] = useState('');

  useEffect(() => {
    cachedFetch('home:due', () => rpcData<Due>('review_due')).then((d) => d && setDue(d)).catch(() => {});
    cachedFetch('home:pred', () => rpcData<PredictionInputs | null>('my_prediction_inputs')).then((d) => setPred(predictScore(d))).catch(() => {});
    kvGet<number>('target').then(setTarget);
    Promise.all([loadTopics(), myTopicStats()]).then(([topics, mine]) => {
      const data = mine.filter((s) => s.attempted >= 10);
      const byId = new Map(topics.map((t) => [t.id, t]));
      const worst = ((data ?? []) as { topic_id: number; attempted: number; correct: number }[])
        .filter((s) => byId.has(s.topic_id)).map((s) => ({ ...byId.get(s.topic_id)!, attempted: s.attempted, pct: (100 * s.correct) / s.attempted }))
        .filter((t) => t.pct < 70).sort((a, b) => a.pct - b.pct)[0];
      setWeak(worst ?? null);
    }).catch(() => {});
  }, []);

  const go = async (id: string, req: Parameters<typeof startPractice>[0]) => {
    setBusy(id);
    try { nav(`/cbt/${await startPractice(req)}`); } catch (e) { toast(friendlyError(e)); setBusy(''); }
  };

  const items = [
    due && due.due > 0 && (
      <div key="review" className="today-item">
        <div className="grow"><b>Review {due.due} question{due.due > 1 ? 's' : ''} you missed</b>
          <p className="muted small">{due.by_subject.map((s) => `${subjectName(s.code)} ${s.due}`).join(' · ')}. Spaced review makes them stick.</p></div>
        <button className="btn btn-primary btn-sm" disabled={!!busy} onClick={() => go('review', { mode: 'review', count: Math.min(due.due, 20) })}>{busy === 'review' ? '…' : 'Review'}</button>
      </div>
    ),
    weak && (
      <div key="weak" className="today-item">
        <div className="grow"><b>Fix your weakest topic: {weak.name}</b>
          <p className="muted small num">{subjectName(weak.subject)} · {Math.round(weak.pct)}% so far. 20 questions with explanations.</p></div>
        <button className="btn btn-sm" disabled={!!busy} onClick={() => go('weak', { mode: 'topic', subject: weak.subject, topic_ids: [weak.id], count: 20, feedback: 'instant' })}>{busy === 'weak' ? '…' : 'Practise'}</button>
      </div>
    ),
    pred && (
      <PredictionItem key="pred" pred={pred} target={target} busy={busy}
        onPractise={(code) => go('pred', { mode: 'mixed', subjects: [{ code, count: 20 }], feedback: 'instant' })} />
    ),
  ].filter(Boolean);

  if (!items.length) return null;
  return <section className="stack-sm" aria-labelledby="h-next"><h2 id="h-next">Up next</h2><div className="card today">{items}</div></section>;
}

const fmtDay = (iso: string) => new Date(iso).toLocaleDateString('en-GB', { day: 'numeric', month: 'short' });
const SOURCE: Record<string, string> = { both: 'mock + practice', mock: 'mock', practice: 'practice' };

/** Predicted UTME score with what it is based on, what is missing, and the fastest way to raise it. */
function PredictionItem({ pred, target, busy, onPractise }: { pred: Prediction; target?: number; busy: string; onPractise: (c: SubjectCode) => void }) {
  const basis = [
    pred.mocksUsed ? (pred.mocksUsed === 1 ? `your mock on ${fmtDay(pred.lastMockAt!)}` : `your last ${pred.mocksUsed} mocks`) : '',
    pred.subjects.some((s) => s.source === 'practice' || s.source === 'both') ? 'your last 30 days of practice' : '',
  ].filter(Boolean).join(' and ');
  const skipped = pred.mocksSkipped > 0 && (
    <p className="muted small">{pred.mocksSkipped === 1 ? '1 mock was' : `${pred.mocksSkipped} mocks were`} left out: less than 60% answered (timed out or stopped early).</p>
  );
  const fix = pred.score != null ? pred.weakest : pred.missing[0];
  return (
    <div className="today-item today-pred">
      <div className="grow stack-sm">
        {pred.score != null ? (
          <>
            <b>Predicted UTME score: <span className="num">{pred.score}</span>/400</b>
            <p className="muted small num">Likely {pred.low}–{pred.high}, from {basis}.
              {target ? ` Target ${target}: ${pred.score >= target ? 'on track.' : `${target - pred.score} to go.`}` : ''}</p>
          </>
        ) : (
          <>
            <b>Predicted UTME score: almost ready</b>
            <p className="muted small">Answer {MIN_PRACTICE}+ questions in {pred.missing.map(subjectName).join(', ')}, or take a full mock, to see your score.</p>
          </>
        )}
      </div>
      {fix && <button className="btn btn-sm" disabled={!!busy} onClick={() => onPractise(fix)}>{busy === 'pred' ? '…' : `${pred.score != null ? 'Raise' : 'Practise'} ${subjectName(fix).replace('Use of ', '')}`}</button>}
      {skipped && <div className="pred-full">{skipped}</div>}
      <details className="pred-how pred-full">
        <summary className="small gold-link">How this is worked out</summary>
        <ul className="pred-subjects">
          {pred.subjects.map((s) => (
            <li key={s.code}>
              <span>{subjectName(s.code)}</span>
              <span className="num">{s.estimate != null ? <><b>{s.estimate}</b>/100 <span className="muted">· {SOURCE[s.source!]}</span></>
                : <span className="muted">{s.practiceN ? `${s.practiceN}/${MIN_PRACTICE} questions` : 'no data yet'}</span>}</span>
            </li>
          ))}
        </ul>
        <p className="muted small">Each subject is out of 100 and the four add up to your UTME score. Full mocks count most (only if at least 60% answered).
          Practice from the last 30 days also counts, scaled down a little because exam conditions are harder. It updates after every mock and practice session.
          {pred.guessedSubjects ? ' Set your four subjects in Profile for an exact prediction.' : ''}</p>
      </details>
    </div>
  );
}
