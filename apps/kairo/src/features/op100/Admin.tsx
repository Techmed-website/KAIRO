import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { cbt, friendlyError } from '../../lib/supabase';
import { toast } from '../../ui/components';
import { IcBack } from '../../ui/icons';
import { REMOVAL_TEXT, shortDate } from './api';
import './op100.css';

type Overview = {
  counter: { day_no: number; started: number; still_in: number; by_tier: Record<string, number> };
  by_status: Record<string, number>; by_price: Record<string, { students: number; naira: number }>;
  today_done: number; today_due: number; pending_excuses: number; flags_7d: number; removed_by_reason: Record<string, number>;
};
type Excuse = { id: number; name: string; phone: string | null; day: string; reason: string; note: string | null; used: number };
type Flag = { user_id: string; name: string; phone: string | null; day: string; day_no: number; avg_sec: number; score: number; total: number; flags_total: number };
type Spot = { day: string; day_no: number; counter: { still_in: number; started: number };
  tiers: Record<string, { top: { name: string; score: number; total: number }[]; streaks: { name: string; days: number }[]; on_time: number }> };

const rpc = async <T,>(fn: string, args: Record<string, unknown> = {}) => {
  const { data, error } = await cbt().rpc(fn, args); if (error) throw error; return data as T;
};

/** Founder desk: the race at a glance, excuses to decide, speed flags, outage day, and the daily spotlight text. */
export default function Admin() {
  const [o, setO] = useState<Overview | null>(null);
  const [ex, setEx] = useState<Excuse[]>([]);
  const [flags, setFlags] = useState<Flag[]>([]);
  const [spot, setSpot] = useState<Spot | null>(null);
  const [err, setErr] = useState('');
  const load = () => {
    rpc<Overview>('op100_admin_overview').then(setO).catch((e) => setErr(friendlyError(e)));
    rpc<Excuse[]>('op100_admin_excuses').then(setEx).catch(() => {});
    rpc<Flag[]>('op100_admin_flags', { p_days: 7 }).then(setFlags).catch(() => {});
    rpc<Spot>('op100_spotlight').then(setSpot).catch(() => {});
  };
  useEffect(load, []);

  const decide = async (id: number, approve: boolean) => {
    try { const r = await rpc('op100_admin_decide_excuse', { p_id: id, p_approve: approve }) as { reinstated?: boolean } | null; toast(!approve ? 'Declined' : r?.reinstated ? 'Approved: the student is back in the race' : 'Approved'); load(); }
    catch (e) { toast(friendlyError(e)); }
  };
  const voidDay = async (f: Flag) => {
    if (!confirm(`Void Day ${f.day_no} for ${f.name}? They must redo it before Sunday night.`)) return;
    try { await rpc('op100_admin_void', { p_user: f.user_id, p_day: f.day }); toast('Day voided'); load(); } catch (e) { toast(friendlyError(e)); }
  };
  const outage = async () => {
    const day = prompt('Excuse EVERY student for which day? (YYYY-MM-DD, for a KAIRO outage)');
    if (!day) return;
    try { const n = await rpc<number>('op100_admin_outage', { p_day: day }); toast(`${n} students excused`); load(); } catch (e) { toast(friendlyError(e)); }
  };
  const spotText = spot ? spotlightText(spot) : '';

  if (err) return <div className="page op"><p className="card">{err}</p></div>;
  return (
    <div className="page op">
      <nav className="crumbs-lite"><Link to="/op100" className="icon-btn" aria-label="Back"><IcBack /></Link></nav>
      <h1>Operation 100 desk</h1>
      {o && (
        <section className="card stack-sm">
          <div className="op-stats num">
            <div><b>{o.counter.still_in}</b><span>still in</span></div>
            <div><b>{o.counter.started}</b><span>started</span></div>
            <div><b>{o.today_done}/{o.today_due}</b><span>done today</span></div>
          </div>
          <p className="small muted num">
            Tiers: {Object.entries(o.counter.by_tier).map(([k, v]) => `${k} ${v}`).join(' · ') || '—'}<br />
            Revenue: {Object.entries(o.by_price).map(([k, v]) => `${k} ${v.students} (₦${(v.naira ?? 0).toLocaleString()})`).join(' · ') || '—'}<br />
            Removed: {Object.entries(o.removed_by_reason).map(([k, v]) => `${REMOVAL_TEXT[k] ?? k} ${v}`).join(' · ') || 'none'}
          </p>
          <button className="btn btn-sm" onClick={outage}>KAIRO outage: excuse everyone for a day</button>
        </section>
      )}

      <section className="card stack-sm">
        <h2>Excuses waiting ({ex.length})</h2>
        {!ex.length && <p className="small muted">Nothing to decide.</p>}
        {ex.map((x) => (
          <div key={x.id} className="op-topic">
            <div className="grow"><b>{x.name}</b><span className="small muted">{shortDate(x.day)} · {x.reason.replace('_', ' ')} · {x.used} of 3 used{x.phone ? ` · ${x.phone}` : ''}</span>{x.note && <span className="small">“{x.note}”</span>}</div>
            <button className="btn btn-sm btn-accent" onClick={() => decide(x.id, true)}>Approve</button>
            <button className="btn btn-sm" onClick={() => decide(x.id, false)}>Decline</button>
          </div>
        ))}
      </section>

      <section className="card stack-sm">
        <h2>Speed flags, last 7 days ({flags.length})</h2>
        <p className="small muted">Flagged when the average is under 10 seconds a question. Look for a pattern before voiding.</p>
        {flags.map((f, i) => (
          <div key={i} className="op-topic">
            <div className="grow"><b>{f.name}</b><span className="small muted num">Day {f.day_no} · {f.avg_sec}s/question · {f.score}/{f.total} · {f.flags_total} flag{f.flags_total === 1 ? '' : 's'} in total</span></div>
            <button className="btn btn-sm" onClick={() => voidDay(f)}>Void</button>
          </div>
        ))}
      </section>

      {spot && (
        <section className="card stack-sm">
          <h2>Daily spotlight (Day {spot.day_no})</h2>
          <pre className="op-spot">{spotText}</pre>
          <button className="btn btn-sm" onClick={() => navigator.clipboard.writeText(spotText).then(() => toast('Copied'))}>Copy for WhatsApp</button>
        </section>
      )}
    </div>
  );
}

const TIER = ['diamond', 'gold', 'silver', 'bronze'] as const;
const EMOJI: Record<string, string> = { diamond: '💎', gold: '🥇', silver: '🥈', bronze: '🥉' };
function spotlightText(s: Spot) {
  const lines = [`🔥 OPERATION 100 · DAY ${s.day_no} SPOTLIGHT`, `${s.counter.still_in} of ${s.counter.started} still in the race.`, ''];
  for (const t of TIER) {
    const x = s.tiers[t]; if (!x || (!x.top.length && !x.streaks.length)) continue;
    lines.push(`${EMOJI[t]} ${t.toUpperCase()} · ${x.on_time} on time`);
    x.top.forEach((r, i) => lines.push(`${i + 1}. ${r.name} ${r.score}/${r.total}`));
    if (x.streaks.length) lines.push(`Longest streaks: ${x.streaks.map((r) => `${r.name} (${r.days})`).join(', ')}`);
    lines.push('');
  }
  lines.push('Showing up every day is the win. Tomorrow’s set opens at midnight. 💪');
  return lines.join('\n');
}
