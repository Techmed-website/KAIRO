import { cbt, supabase } from '../../lib/supabase';

export type Tier = 'diamond' | 'gold' | 'silver' | 'bronze';
export const TIER_LABEL: Record<Tier, string> = { diamond: 'Diamond', gold: 'Gold', silver: 'Silver', bronze: 'Bronze' };
export const tierFor = (n: number): Tier => (n >= 4 ? 'diamond' : n === 3 ? 'gold' : n === 2 ? 'silver' : 'bronze');

export type Counter = {
  day_no: number; days_total: number; days_to_utme: number; utme_date: string; start_date: string; end_date: string;
  started: number; still_in: number; by_tier: Partial<Record<Tier, number>>;
};
export type Me = {
  status: 'active' | 'removed' | 'withdrawn' | 'finished'; tier: Tier; subjects: string[];
  price_type: 'member' | 'public' | 'ultimate' | 'admin'; joined_on: string; first_joined_on: string;
  removed_on: string | null; removal_reason: string | null; reentries: number;
};
export type Prices = {
  member: Record<string, number>; public: Record<string, number>;
  reentry_per_subject: number; upgrade_per_subject: { member: number; public: number };
};
export type Info = {
  counter: Counter; prices: Prices; mock_dates: string[]; rules_version: string;
  me: Me | null; member: boolean; ultimate: boolean; rules_accepted: boolean;
  /** KAIRO admin (founder): joins, upgrades and re-enters free, to take part exactly like a student. */
  admin?: boolean;
};
export type Day = {
  day: string; day_no: number; assessment_id: string | null; is_mock: boolean; opens_at: string; deadline: string;
  catch_up_until: string; completed: boolean; on_time: boolean; score: number | null; total: number | null;
  review_count: number; excuse: 'pending' | 'approved' | 'declined' | null; voided: boolean; in_progress_attempt: string | null;
};
export type Today = {
  enrolled: boolean; counter: Counter; me?: Me; today?: Day | null; catch_up?: Day[];
  week?: { day: string; day_no: number; completed: boolean; on_time: boolean; excuse: Day['excuse'] }[];
  misses_this_week?: number; miss_limit?: number; excuses_left?: number; streak?: number;
  days_done?: number; questions_answered?: number;
  /** Set when a rule was broken during the warning period (no removal). */
  warning?: { day: string; reason: string } | null;
  /** Last day a broken rule only gives a warning. */
  protected_until?: string; min_answered_pct?: number; caught_up_counts_as_miss?: boolean;
  /** False until the student accepts the current rules version (shows the "rules changed" card). */
  rules_current?: boolean;
};
export type Report = {
  day: Day; attempt_id: string; review_ids: string[];
  subjects: { subject: string; name: string; correct: number; total: number }[];
  topics: { topic_id: number; topic: string; subject: string; correct: number; total: number; pct: number;
            resource: { title: string; url: string; read_url: string; owned: boolean } | null }[];
};
export type BoardRow = { rank: number; name: string; value: number; detail: string; me: boolean };

async function rpc<T>(fn: string, args: Record<string, unknown> = {}): Promise<T> {
  const { data, error } = await cbt().rpc(fn, args);
  if (error) throw error;
  return data as T;
}

export const loadInfo = () => rpc<Info>('op100_info');
export const loadToday = () => rpc<Today>('op100_today');
export type Home = { me: Me | null; counter: Counter; today?: { day_no: number; completed: boolean; score: number | null; total: number } | null;
  catch_up?: number; streak?: number };
/** Read-only summary for the Home card: never builds sets. */
export const loadHome = () => rpc<Home>('op100_home');
export type MyDay = { day: string; day_no: number; is_mock: boolean; completed: boolean; on_time: boolean;
  score: number | null; total: number | null; attempt_id: string | null; excuse: Day['excuse']; voided: boolean };
/** The student's whole race, newest first (days not opened included, so misses show). */
export const loadMyDays = () => rpc<MyDay[]>('op100_my_days');
/** From Day 2 every daily set has a fixed 60-minute clock (mock days keep the JAMB clock). */
export const TIMED_FROM = '2026-12-06';
export const SET_MINUTES = 60;
const RACE_START = '2026-12-05';
/** "Operation 100 · Day 3" → '2026-12-07' (null for any other title). */
export function dayFromTitle(title?: string | null): string | null {
  const m = /^Operation 100 · Day (\d+)/.exec(title ?? '');
  if (!m) return null;
  const d = new Date(`${RACE_START}T12:00:00Z`); d.setUTCDate(d.getUTCDate() + Number(m[1]) - 1);
  return d.toISOString().slice(0, 10);
}
export const loadReport = (day: string) => rpc<Report>('op100_day_report', { p_day: day });
export const loadBoard = (kind: 'today' | 'overall' | 'streak') =>
  rpc<{ tier: Tier; kind: string; rows: BoardRow[] }>('op100_leaderboard', { p_kind: kind, p_limit: 20 });
export const acceptRules = (ids: string[]) => rpc<{ accepted: boolean }>('op100_accept_rules', { p_rules: ids });
export const joinFree = (subjects: string[]) => rpc<Me>('op100_join_free', { p_subjects: subjects });
export const requestExcuse = (day: string, reason: string, note: string) =>
  rpc<{ sent?: boolean; excuses_left?: number; withdrawn?: boolean }>('op100_request_excuse', { p_day: day, p_reason: reason, p_note: note || null });
export const orderStatus = (reference: string) =>
  rpc<{ status: 'pending' | 'enrolled' | 'failed'; kind: string; error: string | null }>('op100_order_status', { p_reference: reference });

/** Starts Paystack checkout on the server (price worked out there). `free` = Ultimate student: join without paying. */
export async function checkout(kind: 'join' | 'upgrade' | 'reentry', subjects: string[]):
  Promise<{ free?: boolean; authorization_url?: string; amount?: number; message?: string }> {
  const { data, error } = await supabase.functions.invoke('op100-pay', {
    body: { kind, subjects, return_url: `${location.origin}/op100/return` },
  });
  if (error) {
    // The function answers 4xx with a JSON message: show that sentence, not "non-2xx status".
    const ctx = (error as { context?: Response }).context;
    if (ctx && typeof ctx.json === 'function') {
      const j = await ctx.json().catch(() => null) as { message?: string } | null;
      if (j?.message) throw new Error(j.message);
    }
    throw error;
  }
  const d = data as { success: boolean; free?: boolean; authorization_url?: string; amount?: number; message?: string };
  if (!d.success) throw new Error(d.message || 'Could not start payment.');
  return d;
}

export async function verifyPayment(reference: string) {
  await supabase.functions.invoke('pay-verify', { body: { reference } }).catch(() => null);
}

/** WhatsApp community for students in the race (removed students leave it, see the rules). */
export const COMMUNITY_URL = 'https://chat.whatsapp.com/Id6KRQArotg7gD9hBPokBf';

/** The rules, in the order students tick them. Ids must match cbt.op100_accept_rules. */
export const RULES: { id: string; title: string; text: string }[] = [
  { id: 'daily', title: '100 questions every day', text: 'Every day from Day 1 (Sat 5 Dec) to Day 100 (Sun 14 Mar), my set opens at 12:00 midnight, so I can do it as early as I like. Each set has a fixed 60-minute clock that starts when I tap Start. It counts when I answer at least 70 of the 100 questions and submit by 11:59 pm. Blanks score as wrong, so I try every question. If the clock runs out, the set still counts when I answered at least half.' },
  { id: 'misses', title: 'Two misses a week, at most', text: 'A day with no finished set is a miss. If I catch that set up later in the same week, the miss is cleared. A 3rd open miss in one week (Monday to Sunday) breaks this rule.' },
  { id: 'catchup', title: 'Catch up by Sunday night', text: 'Missed sets wait for me under "Catch up" until Sunday 11:59 pm of that week. If I joined part-way through a week, that week\'s sets wait until the following Sunday. I clear them early: leaving them for Sunday can mean 200 to 300 questions.' },
  { id: 'removal', title: 'A warning first, then removal', text: 'During my first 7 days in the race, and for everyone until Sunday 20 Dec, breaking a rule gives me a warning in the app instead of removing me. After that, KAIRO removes me automatically when I break a rule.' },
  { id: 'speed', title: 'Honest attempts', text: 'Sets finished unusually fast (under 10 seconds a question) are flagged for review. Leaving the KAIRO screen during a set is recorded, and after 3 times the set is submitted as it is. Rushed or copied sets can be voided.' },
  { id: 'excuses', title: 'Three excuses at most', text: 'For illness, school exams or a family emergency I can send an excuse on the day or the day after. The founder approves it. An excused set gets one extra week. If the rules removed me for that day, an approved excuse puts me back in. A 4th request withdraws me from the race.' },
  { id: 'outages', title: 'If KAIRO goes down', text: 'If KAIRO itself is down, everyone is excused for that day and nobody has to make it up. My own power or data problems use my 2 weekly misses.' },
  { id: 'late', title: 'Joining late', text: 'If I join before 6:00 pm, my race starts that day and today\'s set counts. If I join from 6:00 pm, my race starts the next day, and that set opens at 12:00 midnight.' },
  { id: 'removal_means', title: 'What removal means', text: 'My daily sets stop and I leave the leaderboard, the Operation 100 groups, finisher recognition and prizes. My past results stay.' },
  { id: 'reentry', title: 'Re-entry and refunds', text: 'I can come back by paying ₦1,000 per subject, starting from the current day. There are no refunds.' },
  { id: 'classes', title: 'TECHMED classes are separate', text: 'Leaving Operation 100 never affects my TECHMED class access.' },
];

/** What changed on 8 Dec, shown once to students already in the race until they accept the new rules. */
export const RULE_CHANGES: string[] = [
  'A set now counts when you answer at least 70 of 100. Blanks score as wrong.',
  'A set you catch up later in the week no longer counts as a miss.',
  'Breaking a rule gives you a warning first: during your first 7 days, and for everyone until Sunday 20 Dec.',
  'Joined part-way through a week? That week\'s sets wait until the following Sunday.',
  'Join from 6:00 pm and your race starts the next day.',
  'Leaving the KAIRO screen during a set is recorded. After 3 times, the set is submitted as it is.',
];

export const WARNING_TEXT: Record<string, string> = {
  missed_3_days_in_a_week: 'You had 3 open misses in one week.',
  unfinished_set_at_sunday_deadline: 'A missed set was still unfinished at the Sunday deadline.',
  excused_set_not_finished: 'An excused set was not finished by its extended deadline.',
};

export const REASONS: { id: string; label: string }[] = [
  { id: 'illness', label: 'Illness' }, { id: 'school_exam', label: 'School exam' },
  { id: 'family_emergency', label: 'Family emergency' }, { id: 'other', label: 'Other' },
];

export const REMOVAL_TEXT: Record<string, string> = {
  missed_3_days_in_a_week: 'You missed 3 days in one week.',
  unfinished_set_at_sunday_deadline: 'A missed set was still unfinished at the Sunday deadline.',
  excused_set_not_finished: 'An excused set was not finished by its extended deadline.',
  excuse_limit_reached: 'You asked for a 4th excuse.',
};

export const naira = (n: number) => `₦${n.toLocaleString('en-NG')}`;
export const shortDate = (d: string) => new Date(`${d}T12:00:00+01:00`).toLocaleDateString('en-NG', { weekday: 'short', day: 'numeric', month: 'short' });
export const timeLagos = (iso: string) => new Date(iso).toLocaleTimeString('en-NG', { hour: 'numeric', minute: '2-digit', timeZone: 'Africa/Lagos' });
