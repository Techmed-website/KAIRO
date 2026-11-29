import { useCallback, useEffect, useState } from 'react';
import { Link, useNavigate, useParams } from 'react-router-dom';
import { formatDuration } from '../../../lib/score';
import { friendlyError } from '../../../lib/supabase';
import type { EventPrize, SubjectCode } from '../../../lib/types';
import { Spinner, Tabs, toast } from '../../../ui/components';
import { StaffOnly } from '../../admin/StaffOnly';
import { fmt, fromLocalInput, searchQuestions, toLocalInput } from '../../admin/data';
import {
  addQuestions, download, eventAction, eventDetail, eventEntries, eventStats, eventWinners, flagEntry, markPaid, parseImport,
  publishEvent, removeQuestion, saveEvent, saveSections, subjectCode, toCsv, updateQuestion,
  type EventDetail, type EventStats, type Winners,
} from './data';
import '../../admin/admin.css';
import '../event.css';

type Tab = 'settings' | 'questions' | 'results';
const SUBJECTS: SubjectCode[] = ['ENG', 'MTH', 'PHY', 'CHM', 'BIO'];

/** One giveaway mock: settings and promotion, sections and question pool, then live stats, winners and exports. */
export default function EventAdmin() {
  const { id = '' } = useParams();
  const nav = useNavigate();
  const [d, setD] = useState<EventDetail | null>(null);
  const [tab, setTab] = useState<Tab>('settings');
  const [err, setErr] = useState('');
  const reload = useCallback(() => eventDetail(id).then(setD).catch((e) => setErr(friendlyError(e))), [id]);
  useEffect(() => { reload(); }, [reload]);

  const act = async (fn: () => Promise<unknown>, ok: string) => {
    setErr('');
    try { await fn(); toast(ok); await reload(); } catch (e) { setErr(friendlyError(e)); }
  };

  if (!d) return <StaffOnly>{err ? <div className="page"><p className="error">{err}</p></div> : <Spinner />}</StaffOnly>;
  const e = d.event;
  return (
    <StaffOnly>
      <div className="page stack admin">
        <Link to="/editor/events" className="muted small">‹ Giveaway mocks</Link>
        <div>
          <div className="aq-tags"><span className={`badge st-${e.status}`}>{e.status}</span><span className="badge">{e.paper_size} questions per student</span>{e.has_attempts && <span className="badge">students have started</span>}</div>
          <h1 style={{ fontSize: 22 }}>{e.title}</h1>
          <p className="muted small">{fmt(e.opens_at)} → {fmt(e.closes_at)} · <a href={e.event_url} target="_blank" rel="noreferrer">{e.event_url.replace('https://', '')}</a></p>
        </div>
        {d.issues.length > 0 && e.status === 'draft' && <ul className="card ev-issues">{d.issues.map((i) => <li key={i}>{i}</li>)}</ul>}
        <div className="aq-actions">
          {e.status === 'draft' && <button className="btn btn-accent btn-sm" disabled={d.issues.length > 0} title={d.issues.join('; ')}
            onClick={() => act(() => publishEvent(id), 'Published')}>Publish</button>}
          {e.status === 'scheduled' && !e.has_attempts && <button className="btn btn-sm" onClick={() => act(() => eventAction(id, 'unpublish'), 'Back to draft')}>Unpublish</button>}
          {(e.status === 'live' || e.status === 'scheduled') && <button className="btn btn-sm" onClick={() => confirm('Close this mock now?') && act(() => eventAction(id, 'close'), 'Closed')}>Close now</button>}
          {e.status === 'closed' && <button className="btn btn-sm" onClick={() => {
            const v = prompt('New closing time (YYYY-MM-DD HH:MM, your time)'); if (v) act(() => eventAction(id, 'reopen', new Date(v.replace(' ', 'T')).toISOString()), 'Reopened');
          }}>Reopen</button>}
          <button className="btn btn-sm" onClick={async () => { try { const r = await eventAction(id, 'duplicate') as EventDetail; nav(`/editor/events/${r.event.id}`); } catch (x) { setErr(friendlyError(x)); } }}>Duplicate</button>
          {e.caption && <button className="btn btn-sm" onClick={() => navigator.clipboard?.writeText(e.caption!).then(() => toast('WhatsApp caption copied'))}>Copy caption</button>}
          <a className="btn btn-sm" href={e.event_url} target="_blank" rel="noreferrer">Open page</a>
        </div>
        {err && <p className="card error">{err}</p>}
        <Tabs value={tab} onChange={setTab} label="Section" items={[{ value: 'settings', label: 'Settings' }, { value: 'questions', label: `Questions (${d.questions.length})` }, { value: 'results', label: 'Results' }]} />
        {tab === 'settings' && <Settings d={d} onSaved={setD} onError={setErr} />}
        {tab === 'questions' && <Questions d={d} reload={reload} onError={setErr} />}
        {tab === 'results' && <Results id={id} slug={e.slug} onError={setErr} />}
      </div>
    </StaffOnly>
  );
}

// ── Settings ─────────────────────────────────────────────────────────────────────────────────
function Settings({ d, onSaved, onError }: { d: EventDetail; onSaved: (d: EventDetail) => void; onError: (m: string) => void }) {
  const e = d.event, c = e.event_config ?? {};
  const rm = c.result_messages ?? {};
  const [f, setF] = useState(() => ({
    title: e.title, slug: e.slug, description: e.description ?? '', instructions_html: c.instructions_html ?? '',
    opens: toLocalInput(e.opens_at), closes: toLocalInput(e.closes_at), minutes: String(Math.round((e.time_limit_sec ?? 1800) / 60)),
    attempts: String(e.attempts_allowed ?? ''), guests: e.guests_allowed, answers: e.answers_visibility === 'after_submit',
    board: c.show_leaderboard !== false, tabs: c.log_tab_switch !== false,
    prizes: (c.prize_config ?? []).map((p) => ({ ...p })) as EventPrize[],
    pass: rm.pass?.html ?? '', passMin: String(rm.pass?.min_pct ?? 70), neutral: rm.neutral?.html ?? '', neutralMin: String(rm.neutral?.min_pct ?? 40), fail: rm.fail?.html ?? '',
    promo: (c.promo_lines ?? []).join('\n'), orientation: c.links?.orientation ?? '', share_text: c.share_text ?? '', cover: c.cover_image_url ?? '',
  }));
  const [busy, setBusy] = useState(false);
  const set = <K extends keyof typeof f>(k: K, v: (typeof f)[K]) => setF((x) => ({ ...x, [k]: v }));
  const locked = e.has_attempts;

  const save = async () => {
    setBusy(true); onError('');
    try {
      const p: Record<string, unknown> = {
        id: e.id, title: f.title, slug: f.slug, description: f.description, instructions_html: f.instructions_html,
        opens_at: fromLocalInput(f.opens), closes_at: fromLocalInput(f.closes), guests_allowed: f.guests, show_answers_after: f.answers,
        show_leaderboard: f.board, log_tab_switch: f.tabs,
        prize_config: f.prizes.filter((p) => p.amount > 0).map((p, i) => ({ place: i + 1, amount: Number(p.amount), currency: 'NGN', type: p.type || 'airtime' })),
        result_messages: { pass: { min_pct: Number(f.passMin), html: f.pass }, neutral: { min_pct: Number(f.neutralMin), html: f.neutral }, fail: { html: f.fail } },
        promo_lines: f.promo.split('\n').map((l) => l.trim()).filter(Boolean),
        links: { ...(c.links ?? {}), orientation: f.orientation.trim() }, share_text: f.share_text, cover_image_url: f.cover.trim(),
      };
      if (!locked) { p.time_limit_sec = Number(f.minutes) * 60; p.attempts_allowed = f.attempts ? Number(f.attempts) : 0; }
      onSaved(await saveEvent(p)); toast('Saved');
    } catch (x) { onError(friendlyError(x)); }
    setBusy(false);
  };

  return (
    <div className="stack">
      <section className="card stack">
        <h2>Basics</h2>
        <div className="field"><label>Title</label><input className="input" value={f.title} onChange={(x) => set('title', x.target.value)} /></div>
        <div className="field"><label>Web address</label><input className="input" value={f.slug} onChange={(x) => set('slug', x.target.value)} /><small className="muted">kairo.techmedng.com/event/{f.slug}</small></div>
        <div className="row" style={{ gap: 8, flexWrap: 'wrap' }}>
          <div className="field grow"><label>Opens</label><input type="datetime-local" className="input" value={f.opens} onChange={(x) => set('opens', x.target.value)} /></div>
          <div className="field grow"><label>Closes (automatic)</label><input type="datetime-local" className="input" value={f.closes} onChange={(x) => set('closes', x.target.value)} /></div>
        </div>
        <div className="row" style={{ gap: 8 }}>
          <div className="field"><label>Minutes</label><input className="input mini" inputMode="numeric" disabled={locked} value={f.minutes} onChange={(x) => set('minutes', x.target.value)} /></div>
          <div className="field"><label>Attempts</label><input className="input mini" inputMode="numeric" disabled={locked} value={f.attempts} onChange={(x) => set('attempts', x.target.value)} placeholder="∞" /></div>
        </div>
        {locked && <p className="muted small">Students have started: time limit, attempts, sections and questions are locked. Duplicate to change them.</p>}
        <label className="toggle"><input type="checkbox" checked={f.guests} onChange={(x) => set('guests', x.target.checked)} />No sign-in needed (guests can play)</label>
        <label className="toggle"><input type="checkbox" checked={f.answers} onChange={(x) => set('answers', x.target.checked)} />Show answers and explanations right after submitting</label>
        <label className="toggle"><input type="checkbox" checked={f.board} onChange={(x) => set('board', x.target.checked)} />Public leaderboard</label>
        <label className="toggle"><input type="checkbox" checked={f.tabs} onChange={(x) => set('tabs', x.target.checked)} />Log leaving the page</label>
      </section>

      <section className="card stack">
        <h2>Prizes</h2>
        {f.prizes.map((p, i) => (
          <div key={i} className="row" style={{ gap: 8, alignItems: 'center' }}>
            <b style={{ width: 36 }}>#{i + 1}</b>
            <input className="input mini" style={{ width: 110 }} inputMode="numeric" value={p.amount || ''} placeholder="₦" onChange={(x) => set('prizes', f.prizes.map((q, j) => j === i ? { ...q, amount: Number(x.target.value.replace(/\D/g, '')) } : q))} />
            <input className="input grow" value={p.type ?? 'airtime'} onChange={(x) => set('prizes', f.prizes.map((q, j) => j === i ? { ...q, type: x.target.value } : q))} />
            <button className="btn btn-ghost btn-sm" aria-label={`Remove prize ${i + 1}`} onClick={() => set('prizes', f.prizes.filter((_, j) => j !== i))}>✕</button>
          </div>
        ))}
        <button className="btn btn-sm" onClick={() => set('prizes', [...f.prizes, { place: f.prizes.length + 1, amount: 0, type: 'airtime' }])}>+ Add a place</button>
      </section>

      <section className="card stack">
        <h2>Promotion</h2>
        <div className="field"><label>Description (before starting: prizes, times, offer, call to share)</label><textarea className="input" rows={6} value={f.description} onChange={(x) => set('description', x.target.value)} /></div>
        <div className="field"><label>Instructions (at start)</label><textarea className="input" rows={3} value={f.instructions_html} onChange={(x) => set('instructions_html', x.target.value)} /></div>
        <div className="field"><label>Promo lines: one per line, rotated under every explanation (edit once, all update)</label><textarea className="input" rows={6} value={f.promo} onChange={(x) => set('promo', x.target.value)} /></div>
        <div className="field"><label>Live announcement link (Telegram/WhatsApp)</label><input className="input" value={f.orientation} onChange={(x) => set('orientation', x.target.value)} placeholder="https://t.me/…" /></div>
        <div className="field"><label>Share text (added to “Share my score”)</label><input className="input" value={f.share_text} onChange={(x) => set('share_text', x.target.value)} /></div>
        <div className="field"><label>Cover image URL (optional)</label><input className="input" value={f.cover} onChange={(x) => set('cover', x.target.value)} /></div>
      </section>

      <section className="card stack">
        <h2>Result messages</h2>
        <div className="field"><label>Pass (from <input className="input mini" value={f.passMin} onChange={(x) => set('passMin', x.target.value)} />%)</label><textarea className="input" rows={3} value={f.pass} onChange={(x) => set('pass', x.target.value)} /></div>
        <div className="field"><label>Neutral (from <input className="input mini" value={f.neutralMin} onChange={(x) => set('neutralMin', x.target.value)} />%)</label><textarea className="input" rows={3} value={f.neutral} onChange={(x) => set('neutral', x.target.value)} /></div>
        <div className="field"><label>Below that</label><textarea className="input" rows={3} value={f.fail} onChange={(x) => set('fail', x.target.value)} /></div>
      </section>
      <div className="aq-save"><button className="btn btn-accent btn-block" disabled={busy} onClick={save}>{busy ? 'Saving…' : 'Save settings'}</button></div>
    </div>
  );
}

// ── Questions ────────────────────────────────────────────────────────────────────────────────
function Questions({ d, reload, onError }: { d: EventDetail; reload: () => Promise<unknown>; onError: (m: string) => void }) {
  const locked = d.event.has_attempts;
  const [secs, setSecs] = useState(() => d.sections.map((s) => ({ name: s.name, draw_count: String(s.draw_count), subject: s.subject ?? '' })));
  const [target, setTarget] = useState(d.sections[0]?.name ?? '');
  const [text, setText] = useState('');
  const [busy, setBusy] = useState('');
  const [bankN, setBankN] = useState('10');
  const [open, setOpen] = useState<string | null>(null);
  useEffect(() => { setSecs(d.sections.map((s) => ({ name: s.name, draw_count: String(s.draw_count), subject: s.subject ?? '' }))); if (!target && d.sections[0]) setTarget(d.sections[0].name); }, [d.sections]); // eslint-disable-line react-hooks/exhaustive-deps

  const run = async (key: string, fn: () => Promise<string | void>) => {
    setBusy(key); onError('');
    try { const m = await fn(); if (m) toast(m); await reload(); } catch (x) { onError(friendlyError(x)); }
    setBusy('');
  };
  const saveSecs = () => run('secs', async () => {
    const removed = d.sections.filter((s) => !secs.some((x) => x.name.trim() === s.name)).map((s) => ({ name: s.name, delete: true }));
    await saveSections(d.event.id, [...secs.filter((s) => s.name.trim()).map((s, i) => ({ name: s.name.trim(), draw_count: Number(s.draw_count), subject: s.subject || null, sort_order: i + 1 })), ...removed]);
    return 'Sections saved';
  });
  const doImport = () => run('import', async () => {
    const items = parseImport(text);
    if (!items.length) throw new Error('Nothing to import. Paste CSV (with a header row) or JSON.');
    const groups = new Map<string, unknown[]>();
    for (const it of items) {
      const sec = it.section?.trim() || target;
      if (!sec) throw new Error('Choose a section, or add a "section" column.');
      const q = it.question_id ? { question_id: it.question_id }
        : { stem: it.stem, options: it.options, correct: it.correct, explanation: it.explanation, subject: subjectCode(it.subject), promo: it.promo };
      groups.set(sec, [...(groups.get(sec) ?? []), q]);
    }
    let added = 0, skipped = 0;
    for (const [sec, list] of groups) for (let i = 0; i < list.length; i += 100) {
      const r = await addQuestions(d.event.id, sec, list.slice(i, i + 100)); added += r.added; skipped += r.skipped;
    }
    setText('');
    return `${added} added${skipped ? `, ${skipped} skipped (already in this mock)` : ''}`;
  });
  const fromBank = () => run('bank', async () => {
    const sec = d.sections.find((s) => s.name === target);
    if (!sec?.subject) throw new Error('Give the section a subject first.');
    const found = await searchQuestions({ subject: sec.subject, random: true, explained_only: true, limit: Number(bankN) || 10 });
    if (!found.length) throw new Error('No matching bank questions.');
    const r = await addQuestions(d.event.id, sec.name, found.map((q) => ({ question_id: q.id })));
    return `${r.added} bank questions added to ${sec.name}`;
  });
  const onFile = (file?: File) => file && file.text().then(setText);

  return (
    <div className="stack">
      <section className="card stack">
        <h2>Sections and random draw</h2>
        <p className="muted small">Each student gets “draw” random questions from each section's pool, so neighbours see different questions.</p>
        {secs.map((s, i) => {
          const pool = d.sections.find((x) => x.name === s.name)?.pool ?? 0;
          return (
            <div key={i} className="row" style={{ gap: 6, alignItems: 'center', flexWrap: 'wrap' }}>
              <input className="input grow" disabled={locked} value={s.name} placeholder="Use of English" onChange={(x) => setSecs(secs.map((y, j) => j === i ? { ...y, name: x.target.value } : y))} />
              <select className="input mini" style={{ width: 84 }} disabled={locked} value={s.subject} onChange={(x) => setSecs(secs.map((y, j) => j === i ? { ...y, subject: x.target.value } : y))}>
                <option value="">—</option>{SUBJECTS.map((c) => <option key={c}>{c}</option>)}
              </select>
              <label className="small">draw <input className="input mini" inputMode="numeric" disabled={locked} value={s.draw_count} onChange={(x) => setSecs(secs.map((y, j) => j === i ? { ...y, draw_count: x.target.value } : y))} /></label>
              <span className={`badge ${pool >= Number(s.draw_count) ? 'badge-ok' : 'badge-bad'}`}>pool {pool}</span>
              {!locked && <button className="btn btn-ghost btn-sm" aria-label="Remove section" onClick={() => setSecs(secs.filter((_, j) => j !== i))}>✕</button>}
            </div>
          );
        })}
        {!locked && <div className="aq-actions">
          <button className="btn btn-sm" onClick={() => setSecs([...secs, { name: '', draw_count: '10', subject: '' }])}>+ Section</button>
          <button className="btn btn-accent btn-sm" disabled={busy === 'secs'} onClick={saveSecs}>Save sections</button>
        </div>}
      </section>

      {!locked && d.sections.length > 0 && (
        <section className="card stack">
          <h2>Add questions</h2>
          <div className="field"><label>Into section (unless your file has a “section” column)</label>
            <select className="input" value={target} onChange={(x) => setTarget(x.target.value)}>{d.sections.map((s) => <option key={s.id}>{s.name}</option>)}</select></div>
          <div className="field">
            <label>Paste CSV or JSON</label>
            <textarea className="input" rows={6} value={text} onChange={(x) => setText(x.target.value)}
              placeholder={'section,subject,question,option_a,option_b,option_c,option_d,correct_answer,explanation,promo\nUse of English,ENG,"Neither the students nor the tutor ___ absent.",were,was,are,have been,B,"With neither…nor, the verb agrees with the nearer subject.",'} />
            <input type="file" accept=".csv,.json,text/csv,application/json" onChange={(x) => onFile(x.target.files?.[0])} />
          </div>
          <button className="btn btn-accent" disabled={busy === 'import' || !text.trim()} onClick={doImport}>{busy === 'import' ? 'Importing…' : 'Import questions'}</button>
          <div className="row" style={{ gap: 8, alignItems: 'center', flexWrap: 'wrap' }}>
            <span className="small">or add</span><input className="input mini" value={bankN} onChange={(x) => setBankN(x.target.value)} />
            <span className="small">random explained questions from the KAIRO bank</span>
            <button className="btn btn-sm" disabled={busy === 'bank'} onClick={fromBank}>Add from bank</button>
          </div>
        </section>
      )}

      <section className="stack">
        {d.questions.length === 0 ? <p className="card muted">No questions yet.</p> : d.questions.map((q) => (
          <article key={q.id} className="card ev-q">
            <button className="ev-q-h" onClick={() => setOpen(open === q.id ? null : q.id)} aria-expanded={open === q.id}>
              <span className="badge">{q.section ?? 'no section'}</span>{!q.explanation && <span className="badge badge-bad">no explanation</span>}
              <span className="grow">{q.stem}</span>
            </button>
            {open === q.id && <QuestionEdit q={q} eventId={d.event.id} locked={locked} onDone={reload} onError={onError} />}
          </article>
        ))}
      </section>
    </div>
  );
}

function QuestionEdit({ q, eventId, locked, onDone, onError }: { q: EventDetail['questions'][number]; eventId: string; locked: boolean; onDone: () => Promise<unknown>; onError: (m: string) => void }) {
  const [exp, setExp] = useState(q.explanation ?? '');
  const [promo, setPromo] = useState(q.promo ?? '');
  const own = q.source === 'techmed_event';
  const save = async () => {
    try { await updateQuestion(eventId, q.id, own ? { explanation: exp, promo } : { promo }); toast('Saved'); await onDone(); }
    catch (x) { onError(friendlyError(x)); }
  };
  return (
    <div className="stack small">
      <ol className="ev-q-opts">{q.options.map((o) => <li key={o.key} className={o.key === q.correct ? 'ok' : ''}><b>{o.key}.</b> {o.html.replace(/<[^>]+>/g, '')}</li>)}</ol>
      {own ? <div className="field"><label>Explanation</label><textarea className="input" rows={4} value={exp} onChange={(x) => setExp(x.target.value)} /></div>
        : <p className="muted">Bank question ({q.year ?? 'TECHMED'}): edit its explanation in the Question desk.</p>}
      <div className="field"><label>Fixed promo line (blank = rotate)</label><input className="input" value={promo} onChange={(x) => setPromo(x.target.value)} placeholder={q.promo_shown ?? ''} /></div>
      <div className="aq-actions">
        <button className="btn btn-accent btn-sm" onClick={save}>Save</button>
        {!locked && <button className="btn btn-ghost btn-sm" onClick={async () => { if (!confirm('Remove this question from the mock?')) return; try { await removeQuestion(eventId, q.id); await onDone(); } catch (x) { onError(friendlyError(x)); } }}>Remove</button>}
      </div>
    </div>
  );
}

// ── Results ──────────────────────────────────────────────────────────────────────────────────
function Results({ id, slug, onError }: { id: string; slug: string; onError: (m: string) => void }) {
  const [s, setS] = useState<EventStats | null>(null);
  const [w, setW] = useState<Winners | null>(null);
  const [full, setFull] = useState(false);
  const load = useCallback(() => Promise.all([eventStats(id).then(setS), eventWinners(id).then(setW)]).catch((e) => onError(friendlyError(e))), [id, onError]);
  useEffect(() => { load(); const t = setInterval(load, 30_000); return () => clearInterval(t); }, [load]);

  const exportCsv = async () => {
    try {
      const rows = await eventEntries(id);
      const sections = [...new Set(rows.flatMap((r) => Object.keys(r.sections ?? {})))];
      const flat = rows.map((r) => ({ ...r, ...Object.fromEntries(sections.map((k) => [k, r.sections?.[k] ?? ''])) }));
      download(`${slug}-entries.csv`, toCsv(flat, ['rank', 'name', 'phone', 'email', 'guest', 'status', 'score', 'total', 'pct', 'duration_sec', ...sections,
        'tab_switches', 'flagged', 'flag_reason', 'paid_at', 'started_at', 'submitted_at', 'phone_raw']));
    } catch (e) { onError(friendlyError(e)); }
  };
  const act = async (fn: () => Promise<unknown>) => { try { await fn(); await load(); } catch (e) { onError(friendlyError(e)); } };

  if (!s || !w) return <div className="skeleton" style={{ height: 200 }} />;
  return (
    <div className="stack">
      <section className="ev-stats">
        <div><b className="num">{s.entries}</b><small>entries</small></div>
        <div><b className="num">{s.finished}</b><small>finished</small></div>
        <div><b className="num">{s.in_progress}</b><small>taking it now</small></div>
        <div><b className="num">{s.avg_pct ?? '–'}%</b><small>average</small></div>
        <div><b className="num">{s.completion_rate ?? '–'}%</b><small>completion</small></div>
        <div><b className="num">{s.guests}</b><small>no account</small></div>
      </section>
      {s.sections.length > 0 && <p className="small muted">By section: {s.sections.map((x) => `${x.name} ${x.accuracy ?? '–'}%`).join(' · ')}</p>}
      <div className="aq-actions">
        <button className="btn btn-sm" onClick={exportCsv}>Export all entries (CSV)</button>
        <button className="btn btn-sm" onClick={() => setFull(!full)}>{full ? 'Hide' : 'Show'} full numbers</button>
        <Link className="btn btn-sm" to={`/event/${slug}/leaderboard`}>Public leaderboard</Link>
      </div>
      <section className="card stack">
        <h2>{w.closed ? 'Winners' : 'Current top'} ({w.top})</h2>
        {w.winners.length === 0 ? <p className="muted">No finished attempts yet.</p> : w.winners.map((r) => (
          <div key={r.attempt_id} className="aq-res">
            <span className="rk">{r.rank}</span>
            <span className="grow"><b>{r.name}</b>{r.guest && <span className="badge">guest</span>}{r.tab_switches > 0 && <span className="badge">left page ×{r.tab_switches}</span>}
              <small className="block num">{full ? r.phone : r.phone_masked} · {r.score}/{r.total} · {r.duration_sec != null ? formatDuration(r.duration_sec) : '–'}{r.prize ? ` · ₦${r.prize.amount.toLocaleString('en-NG')}` : ''}</small></span>
            <button className={`btn btn-sm ${r.paid_at ? '' : 'btn-accent'}`} onClick={() => act(() => markPaid(r.attempt_id, !r.paid_at))}>{r.paid_at ? 'Paid ✓' : 'Mark paid'}</button>
            <button className="btn btn-ghost btn-sm" aria-label="Flag" onClick={() => { const why = prompt('Why take this entry off the ranking?'); if (why) act(() => flagEntry(r.attempt_id, true, why)); }}>⚑</button>
          </div>
        ))}
      </section>
      {w.flagged.length > 0 && (
        <section className="card stack">
          <h2>Flagged (not ranked)</h2>
          {w.flagged.map((r) => (
            <div key={r.attempt_id} className="aq-res rej">
              <span className="grow"><b>{r.name}</b><small className="block">{full ? r.phone : r.phone.slice(0, 4) + '****' + r.phone.slice(-3)} · {r.score ?? '–'}/{r.total ?? '–'} · {r.reason}</small></span>
              <button className="btn btn-sm" onClick={() => act(() => flagEntry(r.attempt_id, false))}>Clear flag</button>
            </div>
          ))}
        </section>
      )}
    </div>
  );
}
