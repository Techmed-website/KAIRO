import { useEffect, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { friendlyError } from '../../lib/supabase';
import { subjectName } from '../../lib/subjects';
import type { SubjectCode } from '../../lib/types';
import { IcBack, IcBook, IcCheckCircle } from '../../ui/icons';
import { SUBJECT_ICONS } from '../../ui/subjectIcons';
import { loadReport, shortDate, type Report as R } from './api';
import { ShareDay } from './ShareDay';
import './op100.css';

const band = (pct: number) => (pct >= 70 ? 'good' : pct >= 50 ? 'mid' : 'low');

/** After every set: the score, the explanations one tap away, score by subject, and the weakest topics with where to fix them. */
export default function Report() {
  const { day = '' } = useParams();
  const [r, setR] = useState<R | null | undefined>(undefined);
  const [err, setErr] = useState('');
  useEffect(() => { loadReport(day).then(setR).catch((e) => { setErr(friendlyError(e)); setR(null); }); }, [day]);

  if (r === undefined) return <div className="page op"><div className="skeleton" style={{ height: 180 }} /><div className="skeleton" style={{ height: 240 }} /></div>;
  if (!r) return <div className="page op"><p className="card">{err}</p><Link className="btn btn-block" to="/op100">Back to Operation 100</Link></div>;

  const d = r.day;
  const pct = d.total ? Math.round((100 * (d.score ?? 0)) / d.total) : 0;
  const weak = r.topics.filter((t) => t.pct < 60).slice(0, 5);
  const strong = [...r.topics].reverse().filter((t) => t.pct >= 70).slice(0, 3);
  const status = !d.completed ? 'open' : d.on_time ? 'ok' : 'late';

  return (
    <div className="page op">
      <nav className="crumbs-lite"><Link to="/op100" className="icon-btn" aria-label="Back to Operation 100"><IcBack /></Link></nav>
      <header className="op-hero op-score">
        <p className="op-kicker">DAY {d.day_no} · {shortDate(d.day).toUpperCase()}{d.is_mock ? ' · UTME MOCK' : ''}</p>
        <div className="op-score-row">
          <h1 className="num">{d.score ?? 0}<span>/{d.total}</span></h1>
          <div className={`op-ring b-${band(pct)}`} style={{ ['--p' as string]: pct }} aria-label={`${pct} percent`}><b className="num">{pct}%</b></div>
        </div>
        <p className={`op-status s-${status}`}>
          {status === 'ok' && <IcCheckCircle aria-hidden="true" />}
          {status === 'open' ? 'Not counted yet: answer every question and submit.' : status === 'ok' ? 'Done on time. One more day in the race.' : 'Cleared late: this day counts as a miss.'}
        </p>
      </header>

      {d.completed && <ShareDay day={d.day} report={r} />}

      <Link className={`btn ${d.completed ? '' : 'btn-primary '}btn-lg btn-block`} to={`/review/${r.attempt_id}`}><IcBook aria-hidden="true" /> See every question explained</Link>

      <section className="card op-step" aria-labelledby="h-subj">
        <h2 id="h-subj">By subject</h2>
        <div className="op-bars">
          {r.subjects.map((s) => {
            const p = s.total ? Math.round((100 * s.correct) / s.total) : 0, Icon = SUBJECT_ICONS[s.subject as SubjectCode];
            return (
              <div key={s.subject} className={`op-bar s-${s.subject.toLowerCase()}`}>
                <span className="op-subj-ic">{Icon && <Icon aria-hidden="true" />}</span>
                <div className="grow">
                  <div className="row-between"><b>{subjectName(s.subject)}</b><span className="num small"><b>{s.correct}</b>/{s.total} · {p}%</span></div>
                  <div className="op-track"><i className={`b-${band(p)}`} style={{ width: `${p}%` }} /></div>
                </div>
              </div>
            );
          })}
        </div>
      </section>

      {weak.length > 0 && (
        <section className="card op-step" aria-labelledby="h-weak">
          <div>
            <h2 id="h-weak">Fix these next</h2>
            <p className="small muted">Your weakest topics in this set, worst first.</p>
          </div>
          <ul className="op-topics">
            {weak.map((t) => (
              <li key={t.topic_id} className="op-topic">
                <span className={`op-pct-chip num b-${band(t.pct)}`}>{t.pct}%</span>
                <div className="grow"><b>{t.topic}</b><span className="small muted num">{subjectName(t.subject)} · {t.correct} of {t.total} right</span></div>
                {t.resource && (t.resource.owned
                  ? <a className="btn btn-sm" href={t.resource.read_url} target="_blank" rel="noopener">Read</a>
                  : <a className="btn btn-sm btn-accent" href={t.resource.url} target="_blank" rel="noopener">Get book</a>)}
              </li>
            ))}
          </ul>
          {weak.some((t) => t.resource) && <p className="small muted">Books open on techmedng.com.</p>}
        </section>
      )}

      {strong.length > 0 && (
        <section className="card op-step" aria-labelledby="h-strong">
          <h2 id="h-strong">Your strongest topics</h2>
          <ul className="op-topics">
            {strong.map((t) => (
              <li key={t.topic_id} className="op-topic">
                <span className="op-pct-chip num b-good">{t.pct}%</span>
                <div className="grow"><b>{t.topic}</b><span className="small muted num">{subjectName(t.subject)} · {t.correct} of {t.total} right</span></div>
              </li>
            ))}
          </ul>
        </section>
      )}

      <Link className="btn btn-block" to="/op100#days">All your days</Link>
      <Link className="btn btn-ghost btn-block" to="/op100">Back to Operation 100</Link>
    </div>
  );
}
