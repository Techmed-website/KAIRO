import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { IcBolt, IcNext } from '../../ui/icons';
import { loadHome } from './api';
import './rapidfire.css';

/**
 * "Game modes" on the Practice tab: the one place game modes live (Home stays clean).
 * New modes get added here as extra cards.
 */
export function GameModes() {
  const [best, setBest] = useState<number | null>(null);
  useEffect(() => { loadHome().then((h) => setBest(h?.best_all ?? null)).catch(() => {}); }, []);
  return (
    <section className="gm" aria-labelledby="h-gm">
      <div className="sec-head"><h2 id="h-gm">Game modes</h2></div>
      <Link to="/play/rapid-fire" className="gm-card">
        <IcBolt aria-hidden="true" />
        <span className="stack-sm" style={{ gap: 2 }}>
          <b>Rapid Fire</b>
          <span className="muted small">How far can you go? Beat the clock, beat your record, challenge a friend.</span>
          {best != null && <span className="gm-best num">Your record: {best.toLocaleString()}</span>}
        </span>
        <IcNext aria-hidden="true" />
      </Link>
    </section>
  );
}
