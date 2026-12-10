// KAIRO Wrapped: calls to cbt.my_wrapped / wrapped_status / public_wrapped / wrapped_event / wrapped_founder_recap.
// The numbers are worked out on the server (cbt._wrapped_compute); the app only tells the story.
import { cbt } from '../../lib/supabase';

export type WrappedType = 'builder' | 'grinder' | 'sharpshooter' | 'marathoner' | 'comeback' | 'explorer' | 'recruiter' | 'rising';
export interface WrappedSubject { code: string; name: string; answered: number; correct: number; pct: number }
export interface WrappedTopic { id: number; name: string; subject: string; answered: number; pct: number }
export interface WrappedData {
  v: number; season: string; kind: 'wrapped' | 'season'; title: string;
  period_start: string; period_end: string; utme_date: string;
  tier: 'full' | 'starter'; full_threshold: number;
  name: string; joined_on: string; days_in: number;
  questions: number; correct: number; accuracy: number; minutes: number; quizzes: number;
  active_days: number; longest_streak: number; streak_saves: number; calendar: number[];
  builder: { played: number; best_score: number | null; best_total: number | null; fastest_full_sec: number | null; avg_pct: number | null; beat_pct: number | null };
  subjects: WrappedSubject[]; best_topic: WrappedTopic | null; boss_topic: WrappedTopic | null; topics_covered: number;
  hours: number[]; peak_hour: number | null; late_pct: number; early_pct: number; time_of_day: 'night' | 'morning' | 'day';
  mocks: number; mock_best: number | null; referrals: number; badges: number; best_week_rank: number | null; op100_days: number;
  acc_first: number | null; acc_last: number | null; top_pct: number | null;
  type: WrappedType; type_share?: number | null;
  // version 2: the story (missing on version 1 stories, so every one is optional)
  calendar_start?: string;
  first?: { at: string; subject: string | null; topic: string | null; ok: boolean } | null;
  weeks?: { start: string; n: number }[];
  best_day?: { day: string; n: number } | null;
  mistakes_fixed?: number;
  toughest?: { stem_html: string; subject: string | null; topic: string | null; pct: number; takers: number } | null;
  community?: { students: number; questions: number };
  rf_best?: number | null; bosses_beaten?: number;
}
export type MyWrapped =
  | { status: 'live' | 'preview'; season: string; data: WrappedData | null; share_code: string | null; ref_code?: string | null }
  | { status: 'not_yet' | 'ended'; title: string; live_from: string; live_until: string }
  | { status: 'empty'; title: string; season: string; name: string; utme_date: string }
  | { status: 'sign_in' | 'none' };
export interface WrappedStatus {
  live: { key: string; kind: string; title: string; live_until: string; opened: boolean } | null;
  next: { key: string; kind: string; title: string; live_from: string } | null;
  admin: boolean;
}
export interface PublicWrapped {
  season: string; kind: string; title: string; utme_date: string; name: string; type: WrappedType; time_of_day: string; tier: string;
  questions: number; active_days: number; longest_streak: number; top_pct: number | null; best_subject: string | null; ref_code: string | null;
}

async function rpc<T>(fn: string, args: Record<string, unknown> = {}): Promise<T> {
  const { data, error } = await cbt().rpc(fn, args);
  if (error) throw error;
  return data as T;
}

export const loadMyWrapped = (season?: string) => rpc<MyWrapped>('my_wrapped', season ? { p_season: season } : {});
export const loadWrappedStatus = () => rpc<WrappedStatus>('wrapped_status');
export const loadPublicWrapped = (code: string) => rpc<PublicWrapped | null>('public_wrapped', { p_code: code });
export const loadFounderRecap = (season?: string) => rpc<Record<string, unknown>>('wrapped_founder_recap', season ? { p_season: season } : {});
export function wrappedEvent(season: string, event: 'viewed' | 'completed' | 'shared') {
  rpc('wrapped_event', { p_season: season, p_event: event }).catch(() => {});
}

/** The link a student shares: their story page, carrying their referral code so friends who join count for them. */
export const shareUrl = (code: string, ref?: string | null) =>
  `${location.origin}/w/${encodeURIComponent(code)}${ref ? `?ref=${encodeURIComponent(ref)}` : ''}`;
