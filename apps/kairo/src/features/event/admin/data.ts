import { cbt } from '../../../lib/supabase';
import type { EventConfig, OptionKey, SubjectCode } from '../../../lib/types';

/** Staff calls to cbt.admin_event_* (each one checked and audited on the server). */
export async function rpc<T>(fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await cbt().rpc(fn, args);
  if (error) throw error;
  return data as T;
}

export interface EventRow { id: string; title: string; slug: string; status: string; opens_at: string | null; closes_at: string | null; paper_size: number; pool: number; entries: number; finished: number; event_url: string }
export interface EventSection { id: string; name: string; draw_count: number; sort_order: number; subject: SubjectCode | null; pool: number }
export interface EventQuestion {
  id: string; position: number; section: string | null; subject: SubjectCode; source: string; year: number | null; stem: string;
  options: { key: OptionKey; html: string }[]; correct: OptionKey; explanation: string | null; promo: string | null; promo_shown: string | null;
}
export interface EventDetail {
  event: {
    id: string; title: string; slug: string; description: string | null; status: string; opens_at: string | null; closes_at: string | null;
    time_limit_sec: number | null; attempts_allowed: number | null; require_phone: boolean; guests_allowed: boolean; featured: boolean;
    answers_visibility: string; prize_text: string | null; caption: string | null; event_config: EventConfig & { v?: number };
    paper_size: number; has_attempts: boolean; event_url: string; leaderboard_url: string;
  };
  issues: string[]; sections: EventSection[]; questions: EventQuestion[];
}
export interface EventStats {
  status: string; entries: number; finished: number; in_progress: number; completion_rate: number | null; avg_score: number | null;
  avg_pct: number | null; top_score: number | null; avg_duration_sec: number | null; flagged: number; with_tab_switches: number; guests: number;
  sections: { name: string; answered: number; correct: number; accuracy: number | null }[];
}
export interface Winner {
  rank: number; attempt_id: string; name: string; phone: string; phone_masked: string; email: string | null; guest: boolean;
  score: number; total: number; duration_sec: number | null; submitted_at: string | null; tab_switches: number;
  prize: { place: number; amount: number; type?: string } | null; paid_at: string | null;
}
export interface Winners { closed: boolean; top: number; winners: Winner[]; flagged: { attempt_id: string; name: string; phone: string; score: number | null; total: number | null; duration_sec: number | null; reason: string | null }[] }
export interface Entry {
  rank: number | null; attempt_id: string; name: string; phone: string; phone_raw: string; email: string | null; guest: boolean; status: string;
  score: number | null; total: number | null; pct: number | null; duration_sec: number | null; started_at: string; submitted_at: string | null;
  tab_switches: number; flagged: boolean; flag_reason: string | null; paid_at: string | null; sections: Record<string, string>;
}

export const eventList = () => rpc<EventRow[]>('admin_event_list', {});
export const eventDetail = (id: string) => rpc<EventDetail>('admin_event_detail', { p_id: id });
export const saveEvent = (p: Record<string, unknown>) => rpc<EventDetail>('admin_event_save', { p });
export const saveSections = (id: string, sections: unknown[]) => rpc<EventDetail>('admin_event_sections', { p_id: id, p_sections: sections });
export const addQuestions = (id: string, section: string, questions: unknown[]) =>
  rpc<{ added: number; skipped: number; pool: number; draw_count: number; issues: string[] }>('admin_event_add_questions', { p_id: id, p_section: section, p_questions: questions });
export const updateQuestion = (id: string, qid: string, p: Record<string, unknown>) => rpc<unknown>('admin_event_update_question', { p_id: id, p_question: qid, p });
export const removeQuestion = (id: string, qid: string) => rpc<unknown>('admin_event_remove_question', { p_id: id, p_question: qid });
export const publishEvent = (id: string) => rpc<{ status: string }>('admin_event_publish', { p_id: id });
export const eventAction = (id: string, action: string, closesAt?: string | null) => rpc<unknown>('admin_event_action', { p_id: id, p_action: action, p_closes_at: closesAt ?? null });
export const eventStats = (id: string) => rpc<EventStats>('admin_event_stats', { p_id: id });
export const eventWinners = (id: string, top?: number) => rpc<Winners>('admin_event_winners', { p_id: id, p_top: top ?? null });
export const eventEntries = (id: string) => rpc<Entry[]>('admin_event_entries', { p_id: id });
export const markPaid = (attempt: string, paid: boolean) => rpc<unknown>('admin_event_mark_paid', { p_attempt: attempt, p_paid: paid });
export const flagEntry = (attempt: string, flag: boolean, reason?: string) => rpc<unknown>('admin_event_flag', { p_attempt: attempt, p_flag: flag, p_reason: reason ?? null });

// ── CSV ───────────────────────────────────────────────────────────────────────────────────────
/** RFC 4180 CSV → rows of strings (quotes, commas and newlines inside quotes). */
export function parseCsv(text: string): string[][] {
  const rows: string[][] = []; let row: string[] = []; let cell = ''; let q = false;
  const src = text.replace(/^﻿/, '');
  for (let i = 0; i < src.length; i++) {
    const c = src[i];
    if (q) {
      if (c === '"' && src[i + 1] === '"') { cell += '"'; i++; }
      else if (c === '"') q = false;
      else cell += c;
    } else if (c === '"') q = true;
    else if (c === ',') { row.push(cell); cell = ''; }
    else if (c === '\n' || c === '\r') { if (c === '\r' && src[i + 1] === '\n') i++; row.push(cell); rows.push(row); row = []; cell = ''; }
    else cell += c;
  }
  if (cell || row.length) { row.push(cell); rows.push(row); }
  return rows.filter((r) => r.some((x) => x.trim() !== ''));
}

export interface ImportItem { section?: string; question_id?: string; stem?: string; options?: string[]; correct?: string; explanation?: string; subject?: string; promo?: string }

/**
 * Questions to import, from CSV (KAIRO bank columns: section?, subject, question, option_a…option_e, correct_answer,
 * explanation, promo?) or JSON (an array of {stem, options, correct, explanation, section?, subject?, promo?} or {question_id}).
 */
export function parseImport(text: string): ImportItem[] {
  const t = text.trim();
  if (!t) return [];
  if (t.startsWith('[') || t.startsWith('{')) {
    const j = JSON.parse(t) as unknown;
    const list = Array.isArray(j) ? j : (j as { questions?: unknown[] }).questions ?? [];
    return (list as Record<string, unknown>[]).map((x) => ({
      section: x.section as string | undefined, question_id: x.question_id as string | undefined,
      stem: (x.stem ?? x.question) as string | undefined,
      options: Array.isArray(x.options) ? (x.options as string[])
        : ['option_a', 'option_b', 'option_c', 'option_d', 'option_e'].map((k) => x[k] as string).filter((v) => v != null && String(v).trim() !== ''),
      correct: (x.correct ?? x.correct_answer) as string | undefined, explanation: x.explanation as string | undefined,
      subject: x.subject as string | undefined, promo: x.promo as string | undefined,
    }));
  }
  const rows = parseCsv(t);
  const head = rows[0].map((h) => h.trim().toLowerCase().replace(/\s+/g, '_'));
  const col = (r: string[], ...names: string[]) => { for (const n of names) { const i = head.indexOf(n); if (i >= 0 && r[i] != null) return r[i].trim(); } return ''; };
  return rows.slice(1).map((r) => ({
    section: col(r, 'section') || undefined, question_id: col(r, 'question_id') || undefined,
    stem: col(r, 'question', 'stem'), subject: col(r, 'subject') || undefined,
    options: ['option_a', 'option_b', 'option_c', 'option_d', 'option_e'].map((k) => col(r, k)).filter(Boolean),
    correct: col(r, 'correct_answer', 'correct', 'answer'), explanation: col(r, 'explanation') || undefined, promo: col(r, 'promo') || undefined,
  }));
}

const SUBJECTS: Record<string, SubjectCode> = { eng: 'ENG', english: 'ENG', 'use of english': 'ENG', mth: 'MTH', maths: 'MTH', mathematics: 'MTH',
  phy: 'PHY', physics: 'PHY', chm: 'CHM', chemistry: 'CHM', bio: 'BIO', biology: 'BIO' };
export const subjectCode = (s?: string) => (s ? SUBJECTS[s.trim().toLowerCase()] ?? (s.toUpperCase() as SubjectCode) : undefined);

export function toCsv(rows: Record<string, unknown>[], cols: string[]): string {
  const cell = (v: unknown) => {
    let s = v == null ? '' : typeof v === 'object' ? JSON.stringify(v) : String(v);
    if (/^[=+\-@]/.test(s)) s = "'" + s;   // never let a spreadsheet run a cell as a formula
    return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
  };
  return [cols.join(','), ...rows.map((r) => cols.map((c) => cell(r[c])).join(','))].join('\n');
}
export function download(name: string, text: string, type = 'text/csv;charset=utf-8') {
  const a = document.createElement('a');
  a.href = URL.createObjectURL(new Blob(['﻿' + text], { type })); a.download = name; a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 4000);
}
