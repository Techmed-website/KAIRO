import { useCached } from '../../lib/cache';
import { Link } from 'react-router-dom';
import { IcNext } from '../../ui/icons';
import { loadHome, type Home } from './api';
import './op100.css';

const UTME = new Date('2027-03-15T00:00:00+01:00').getTime();

/** Home: the UTME countdown and the student's Operation 100 state, one tap from the race. Reads only (op100_home). */
export function HomeOp100Card({ when }: { when?: 'urgent' | 'rest' } = {}) {
  const h: Home | null = useCached('op100:home', loadHome).data ?? null;
  const days = Math.max(0, Math.ceil((UTME - Date.now()) / 86400000));
  const me = h?.me;
  const d = h?.today;
  const catchUp = h?.catch_up ?? 0;
  // On Home it shows up top only while today's set is waiting; otherwise further down.
  const urgent = !!me && me.status === 'active' && !!d && !d.completed;
  if (when === 'urgent' && !urgent) return null;
  if (when === 'rest' && urgent) return null;
  const title = !me ? '10,000 questions. 100 days.'
    : me.status !== 'active' ? 'You are out of the race'
    : d?.completed ? `Day ${d.day_no} done: ${d.score}/${d.total}`
    : d ? `Day ${d.day_no}: your ${d.total} questions are waiting` : 'Your race starts soon';
  const sub = !me ? 'Join Operation 100. Not everyone makes it to Day 100.'
    : me.status !== 'active' ? 'Re-enter and start again from today.'
    : catchUp ? `${catchUp} set${catchUp > 1 ? 's' : ''} to catch up by Sunday.`
    : `${h?.streak ?? 0}-day streak · ${h?.counter.still_in ?? 0} still in the race`;
  return (
    <Link to="/op100" className="card card-link op-home">
      <div className="grow">
        <p className="eyebrow num">OPERATION 100 · UTME IN {days} DAYS</p>
        <h3>{title}</h3>
        <p className="small">{sub}</p>
      </div>
      <IcNext aria-hidden="true" />
    </Link>
  );
}
