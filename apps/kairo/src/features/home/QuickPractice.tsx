import { useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { clock } from '../../lib/score';
import { startPractice } from '../../lib/session';
import { subjectName } from '../../lib/subjects';
import { friendlyError } from '../../lib/supabase';
import type { LocalAttempt, SubjectCode } from '../../lib/types';
import { toast } from '../../ui/components';
import { IcClipboard, IcNext, IcSliders } from '../../ui/icons';
import { SUBJECT_ICONS } from '../../ui/subjectIcons';

const short = (c: SubjectCode) => subjectName(c).replace('Use of ', '');

/**
 * "Practise now": the student's subjects as one-tap 10-question sets (instant feedback), custom practice and review.
 * Custom practice is where students spend most of their time, so it sits on the first screen, right under the quiz.
 */
export function QuickPractice({ subjects, active, remaining, due }: { subjects: SubjectCode[]; active?: LocalAttempt; remaining: number | null; due: number }) {
  const nav = useNavigate();
  const [busy, setBusy] = useState<string | null>(null);

  const go = async (id: string, req: Parameters<typeof startPractice>[0]) => {
    setBusy(id);
    try { nav(`/cbt/${await startPractice(req)}`); } catch (e) { toast(friendlyError(e)); setBusy(null); }
  };

  return (
    <section className="qp" aria-labelledby="h-qp">
      <div className="sec-head"><h2 id="h-qp">Practise now</h2><span className="small muted">10 questions · answers as you go</span></div>
      {active && (
        <Link to={`/cbt/${active.id}`} className="qp-continue">
          <span className="grow"><b>Continue: {active.title}</b>
            <span className="small num">{Object.values(active.answers).filter((x) => x.selected).length} answered{remaining != null ? ` · ${clock(remaining)} left` : ''}</span></span>
          <IcNext aria-hidden="true" />
        </Link>
      )}
      <div className="qp-subjects">
        {subjects.slice(0, 4).map((c) => {
          const I = SUBJECT_ICONS[c];
          return (
            <button key={c} className={`qp-sub s-${c}`} disabled={!!busy}
              onClick={() => go(c, { mode: 'mixed', subjects: [{ code: c, count: 10 }], feedback: 'instant' })}>
              <span className="qp-ic" aria-hidden="true"><I /></span>
              <b>{busy === c ? 'Loading…' : short(c)}</b>
            </button>
          );
        })}
      </div>
      <div className="qp-more">
        <Link to="/practice" className="qp-chip"><IcSliders aria-hidden="true" />Custom practice</Link>
        {due > 0
          ? <button className="qp-chip" disabled={!!busy} onClick={() => go('review', { mode: 'review', count: Math.min(due, 20) })}>
              🔁 {busy === 'review' ? 'Loading…' : `Review ${due} missed`}</button>
          : <Link to="/practice/mock" className="qp-chip"><IcClipboard aria-hidden="true" />Full JAMB mock</Link>}
      </div>
    </section>
  );
}
