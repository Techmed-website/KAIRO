import type { Board } from './api';

/** The Rapid Fire board: rank, name, best points, level. Your own row is highlighted; if you are below the list, it is added at the end. */
export function BoardList({ board }: { board: Board }) {
  if (!board.rows.length) return <p className="card muted">No runs on the board yet. Be the first.</p>;
  const meShown = board.rows.some((r) => r.is_me);
  return (
    <ol className="rf-board">
      {board.rows.map((r) => (
        <li key={r.rank} className={r.is_me ? 'me' : ''}>
          <span className="rk num">{r.rank <= 3 ? ['🥇', '🥈', '🥉'][r.rank - 1] : r.rank}</span>
          <span className="nm">{r.name}{r.is_me && <span className="muted small"> (you)</span>}</span>
          <span className="lv small muted num">Lv {r.level}</span>
          <b className="pt num">{r.points.toLocaleString()}</b>
        </li>
      ))}
      {!meShown && board.me && (
        <li className="me">
          <span className="rk num">{board.me.rank}</span><span className="nm">You</span>
          <span className="lv small muted num">Lv {board.me.level}</span><b className="pt num">{board.me.points.toLocaleString()}</b>
        </li>
      )}
    </ol>
  );
}
