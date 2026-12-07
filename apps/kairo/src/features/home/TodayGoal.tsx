import { useEffect, useState } from 'react';
import type { Progress } from '../progress/progress';

/** Today's goal is 2 sessions: students who finish 2+ on a day come back far more often (69-75% within a week vs 23-48%). */
export const GOAL = 2;

function minsToMidnight(now = Date.now()) {
  const t = new Date(now).toLocaleTimeString('en-GB', { timeZone: 'Africa/Lagos', hour12: false, hour: '2-digit', minute: '2-digit' });
  const [h, m] = t.split(':').map(Number);
  return 24 * 60 - (h * 60 + m);
}
const left = (mins: number) => (mins >= 60 ? `${Math.floor(mins / 60)}h ${mins % 60}m` : `${mins} min`);
const yesterdayLagos = () => new Date(Date.now() - 86400000).toLocaleDateString('en-CA', { timeZone: 'Africa/Lagos' });

/**
 * The first thing on Home: today's goal (2 sessions) with the streak's state in one line.
 * Replaces the separate streak card, so the daily quiz and practice stay on the first screen.
 */
export function TodayGoal({ prog, sessions }: { prog: Progress | null | undefined; sessions: number }) {
  const [, tick] = useState(0);
  useEffect(() => { const t = setInterval(() => tick((x) => x + 1), 60_000); return () => clearInterval(t); }, []);
  const s = prog?.streak;
  const r = s?.repair;
  const done = Math.min(GOAL, sessions);
  const mins = minsToMidnight();
  const loud = !!s && s.current > 0 && sessions === 0 && mins <= 180;
  const froze = s?.saved?.some((x) => x.kind === 'freeze' && x.day === yesterdayLagos());

  let msg: string;
  let tone = '';
  if (r?.available) { msg = `💔 Your ${r.previous}-day streak broke. Finish ${r.need ?? 2} sessions today to get it back.`; tone = 'warn'; }
  else if (sessions >= GOAL) { msg = r?.just_now || r?.repaired ? `🛠️ Streak repaired: ${s?.current ?? 0} days. Goal met.` : '✅ Goal met. Every extra set from here is a bonus.'; tone = 'ok'; }
  else if (sessions === 1) msg = '🔥 Streak safe for today. One more set hits your goal.';
  else if (loud) { msg = `🚨 Your ${s!.current}-day streak ends in ${left(mins)}.${s!.freezes ? ' A freeze would cover tonight.' : ''}`; tone = 'warn'; }
  else if (s && s.current > 0) msg = `Start with today’s quiz to make it ${s.current + 1} days.`;
  else msg = 'Two short sessions today starts your streak.';

  return (
    <section className={`goal ${tone ? `goal-${tone}` : ''} ${loud ? 'goal-loud' : ''}`} aria-label={`Today's goal: ${done} of ${GOAL} sessions`}>
      <div className="goal-top">
        <b>Today’s goal</b>
        <div className="goal-bar" aria-hidden="true">{Array.from({ length: GOAL }, (_, i) => <i key={i} className={i < done ? 'on' : ''} />)}</div>
        <span className="goal-n num">{done}/{GOAL}</span>
      </div>
      <p className="goal-msg">{froze && !r?.available ? '🧊 A freeze saved your streak last night. ' : ''}{msg}</p>
    </section>
  );
}
