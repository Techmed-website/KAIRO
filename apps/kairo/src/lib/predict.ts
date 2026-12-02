import type { SubjectCode } from './types';

/** Raw inputs from cbt.my_prediction_inputs(). */
export interface MockInput { attempt_id: string; submitted_at: string; answered_share: number; subjects: Partial<Record<SubjectCode, number>> }
export interface PredictionInputs {
  subjects: SubjectCode[];
  mocks: MockInput[];
  practice: Partial<Record<SubjectCode, { n: number; correct: number }>>;
}

export type EstimateSource = 'mock' | 'practice' | 'both';
export interface SubjectEstimate {
  code: SubjectCode;
  estimate: number | null; // out of 100
  margin: number;
  source: EstimateSource | null;
  mockPct?: number;
  practicePct?: number;
  practiceN: number;
}
export interface Prediction {
  score: number | null; // out of 400; null until all four subjects have evidence
  low: number;
  high: number;
  subjects: SubjectEstimate[];
  missing: SubjectCode[];
  mocksUsed: number;
  mocksSkipped: number; // finished but mostly blank (timed out / abandoned)
  lastMockAt?: string;
  practiceN: number;
  guessedSubjects: boolean; // four subjects not set in the profile: chosen from what the student practises
  weakest?: SubjectCode;
}

/** A mock counts only if at least this share of it was answered. Below that it was abandoned or timed out. */
export const MIN_ANSWERED = 0.6;
/** Questions answered in a subject (last 30 days) before practice can stand in for a mock. */
export const MIN_PRACTICE = 15;
/**
 * Practice runs easier than exam conditions (topic focus, instant feedback, repeats). Measured on KAIRO in Dec 2026:
 * students with both averaged 48% in practice and 37% in the following mock (ratio 0.82). So practice is scaled by 0.8.
 */
export const PRACTICE_FACTOR = 0.8;

const OTHER: SubjectCode[] = ['MTH', 'PHY', 'CHM', 'BIO'];
const clamp = (v: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, v));

function pickSubjects(inp: PredictionInputs): { subjects: SubjectCode[]; guessed: boolean } {
  if (inp.subjects.length === 4) return { subjects: inp.subjects, guessed: false };
  const seen = (c: SubjectCode) => (inp.practice[c]?.n ?? 0) + 40 * inp.mocks.filter((m) => m.subjects[c] != null && m.answered_share >= MIN_ANSWERED).length;
  const rest = OTHER.filter((c) => !inp.subjects.includes(c)).sort((a, b) => seen(b) - seen(a));
  const chosen = (['ENG', ...inp.subjects.filter((c) => c !== 'ENG'), ...rest] as SubjectCode[]).slice(0, 4);
  return { subjects: chosen, guessed: true };
}

/**
 * Predicted UTME score (/400): the sum of four subject estimates (/100 each).
 *  - Mocks: the last three counted mocks (at least 60% answered), weighted 3 : 2 : 1, newest first.
 *  - Practice: accuracy over the last 30 days (15+ answered), scaled by 0.8 for exam conditions.
 *  - Both: mock 70% / practice 30% if the newest counted mock is under 3 weeks old, else 50 / 50.
 * The range widens with less evidence. Until every subject has evidence there is no total, only what is missing.
 */
export function predictScore(inp: PredictionInputs | null | undefined, now = Date.now()): Prediction | null {
  if (!inp) return null;
  const counted = inp.mocks.filter((m) => m.answered_share >= MIN_ANSWERED).slice(0, 3);
  const skipped = inp.mocks.filter((m) => m.answered_share < MIN_ANSWERED).length;
  const fresh = counted[0] ? now - Date.parse(counted[0].submitted_at) < 21 * 86_400_000 : false;
  const { subjects, guessed } = pickSubjects(inp);

  const est: SubjectEstimate[] = subjects.map((code) => {
    const ms = counted.map((m, i) => ({ v: m.subjects[code], w: [3, 2, 1][i] })).filter((x): x is { v: number; w: number } => x.v != null);
    const mockPct = ms.length ? ms.reduce((s, x) => s + x.v * x.w, 0) / ms.reduce((s, x) => s + x.w, 0) : undefined;
    const p = inp.practice[code];
    const practiceN = p?.n ?? 0;
    const practicePct = p && p.n >= MIN_PRACTICE ? (100 * p.correct) / p.n : undefined;
    let estimate: number | null = null, source: EstimateSource | null = null, margin = 0;
    if (mockPct != null && practicePct != null) {
      const w = fresh ? 0.7 : 0.5;
      estimate = w * mockPct + (1 - w) * practicePct * PRACTICE_FACTOR; source = 'both'; margin = 7;
    } else if (mockPct != null) {
      estimate = mockPct; source = 'mock'; margin = ms.length > 1 ? 8 : 10;
    } else if (practicePct != null) {
      estimate = practicePct * PRACTICE_FACTOR; source = 'practice'; margin = Math.round(clamp(60 / Math.sqrt(practiceN), 6, 15));
    }
    return {
      code, estimate: estimate == null ? null : Math.round(clamp(estimate, 0, 100)), margin, source,
      mockPct: mockPct == null ? undefined : Math.round(mockPct), practicePct: practicePct == null ? undefined : Math.round(practicePct), practiceN,
    };
  });

  const known = est.filter((e) => e.estimate != null);
  if (!known.length && !counted.length && !skipped) return null; // nothing at all yet: no card
  const missing = est.filter((e) => e.estimate == null).map((e) => e.code);
  const complete = missing.length === 0;
  const total = known.reduce((s, e) => s + (e.estimate ?? 0), 0);
  const margin = Math.round(1.5 * Math.sqrt(known.reduce((s, e) => s + e.margin * e.margin, 0)));
  const weakest = [...known].sort((a, b) => (a.estimate ?? 0) - (b.estimate ?? 0))[0]?.code;
  return {
    score: complete ? total : null,
    low: complete ? Math.max(0, total - margin) : 0,
    high: complete ? Math.min(400, total + margin) : 0,
    subjects: est, missing, mocksUsed: counted.length, mocksSkipped: skipped, lastMockAt: counted[0]?.submitted_at,
    practiceN: Object.values(inp.practice).reduce((s, p) => s + (p?.n ?? 0), 0), guessedSubjects: guessed, weakest,
  };
}
