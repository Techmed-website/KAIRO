import { useEffect, useState } from 'react';
import { useAuth } from '../../lib/auth';
import { loadMyReferrals, type MyReferrals } from '../../lib/referral';
import { RefCard } from './RefPrompts';
import { cachedFetch, readCache } from '../../lib/cache';

/** Compact Proudly KAIRO prompt with live progress (Home and Profile). Hidden for guests, offline or while paused. */
export function HomeRefCard() {
  const { session } = useAuth();
  const [d, setD] = useState<MyReferrals | null>(() => readCache<MyReferrals>('home:referrals')?.value ?? null);
  const student = !!session && !session.user.is_anonymous;
  useEffect(() => { if (student) cachedFetch('home:referrals', loadMyReferrals).then(setD).catch(() => setD((x) => x)); }, [student]);
  if (!student || !d || !d.enabled) return null;
  return <RefCard level={d.level} activated={d.stats.activated} nextTitle={d.next?.title} remaining={d.next?.remaining} />;
}
