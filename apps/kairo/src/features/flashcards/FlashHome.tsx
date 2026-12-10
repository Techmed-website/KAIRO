import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { friendlyError } from '../../lib/supabase';
import type { CatalogSubject, SubjectCode } from '../../lib/types';
import { Sheet } from '../../ui/components';
import { IcBack, IcLayers, IcNext } from '../../ui/icons';
import { SUBJECT_ICONS } from '../../ui/subjectIcons';
import { BANK_ORDER, useCatalog, useTopicStats } from '../practice/common';
import { deckUrl, hasPending, loadFlashHome, saveRatings, type FlashHome as Home } from './api';
import './flashcards.css';

/**
 * /flashcards: what is due, your mistakes, and a deck for any subject or topic. Free and unlimited.
 * One small call (flash_home); subjects and topics come from the catalog the Practice tab already caches.
 */
export default function FlashHome() {
  const { cat } = useCatalog();
  const stats = useTopicStats();
  const [home, setHome] = useState<Home | null>(null);
  const [err, setErr] = useState('');
  const [pick, setPick] = useState<CatalogSubject | null>(null);

  useEffect(() => {
    // Ratings from a session that lost its connection go first, so the counts are right.
    (hasPending() ? saveRatings([]) : Promise.resolve(null))
      .then((h) => h ?? loadFlashHome()).then(setHome).catch((e) => setErr(friendlyError(e)));
  }, []);

  const subjects = BANK_ORDER.map((c) => cat?.find((s) => s.code === c)).filter(Boolean) as CatalogSubject[];
  const acc = (id: number) => { const t = stats?.get(id); return t && t.attempted >= 3 ? Math.round((100 * t.correct) / t.attempted) : null; };

  return (
    <div className="page stack fc">
      <div className="row"><Link to="/practice" className="icon-btn" aria-label="Back to Practice"><IcBack /></Link><p className="eyebrow grow">Revise</p></div>

      <section className="fc-hero">
        <span className="fc-hero-ic" aria-hidden="true"><IcLayers /></span>
        <h1>Flashcards</h1>
        <p>Read the question, answer it in your head, then flip. Cards you don’t know come back until you do.</p>
        <div className="fc-stats num">
          <div><b>{home ? home.due : '–'}</b><span>Due today</span></div>
          <div><b>{home ? home.mistakes : '–'}</b><span>Mistakes to learn</span></div>
          <div><b>{home ? home.known : '–'}</b><span>Cards known</span></div>
        </div>
      </section>
      {err && <p className="card error">{err}</p>}

      {home && home.due > 0 && (
        <Link to={deckUrl({ deck: 'due' })} className="btn btn-accent btn-lg btn-block">Review {home.due} due card{home.due === 1 ? '' : 's'}</Link>
      )}

      <Link to={deckUrl({ deck: 'mistakes' })} className={`fc-deck mist ${home && home.mistakes === 0 ? 'quiet' : ''}`}>
        <span className="fc-deck-ic" aria-hidden="true">✗</span>
        <span className="grow">
          <b>My mistakes</b>
          <span className="small muted">{home == null ? 'Questions you got wrong, turned into cards.'
            : home.mistakes > 0 ? `${home.mistakes.toLocaleString()} question${home.mistakes === 1 ? '' : 's'} you got wrong. Learn them for good.`
            : 'Nothing waiting. Wrong answers from practice, quizzes and games land here.'}</span>
        </span>
        <IcNext aria-hidden="true" />
      </Link>

      <section className="stack-sm" aria-labelledby="fc-subj">
        <h2 id="fc-subj" className="fc-h2">By subject</h2>
        {!cat ? <div className="skeleton" style={{ height: 240 }} /> : (
          <div className="fc-subjects">
            {subjects.map((s) => {
              const I = SUBJECT_ICONS[s.code];
              return (
                <button key={s.code} type="button" className={`fc-subject s-${s.code}`} onClick={() => setPick(s)}>
                  <span className="tint-ic" aria-hidden="true"><I /></span>
                  <span className="grow"><b>{s.name}</b><span className="small muted num">{s.count.toLocaleString()} questions</span></span>
                  <IcNext aria-hidden="true" />
                </button>
              );
            })}
          </div>
        )}
      </section>

      <p className="muted small fc-note">Free, no limits. Cards come back after 1, 3, 7, 16 and 35 days until you know them for good. Flashcards are for learning: they do not earn points or count for your streak.</p>

      <Sheet open={!!pick} onClose={() => setPick(null)} label={`${pick?.name ?? ''} flashcards`}>
        {pick && (
          <div className="sheet-body stack-sm fc-topics">
            <h3>{pick.name}</h3>
            <Link to={deckUrl({ deck: 'subject', subject: pick.code as SubjectCode })} className="btn btn-primary btn-block">All topics, mixed</Link>
            <p className="small muted">Or one topic (your accuracy shows where you have practised):</p>
            <ul className="fc-topic-list">
              {(pick.topics ?? []).filter((t) => t.count > 0).map((t) => {
                const a = acc(t.id);
                return (
                  <li key={t.id}>
                    <Link to={deckUrl({ deck: 'subject', subject: pick.code as SubjectCode, topic: t.id })}>
                      <span className="grow">{t.name}</span>
                      {a != null && <span className={`badge num ${a < 50 ? 'low' : ''}`}>{a}%</span>}
                      <span className="small muted num">{t.count}</span>
                    </Link>
                  </li>
                );
              })}
            </ul>
          </div>
        )}
      </Sheet>
    </div>
  );
}
