import { describe, expect, it } from 'vitest';
import { parsePaste, TUTOR_FORMAT } from '../features/admin/pasteFormat';

describe('tutor paste format', () => {
  it('reads the template itself: subject, 2 questions, no errors', () => {
    const r = parsePaste(TUTOR_FORMAT.replace(/\.\.\./g, 'opt'));
    expect(r.subject).toBe('BIO');
    expect(r.errors).toEqual([]);
    expect(r.questions).toHaveLength(2);
    expect(r.questions[0]).toMatchObject({ n: 1, correct: 'B', options: ['Nucleus', 'Mitochondrion', 'Ribosome', 'Golgi body'] });
    expect(r.questions[0].explanation).toMatch(/ATP/);
  });

  it('accepts the usual variations', () => {
    const r = parsePaste(`Subject - Chemistry
Q1) What is the chemical symbol of sodium?
(a) S
(b) Na *
(c) So
(d) Sd

2. Which gas turns lime water milky?
a) Oxygen
b) Hydrogen
c) Carbon dioxide
d) Nitrogen
Ans: c
Reason: CO2 forms calcium carbonate.
It is insoluble.`);
    expect(r.subject).toBe('CHM');
    expect(r.errors).toEqual([]);
    expect(r.questions.map((q) => q.correct)).toEqual(['B', 'C']);
    expect(r.questions[0].explanation).toBeNull();
    expect(r.questions[1].explanation).toBe('CO2 forms calcium carbonate.\nIt is insoluble.');
  });

  it('keeps a multi-line question and a numbered list inside an explanation', () => {
    const r = parsePaste(`1. Study the statements below.
I. All metals conduct
II. Some liquids conduct
Which is true?
A. I only
B. II only
C. I and II
D. Neither
Answer: C
Explanation: Two facts:
1. metals have free electrons
2. ionic liquids conduct
2. Next question
A. w
B. x
C. y
D. z
Answer: A`);
    expect(r.errors).toEqual([]);
    expect(r.questions).toHaveLength(2);
    expect(r.questions[0].stem).toContain('II. Some liquids conduct');
    expect(r.questions[0].explanation).toContain('2. ionic liquids conduct');
  });

  it('names each broken question', () => {
    const r = parsePaste(`1. No answer here
A. a
B. b
C. c
D. d

2. Too few options
A. a
B. b
Answer: A

3. Answer not an option
A. a
B. b
C. c
D. d
Answer: E`);
    expect(r.questions).toHaveLength(0);
    expect(r.errors).toEqual([
      'Question 1 has no "Answer:" line.',
      'Question 2 has 2 options (needs 4).',
      'Question 3 answer E is not one of its options.',
    ]);
  });

  it('flags a question pasted twice', () => {
    const q = 'What is 2 + 2?\nA. 1\nB. 2\nC. 3\nD. 4\nAnswer: D';
    const r = parsePaste(`1. ${q}\n2. ${q}`);
    expect(r.errors).toEqual(['Question 2 is the same as question 1.']);
  });
});
