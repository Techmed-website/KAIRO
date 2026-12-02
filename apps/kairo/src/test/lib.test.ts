import 'fake-indexeddb/auto';
import { describe, expect, it, vi, beforeEach } from 'vitest';
import { formatExplanation, parseExplanation } from '../lib/explain';
import { sanitize } from '../lib/sanitize';
import { aggregate, aggregate400, clock, scoreBySubject, to100 } from '../lib/score';
import { press } from '../features/cbt/Calculator';
import type { PaperQuestion } from '../lib/types';

const q = (id: string, subject: PaperQuestion['subject'], key: 'A' | 'B'): PaperQuestion => ({
  id, version: 1, position: 1, stem_html: '', passage_html: null, options: [], subject, year: 2020, media_url: null, topic_id: 1, correct_option: key,
});

describe('scoring in JAMB terms', () => {
  it('rounds each subject to /100', () => {
    expect(to100(27, 40)).toBe(68); // 67.5 -> 68
    expect(to100(0, 0)).toBe(0);
    expect(to100(60, 60)).toBe(100);
  });
  it('scores per subject and sums a mock to /400', () => {
    const qs = [q('1', 'ENG', 'A'), q('2', 'ENG', 'A'), q('3', 'PHY', 'B'), q('4', 'CHM', 'A'), q('5', 'BIO', 'A')];
    const ans = { '1': { selected: 'A' as const, time_ms: 0, flagged: false }, '2': { selected: 'B' as const, time_ms: 0, flagged: false },
      '3': { selected: 'B' as const, time_ms: 0, flagged: false }, '5': { selected: 'A' as const, time_ms: 0, flagged: false } };
    const s = scoreBySubject(qs, ans);
    expect(s.map((x) => [x.code, x.score100])).toEqual([['ENG', 50], ['PHY', 100], ['CHM', 0], ['BIO', 100]]);
    expect(aggregate400(s)).toBe(250);
    expect(aggregate400(s.slice(0, 3))).toBeNull();
    expect(aggregate(s)).toEqual({ score: 250, max: 400 });
    expect(aggregate(s.slice(1, 4))).toEqual({ score: 200, max: 300 });
    expect(aggregate(s.slice(0, 1))).toEqual({ score: 50, max: 100 });
  });
  it('formats the timer', () => {
    expect(clock(7200)).toBe('2:00:00');
    expect(clock(299.4)).toBe('04:59');
    expect(clock(-3)).toBe('00:00');
  });
});

describe('explanation parsing', () => {
  it('splits the why-not block and assigns lines to options', () => {
    const p = parseExplanation('Hund\'s rule gives 3.\n\nWhy the other options are wrong:\nB: You paired two.\nC: Only the last one.\ncontinued here\nD: Noble gas.');
    expect(p?.main).toBe("Hund's rule gives 3.");
    expect(p?.whyNot).toEqual({ B: 'You paired two.', C: 'Only the last one. continued here', D: 'Noble gas.' });
  });
  it('keeps a plain explanation and returns null for empty', () => {
    expect(parseExplanation('Just this.')).toEqual({ main: 'Just this.', whyNot: {} });
    expect(parseExplanation('   ')).toBeNull();
    expect(parseExplanation(null)).toBeNull();
  });
});

describe('sanitizing third-party HTML', () => {
  it('keeps formatting, sup/sub, tables and /qimg images', () => {
    const out = sanitize('<p>H<sub>2</sub>O<sup>2</sup> <em>x</em></p><table><tr><td>1</td></tr></table><img src="/qimg/a-1.webp">');
    expect(out).toContain('<sub>2</sub>');
    expect(out).toContain('<td>1</td>');
    expect(out).toContain('src="/qimg/a-1.webp"');
  });
  it('drops scripts, handlers, styles and outside images', () => {
    const out = sanitize('<img src="https://evil.example/x.png" onerror="alert(1)"><script>alert(1)</script><a href="javascript:x">l</a><span style="color:red" onclick="x">t</span>');
    expect(out).not.toMatch(/script|onerror|onclick|evil|javascript|style/);
    expect(out).toContain('t');
  });
  it('leaves LaTeX untouched for KaTeX', () => {
    expect(sanitize('\\(x^2 + y\\)')).toBe('\\(x^2 + y\\)');
  });
});

describe('JAMB calculator', () => {
  const run = (keys: string[]) => keys.reduce((s, k) => press(s, k), { acc: null, op: null, cur: '0', fresh: true, trail: '' } as Parameters<typeof press>[0]).cur;
  it('does chained arithmetic left to right', () => {
    expect(run(['1', '2', '+', '3', '×', '2', '='])).toBe('30');
    expect(run(['7', '÷', '2', '='])).toBe('3.5');
    expect(run(['0', '.', '1', '+', '0', '.', '2', '='])).toBe('0.3');
  });
  it('supports √, x², C and CE', () => {
    expect(run(['8', '1', '√'])).toBe('9');
    expect(run(['1', '2', 'x²'])).toBe('144');
    expect(run(['5', '+', '9', 'CE', '3', '='])).toBe('8');
    expect(run(['5', '+', '9', 'C'])).toBe('0');
    expect(run(['1', '÷', '0', '='])).toBe('Error');
  });
});

describe('outbox', () => {
  beforeEach(() => { vi.resetModules(); });
  it('retries with back-off, then marks synced only after the server replies', async () => {
    let fail = true;
    const rpc = vi.fn(async () => (fail ? { data: null, error: { message: 'boom' } } : { data: { status: 'final', score: 3, total: 5, reject_reason: null }, error: null }));
    vi.doMock('../lib/supabase', () => ({ cbt: () => ({ rpc }) }));
    const { db } = await import('../lib/db');
    const { enqueueSubmit, flushOutbox } = await import('../lib/sync');
    const a = { id: 'a1', assessment_id: 's1', title: 't', type: 'practice', instant: true, time_limit_sec: null, started_at: new Date().toISOString(),
      deadline_at: null, clock_offset_ms: 0, answers: { q1: { selected: 'A', time_ms: 1234.6, flagged: true } }, current: 0, status: 'submitted',
      sync: 'local', updated_at: 0 } as never;
    await db.attempts.put(a);
    await enqueueSubmit(a, [{ id: 'q1', version: 2 }, { id: 'q2', version: 1 }]);
    expect((await db.attempts.get('a1'))?.sync).toBe('failed');
    const item = await db.outbox.get('a1');
    expect(item?.tries).toBe(1);
    expect(item?.next_at).toBeGreaterThan(Date.now());
    const payload = item?.payload as { answers: { question_id: string; selected: string | null; time_ms: number; flagged: boolean; version: number }[] };
    expect(payload.answers).toEqual([
      { question_id: 'q1', version: 2, selected: 'A', time_ms: 1235, flagged: true },
      { question_id: 'q2', version: 1, selected: null, time_ms: 0, flagged: false },
    ]);
    await flushOutbox();                // not due yet: no new call
    expect(rpc).toHaveBeenCalledTimes(1);
    fail = false;
    await flushOutbox(true);
    expect((await db.attempts.get('a1'))?.sync).toBe('synced');
    expect((await db.attempts.get('a1'))?.server?.score).toBe(3);
    expect(await db.outbox.count()).toBe(0);
  });
});

import { chemSubscripts, dollarMathToLatex } from '../lib/notation';
describe('notation repairs', () => {
  it('turns $…$ maths into KaTeX delimiters but leaves prices alone', () => {
    expect(dollarMathToLatex('Ammonium chloride ($NH_4Cl$) and ($NH_4^+$)')).toBe('Ammonium chloride (\\(NH_4Cl\\)) and (\\(NH_4^+\\))');
    expect(dollarMathToLatex('It costs $5 and $10 today')).toBe('It costs $5 and $10 today');
    expect(dollarMathToLatex('$$x^2$$')).toBe('$$x^2$$');
  });
  it('subscripts chemical formulas only', () => {
    expect(chemSubscripts('NH4Cl and H2SO4, C6H12O6, Ca(OH)2.')).toBe('NH<sub>4</sub>Cl and H<sub>2</sub>SO<sub>4</sub>, C<sub>6</sub>H<sub>12</sub>O<sub>6</sub>, Ca(OH)<sub>2</sub>.');
    expect(chemSubscripts('Question 12, Year 2015, A1, X2 and 2NaCl')).toBe('Question 12, Year 2015, A1, X2 and 2NaCl');
    expect(chemSubscripts('H<sub>2</sub>O and \\(CO_2\\) and <img src="/qimg/a2.webp">')).toBe('H<sub>2</sub>O and \\(CO_2\\) and <img src="/qimg/a2.webp">');
  });
});

describe('TECHMED explanation format', () => {
  it('round-trips concept, steps, why-not and tip', () => {
    const text = formatExplanation({ concept: 'One mole of H2SO4 holds 4 moles of O atoms.', steps: ['1 mol → 4 mol O', '0.5 × 4 = 2.0 mol'],
      whyNot: { D: 'That is for 1 mole.', A: 'Assumes one O per molecule.' }, tip: 'Multiply by the subscript.' });
    expect(text.split('\n')[0]).toBe('Concept: One mole of H2SO4 holds 4 moles of O atoms.');
    const p = parseExplanation(text)!;
    expect(p.concept).toBe('One mole of H2SO4 holds 4 moles of O atoms.');
    expect(p.steps).toEqual(['1 mol → 4 mol O', '0.5 × 4 = 2.0 mol']);
    expect(p.whyNot).toEqual({ A: 'Assumes one O per molecule.', D: 'That is for 1 mole.' });
    expect(p.tip).toBe('Multiply by the subscript.');
    expect(p.main).toBe('');
  });
});

import { mastery } from '../features/performance/Performance';
describe('mastery labels', () => {
  it('waits for 10 answered before judging a topic', () => {
    expect(mastery(9, 100)).toEqual({ label: 'Keep going · 9/10', tone: 'new' });
    expect(mastery(10, 80).label).toBe('Strong');
    expect(mastery(20, 65).label).toBe('Getting there');
    expect(mastery(12, 40).label).toBe('Needs work');
  });
});

import { checkExplanation } from '../features/editor/Editor';
describe('editor explanation check', () => {
  const q = { options: [{ key: 'A' as const, html: 'a' }, { key: 'B' as const, html: 'b' }, { key: 'C' as const, html: 'c' }] };
  it('needs a concept and a why-not line for every wrong option, none for the key', () => {
    expect(checkExplanation('Steps:\n1. x', q, 'A')).toMatch(/concept/);
    expect(checkExplanation('Concept: c\nWhy the other options are wrong:\nB: no', q, 'A')).toBe('Explain why C is wrong.');
    expect(checkExplanation('Concept: c\nWhy the other options are wrong:\nA: x\nB: y\nC: z', q, 'A')).toMatch(/should not have/);
    expect(checkExplanation('Concept: c\nWhy the other options are wrong:\nB: y\nC: z\nTECHMED TIP: t', q, 'A')).toBeNull();
  });
});

import { predictScore, type PredictionInputs } from '../lib/predict';
describe('predicted UTME score', () => {
  const NOW = Date.parse('2026-12-02T12:00:00Z');
  const daysAgo = (d: number) => new Date(NOW - d * 86_400_000).toISOString();
  const mock = (share: number, s: Record<string, number>, d = 1) => ({ attempt_id: String(Math.random()), submitted_at: daysAgo(d), answered_share: share, subjects: s });
  const four = { ENG: 60, CHM: 50, PHY: 40, BIO: 70 };
  const base = (o: Partial<PredictionInputs>): PredictionInputs => ({ subjects: ['ENG', 'CHM', 'PHY', 'BIO'], mocks: [], practice: {}, ...o });

  it('shows nothing before any work', () => {
    expect(predictScore(null)).toBeNull();
    expect(predictScore(base({}), NOW)).toBeNull();
  });
  it('a full mock gives the sum of its subjects', () => {
    const p = predictScore(base({ mocks: [mock(1, four)] }), NOW)!;
    expect(p.score).toBe(220);
    expect(p.low).toBeLessThan(220); expect(p.high).toBeGreaterThan(220);
    expect(p.mocksUsed).toBe(1); expect(p.weakest).toBe('PHY');
  });
  it('leaves out abandoned mocks instead of pinning the score near zero', () => {
    const p = predictScore(base({ mocks: [mock(0.05, { ENG: 2, CHM: 0, PHY: 1, BIO: 0 }, 1), mock(0.95, four, 5)] }), NOW)!;
    expect(p.score).toBe(220); expect(p.mocksSkipped).toBe(1); expect(p.mocksUsed).toBe(1);
  });
  it('only an abandoned mock and no practice: no score, and says what is missing', () => {
    const p = predictScore(base({ mocks: [mock(0.02, { ENG: 1, CHM: 0, PHY: 0, BIO: 0 })] }), NOW)!;
    expect(p.score).toBeNull(); expect(p.missing).toEqual(['ENG', 'CHM', 'PHY', 'BIO']); expect(p.mocksSkipped).toBe(1);
  });
  it('practice alone moves the score, scaled for exam conditions', () => {
    const practice = { ENG: { n: 50, correct: 35 }, CHM: { n: 40, correct: 30 }, PHY: { n: 20, correct: 10 }, BIO: { n: 30, correct: 24 } };
    const p = predictScore(base({ practice }), NOW)!;
    expect(p.score).toBe(56 + 60 + 40 + 64); // 70%, 75%, 50%, 80% x 0.8
    const better = predictScore(base({ practice: { ...practice, PHY: { n: 40, correct: 30 } } }), NOW)!;
    expect(better.score!).toBeGreaterThan(p.score!);
  });
  it('needs 15 answered in a subject before practice counts', () => {
    const p = predictScore(base({ practice: { ENG: { n: 50, correct: 35 }, CHM: { n: 40, correct: 30 }, PHY: { n: 14, correct: 14 }, BIO: { n: 30, correct: 24 } } }), NOW)!;
    expect(p.score).toBeNull(); expect(p.missing).toEqual(['PHY']);
  });
  it('blends a recent mock with practice, 70 / 30', () => {
    const p = predictScore(base({ mocks: [mock(1, four, 2)], practice: { PHY: { n: 100, correct: 75 } } }), NOW)!;
    const phy = p.subjects.find((s) => s.code === 'PHY')!;
    expect(phy.source).toBe('both'); expect(phy.estimate).toBe(Math.round(0.7 * 40 + 0.3 * 60));
    const old = predictScore(base({ mocks: [mock(1, four, 40)], practice: { PHY: { n: 100, correct: 75 } } }), NOW)!;
    expect(old.subjects.find((s) => s.code === 'PHY')!.estimate).toBe(50); // 50 / 50 once the mock is 3+ weeks old
  });
  it('weights the last three counted mocks 3 : 2 : 1', () => {
    const m = (v: number, d: number) => mock(1, { ENG: v, CHM: v, PHY: v, BIO: v }, d);
    expect(predictScore(base({ mocks: [m(70, 1), m(50, 8), m(40, 15), m(0, 22)] }), NOW)!.score).toBe(4 * Math.round((70 * 3 + 50 * 2 + 40) / 6));
  });
  it('without profile subjects, uses English plus the three most practised', () => {
    const p = predictScore({ subjects: [], mocks: [], practice: { ENG: { n: 20, correct: 10 }, MTH: { n: 90, correct: 45 }, BIO: { n: 60, correct: 30 }, PHY: { n: 30, correct: 15 }, CHM: { n: 2, correct: 1 } } }, NOW)!;
    expect(p.subjects.map((s) => s.code)).toEqual(['ENG', 'MTH', 'BIO', 'PHY']); expect(p.guessedSubjects).toBe(true);
  });
});

import { stripChatMarkers } from '../lib/explain';
describe('chat citation markers', () => {
  it('are stripped from explanations, leaving tidy punctuation', () => {
    expect(stripChatMarkers('around pith[span_51](start_span)[span_51](end_span).')).toBe('around pith.');
    const p = parseExplanation('Concept: x[span_1](start_span)[span_1](end_span).\nWhy the other options are wrong:\nA: leaf veins[span_2](start_span)[span_2](end_span).')!;
    expect(p.concept).toBe('x.'); expect(p.whyNot.A).toBe('leaf veins.');
  });
});
