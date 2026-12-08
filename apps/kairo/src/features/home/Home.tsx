import { useCallback, useEffect, useState, type ComponentType, type SVGProps } from 'react';
import { HomeRefCard } from '../referrals/HomeRefCard';
import { HomeRecapCard } from '../recap/HomeRecapCard';
import { HomeOp100Card } from '../op100/HomeOp100Card';
import { HomeResults } from '../history/HomeResults';
import { HomeReviews, HomeVoice } from '../voice/Voice';
import { HomeWrappedBanner } from '../wrapped/Pages';
import { Link, useNavigate } from 'react-router-dom';
import { useAuth } from '../../lib/auth';
import { db, kvGet } from '../../lib/db';
import { activeAttempt } from '../../lib/session';
import type { LocalAttempt, SubjectCode } from '../../lib/types';
import { pushPermission } from '../../lib/push';
import { Logo } from '../../ui/components';
import { IcBell, IcChart, IcClipboard, IcFileText, IcFlame, IcHistory, IcMap, IcNext, IcTarget } from '../../ui/icons';
import { PushPrompt } from '../../app/PushPrompt';
import { takeReturn } from '../daily/returnTo';
import { loadProgress, type Progress } from '../progress/progress';
import { cachedFetch, readCache, rpcData, withDeadline, writeCache } from '../../lib/cache';
import { DailyCard } from './DailyCard';
import { AdminDesk, useIsStaff } from './AdminDesk';
import { Snapshot } from './Snapshot';
import { PractiseSheet } from './PractiseSheet';
import { PlannerCard } from './PlannerCard';
import { Today } from './Today';
import { TodayGoal } from './TodayGoal';
import { QuickPractice } from './QuickPractice';
import { greeting, homeToday, initials, type HomeQuiz } from './data';
import './home.css';

const ALL: SubjectCode[] = ['ENG', 'MTH', 'PHY', 'CHM', 'BIO'];
const UTME = new Date('2027-03-15T00:00:00+01:00').getTime();
const todayLagos = () => new Date().toLocaleDateString('en-CA', { timeZone: 'Africa/Lagos' });
type Ic = ComponentType<SVGProps<SVGSVGElement>>;

export default function Home() {
  const { profile, subjectCodes } = useAuth();
  const nav = useNavigate();
  const staff = useIsStaff();
  useEffect(() => { const r = takeReturn(); if (r) nav(r, { replace: true }); }, [nav]);

  // Last saved copies first (instant, and offline), then the fresh ones replace them.
  const [prog, setProg] = useState<Progress | null | undefined>(() => readCache<Progress>('home:progress')?.value);
  const [quiz, setQuiz] = useState<HomeQuiz | null | undefined>(() => readCache<HomeQuiz | null>('home:quiz')?.value);
  const [quizFailed, setQuizFailed] = useState(false);
  const [active, setActive] = useState<LocalAttempt | undefined>();
  const [target, setTarget] = useState<number | undefined>();
  const [sheet, setSheet] = useState(false);
  const [localToday, setLocalToday] = useState(0);
  const [due, setDue] = useState(() => readCache<{ due: number }>('home:due')?.value?.due ?? 0);

  const loadQuiz = useCallback(() => {
    setQuizFailed(false);
    withDeadline(homeToday()).then((q) => { setQuiz(q); writeCache('home:quiz', q); })
      .catch(() => { if (!readCache('home:quiz')) setQuizFailed(true); });
  }, []);

  useEffect(() => {
    loadQuiz();
    withDeadline(loadProgress()).then((p) => { if (p) { setProg(p); writeCache('home:progress', { ...p, new: [], gained: undefined }); } else setProg((x) => x ?? null); })
      .catch(() => setProg((x) => x ?? null));
    cachedFetch('home:due', () => rpcData<{ due: number }>('review_due')).then((d) => setDue(d?.due ?? 0)).catch(() => {});
    // Sessions finished today on this phone count at once (the server's count arrives with progress).
    db.attempts.where('status').equals('submitted').toArray()
      .then((a) => setLocalToday(a.filter((x) => x.submitted_at && new Date(x.submitted_at).toLocaleDateString('en-CA', { timeZone: 'Africa/Lagos' }) === todayLagos()).length))
      .catch(() => {});
    activeAttempt().then(setActive);
    kvGet<number>('target').then(setTarget);
  }, [loadQuiz]);

  const first = (profile?.full_name || '').trim().split(/\s+/)[0];
  const st = prog?.streak;
  const sessions = Math.max(localToday, st?.sessions_today ?? 0);
  const daysLeft = Math.max(0, Math.ceil((UTME - Date.now()) / 86400000));

  // A local attempt in progress, unless it is today's daily quiz (the daily card already offers to resume it).
  const remaining = active?.deadline_at ? (new Date(active.deadline_at).getTime() - Date.now() - active.clock_offset_ms) / 1000 : null;
  const showContinue = active && (remaining == null || remaining > 0) && active.assessment_id !== quiz?.id;

  const mine = subjectCodes.filter((c) => ALL.includes(c));
  const subjects = mine.length ? mine : ALL;
  const pushOff = pushPermission() === 'default';

  const explore: { to: string; ext?: boolean; icon: Ic; title: string; sub: string }[] = [
    { to: '/practice', icon: IcFileText, title: 'Past questions', sub: 'All subjects, by year or topic' },
    { to: '/practice/mock', icon: IcClipboard, title: 'Full JAMB mock', sub: target ? `180 questions · target ${target}+` : '180 questions · /400' },
    { to: '/history', icon: IcHistory, title: 'Your results', sub: 'Every score, past and present' },
    { to: '/progress', icon: IcChart, title: 'Your progress', sub: 'Accuracy and weak topics' },
    { to: '/quizzes', icon: IcTarget, title: 'Quizzes', sub: 'Daily quiz and challenges' },
    { to: '/syllabus', icon: IcMap, title: 'JAMB syllabus', sub: 'What to study, by subject' },
  ];

  return (
    <div className="page home2">
      <header className="brand">
        <div className="brand-mark">
          <Logo height={22} label="KAIRO" />
          <span className="tagline">Seize the moment.</span>
        </div>
        <div className="brand-actions">
          <Link to="/profile#reminders" className="hdr-btn" aria-label={pushOff ? 'Notifications (off): turn on daily reminders' : 'Notification settings'}>
            <IcBell />{pushOff && <i className="dot" aria-hidden="true" />}
          </Link>
          <Link to="/profile" className="hdr-btn avatar" aria-label="Your profile">{initials(profile?.full_name)}</Link>
        </div>
      </header>

      <section className="greet greet-row" aria-label="Greeting">
        <div className="grow">
          <h1>{greeting()}{first ? `, ${first}` : ''}.</h1>
          <p className="greet-date num">UTME in {daysLeft} days</p>
        </div>
        <div className="greet-chips" aria-label="Your streak">
          <span className="gchip num" title="Current streak"><IcFlame aria-hidden="true" />{st?.current ?? '–'}</span>
          {(st?.freezes ?? 0) > 0 && <span className="gchip num" title="Streak freezes">🧊{st!.freezes}</span>}
        </div>
      </section>

      <div className="home-grid">
        <div className="home-main">
          <AdminDesk />
          <div className="o-slot o-goal"><HomeWrappedBanner /></div>
          <div className="o-slot o-goal"><TodayGoal prog={prog} sessions={sessions} /></div>
          {!navigator.onLine && (
            <Link to="/practice/offline" className="card card-link continue o-goal"><div className="grow"><p className="eyebrow">You are offline</p><h3>Practise with your downloaded packs</h3></div><IcNext /></Link>
          )}
          <div className="o-slot o-daily"><DailyCard q={quiz} failed={quizFailed} onRetry={loadQuiz} streak={st?.current ?? null} onPractise={() => setSheet(true)} /></div>
          <div className="o-slot o-op100u"><HomeOp100Card when="urgent" /></div>
          <div className="o-slot o-quick"><QuickPractice subjects={subjects} active={showContinue ? active : undefined} remaining={remaining} due={due} /></div>
          <div className="o-slot o-recent"><HomeResults /></div>
          <div className="o-slot o-recap"><HomeRecapCard /></div>
          {!staff && <div className="o-slot o-voice"><HomeVoice /></div>}
          <div className="o-slot o-op100r"><HomeOp100Card when="rest" /></div>
          <div className="o-slot o-reviews"><HomeReviews /></div>
          <section className="o-explore stack-sm" aria-labelledby="h-explore">
            <div className="sec-head"><h2 id="h-explore">Explore KAIRO</h2></div>
            <nav className="explore" aria-label="Explore KAIRO">
              {explore.map(({ to, ext, icon: I, title, sub: s }) => {
                const inner = <><span className="ex-ic" aria-hidden="true"><I /></span><b>{title}</b><span className="ex-sub">{s}</span></>;
                return ext
                  ? <a key={title} href={to} target="_blank" rel="noopener" className="ex">{inner}</a>
                  : <Link key={title} to={to} className="ex">{inner}</Link>;
              })}
            </nav>
          </section>
        </div>

        <aside className="home-side" aria-label="Your day">
          <div className="o-slot o-snap"><Snapshot prog={prog} /></div>
          <div className="o-slot o-next"><Today /></div>
          {!staff && <div className="o-slot o-ref"><HomeRefCard /></div>}
          <div className="o-slot o-push"><PushPrompt where="home" /></div>
          <div className="o-slot o-planner"><PlannerCard /></div>
        </aside>
      </div>

      <PractiseSheet open={sheet} onClose={() => setSheet(false)} mine={mine} />
    </div>
  );
}
