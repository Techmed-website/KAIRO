import { useEffect, useRef, useState } from 'react';
import { useAuth } from '../../lib/auth';
import { readCache } from '../../lib/cache';
import { toast } from '../../ui/components';
import { IcClipboard, IcShare } from '../../ui/icons';
import { loadHome, loadReport, type Home, type Report } from './api';
import { copyText, op100Caption, shareOp100, type Op100Share } from './share';

/**
 * "Post to the group": one tap shares the result card and caption for an Operation 100 day.
 * The report and streak are fetched as soon as the button shows, so the tap opens the share sheet at once
 * (a phone only allows sharing for a few seconds after the tap).
 */
export function ShareDay({ day, report, compact = false, withCopy = true }:
  { day: string; report?: Report | null; compact?: boolean; withCopy?: boolean }) {
  const { profile } = useAuth();
  const [r, setR] = useState<Report | null>(report ?? null);
  const [home, setHome] = useState<Home | null>(() => readCache<Home>('op100:home')?.value ?? null);
  const [busy, setBusy] = useState(false);
  const live = useRef(true);
  useEffect(() => () => { live.current = false; }, []);
  // Full button: fetch ahead. Compact (one per row in a list): fetch on tap only, to keep lists light.
  useEffect(() => {
    if (report) setR(report);
    else if (!compact) loadReport(day).then((x) => live.current && setR(x)).catch(() => {});
  }, [day, report, compact]);
  useEffect(() => { if (!compact) loadHome().then((h) => live.current && setHome(h)).catch(() => {}); }, [compact]);

  const info = (x: Report): Op100Share | null => {
    if (!x.day.completed) return null;
    return {
      name: (profile?.full_name || '').trim().split(/\s+/).slice(0, 2).join(' '),
      day_no: x.day.day_no, day: x.day.day, score: x.day.score ?? 0, total: x.day.total ?? 100,
      on_time: x.day.on_time, is_mock: x.day.is_mock,
      // the streak only belongs on today's card (an older day would show today's streak)
      streak: home?.today?.day_no === x.day.day_no ? home?.streak ?? null : null,
      subjects: x.subjects.map((s) => ({ subject: s.subject, correct: s.correct, total: s.total })),
    };
  };

  const share = async () => {
    setBusy(true);
    try {
      const x = r ?? await loadReport(day);
      const s = info(x);
      if (!s) { toast('Finish the whole set first, then share it.'); return; }
      const out = await shareOp100(s);
      if (out === 'copied') toast('Result copied and card saved. Paste it in the Operation 100 group.');
    } catch { toast('Could not open sharing. Try “Copy text”.'); }
    finally { setBusy(false); }
  };
  const copy = async () => {
    const x = r ?? await loadReport(day).catch(() => null);
    const s = x && info(x);
    if (!s) { toast('Finish the whole set first, then share it.'); return; }
    toast((await copyText(op100Caption(s))) ? 'Copied. Paste it in the Operation 100 group.' : 'Could not copy on this phone.');
  };

  if (compact) return (
    <button className="btn btn-sm" onClick={share} disabled={busy} aria-label={`Share Day ${r?.day.day_no ?? ''} result`}>
      <IcShare aria-hidden="true" /> Share
    </button>
  );
  return (
    <div className="op-share">
      <button className="btn btn-accent btn-lg btn-block" onClick={share} disabled={busy}>
        <IcShare aria-hidden="true" /> {busy ? 'Preparing…' : 'Post my result to the group'}
      </button>
      {withCopy && <button className="btn btn-ghost btn-block btn-sm" onClick={copy}><IcClipboard aria-hidden="true" /> Copy text only</button>}
    </div>
  );
}
