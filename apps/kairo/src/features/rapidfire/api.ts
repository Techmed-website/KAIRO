/**
 * RAPID FIRE: talking to the server.
 *
 * The server keeps the score (cbt.rf_move marks each answer as it comes in), so the answer key never sits on the phone
 * during a run. The rules (lives, clock, points) live in the database table cbt.rf_config: change them there, not here.
 */
import { db } from '../../lib/db';
import { startAssessment } from '../../lib/session';
import { cbt } from '../../lib/supabase';
import type { OptionKey, PaperQuestion, SubjectCode } from '../../lib/types';

/** What the server says about a run (never includes answers). */
export type RfMode = 'endless' | 'paper' | 'boss';
export interface RfState {
  attempt_id: string; mode: RfMode; pos: number; total: number;
  correct: number; wrong: number; timeouts: number; skips: number; skips_left: number;
  /** null in Full paper mode (no lives). */
  lives: number | null; lives_left: number | null; points: number; level: number; clock_sec: number; next_level_at: number;
  streak: number; best_streak: number; fast: number; avg_correct_ms: number | null;
  /** Time already spent on the current question (so reloading the page does not reset the clock). */
  elapsed_ms: number | null;
  ended: boolean; end_reason: 'lives' | 'finished' | 'stopped' | 'left' | 'defeated' | null; counts: boolean;
  challenge_of: string | null; subjects: SubjectCode[];
  /** Boss Battle only: the topic boss and its health. */
  boss_hp?: number; boss_hp_left?: number; boss_topic?: number; boss_name?: string;
  /** Only after a move: c = correct, w = wrong, t = out of time, s = skipped. */
  outcome?: 'c' | 'w' | 't' | 's' | null; gained?: number; level_up?: boolean; resync?: boolean;
}

export interface RfRules {
  lives: number; free_skips: number; start_clock_sec: number; clock_step_sec: number; min_clock_sec: number;
  correct_per_level: number; base_points: number; fast_bonus_points: number; xp_per_level: number; xp_day_cap: number;
  /** Full paper mode length (180). */ run_length: number; /** Endless: questions added at a time. */ batch_size: number;
  /** Boss Battle: right answers that defeat a boss. */ boss_hp: number;
}
export interface BoardRow { rank: number; name: string; points: number; level: number; correct: number; is_me: boolean }
export interface Board { participants: number; rows: BoardRow[]; me: { rank: number; points: number; level: number } | null }
export interface RfHome {
  rules: RfRules; best_all: number | null; best_week: number | null; best_level: number | null; runs: number;
  best_paper: number | null; best_paper_correct: number | null;
  last_subjects: SubjectCode[] | null; unfinished: string | null; board: Board;
  /** Boss Battle: topics beaten, and the last 12 topics fought. */
  bosses_beaten: number; bosses: BossRecord[];
  /** Flashcards due today (sent here so the Practice tab needs one call). */
  flash_due: number;
}
export interface BossRecord { topic_id: number; name: string; subject: SubjectCode; beaten: boolean; fights: number; best_hits: number; last_at: string }
export interface Move { q: string; o: 'c' | 'w' | 't' | 's'; ms: number; pts: number }
export interface RfResult extends RfState {
  moves: Move[]; name: string; best_before: number | null; is_record: boolean;
  week: { rank: number | null; participants: number; best: number | null } | null;
  should_try: string[];
  opponent: { name: string; points: number; level: number; correct: number; pos: number; ended: boolean } | null;
  challengers: { name: string; points: number; beat: boolean }[];
}
export interface ChallengeCard {
  attempt_id: string; mode: RfMode; name: string; points: number; level: number; correct: number; pos: number; best_streak: number;
  subjects: SubjectCode[]; ended: boolean; avg_correct_ms: number | null; players: number;
}
export interface ReviewItem {
  question_id: string; stem_html: string; passage_html: string | null; options: { key: OptionKey; html: string }[];
  selected: OptionKey | null; is_correct: boolean | null; subject: SubjectCode; year: number | null; media_url: string | null;
  topic_id: number | null; correct_option?: OptionKey; explanation_html?: string | null;
}

async function rpc<T>(fn: string, args: Record<string, unknown> = {}): Promise<T> {
  const { data, error } = await cbt().rpc(fn, args);
  if (error) throw error;
  return data as T;
}

/** Start a run: the server picks the questions, then the attempt starts as usual (so streaks and XP work). */
async function startRun(body: Record<string, unknown>): Promise<string> {
  const made = await rpc<{ assessment_id: string; title: string }>('create_rapid_fire', { p: body });
  const id = await startAssessment(made.assessment_id, made.title);
  await rpc<RfState>('rf_begin', { p_attempt: id });
  return id;
}
export const newRun = (subjects: SubjectCode[], mode: RfMode = 'endless') => startRun({ subjects, mode });
/** Boss Battle on one topic. */
export const newBoss = (topic: number) => startRun({ mode: 'boss', topic });
export const acceptChallenge = (attemptId: string) => startRun({ challenge: attemptId });

export const begin = (id: string) => rpc<RfState>('rf_begin', { p_attempt: id });
export const quit = (id: string, reason: 'stopped' | 'left') => rpc<RfState>('rf_quit', { p_attempt: id, p_reason: reason });
export const loadHome = () => rpc<RfHome>('rf_home');
export const loadBoard = (period: 'week' | 'all' = 'week') => rpc<Board>('rf_board', { p_period: period, p_limit: 50 });
export const loadResult = (id: string) => rpc<RfResult | null>('rf_result', { p_attempt: id });
export const loadCard = (id: string) => rpc<ChallengeCard | null>('rf_challenge_card', { p_attempt: id });
export const loadReviewItems = async (id: string) =>
  (await rpc<{ items: ReviewItem[] | null }>('get_review', { p_attempt: id })).items ?? [];

/**
 * Send one move. Patchy data: it tries 3 times (the server ignores a repeat of the same move), then gives up and the
 * screen offers a Retry button. The phone's own timing is sent, so a slow network does not eat the student's clock.
 */
export async function sendMove(id: string, q: string, choice: OptionKey | null, skip: boolean, ms: number): Promise<RfState> {
  let last: unknown;
  for (let i = 0; i < 3; i++) {
    try {
      return await rpc<RfState>('rf_move', { p_attempt: id, p_question: q, p_choice: choice, p_skip: skip, p_time_ms: Math.round(ms) });
    } catch (e) {
      last = e;
      await new Promise((r) => setTimeout(r, 800 * (i + 1)));
    }
  }
  throw last;
}

/** The run is over: mark the phone's copy as finished so History and Home show it (the server already has it). */
export async function markDone(id: string, st: Pick<RfState, 'correct' | 'pos' | 'end_reason'>) {
  await db.attempts.update(id, {
    status: 'submitted', submitted_at: new Date().toISOString(), sync: 'synced',
    server: { status: 'final', score: st.correct, total: st.pos, reject_reason: null },
  }).catch(() => {});
}

/** Endless: fetch the questions the server added after position `after` and keep them on the phone. */
export async function fetchMore(id: string, after: number): Promise<PaperQuestion[]> {
  const more = await rpc<PaperQuestion[]>('rf_questions', { p_attempt: id, p_after: after });
  const a = await db.attempts.get(id);
  const p = a && await db.papers.get(a.assessment_id);
  if (p && more.length) {
    const have = new Set(p.questions.map((q) => q.id));
    p.questions = [...p.questions, ...more.filter((q) => !have.has(q.id))];
    await db.papers.put(p);
  }
  return more;
}

export async function localPaper(id: string): Promise<PaperQuestion[] | null> {
  const a = await db.attempts.get(id);
  if (!a) return null;
  const p = await db.papers.get(a.assessment_id);
  return p ? p.questions.slice().sort((x, y) => x.position - y.position) : null;
}

/** Plain words for the end of a run. */
export function endLine(s: Pick<RfState, 'end_reason' | 'pos' | 'total' | 'mode' | 'boss_hp_left' | 'boss_name'>): string {
  if (s.mode === 'boss') {
    const hp = s.boss_hp_left ?? 0;
    switch (s.end_reason) {
      case 'defeated': return `You defeated the ${s.boss_name ?? 'topic'} boss.`;
      case 'lives': return `Out of lives. The boss survived with ${hp} HP.`;
      case 'finished': return `We ran out of questions in this topic. The boss escaped with ${hp} HP.`;
      case 'left': return 'The fight ended because you left the screen.';
      default: return `You walked away. The boss has ${hp} HP left.`;
    }
  }
  switch (s.end_reason) {
    case 'finished': return s.mode === 'paper' ? `You finished all ${s.total} questions. That is a whole UTME paper.` : `You answered every question we had for these subjects (${s.pos}). Legend.`;
    case 'lives': return `Out of lives at question ${s.pos}.`;
    case 'left': return 'The run ended because you left the screen. It does not go on the board.';
    default: return `You ended the run at question ${s.pos}.`;
  }
}

export const secs = (ms: number | null | undefined) => (ms == null ? '–' : `${(ms / 1000).toFixed(1)} s`);
