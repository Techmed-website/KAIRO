import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import type { Progress } from '../progress/progress';
import type { HomeQuiz } from './data';

/** Minutes until midnight in Lagos. */
function minsToMidnight(now = Date.now()) {
  const t = new Date(now).toLocaleTimeString('en-GB', { timeZone: 'Africa/Lagos', hour12: false, hour: '2-digit', minute: '2-digit' });
  const [h, m] = t.split(':').map(Number);
  return 24 * 60 - (h * 60 + m);
}
const left = (mins: number) => (mins >= 60 ? `${Math.floor(mins / 60)}h ${mins % 60}m` : `${mins} min`);
const yesterdayLagos = () => new Date(Date.now() - 86400000).toLocaleDateString('en-CA', { timeZone: 'Africa/Lagos' });

/**
 * Top of Home: the streak's state today, so nobody wakes up to a blank streak without knowing why.
 *   repair  – yesterday was missed: 2 sessions today bring the streak back (today only)
 *   saved   – a freeze covered yesterday
 *   at risk – not practised yet today: time left until midnight, getting louder after 9 pm
 * Nothing shows once today is done (the greeting already says so).
 */
export function StreakGuard({ prog, quiz, onPractise }: { prog: Progress | null | undefined; quiz: HomeQuiz | null | undefined; onPractise: () => void }) {
  const [, tick] = useState(0);
  useEffect(() => { const t = setInterval(() => tick((x) => x + 1), 60_000); return () => clearInterval(t); }, []);
  const s = prog?.streak;
  if (!s) return null;
  const freezes = s.freezes ?? 0;
  const quizOpen = quiz?.is_today && !quiz.result;
  const action = quizOpen
    ? <Link className="btn btn-accent btn-block" to={`/q/${quiz!.id}`}>Take today’s quiz · 5 min</Link>
    : <button className="btn btn-accent btn-block" onClick={onPractise}>Practise 10 questions</button>;
  const ice = freezes > 0 ? <span className="sg-ice num" title="Streak freezes">🧊 {freezes}</span> : null;

  const r = s.repair;
  if (r?.available) {
    const done = r.done ?? 0, need = r.need ?? 2;
    return (
      <section className="card sg sg-repair" role="status">
        <div className="sg-head"><b>💔 Your {r.previous}-day streak broke yesterday</b>{ice}</div>
        <p className="small">Today only: finish {need} sessions (quizzes or practice) and get all {r.previous} days back. {left(minsToMidnight())} left.</p>
        <div className="sg-steps" aria-label={`${done} of ${need} sessions done`}>
          {Array.from({ length: need }, (_, i) => <i key={i} className={i < done ? 'on' : ''} />)}
          <span className="small num">{done}/{need}</span>
        </div>
        {action}
      </section>
    );
  }
  if (r?.repaired && s.today) {
    return (
      <section className="card sg sg-ok" role="status">
        <div className="sg-head"><b>🛠️ Streak repaired: {s.current} days</b>{ice}</div>
        <p className="small">You got it back. Keep showing up so you never need another repair.</p>
      </section>
    );
  }
  const frozeYesterday = s.saved?.some((x) => x.kind === 'freeze' && x.day === yesterdayLagos());
  if (s.today) return null;
  if (s.current < 1) return null;

  const mins = minsToMidnight();
  const loud = mins <= 180;
  return (
    <section className={`card sg ${loud ? 'sg-loud' : 'sg-risk'}`} role="status">
      {frozeYesterday && <p className="sg-note small">🧊 A freeze saved your streak last night. {freezes ? `${freezes} left.` : 'You have none left.'}</p>}
      <div className="sg-head">
        <b>{loud ? `🚨 Your ${s.current}-day streak ends in ${left(mins)}` : `🔥 Keep your ${s.current}-day streak`}</b>{ice}
      </div>
      <p className="small">{loud
        ? (freezes ? 'A freeze would cover tonight, but then it’s gone. One session now saves it.' : 'No freeze to save you tonight. One session now keeps it alive.')
        : `You haven’t practised today. One session before midnight makes it ${s.current + 1}.`}</p>
      {action}
    </section>
  );
}
