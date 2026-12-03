import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { IcNext } from '../../ui/icons';
import { loadInfo, loadToday, type Info, type Today } from './api';
import './op100.css';

const UTME = new Date('2027-03-15T00:00:00+01:00').getTime();

/** Home: the UTME countdown and the student's Operation 100 state, one tap from the race. */
export function HomeOp100Card() {
  const [info, setInfo] = useState<Info | null>(null);
  const [t, setT] = useState<Today | null>(null);
  useEffect(() => {
    loadInfo().then((i) => { setInfo(i); if (i.me?.status === 'active') loadToday().then(setT).catch(() => {}); }).catch(() => {});
  }, []);
  const days = Math.max(0, Math.ceil((UTME - Date.now()) / 86400000));
  const me = info?.me;
  const d = t?.today;
  const title = !me ? '10,000 questions. 100 days.'
    : me.status !== 'active' ? 'You are out of the race'
    : d?.completed ? `Day ${d.day_no} done: ${d.score}/${d.total}`
    : d ? `Day ${d.day_no}: your 100 questions are waiting` : 'Your race starts soon';
  const sub = !me ? 'Join Operation 100. Not everyone makes it to Day 100.'
    : me.status !== 'active' ? 'Re-enter and start again from today.'
    : (t?.catch_up?.length ? `${t.catch_up.length} set${t.catch_up.length > 1 ? 's' : ''} to catch up by Sunday.` : `${t?.streak ?? 0}-day streak · ${info?.counter.still_in ?? 0} still in the race`);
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
