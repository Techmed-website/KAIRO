import { Link } from 'react-router-dom';
import { rememberReturn } from '../daily/returnTo';
import './quizzes.css';

const PRICING = 'https://techmedng.com/pricing/';

/**
 * Shown on a class-only quiz to someone without an active TECHMED class plan. Enrolling on the website gives
 * access by itself (same account), so the student just comes back to this link after paying.
 */
export function ClassLock({ quizId, signedIn }: { quizId: string; signedIn: boolean }) {
  const back = `/q/${quizId}`;
  const href = `${PRICING}?utm_source=kairo&utm_medium=class_quiz&utm_content=${encodeURIComponent(quizId)}`;
  return (
    <section className="card class-lock stack-sm" aria-labelledby="cl-h">
      <p className="eyebrow">🔒 TECHMED CLASS STUDENTS</p>
      <h2 id="cl-h">This quiz is for students in TECHMED's paid classes</h2>
      <p className="small">Join a TECHMED class to take the weekly and monthly quizzes your tutors set, with a leaderboard and full explanations.
        {signedIn ? ' Use this same account when you pay: the quiz opens by itself once your plan is active.' : ' Already a class student? Sign in with the email you enrolled with.'}</p>
      <a className="btn btn-accent btn-lg btn-block" href={href} target="_blank" rel="noopener">See classes and enrol</a>
      {!signedIn && <Link className="btn btn-block" to="/signin" state={{ from: back }} onClick={() => rememberReturn(back)}>Sign in</Link>}
      {signedIn && <button type="button" className="btn btn-ghost btn-block" onClick={() => window.location.reload()}>I've paid — check again</button>}
    </section>
  );
}
