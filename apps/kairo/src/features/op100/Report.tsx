import { useEffect, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { friendlyError } from '../../lib/supabase';
import { subjectName } from '../../lib/subjects';
import { IcBack } from '../../ui/icons';
import { loadReport, shortDate, type Report as R } from './api';
import './op100.css';

/** After every set: score by subject, weakest and strongest topics, and where to fix the weak ones. */
export default function Report() {
  const { day = '' } = useParams();
  const [r, setR] = useState<R | null | undefined>(undefined);
  const [err, setErr] = useState('');
  useEffect(() => { loadReport(day).then(setR).catch((e) => { setErr(friendlyError(e)); setR(null); }); }, [day]);

  if (r === undefined) return <div className="page op"><div className="skeleton" style={{ height: 300 }} /></div>;
  if (!r) return <div className="page op"><p className="card">{err}</p><Link className="btn" to="/op100">Back to Operation 100</Link></div>;

  const d = r.day;
  const pct = d.total ? Math.round((100 * (d.score ?? 0)) / d.total) : 0;
  const weak = r.topics.filter((t) => t.pct < 60).slice(0, 5);
  const strong = [...r.topics].reverse().filter((t) => t.pct >= 70).slice(0, 3);

  return (
    <div className="page op">
      <nav className="crumbs-lite"><Link to="/op100" className="icon-btn" aria-label="Back to Operation 100"><IcBack /></Link></nav>
      <header className="op-hero op-hero-sm">
        <p className="op-kicker">DAY {d.day_no} · {shortDate(d.day).toUpperCase()}{d.is_mock ? ' · UTME MOCK' : ''}</p>
        <h1 className="num">{d.score}/{d.total} <span className="op-pct">{pct}%</span></h1>
        <p className="op-sub">{!d.completed ? 'Not counted yet: answer every question in the set.' : d.on_time ? 'Done on time. That is one more day in the race.' : 'Cleared, but this day counts as a miss.'}</p>
      </header>

      <section className="card stack-sm" aria-labelledby="h-subj">
        <h2 id="h-subj">By subject</h2>
        {r.subjects.map((s) => (
          <div key={s.subject} className="op-bar">
            <span>{subjectName(s.subject)}</span>
            <div className="op-track"><i style={{ width: `${Math.round((100 * s.correct) / s.total)}%` }} /></div>
            <b className="num">{s.correct}/{s.total}</b>
          </div>
        ))}
      </section>

      {weak.length > 0 && (
        <section className="card stack-sm" aria-labelledby="h-weak">
          <h2 id="h-weak">Fix these next</h2>
          {weak.map((t) => (
            <div key={t.topic_id} className="op-topic weak">
              <div className="grow"><b>{t.topic}</b><span className="small muted num">{subjectName(t.subject)} · {t.correct}/{t.total} ({t.pct}%)</span></div>
              {t.resource && (t.resource.owned
                ? <a className="btn btn-sm" href={t.resource.read_url} target="_blank" rel="noopener">Read</a>
                : <a className="btn btn-sm btn-accent" href={t.resource.url} target="_blank" rel="noopener">Get the book</a>)}
            </div>
          ))}
          {weak.some((t) => t.resource) && <p className="small muted">Books open on techmedng.com.</p>}
        </section>
      )}

      {strong.length > 0 && (
        <section className="card stack-sm" aria-labelledby="h-strong">
          <h2 id="h-strong">Your strongest topics</h2>
          {strong.map((t) => (
            <div key={t.topic_id} className="op-topic strong"><b>{t.topic}</b><span className="small muted num">{t.correct}/{t.total} ({t.pct}%)</span></div>
          ))}
        </section>
      )}

      <div className="stack-sm">
        <Link className="btn btn-primary btn-block" to={`/review/${r.attempt_id}`}>See every question with explanations</Link>
        <Link className="btn btn-block" to="/op100">Back to Operation 100</Link>
      </div>
    </div>
  );
}
