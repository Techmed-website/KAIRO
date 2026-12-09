/**
 * The plain-text question format tutors send to the founder (WhatsApp, Word, Google Docs), and its parser.
 * Forgiving on purpose: numbering, "A." / "A)" / "(A)", "Answer:" / "Ans:", or a * after the right option all work.
 */

export const TUTOR_FORMAT = `TECHMED question format (one subject per message)

SUBJECT: Biology

1. Which organelle releases energy in the cell?
A. Nucleus
B. Mitochondrion
C. Ribosome
D. Golgi body
Answer: B
Explanation: Respiration happens in the mitochondrion, which releases energy as ATP.

2. Next question here
A. ...
B. ...
C. ...
D. ...
Answer: C
Explanation: (optional, one or two lines)

Rules
• Number every question (1. 2. 3.)
• Exactly 4 options, A to D, each on its own line
• "Answer:" with one letter
• Explanation is optional but please add it: students read it after the quiz
• For maths/chemistry, type formulas plainly (e.g. x^2, H2SO4) or in LaTeX between \\( and \\)`;

export interface PastedQuestion {
  n: number;
  stem: string;
  options: string[];          // A, B, C, D (E allowed)
  correct: string;            // 'A'..'E'
  explanation: string | null;
}
export interface PasteResult {
  subject: string | null;     // from a "SUBJECT:" line, if any (ENG, MTH, PHY, CHM, BIO)
  questions: PastedQuestion[];
  errors: string[];           // one line per problem, naming the question
}

const SUBJECT_WORDS: [RegExp, string][] = [
  [/english|use of english/i, 'ENG'], [/math/i, 'MTH'], [/physics/i, 'PHY'], [/chem/i, 'CHM'], [/bio/i, 'BIO'],
];

const RE_SUBJECT = /^\s*subject\s*[:\-]\s*(.+)$/i;
const RE_NUMBER = /^\s*(?:q(?:uestion)?\s*)?(\d{1,3})\s*[.):\-]\s*(.*)$/i;
const RE_OPTION = /^\s*\(?([A-Ea-e])\s*[.)\]:\-]\s*(.*)$/;
const RE_ANSWER = /^\s*(?:correct\s+)?(?:answer|ans)\s*[:.\-]?\s*\(?([A-Ea-e])\)?\b.*$/i;
const RE_EXPLAIN = /^\s*(?:explanation|explain|reason|solution)\s*[:.\-]\s*(.*)$/i;
const RE_STAR = /\s*(?:\*+|\(correct\)|✓|✔)\s*$/i;

export function parsePaste(raw: string): PasteResult {
  const lines = raw.replace(/\r\n?/g, '\n').replace(/ /g, ' ').split('\n');
  let subject: string | null = null;
  type Draft = { n: number; stem: string[]; opts: { key: string; text: string[] }[]; correct: string; starred: string; expl: string[] | null; part: 'stem' | 'opt' | 'expl' };
  const drafts: Draft[] = [];
  let cur: Draft | null = null;

  // Does an "A." option line follow before the next numbered line? (tells a new question from a numbered list)
  const optionsFollow = (from: number) => {
    for (let j = from + 1; j < lines.length && j < from + 15; j++) {
      const u = lines[j].trim();
      if (!u) continue;
      if (/^\(?[Aa]\s*[.)\]:-]/.test(u)) return true;
      if (RE_NUMBER.test(u) || RE_ANSWER.test(u)) return false;
    }
    return false;
  };

  for (let li = 0; li < lines.length; li++) {
    const t = lines[li].trim();
    if (!t) { continue; }
    const s = RE_SUBJECT.exec(t);
    if (s && !cur) { subject = SUBJECT_WORDS.find(([re]) => re.test(s[1]))?.[1] ?? null; continue; }
    if (/^rules$/i.test(t) || /^•/.test(t) || /question format/i.test(t)) continue;  // lines copied from the template

    const num = RE_NUMBER.exec(t);
    // A numbered line starts the next question once the current one has its options. Inside an explanation it
    // must be followed by options, so a numbered list in an explanation stays part of it.
    if (num && (!cur || (cur.part === 'expl' ? optionsFollow(li) : cur.opts.length >= 2))) {
      cur = { n: Number(num[1]), stem: num[2] ? [num[2]] : [], opts: [], correct: '', starred: '', expl: null, part: 'stem' };
      drafts.push(cur);
      continue;
    }
    if (!cur) {   // text before the first number: treat as an unnumbered first question
      cur = { n: drafts.length + 1, stem: [t], opts: [], correct: '', starred: '', expl: null, part: 'stem' };
      drafts.push(cur);
      continue;
    }
    const ans = RE_ANSWER.exec(t);
    if (ans) { cur.correct = ans[1].toUpperCase(); cur.part = 'expl'; continue; }
    const ex = RE_EXPLAIN.exec(t);
    if (ex) { cur.expl = ex[1] ? [ex[1]] : []; cur.part = 'expl'; continue; }
    const opt = cur.part !== 'expl' ? RE_OPTION.exec(t) : null;
    if (opt && (cur.stem.length > 0 || cur.opts.length > 0)) {
      const key = opt[1].toUpperCase();
      let text = opt[2];
      if (RE_STAR.test(text)) { text = text.replace(RE_STAR, ''); cur.starred = key; }
      cur.opts.push({ key, text: [text] });
      cur.part = 'opt';
      continue;
    }
    if (cur.part === 'expl') { (cur.expl ??= []).push(t); continue; }
    if (cur.part === 'opt') { cur.opts[cur.opts.length - 1].text.push(t); continue; }
    cur.stem.push(t);
  }

  const questions: PastedQuestion[] = [];
  const errors: string[] = [];
  drafts.forEach((d, i) => {
    const label = `Question ${d.n || i + 1}`;
    const stem = d.stem.join('\n').trim();
    const options = d.opts.map((o) => o.text.join(' ').trim());
    const keys = d.opts.map((o) => o.key);
    const correct = d.correct || d.starred;
    const problems: string[] = [];
    if (!stem) problems.push('has no question text');
    if (options.length < 4 || options.length > 5) problems.push(`has ${options.length} option${options.length === 1 ? '' : 's'} (needs 4)`);
    else if (keys.some((k, j) => k !== 'ABCDE'[j])) problems.push('options must run A, B, C, D in order');
    if (options.some((o) => !o)) problems.push('has an empty option');
    if (!correct) problems.push('has no "Answer:" line');
    else if (!keys.includes(correct)) problems.push(`answer ${correct} is not one of its options`);
    if (problems.length) { errors.push(`${label} ${problems.join(', ')}.`); return; }
    questions.push({ n: d.n || i + 1, stem, options, correct, explanation: d.expl?.join('\n').trim() || null });
  });
  const seen = new Map<string, number>();
  questions.forEach((q) => {
    const k = q.stem.toLowerCase().replace(/\W+/g, '');
    if (seen.has(k)) errors.push(`Question ${q.n} is the same as question ${seen.get(k)}.`); else seen.set(k, q.n);
  });
  if (!drafts.length && raw.trim()) errors.push('No questions found. Number each question (1. 2. 3.) and give options A. to D.');
  return { subject, questions, errors };
}
