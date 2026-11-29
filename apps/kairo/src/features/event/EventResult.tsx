import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { shareScore } from '../review/share';
import { toast } from '../../ui/components';
import { EventText } from './EventText';
import { loadEventResult, naira, ordinal, shareLink, type EventResultData } from './data';

/**
 * The giveaway part of the result screen: rank among all entries (guests included), provisional prize, TECHMED's
 * pass/neutral/fail message (DISCOUNT call to action, orientation link), the share-my-score card and the leaderboard.
 */
export function EventResultPanel({ attemptId, title }: { attemptId: string; title: string }) {
  const [r, setR] = useState<EventResultData | null>(null);
  useEffect(() => { loadEventResult(attemptId).then(setR).catch(() => setR(null)); }, [attemptId]);
  if (!r) return null;

  const share = () => shareScore({
    score: r.score, total: r.total, heading: title.replace(/^🎁\s*/, '').replace(/\s*\|.*$/, ''), sub: r.rank ? `${ordinal(r.rank)} of ${r.players} so far` : null,
    url: r.event_url, label: 'TECHMED · GIVEAWAY MOCK',
    text: `${r.share_text ? r.share_text + '\n' : ''}I scored ${r.score}/${r.total} on the TECHMED Giveaway Mock${r.rank ? ` (${ordinal(r.rank)} so far)` : ''}. Can you beat me? 💪\n${shareLink({ title, slug: r.slug }).url}`,
  }).then((x) => x === 'downloaded' && toast('Score card saved. Post it on your WhatsApp status!')).catch(() => toast('Could not make the score card on this phone.'));

  return (
    <section className={`ev-res band-${r.band}`} aria-labelledby="ev-res-h">
      {r.status === 'rejected' ? (
        <p className="error">This attempt was not accepted ({r.reject_reason}). It does not count for prizes.</p>
      ) : r.flagged ? (
        <p className="card muted small">Your attempt is being checked by TECHMED before ranking. If all is well it will appear on the leaderboard.</p>
      ) : r.rank ? (
        <div className="ev-res-rank">
          <span className="ev-res-n num">{ordinal(r.rank)}</span>
          <span className="grow">
            <b id="ev-res-h">{r.closed ? 'Final position' : 'Your position so far'} of {r.players}</b>
            <small>{r.prize ? `${r.closed ? 'You won' : 'On course for'} ${naira(Number(r.prize.amount))} ${r.prize.type ?? ''}${r.closed ? '' : ' if you stay in the top ' + r.prizes.length}` : r.prizes.length ? `Top ${r.prizes.length} win prizes` : ''}</small>
          </span>
        </div>
      ) : null}
      {r.message_html && <EventText value={r.message_html} className="ev-res-msg" />}
      {r.phone_masked && <p className="muted small">Prizes are sent to {r.phone_masked}. Winners are announced live{r.links.orientation ? '' : ' by TECHMED'}.</p>}
      <div className="ev-res-actions">
        <button className="btn btn-accent btn-block" onClick={share}>Share my score</button>
        {r.show_leaderboard && <Link className="btn btn-block" to={`/event/${r.slug}/leaderboard`}>See the leaderboard</Link>}
        {r.links.orientation && <a className="btn btn-ghost btn-block" href={r.links.orientation} target="_blank" rel="noopener noreferrer">Join the live winners announcement</a>}
      </div>
    </section>
  );
}
