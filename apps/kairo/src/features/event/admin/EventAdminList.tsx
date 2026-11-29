import { useEffect, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { friendlyError } from '../../../lib/supabase';
import { StaffOnly } from '../../admin/StaffOnly';
import { fmt, fromLocalInput } from '../../admin/data';
import { eventList, saveEvent, type EventRow } from './data';
import '../../admin/admin.css';
import '../event.css';

/** Editors: giveaway mocks. Create one in a few minutes: title and times here, then sections, questions, prizes, publish. */
export default function EventAdminList() {
  const nav = useNavigate();
  const [rows, setRows] = useState<EventRow[] | null>(null);
  const [err, setErr] = useState('');
  const [title, setTitle] = useState('');
  const [opens, setOpens] = useState('');
  const [closes, setCloses] = useState('');
  const [busy, setBusy] = useState(false);

  useEffect(() => { eventList().then(setRows).catch((e) => setErr(friendlyError(e))); }, []);

  const create = async () => {
    setBusy(true); setErr('');
    try {
      const d = await saveEvent({
        title: title.trim(), opens_at: fromLocalInput(opens), closes_at: fromLocalInput(closes), time_limit_sec: 1800, attempts_allowed: 1,
        require_phone: true, guests_allowed: true,
        promo_lines: [
          '🆓 Practise questions like this free every day on KAIRO: kairo.techmedng.com',
          '🎓 TechMed UTME classes: WhatsApp "DISCOUNT" to 07044255045.',
        ],
      });
      nav(`/editor/events/${d.event.id}`);
    } catch (e) { setErr(friendlyError(e)); setBusy(false); }
  };

  return (
    <StaffOnly>
      <div className="page stack admin">
        <div className="row-between">
          <div><p className="eyebrow">TECHMED editors</p><h1>Giveaway mocks</h1></div>
          <Link className="btn btn-ghost btn-sm" to="/editor/quizzes">Quizzes</Link>
        </div>
        <section className="card stack">
          <h2>New giveaway mock</h2>
          <div className="field"><label htmlFor="t">Title</label>
            <input id="t" className="input" value={title} onChange={(e) => setTitle(e.target.value)} placeholder="🎁 TECHMED GIVEAWAY MOCK | UTME 2027 | English • Chemistry • Physics" /></div>
          <div className="row" style={{ gap: 8, flexWrap: 'wrap' }}>
            <div className="field grow"><label htmlFor="o">Opens (your time)</label><input id="o" type="datetime-local" className="input" value={opens} onChange={(e) => setOpens(e.target.value)} /></div>
            <div className="field grow"><label htmlFor="c">Closes</label><input id="c" type="datetime-local" className="input" value={closes} onChange={(e) => setCloses(e.target.value)} /></div>
          </div>
          <p className="muted small">Defaults: 30 minutes, 1 attempt, WhatsApp number required, no sign-in needed. You can change everything on the next screen.</p>
          {err && <p className="error">{err}</p>}
          <button className="btn btn-accent" disabled={busy || title.trim().length < 3 || !closes} onClick={create}>{busy ? 'Creating…' : 'Create and continue'}</button>
        </section>
        {!rows ? <div className="skeleton" style={{ height: 160 }} /> : rows.length === 0 ? <p className="card muted">No giveaway mocks yet.</p> : rows.map((r) => (
          <Link key={r.id} to={`/editor/events/${r.id}`} className="card card-link aq-row">
            <div className="grow">
              <div className="aq-tags"><span className={`badge st-${r.status}`}>{r.status}</span><span className="badge">{r.paper_size} of {r.pool} questions</span></div>
              <b>{r.title}</b>
              <span className="muted small block">{r.entries} entries · {r.finished} finished · {fmt(r.opens_at)} → {fmt(r.closes_at)}</span>
            </div>
            <span aria-hidden="true">›</span>
          </Link>
        ))}
      </div>
    </StaffOnly>
  );
}
