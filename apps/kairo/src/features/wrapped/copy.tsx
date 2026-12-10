/**
 * KAIRO Wrapped: every word students read is in this file (copy.tsx).
 *
 * To change wording, edit the text between the quotes. Keep the ${...} parts as they are: they are the student's
 * numbers. Dates, titles and thresholds are NOT here: they live in the database table cbt.recap_seasons
 * (Supabase → Table editor → cbt → recap_seasons).
 */
import type { WrappedData, WrappedType } from './api';

export interface TypeCopy { title: string; line: string; identity: string }

/** The 2026 types. The database picks one per student from their real activity (see cbt._wrapped_compute). */
export const TYPES: Record<WrappedType, TypeCopy> = {
  builder: {
    title: 'The Builder',
    line: 'You showed up for the daily Builder quiz like it was a class you could not miss.',
    identity: 'Builders do not wait to feel ready. They build a little every day, and March meets them prepared.',
  },
  grinder: {
    title: 'The Grinder',
    line: 'You answered more questions than almost anyone on KAIRO.',
    identity: 'Volume is your weapon. Now point it at your weakest topics and watch your score climb.',
  },
  sharpshooter: {
    title: 'The Sharpshooter',
    line: 'When you answer, you are usually right.',
    identity: 'Accuracy wins the UTME. Keep it while you build your speed.',
  },
  marathoner: {
    title: 'The Marathoner',
    line: 'You sat full JAMB mocks while others did 10-question quizzes.',
    identity: 'You have trained for the real distance. Exam day will feel familiar.',
  },
  comeback: {
    title: 'The Comeback Kid',
    line: 'Your streak nearly died, and you brought it back.',
    identity: 'Top scorers are not the ones who never fall behind. They are the ones who always come back.',
  },
  explorer: {
    title: 'The Explorer',
    line: 'You have covered more of the syllabus than most students.',
    identity: 'Wide coverage means fewer surprises in the exam hall.',
  },
  recruiter: {
    title: 'The Recruiter',
    line: 'You brought your friends into the race.',
    identity: 'You make the people around you better. That is what leaders do.',
  },
  rising: {
    title: 'The Rising Star',
    line: 'Your KAIRO story has only just started.',
    identity: 'Every top scorer started with one question. The days before the UTME are yours to use.',
  },
};

/** "The Midnight Builder", "The Dawn Grinder": a night or early-morning student gets the time in their title. */
export function typeTitle(type: WrappedType, timeOfDay?: string | null): string {
  const base = TYPES[type]?.title ?? TYPES.rising.title;
  const mod = timeOfDay === 'night' ? 'Midnight' : timeOfDay === 'morning' ? 'Dawn' : '';
  if (!mod || !['builder', 'grinder', 'sharpshooter', 'explorer', 'marathoner'].includes(type)) return base;
  return base.replace(/^The /, `The ${mod} `);
}

export const fmt = (n: number | null | undefined) => (n ?? 0).toLocaleString('en-NG');
export const dateLong = (d: string) => new Date(`${d}T12:00:00+01:00`).toLocaleDateString('en-NG', { day: 'numeric', month: 'long' });
export const hourLabel = (h: number | null | undefined) => {
  if (h == null) return '';
  const am = h < 12; const x = h % 12 || 12;
  return `${x} ${am ? 'AM' : 'PM'}`;
};
export const mins = (m: number) => (m >= 60 ? `${Math.floor(m / 60)}h ${m % 60}m` : `${m} min`);
export const daysTo = (iso: string) => Math.max(0, Math.ceil((new Date(`${iso}T08:00:00+01:00`).getTime() - Date.now()) / 864e5));

const LAGOS = 'Africa/Lagos';
export const dayName = (d: string) => new Date(`${d}T12:00:00+01:00`).toLocaleDateString('en-NG', { weekday: 'long', day: 'numeric', month: 'long', timeZone: LAGOS });
export const shortDate = (d: string) => new Date(`${d}T12:00:00+01:00`).toLocaleDateString('en-NG', { day: 'numeric', month: 'short', timeZone: LAGOS });
export const clockTime = (iso: string) => new Date(iso).toLocaleTimeString('en-NG', { hour: 'numeric', minute: '2-digit', hour12: true, timeZone: LAGOS }).toUpperCase();
export const lagosDay = (iso: string) => new Date(iso).toLocaleDateString('en-CA', { timeZone: LAGOS });

/** Up to three words that describe the student, picked from what they actually did. Shown under their type. */
export function traits(d: WrappedData): string[] {
  const out: string[] = [];
  const best = [...d.subjects].filter((x) => x.answered >= 20).sort((a, b) => b.pct - a.pct)[0];
  if (d.time_of_day === 'night') out.push('🌙 Night owl');
  if (d.time_of_day === 'morning') out.push('🌅 Early riser');
  if ((d.mistakes_fixed ?? 0) >= 10) out.push('🔁 Mistake fixer');
  if (d.acc_first != null && d.acc_last != null && d.acc_last - d.acc_first >= 5) out.push('📈 Fast learner');
  if (d.streak_saves > 0) out.push('🛟 Never quits');
  else if (d.longest_streak >= 7) out.push('🔥 Consistent');
  if (d.toughest) out.push('🧠 Cracks hard ones');
  if ((d.bosses_beaten ?? 0) > 0) out.push('⚔️ Boss slayer');
  if (best && best.pct >= 70) out.push(`⭐ ${best.name} head`);
  if (d.builder.played >= 5) out.push('☀️ Builder regular');
  if (d.referrals >= 1) out.push('🤝 Brings friends');
  if (d.topics_covered >= 25) out.push('🧭 Covers ground');
  return out.slice(0, 3);
}

export const C = {
  // cover
  eyebrow: (d: WrappedData) => d.title.toUpperCase(),
  coverTitle: (d: WrappedData) => d.kind === 'season'
    ? `${d.name || 'Champion'}, this was your UTME season.`
    : d.tier === 'starter' ? `${d.name || 'Hey'}, your story has only just started.` : `${d.name || 'Hey'}, this was your first chapter.`,
  coverSub: (d: WrappedData) => `You joined KAIRO on ${dateLong(d.joined_on)}. Here is what you built in ${d.days_in} day${d.days_in === 1 ? '' : 's'}.`,
  // volume
  papers: (q: number) => {
    const p = q / 180;
    if (p >= 1.5) return <>That is about <b>{Math.round(p)} full UTME papers</b> (180 questions each).</>;
    if (p >= 0.9) return <>That is a <b>full UTME paper</b> worth of questions.</>;
    return <>That is <b>{Math.round(p * 100)}%</b> of a full UTME paper. Keep stacking.</>;
  },
  // habit
  habitLine: (d: WrappedData) => d.streak_saves > 0
    ? `Your streak nearly died ${d.streak_saves === 1 ? 'once' : `${d.streak_saves} times`}. You saved it.`
    : d.longest_streak >= 7 ? `${d.longest_streak} days in a row. That is not luck, that is a habit.`
    : `Your next goal: 7 days in a row. Small daily wins beat one big Sunday.`,
  // builder
  builderNone: 'You have not played the daily Builder quiz yet. 10 questions, 5 minutes, live at 6 AM every day.',
  builderBeat: (p: number | null) => p != null ? `You beat ${p}% of Builder players on average score.` : '',
  // subjects / growth
  growth: (d: WrappedData) => d.acc_first != null && d.acc_last != null && d.acc_last - d.acc_first >= 3
    ? `You started at ${d.acc_first}% and finished at ${d.acc_last}%. That is +${d.acc_last - d.acc_first} points of real growth.`
    : d.acc_first != null && d.acc_last != null && d.acc_first - d.acc_last >= 3
      ? `Your accuracy dipped from ${d.acc_first}% to ${d.acc_last}% as you took on harder topics. Review your mistakes and it comes back up.`
      : `Overall accuracy: ${d.accuracy}%. Every review session moves it.`,
  // topics
  bossLine: 'Beat this before March and it stops costing you marks.',
  noTopics: 'Answer 10+ questions in a topic and KAIRO shows you the one you own and the one to fix next.',
  // time
  timeLine: (d: WrappedData) => d.late_pct >= 40 ? `${d.late_pct}% of your questions came after 9 PM. The night shift is yours.`
    : d.early_pct >= 30 ? `${d.early_pct}% of your questions came before 8 AM. You win the morning.`
    : `You study when it suits you. Pick a fixed hour and protect it.`,
  // rank
  rankSub: 'for questions answered.',
  // reveal
  typeShare: (p?: number | null) => (p ? `${p}% of KAIRO students got this type.` : ''),
  // 2027
  moveTitle: (d: WrappedData) => d.kind === 'season' ? 'Exam week. You are ready.' : 'Your 2027 move',
  movePace: (d: WrappedData, days: number) => {
    const perDay = d.active_days ? d.questions / d.active_days : 0;
    const proj = Math.round((perDay * days * 0.6) / 50) * 50;   // assume 6 study days out of 10
    if (d.kind === 'season') return 'Trust your training. Sleep well, eat well, and walk into that hall like you have done this before. You have.';
    return proj >= 100
      ? `At your pace, that is about ${fmt(proj)} more questions before the exam. Make it ${fmt(Math.max(proj * 2, 3000))}.`
      : 'Answer 50 questions a day from now and you will have done over 4,000 by the exam.';
  },
  // starter
  starterLine: 'That is a start. Every top scorer started with one question.',
  starterGoal: (threshold: number) => `Your next chapter: the UTME Season Recap on 10 March. Answer ${fmt(threshold)} questions by then and you unlock the full story, your type and your rank.`,
  // empty
  emptyTitle: (name: string) => `${name || 'Hey'}, your KAIRO story starts today.`,
  emptySub: 'Answer your first questions and you will have a story to tell when the UTME Season Recap drops on 10 March.',
  // ── the story edition ──
  coverKicker: (d: WrappedData) => d.kind === 'season' ? 'Your whole season, in one story.' : d.tier === 'starter' ? 'Every story has a first page. This is yours.' : 'You did not just practise this year. You built something.',
  firstTitle: (d: WrappedData) => d.first ? `It started on ${dayName(lagosDay(d.first.at))}.` : `It started on ${dayName(d.joined_on)}.`,
  firstLine: (d: WrappedData) => d.first
    ? <>At <b>{clockTime(d.first.at)}</b>, you answered your first question{d.first.subject ? <>: <b>{d.first.subject}</b>{d.first.topic ? <>, {d.first.topic}</> : null}</> : null}.</>
    : <>You opened KAIRO and took your first step.</>,
  firstResult: (ok: boolean | undefined) => ok == null ? '' : ok ? 'You got it right. A sign of things to come.' : 'You got it wrong. Everyone starts somewhere. Now look how far you came.',
  sinceThen: 'Since that first question, you answered',
  climbTitle: (w: { n: number }[]) => {
    const firstHalf = w.slice(0, Math.ceil(w.length / 2)).reduce((a, x) => a + x.n, 0);
    const secondHalf = w.slice(Math.ceil(w.length / 2)).reduce((a, x) => a + x.n, 0);
    return secondHalf > firstHalf * 1.2 ? 'You picked up speed.' : firstHalf > secondHalf * 1.5 ? 'You started strong.' : 'You kept a steady pace.';
  },
  bestDay: (b: { day: string; n: number }) => <>Your biggest day was <b>{dayName(b.day)}</b>: <b>{fmt(b.n)} questions</b>. {b.n >= 60 ? 'What got into you?' : 'More days like that.'}</>,
  showedUp: (d: WrappedData) => `You showed up on ${d.active_days} of ${d.days_in} days.`,
  growthTitle: (n: number) => n === 1 ? 'mistake you went back and fixed.' : 'mistakes you went back and fixed.',
  growthLine: 'Wrong once. Right the next time. That is exactly how marks are won.',
  accMove: (a: number, b: number) => b > a ? `Your accuracy climbed from ${a}% to ${b}%.` : b === a ? `Your accuracy held at ${a}% while the questions got harder.` : `Your accuracy moved from ${a}% to ${b}% as you took on harder topics.`,
  toughKicker: 'The question that beat most of KAIRO',
  toughLine: (t: { pct: number; takers: number }) => `Only ${t.pct}% of the ${fmt(t.takers)} students who saw it got it right.`,
  toughYou: 'You did.',
  bossFight: 'Your 2027 boss',
  bossCta: (name: string) => `Fight ${name} in Boss Battle`,
  communityKicker: 'You were not alone',
  community: (c: { students: number; questions: number }) => <><b>{fmt(c.students)}</b> students answered <b>{fmt(c.questions)}</b> questions on KAIRO this season.</>,
  rankLine: (p: number | null) => p == null ? '' : p <= 10 ? 'You were among the most active students on KAIRO.' : p <= 40 ? 'You put in more work than most.' : 'Plenty of room to climb before March.',
  suspense1: 'One more thing.',
  suspense2: (q: number) => q > 0 ? `We read all ${fmt(q)} of your answers to find your 2026 type…` : 'We looked at everything you did to find your 2026 type…',
  noteTitle: (d: WrappedData) => d.kind === 'season' ? 'Exam week. You are ready.' : 'A note for March',
  // share
  shareText: (d: WrappedData, url: string) =>
    `My ${d.title}: ${typeTitle(d.type, d.time_of_day)} 🔥\n${fmt(d.questions)} questions · ${d.active_days} days · ${d.longest_streak}-day best streak\nGet yours free on KAIRO 👉 ${url}`,
};
