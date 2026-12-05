import { useEffect, useMemo, useState } from 'react';
import { Link, useNavigate, useSearchParams } from 'react-router-dom';
import { db } from '../../lib/db';
import { scoreBySubject } from '../../lib/score';
import { startPractice } from '../../lib/session';
import { friendlyError } from '../../lib/supabase';
import { flushOutbox, onSyncChange } from '../../lib/sync';
import { Spinner, toast } from '../../ui/components';
import { IcBack } from '../../ui/icons';
import { SyncPill } from '../review/Result';
import { cachedFetch, readCache, rpcData } from '../../lib/cache';
import { dayFromTitle } from '../op100/api';
import { ShareDay } from '../op100/ShareDay';
import { fmtDate, kindOf, type Kind, type Row, type ServerRow } from './rows';
import './history.css';


const FILTERS: { value: Kind | 'all'; label: string }[] = [
  { value: 'all', label: 'All' }, { value: 'op100', label: 'Operation 100' }, { value: 'quiz', label: 'Daily quizzes' },
  { value: 'mock', label: 'Mocks' }, { value: 'practice', label: 'Practice' },
];


/**
 * Every finished session and quiz, newest first. Results on this phone show at once, results from other phones
 * join them from the server. Filter by kind, see the average and best, open the review or the Operation 100 report.
 */
async function loadHistory(onPartial?: (rows: Row[]) => void): Promise<Row[]> {
  const local = await db.attempts.where('status').equals('submitted').toArray();
  const map = new Map<string, Row>();
  for (const a of local) {
    const p = await db.papers.get(a.assessment_id);
    const subs = p ? scoreBySubject(p.questions, a.answers) : [];
    const correct = a.server?.score ?? subs.reduce((x, s) => x + s.correct, 0);
    const answered = subs.reduce((x, s) => x + s.answered, 0);
    map.set(a.id, { id: a.id, title: a.title, date: a.submitted_at ?? '', correct, total: a.server?.total ?? p?.questions.length ?? 0,
      wrong: answered - subs.reduce((x, s) => x + s.correct, 0), sync: a.sync, kind: kindOf(a.title, a.type) });
  }
  const merge = (data: ServerRow[] | null | undefined) => {
    for (const r of data ?? []) {
      if (!map.has(r.attempt_id)) map.set(r.attempt_id, { id: r.attempt_id, title: r.title, date: r.submitted_at, correct: r.score,
        total: r.total, wrong: -1, sync: 'synced', kind: kindOf(r.title, r.assessment_type) });
    }
  };
  merge(readCache<ServerRow[]>('my_results')?.value);
  onPartial?.(sortRows([...map.values()]));
  merge(await cachedFetch('my_results', () => rpcData<ServerRow[]>('my_results')).catch(() => []));
  return sortRows([...map.values()]);
}

export default function History() {
  const nav = useNavigate();
  const [params, setParams] = useSearchParams();
  const filter = (params.get('f') as Kind | 'all' | null) ?? 'all';
  const [rows, setRows] = useState<Row[] | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [limit, setLimit] = useState(30);

  useEffect(() => {
    const load = () => loadHistory(setRows).then(setRows).catch(() => setRows((r) => r ?? []));
    load();
    return onSyncChange(() => { load(); });
  }, []);

  const shown = useMemo(() => (rows ?? []).filter((r) => filter === 'all' || r.kind === filter), [rows, filter]);
  const stats = useMemo(() => {
    const p = shown.filter((r) => r.total > 0).map((r) => (100 * r.correct) / r.total);
    return p.length ? { n: shown.length, avg: Math.round(p.reduce((a, b) => a + b, 0) / p.length), best: Math.round(Math.max(...p)),
      recent: Math.round(p.slice(0, 5).reduce((a, b) => a + b, 0) / Math.min(5, p.length)) } : null;
  }, [shown]);

  const retry = async (id: string) => {
    setBusy(id);
    try { nav(`/cbt/${await startPractice({ mode: 'retry', attempt_id: id })}`); }
    catch (e) { toast(friendlyError(e)); setBusy(null); }
  };

  if (!rows) return <Spinner />;
  return (
    <div className="page stack">
      <nav className="row" style={{ gap: 'var(--s2)', alignItems: 'center' }}>
        <button className="icon-btn" aria-label="Back" onClick={() => (history.length > 1 ? nav(-1) : nav('/'))}><IcBack /></button>
        <h1 style={{ margin: 0 }}>Your results</h1>
      </nav>
      <div className="chip-scroll" role="group" aria-label="Show">
        {FILTERS.map((f) => (
          <button key={f.value} className="chip" aria-pressed={filter === f.value}
            onClick={() => { setParams(f.value === 'all' ? {} : { f: f.value }, { replace: true }); setLimit(30); }}>{f.label}</button>
        ))}
      </div>

      {stats && (
        <section className="card hist-stats num" aria-label="Summary">
          <div><b>{stats.n}</b><span>finished</span></div>
          <div><b>{stats.avg}%</b><span>average</span></div>
          <div><b>{stats.recent}%</b><span>last 5</span></div>
          <div><b>{stats.best}%</b><span>best</span></div>
        </section>
      )}
      {filter === 'op100' && <Link to="/op100#days" className="btn btn-block">Your Operation 100 days and reports</Link>}

      {shown.length === 0 ? (
        <div className="card stack-sm"><p>{filter === 'all' ? 'No finished practice yet.' : 'Nothing here yet.'}</p><Link to="/practice" className="btn btn-primary">Start practising</Link></div>
      ) : shown.slice(0, limit).map((r) => {
        const op = r.kind === 'op100' ? dayFromTitle(r.title) : null;
        const full = op && r.total > 0 && r.wrong >= 0 ? r.correct + r.wrong === r.total : !!op;
        return (
          <article key={r.id} className="card stack-sm">
            <div className="row-between">
              <div className="grow"><b>{r.title}</b><p className="muted small">{fmtDate(r.date)}</p></div>
              <div style={{ textAlign: 'right' }}>
                <b className="num" style={{ fontSize: 20, color: 'var(--heading)' }}>{r.total ? Math.round((r.correct / r.total) * 100) : 0}%</b>
                <p className="muted small num">{r.correct}/{r.total}</p>
              </div>
            </div>
            <div className="row wrap">
              <Link to={`/review/${r.id}`} className="btn btn-sm">Review</Link>
              {op && <Link to={`/op100/day/${op}`} className="btn btn-sm">Report</Link>}
              {op && full && r.sync === 'synced' && <ShareDay day={op} compact />}
              {!op && r.wrong !== 0 && <button className="btn btn-sm" disabled={busy === r.id || r.sync !== 'synced'} onClick={() => retry(r.id)}>{busy === r.id ? 'Preparing…' : 'Retry wrong ones'}</button>}
              <span className="grow" />
              <SyncPill state={r.sync} onRetry={() => flushOutbox(true)} />
            </div>
          </article>
        );
      })}
      {shown.length > limit && <button className="btn btn-ghost btn-block" onClick={() => setLimit((n) => n + 30)}>Show more</button>}
    </div>
  );
}
const sortRows = (r: Row[]) => r.sort((a, b) => b.date.localeCompare(a.date));
