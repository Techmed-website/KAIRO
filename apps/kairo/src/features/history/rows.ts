import type { LocalAttempt } from '../../lib/types';

export type Kind = 'op100' | 'quiz' | 'mock' | 'practice';
export interface Row { id: string; title: string; date: string; correct: number; total: number; wrong: number; kind: Kind; sync?: LocalAttempt['sync'] }
export type ServerRow = { attempt_id: string; title: string; score: number; total: number; submitted_at: string; assessment_type?: string };

export const kindOf = (title: string, type?: string | null): Kind =>
  title.startsWith('Operation 100') ? 'op100' : type === 'daily_quiz' || type === 'challenge' ? 'quiz' : type === 'mock' ? 'mock' : 'practice';

export const fmtDate = (d: string) => d ? new Date(d).toLocaleString(undefined, { day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' }) : '';
