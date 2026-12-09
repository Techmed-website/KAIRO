import { useMemo, useState } from 'react';
import { subjectName } from '../../lib/subjects';
import { friendlyError } from '../../lib/supabase';
import type { SubjectCode } from '../../lib/types';
import { toast } from '../../ui/components';
import { pasteQuestions, type SearchQuestion } from './data';
import { parsePaste, TUTOR_FORMAT } from './pasteFormat';

type Picked = Pick<SearchQuestion, 'id' | 'subject' | 'topic' | 'year' | 'stem'>;
const SUBJECTS: SubjectCode[] = ['BIO', 'CHM', 'PHY', 'ENG', 'MTH'];

/**
 * "Paste from tutors": copy the format to send to tutors, paste their reply, check it, add it to the quiz.
 * The questions are saved as TECHMED questions that only quizzes use (students never meet them in practice first).
 */
export function PastePanel({ subject: initial, onAdd }: { subject: SubjectCode; onAdd: (q: Picked[]) => void }) {
  const [text, setText] = useState('');
  const [subject, setSubject] = useState<SubjectCode>(initial);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState('');
  const parsed = useMemo(() => (text.trim() ? parsePaste(text) : null), [text]);
  const effective = (parsed?.subject as SubjectCode | null) ?? subject;

  const copyFormat = async () => {
    try { await navigator.clipboard.writeText(TUTOR_FORMAT); toast('Format copied. Paste it to the tutors on WhatsApp.'); }
    catch { setText(TUTOR_FORMAT); toast('Copy the format from the box below.'); }
  };

  const add = async () => {
    if (!parsed || !parsed.questions.length) return;
    setErr(''); setBusy(true);
    try {
      const r = await pasteQuestions(effective, parsed.questions.map(({ stem, options, correct, explanation }) => ({ stem, options, correct, explanation })));
      onAdd(r.questions);
      toast(`${r.questions.length} questions added to the quiz`);
      setText('');
    } catch (e) { setErr(friendlyError(e)); }
    setBusy(false);
  };

  return (
    <details className="aq-paste">
      <summary><b>Paste questions from tutors</b></summary>
      <div className="stack-sm">
        <p className="small muted">Send tutors the format, paste what they send back, then add it. One subject per paste.</p>
        <button type="button" className="btn btn-block" onClick={copyFormat}>Copy the format for tutors</button>
        <div className="chip-scroll">
          {SUBJECTS.map((s) => <button type="button" key={s} className="chip" aria-pressed={effective === s} disabled={!!parsed?.subject}
            onClick={() => setSubject(s)}>{subjectName(s)}</button>)}
        </div>
        {parsed?.subject && <p className="small muted">Subject taken from the "SUBJECT:" line: {subjectName(effective)}.</p>}
        <textarea className="input aq-paste-box" rows={10} value={text} onChange={(e) => setText(e.target.value)}
          placeholder={'1. Question text\nA. option\nB. option\nC. option\nD. option\nAnswer: B\nExplanation: optional'} />
        {parsed && (
          <div className="stack-sm">
            <p className="small"><b className="num">{parsed.questions.length}</b> ready{parsed.errors.length ? <> · <b className="num">{parsed.errors.length}</b> to fix</> : ''}</p>
            {parsed.errors.length > 0 && (
              <ul className="aq-paste-errors small">{parsed.errors.map((e) => <li key={e}>{e}</li>)}</ul>
            )}
            {parsed.questions.length > 0 && (
              <ol className="aq-paste-preview small">
                {parsed.questions.map((q) => (
                  <li key={q.n}><span className="block">{q.stem}</span>
                    <span className="muted">{q.options.map((o, j) => `${'ABCDE'[j]}. ${o}`).join('  ·  ')}</span>
                    <span className="block">Answer: <b>{q.correct}</b>{q.explanation ? '' : <span className="muted"> · no explanation</span>}</span></li>
                ))}
              </ol>
            )}
          </div>
        )}
        {err && <p className="error" role="alert">{err}</p>}
        <button type="button" className="btn btn-primary btn-block" disabled={busy || !parsed?.questions.length || parsed.errors.length > 0} onClick={add}>
          {busy ? 'Adding…' : parsed?.errors.length ? 'Fix the questions above first' : `Add ${parsed?.questions.length ?? 0} questions to the quiz`}</button>
      </div>
    </details>
  );
}
