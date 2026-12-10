import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { Link, useNavigate, useSearchParams } from 'react-router-dom';
import { parseExplanation } from '../../lib/explain';
import { Rich } from '../../lib/render';
import { subjectName } from '../../lib/subjects';
import { friendlyError } from '../../lib/supabase';
import type { OptionKey } from '../../lib/types';
import { Spinner } from '../../ui/components';
import { IcClose } from '../../ui/icons';
import { SoundButton } from '../../ui/SoundButton';
import { sfx } from '../../lib/sound';
import { Options, Stem } from '../cbt/Question';
import { ReportButton } from '../review/Report';
import { loadDeck, parseDeckUrl, saveRatings, type FlashCard, type Rating } from './api';
import { current, isDone, needsOptions, rate, startQueue, tally, type QueueState } from './cards';
import '../cbt/cbt.css';
import './flashcards.css';
import '../rapidfire/rapidfire.css';

const SAVE_EVERY = 10;

/**
 * /flashcards/go?deck=…: one card at a time. Front: the question (options only when it needs them). Tap "Show answer"
 * (or an option) to flip: the answer, the concept and the TECHMED TIP. Then "Not yet" or "I knew it".
 * Everything happens on the phone; ratings go to the server every 10 cards and at the end.
 */
export default function FlashSession() {
  const [params] = useSearchParams();
  const req = useMemo(() => parseDeckUrl(params), [params]);
  const nav = useNavigate();
  const [cards, setCards] = useState<Map<string, FlashCard> | null>(null);
  const [q, setQ] = useState<QueueState | null>(null);
  const [flipped, setFlipped] = useState(false);
  const [tapped, setTapped] = useState<OptionKey | null>(null);
  const [showOpts, setShowOpts] = useState(false);
  const [err, setErr] = useState('');
  const [round, setRound] = useState(0);
  const [run, setRun] = useState(0);              // cards known in a row, so the bell climbs
  const unsaved = useRef<Rating[]>([]);
  const savedIds = useRef(new Set<string>());

  useEffect(() => {
    setCards(null); setQ(null); setErr('');
    loadDeck({ ...req, n: 20 }).then((list) => {
      setCards(new Map(list.map((c) => [c.id, c])));
      setQ(startQueue(list.map((c) => c.id)));
    }).catch((e) => setErr(friendlyError(e)));
  }, [req, round]);

  const flush = useCallback(() => {
    const batch = unsaved.current; unsaved.current = [];
    if (batch.length) saveRatings(batch);
  }, []);
  useEffect(() => () => flush(), [flush]);               // leaving the screen saves what was rated
  useEffect(() => { if (q && isDone(q)) flush(); }, [q, flush]);

  const id = q ? current(q) : null;
  const card = id && cards ? cards.get(id) ?? null : null;
  const optsNeeded = useMemo(() => (card ? needsOptions(card.stem_html) : false), [card]);
  const parsed = useMemo(() => parseExplanation(card?.explanation_html), [card]);

  const flip = (pick: OptionKey | null = null) => {
    setTapped(pick); setFlipped(true);
    if (pick && card) { if (pick === card.correct_option) sfx.correct(run + 1); else sfx.wrong(); } else sfx.flip();
  };
  const answer = (knew: boolean) => {
    if (!q || !card) return;
    if (!savedIds.current.has(card.id)) {
      savedIds.current.add(card.id);
      unsaved.current.push({ q: card.id, knew, mistake: card.my_pick != null });
      if (unsaved.current.length >= SAVE_EVERY) flush();
    }
    if (knew) { sfx.correct(run + 1); setRun((n) => n + 1); } else { sfx.soft(); setRun(0); }
    const next = rate(q, card.id, knew);
    if (isDone(next)) window.setTimeout(sfx.victory, 250);
    setQ(next); setFlipped(false); setTapped(null); setShowOpts(false);
    window.scrollTo({ top: 0 });
  };

  if (err) return <div className="page stack"><p className="card error">{err}</p><Link to="/flashcards" className="btn">Back to Flashcards</Link></div>;
  if (!cards || !q) return <Spinner label="Shuffling your cards" />;

  if (cards.size === 0) {
    return (
      <div className="page stack fc">
        <h1 className="fc-h2">{req.deck === 'mistakes' ? 'No mistakes waiting' : req.deck === 'due' ? 'Nothing due right now' : 'No cards here yet'}</h1>
        <p className="muted">{req.deck === 'mistakes' ? 'Wrong answers from practice, quizzes and games turn into cards here. Go practise, then come back.'
          : req.deck === 'due' ? 'You are up to date. Cards come back when it is time to see them again.'
          : 'This topic has no cards right now. Try another topic.'}</p>
        <Link to="/flashcards" className="btn btn-primary btn-block">Back to Flashcards</Link>
        <Link to="/practice" className="btn btn-block">Go to Practice</Link>
      </div>
    );
  }

  if (isDone(q)) {
    const t = tally(q);
    const notYet = t.seen - t.knew;
    return (
      <div className="page stack fc">
        <section className="fc-done">
          <span className="fc-done-n num">{t.knew}/{t.seen}</span>
          <h1>{t.knew === t.seen ? 'You knew every card.' : t.knew >= t.seen * 0.7 ? 'Strong session.' : 'Good work. That is how it sticks.'}</h1>
          <p className="muted">{notYet > 0 ? `${notYet} card${notYet === 1 ? '' : 's'} you didn’t know yet come${notYet === 1 ? 's' : ''} back tomorrow.` : 'Known cards come back in a few days to lock them in.'}</p>
        </section>
        <button className="btn btn-accent btn-lg btn-block" onClick={() => { savedIds.current = new Set(); setRound((r) => r + 1); }}>Another {req.deck === 'due' ? 'round' : '20 cards'}</button>
        <Link to="/flashcards" className="btn btn-block">Back to Flashcards</Link>
      </div>
    );
  }
  if (!card) return <Spinner label="Next card" />;

  const total = q.order.length;
  const showOptions = optsNeeded || showOpts || flipped;
  const isChem = card.subject === 'CHM';
  const qq = { ...card, passage_html: null };
  const again = q.pos >= cards.size;   // past the first pass: a "Not yet" card back for another look

  return (
    <div className="fc-play">
      <header className="fc-top">
        <button className="icon-btn" aria-label="End session" onClick={() => nav('/flashcards')}><IcClose /></button>
        <div className="fc-bar" role="progressbar" aria-label="Cards done" aria-valuemin={0} aria-valuemax={total} aria-valuenow={q.pos}>
          <i style={{ width: `${(100 * q.pos) / total}%` }} />
        </div>
        <span className="num small muted">{q.pos + 1}/{total}</span>
        <SoundButton />
      </header>
      {tapped && flipped && <i className={`rf-glow ${tapped === card.correct_option ? 'c' : 'w'}`} key={`g${q.pos}`} aria-hidden="true" />}

      <article className={`fc-card ${flipped ? 'flipped' : ''}`} key={`${card.id}-${q.pos}`}>
        <div className="fc-tags small">
          <span className="badge">{subjectName(card.subject)}</span>
          {card.topic && <span className="muted">{card.topic}</span>}
          {card.my_pick && <span className="fc-tag-mist">Your mistake</span>}
          {again && <span className="fc-tag-again">Again</span>}
        </div>
        <Stem q={qq} />
        {showOptions
          ? <Options q={qq} selected={flipped ? (tapped ?? card.my_pick) : null} reveal={flipped} onSelect={flipped ? undefined : (k) => flip(k)} />
          : <button className="fc-peek small" onClick={() => setShowOpts(true)}>Stuck? Show options</button>}

        {flipped && (
          <section className="fc-back" aria-live="polite">
            {tapped && <p className={`fc-verdict ${tapped === card.correct_option ? 'ok' : 'no'}`}>{tapped === card.correct_option ? 'Right!' : `Not quite: the answer is ${card.correct_option}.`}</p>}
            {!tapped && card.my_pick && <p className="small muted">Last time you picked {card.my_pick}.</p>}
            {parsed?.concept && <div><h4>Concept</h4><Rich text={parsed.concept} className="rich" chem={isChem} /></div>}
            {!parsed?.concept && parsed?.main && <div><h4>Why</h4><Rich text={parsed.main} className="rich" chem={isChem} /></div>}
            {parsed?.tip && <div className="tip"><b>TECHMED TIP:</b> <Rich text={parsed.tip} as="span" chem={isChem} /></div>}
            {parsed?.steps && (
              <details className="fc-more"><summary>Step by step</summary>
                <ol className="steps">{parsed.steps.map((s, i) => <li key={i}><Rich text={s} as="span" chem={isChem} /></li>)}</ol>
              </details>
            )}
            <ReportButton questionId={card.id} />
          </section>
        )}
      </article>

      <div className="fc-foot">
        {!flipped
          ? <button className="btn btn-primary btn-lg btn-block" onClick={() => flip()}>Show answer</button>
          : (
            <div className="fc-rate">
              <button className={`btn btn-lg fc-no ${tapped && tapped !== card.correct_option ? 'hint' : ''}`} onClick={() => answer(false)}>Not yet</button>
              <button className={`btn btn-lg fc-yes ${tapped === card.correct_option ? 'hint' : ''}`} onClick={() => answer(true)}>I knew it</button>
            </div>
          )}
      </div>
    </div>
  );
}

