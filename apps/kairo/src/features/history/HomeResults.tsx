import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { db } from '../../lib/db';
import { scoreBySubject } from '../../lib/score';
import { cachedFetch, readCache, rpcData } from '../../lib/cache';
import { IcArrowRight, IcHistory } from '../../ui/icons';
import { fmtDate, kindOf, type Row, type ServerRow } from './rows';
import './history.css';

const FRESH_MS = 15 * 60_000; // the server list is a heavy query: refresh it at most every 15 minutes from Home

/** Home: the last three results, one tap from the full history. Instant from the phone, then the server's list. */
export function HomeResults() {
  const [rows, setRows] = useState<Row[] | null>(null);

  useEffect(() => {
    let live = true;
    const build = async (server: ServerRow[] | null | undefined) => {
      const local = (await db.attempts.where('status').equals('submitted').toArray())
        .sort((a, b) => (b.submitted_at ?? '').localeCompare(a.submitted_at ?? '')).slice(0, 3);
      const map = new Map<string, Row>();
      for (const a of local) {
        let correct = a.server?.score, total = a.server?.total;
        if (correct == null || !total) {
          const p = await db.papers.get(a.assessment_id);
          correct = p ? scoreBySubject(p.questions, a.answers).reduce((x, s) => x + s.correct, 0) : 0;
          total = p?.questions.length ?? 0;
        }
        map.set(a.id, { id: a.id, title: a.title, date: a.submitted_at ?? '', correct, total, wrong: -1, sync: a.sync, kind: kindOf(a.title, a.type) });
      }
      for (const r of (server ?? []).slice(0, 3)) {
        if (!map.has(r.attempt_id)) map.set(r.attempt_id, { id: r.attempt_id, title: r.title, date: r.submitted_at, correct: r.score, total: r.total,
          wrong: -1, sync: 'synced', kind: kindOf(r.title, r.assessment_type) });
      }
      return [...map.values()].sort((a, b) => b.date.localeCompare(a.date)).slice(0, 3);
    };
    const hit = readCache<ServerRow[]>('my_results');
    build(hit?.value).then((r) => live && setRows(r)).catch(() => live && setRows([]));
    if (!hit || Date.now() - hit.at > FRESH_MS) {
      cachedFetch('my_results', () => rpcData<ServerRow[]>('my_results'))
        .then((s) => build(s)).then((r) => live && setRows(r)).catch(() => {});
    }
    return () => { live = false; };
  }, []);

  if (!rows || !rows.length) return null;
  return (
    <section className="card hres" aria-labelledby="h-hres">
      <div className="sec-head"><h2 id="h-hres">Recent results</h2><Link to="/history" className="sec-link">All results <IcArrowRight /></Link></div>
      <ul className="hres-list">
        {rows.map((r) => {
          const p = r.total ? Math.round((100 * r.correct) / r.total) : 0;
          return (
            <li key={r.id}>
              <Link to={`/result/${r.id}`}>
                <IcHistory aria-hidden="true" width={18} height={18} />
                <span className="grow"><b>{r.title}</b><span className="small muted">{fmtDate(r.date)}</span></span>
                <span className="small muted num">{r.correct}/{r.total}</span>
                <span className={`hres-pct num ${p >= 70 ? 'good' : p < 40 ? 'low' : ''}`}>{p}%</span>
              </Link>
            </li>
          );
        })}
      </ul>
    </section>
  );
}
