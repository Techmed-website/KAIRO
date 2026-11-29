import { useEffect, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { formatDuration } from '../../lib/score';
import { friendlyError } from '../../lib/supabase';
import { Logo, Spinner } from '../../ui/components';
import { eventState, lagosTime, loadEventBoard, naira, type EventBoardData } from './data';
import './event.css';

/** /event/:slug/leaderboard — live, public. First names and masked WhatsApp numbers only. Refreshes every 30 s while live. */
export default function EventBoard() {
  const { slug = '' } = useParams();
  const [b, setB] = useState<EventBoardData | null | undefined>(undefined);
  const [err, setErr] = useState('');

  useEffect(() => {
    let stop = false;
    const load = () => loadEventBoard(slug, 50).then((x) => !stop && setB(x)).catch((e) => !stop && (setErr(friendlyError(e)), setB(null)));
    load();
    const t = setInterval(() => { if (document.visibilityState === 'visible') load(); }, 30_000);
    return () => { stop = true; clearInterval(t); };
  }, [slug]);

  if (b === undefined) return <Spinner label="Loading the leaderboard" />;
  if (!b) return <div className="page no-nav stack ev"><h1>Leaderboard</h1><p className="card error">{err || 'This leaderboard is not available.'}</p></div>;
  const state = eventState(b);
  const prize = new Map(b.prizes.map((p) => [p.place, p]));

  return (
    <div className="page no-nav ev">
      <Link to="/welcome" className="brand-row" aria-label="KAIRO home"><Logo height={26} /></Link>
      <header>
        <p className="eyebrow">{state === 'closed' ? 'Final leaderboard' : state === 'live' ? 'Live leaderboard' : 'Leaderboard'}</p>
        <h1 className="ev-board-h">{b.title.replace(/^🎁\s*/, '')}</h1>
        <p className="muted small">{b.players} finished · ranked by score, then fastest time{state === 'live' && b.closes_at ? ` · closes ${lagosTime(b.closes_at)}` : ''}</p>
      </header>
      {b.rows.length === 0 ? <p className="card muted">No finished attempts yet. Be the first on the board.</p> : (
        <ol className="ev-board">
          {b.rows.map((r) => (
            <li key={r.rank} className={`${r.is_me ? 'me ' : ''}${prize.has(r.rank) ? 'prize' : ''}`}>
              <span className="ev-rank num">{r.rank <= 3 ? ['🥇', '🥈', '🥉'][r.rank - 1] : r.rank}</span>
              <span className="grow"><b>{r.name}{r.is_me ? ' (you)' : ''}</b><small className="num">{r.phone}</small></span>
              <span className="ev-score"><b className="num">{r.score}/{r.total}</b><small className="num">{r.duration_sec != null ? formatDuration(r.duration_sec) : ''}</small></span>
              {prize.has(r.rank) && <span className="ev-prize-tag num">{naira(Number(prize.get(r.rank)!.amount))}</span>}
            </li>
          ))}
        </ol>
      )}
      <div className="ev-actions">
        {state === 'live' && <Link className="btn btn-accent btn-block" to={`/event/${b.slug}`}>Take the mock</Link>}
        <Link className="btn btn-ghost btn-block" to="/welcome">Practise free every day on KAIRO</Link>
      </div>
    </div>
  );
}
