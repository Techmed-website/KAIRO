import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { IcBolt, IcLayers, IcNext, IcSwords } from '../../ui/icons';
import { loadHome, type RfHome } from './api';
import './rapidfire.css';

/**
 * "Game modes" on the Practice tab: the one place game modes live (Home stays clean).
 * One call (rf_home) feeds every card, the flashcards count included.
 */
export function GameModes() {
  const [h, setH] = useState<RfHome | null>(null);
  useEffect(() => { loadHome().then((x) => setH(x ?? null)).catch(() => {}); }, []);
  const due = h?.flash_due ?? 0;
  return (
    <section className="gm" aria-labelledby="h-gm">
      <div className="sec-head"><h2 id="h-gm">Game modes</h2></div>
      <p className="gm-why small">
        <b>Every game here hunts one thing: your mistakes.</b> Get a question wrong anywhere on KAIRO and it becomes a flashcard;
        your weakest topics become bosses. Fix them here, not in the exam hall.
      </p>
      <Link to="/play/rapid-fire" className="gm-card">
        <IcBolt aria-hidden="true" />
        <span className="stack-sm" style={{ gap: 2 }}>
          <b>Rapid Fire</b>
          <span className="muted small">Speed under pressure. Every miss comes back with its explanation, and becomes a flashcard.</span>
          {h?.best_all != null && <span className="gm-best num">Your record: {h.best_all.toLocaleString()}</span>}
        </span>
        <IcNext aria-hidden="true" />
      </Link>
      <Link to="/play/boss" className="gm-card gm-boss">
        <IcSwords aria-hidden="true" />
        <span className="stack-sm" style={{ gap: 2 }}>
          <b>Boss Battle</b>
          <span className="muted small">Your weakest topic becomes a boss. Land 10 right answers before you lose 3 lives, and it stops costing you marks.</span>
          {!!h?.bosses_beaten && <span className="gm-best num">Bosses beaten: {h.bosses_beaten}</span>}
        </span>
        <IcNext aria-hidden="true" />
      </Link>
      <Link to="/flashcards" className="gm-card gm-flash">
        <IcLayers aria-hidden="true" />
        <span className="stack-sm" style={{ gap: 2 }}>
          <b>Flashcards</b>
          <span className="muted small">Every question you got wrong, as a quick card. Five minutes a day until it sticks.</span>
          {due > 0 && <span className="gm-best num">{due} card{due === 1 ? '' : 's'} due today</span>}
        </span>
        <IcNext aria-hidden="true" />
      </Link>
    </section>
  );
}
