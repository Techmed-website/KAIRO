import { Link } from 'react-router-dom';
import { useAuth } from '../../lib/auth';
import { IcChart, IcClipboard, IcFlame, IcShield, IcTrophy, IcCalendar, IcStar } from '../../ui/icons';

/**
 * Home for staff: a desk of everything they run, above the student view. Admins (the founder) also get Founder
 * Intelligence and the Operation 100 desk. Below it they still see Home exactly as a student does, so they can try
 * every flow (practice, quizzes, Operation 100) free of charge.
 */
export function AdminDesk() {
  const { profile } = useAuth();
  const admin = profile?.role === 'admin';
  if (!admin && profile?.role !== 'editor') return null;
  const items = [
    admin && { to: '/founder', icon: IcChart, title: 'Founder Intelligence', sub: 'Growth, engagement, funnel' },
    admin && { to: '/op100/admin', icon: IcShield, title: 'Operation 100 desk', sub: 'Excuses, flags, spotlight' },
    { to: '/op100', icon: IcFlame, title: 'Operation 100', sub: admin ? 'Take part free, like a student' : 'See the race' },
    { to: '/editor/quizzes', icon: IcTrophy, title: 'Quizzes', sub: 'Create, schedule, results' },
    { to: '/editor', icon: IcClipboard, title: 'Question desk', sub: 'Keys, reports, explanations' },
    { to: '/editor/events', icon: IcCalendar, title: 'Events', sub: 'Giveaway mocks' },
    admin && { to: '/founder/voice', icon: IcStar, title: 'Student voice', sub: 'Feedback and reviews' },
  ].filter(Boolean) as { to: string; icon: typeof IcChart; title: string; sub: string }[];
  return (
    <section className="card admin-desk stack-sm" aria-labelledby="h-admin-desk">
      <div>
        <p className="eyebrow">{admin ? 'Admin access' : 'Staff access'}</p>
        <h2 id="h-admin-desk">Your desk</h2>
        <p className="small muted">Everything in KAIRO is open to you, free. Below is Home as students see it.</p>
      </div>
      <nav className="explore" aria-label="Admin desk">
        {items.map(({ to, icon: I, title, sub }) => (
          <Link key={to} to={to} className="ex"><span className="ex-ic" aria-hidden="true"><I /></span><b>{title}</b><span className="ex-sub">{sub}</span></Link>
        ))}
      </nav>
    </section>
  );
}

/** Staff see no student nudges (referral prompts, review requests). */
export const useIsStaff = () => { const { profile } = useAuth(); return profile?.role === 'admin' || profile?.role === 'editor'; };
