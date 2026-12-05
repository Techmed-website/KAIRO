import { describe, expect, it } from 'vitest';
import { op100Caption } from '../features/op100/share';
import { dayFromTitle } from '../features/op100/api';
import { kindOf } from '../features/history/rows';

describe('Operation 100 sharing and history', () => {
  it('turns a set title into its race day', () => {
    expect(dayFromTitle('Operation 100 · Day 1')).toBe('2026-12-05');
    expect(dayFromTitle('Operation 100 · Day 28 · Mock')).toBe('2027-01-01');
    expect(dayFromTitle('Daily Builder Quiz')).toBeNull();
  });

  it('writes a caption ready for the WhatsApp group', () => {
    const t = op100Caption({ name: 'Ada Obi', day_no: 2, day: '2026-12-06', score: 78, total: 100, on_time: true, streak: 2,
      subjects: [{ subject: 'ENG', correct: 20, total: 25 }, { subject: 'PHY', correct: 18, total: 25 }] });
    expect(t).toContain('OPERATION 100 · DAY 2');
    expect(t).toContain('78/100 (78%)');
    expect(t).toContain('🔥 2-day streak');
    expect(t).toContain('#Operation100');
  });

  it('sorts results into the history filters', () => {
    expect(kindOf('Operation 100 · Day 3', 'practice')).toBe('op100');
    expect(kindOf('Day 21 Physics', 'daily_quiz')).toBe('quiz');
    expect(kindOf('Full JAMB mock', 'mock')).toBe('mock');
    expect(kindOf('Chemistry practice', 'practice')).toBe('practice');
  });
});
