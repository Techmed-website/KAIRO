export type OptionKey = 'A' | 'B' | 'C' | 'D' | 'E';
export type SubjectCode = 'ENG' | 'MTH' | 'PHY' | 'CHM' | 'BIO';

export interface PaperQuestion {
  id: string; version: number; position: number;
  stem_html: string; passage_html: string | null;
  options: { key: OptionKey; html: string }[];
  subject: SubjectCode; year: number | null; media_url: string | null; topic_id: number | null;
  /** 'jamb' (past question) or 'techmed' (written by TECHMED). Older cached papers may not have it. */
  source?: string | null;
  correct_option?: OptionKey; explanation_html?: string | null;
  /** Giveaway mocks: the promo line shown under this question's explanation in review. */
  promo?: string | null;
}
export interface ResultBand { image?: string; quote?: string }
export interface ResultConfig { pass_mark?: number; pass?: ResultBand; neutral?: ResultBand; fail?: ResultBand }
export interface Assessment {
  id: string; type: 'practice' | 'topic_test' | 'daily_quiz' | 'weekly_drill' | 'mock' | 'challenge' | 'rapid_fire';
  title: string; time_limit_sec: number | null;
  answers_visibility: 'per_question' | 'after_submit' | 'after_close'; ranked: boolean;
  slug?: string | null; day_number?: number | null; topic_label?: string | null; subject_id?: number | null;
  shuffle_questions?: boolean; guests_allowed?: boolean; result_config?: ResultConfig | null;
  /** Giveaway mocks ("events"): WhatsApp number required to start; settings for the landing and result screens. */
  require_phone?: boolean; event_config?: EventConfig | null;
}
export interface EventPrize { place: number; amount: number; currency?: string; type?: string }
export interface EventConfig {
  instructions_html?: string; prize_config?: EventPrize[]; promo_lines?: string[]; cover_image_url?: string; share_text?: string;
  result_messages?: { pass?: { min_pct?: number; html?: string }; neutral?: { min_pct?: number; html?: string }; fail?: { html?: string } };
  links?: Record<string, string>; show_leaderboard?: boolean; log_tab_switch?: boolean;
}
export const isEventPaper = (a?: Pick<Assessment, 'event_config' | 'require_phone'> | null) =>
  !!a && (!!a.require_phone || (!!a.event_config && Object.keys(a.event_config).length > 0));
export interface Answer { selected: OptionKey | null; time_ms: number; flagged: boolean }

export type SyncState = 'local' | 'syncing' | 'synced' | 'failed';
export interface LocalAttempt {
  id: string; assessment_id: string; title: string; type: Assessment['type'];
  instant: boolean; time_limit_sec: number | null;
  started_at: string; deadline_at: string | null; clock_offset_ms: number;
  answers: Record<string, Answer>; current: number;
  status: 'in_progress' | 'submitted';
  submitted_at?: string; duration_sec?: number;
  origin?: 'online' | 'offline';
  sync: SyncState; server?: { status: string; score: number; total: number; reject_reason: string | null };
  updated_at: number;
  /** Times the student left the exam screen on a guarded paper (see lib/integrity.ts). */
  focus_losses?: number;
}
export interface Paper { assessment_id: string; assessment: Assessment; questions: PaperQuestion[] }

export interface CatalogSubject {
  code: SubjectCode; name: string; count: number;
  years: { year: number; count: number }[] | null;
  topics: { id: number; name: string; count: number }[] | null;
}

/** A practice set downloaded for offline use: the paper is in db.papers, not started yet. */
export interface OfflinePack { assessment_id: string; title: string; subject: SubjectCode; question_count: number; created_at: number; images: number }
