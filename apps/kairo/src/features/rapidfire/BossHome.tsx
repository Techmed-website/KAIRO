import { useEffect, useMemo, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { useAuth } from '../../lib/auth';
import { friendlyError } from '../../lib/supabase';
import type { SubjectCode } from '../../lib/types';
import { Spinner, toast } from '../../ui/components';
import { IcBack, IcSwords, IcTrophy } from '../../ui/icons';
import { SUBJECT_ICONS } from '../../ui/subjectIcons';
import { useCatalog, useTopicStats } from '../practice/common';
import { loadHome, newBoss, type RfHome } from './api';
import './rapidfire.css';

const ORDER: SubjectCode[] = ['ENG', 'MTH', 'PHY', 'CHM', 'BIO'];
const NAMES: Record<SubjectCode, string> = { ENG: 'English', MTH: 'Maths', PHY: 'Physics', CHM: 'Chemistry', BIO: 'Biology' };
/** A topic needs enough questions for a proper fight (the server checks too). */
const MIN_QUESTIONS = 20;

interface Topic { id: number; name: string; code: SubjectCode; count: number; acc: number | null; attempted: number; beaten: boolean }

/**
 * /play/boss: your weakest topics are bosses. Each right answer is a hit; knock the boss's HP to zero before your
 * 3 lives run out. KAIRO suggests the bosses from your own topic accuracy; you can pick any topic.
 */
export default function BossHome() {
  const nav = useNavigate();
  const { subjectCodes } = useAuth();
  const { cat } = useCatalog();
  const stats = useTopicStats();
  const [home, setHome] = useState<RfHome | null>(null);
  const [err, setErr] = useState('');
  const [subject, setSubject] = useState<SubjectCode>(subjectCodes[0] ?? 'ENG');
  const [busy, setBusy] = useState<number | null>(null);

  useEffect(() => { loadHome().then(setHome).catch((e) => setErr(friendlyError(e))); }, []);

  const topics = useMemo<Topic[]>(() => {
    if (!cat) return [];
    const beaten = new Set((home?.bosses ?? []).filter((b) => b.beaten).map((b) => b.topic_id));
    return cat.flatMap((s) => (s.topics ?? []).filter((t) => t.count >= MIN_QUESTIONS).map((t) => {
      const st = stats?.get(t.id);
      return { id: t.id, name: t.name, code: s.code, count: t.count, attempted: st?.attempted ?? 0,
        acc: st && st.attempted >= 5 ? Math.round((100 * st.correct) / st.attempted) : null, beaten: beaten.has(t.id) };
    }));
  }, [cat, stats, home]);

  // Suggested bosses: your three weakest topics (5+ answers, under 70%), in your own subjects first.
  const suggested = useMemo(() => topics.filter((t) => t.acc != null && t.acc < 70)
    .sort((a, b) => Number(subjectCodes.includes(b.code)) - Number(subjectCodes.includes(a.code)) || a.acc! - b.acc! || b.attempted - a.attempted)
    .slice(0, 3), [topics, subjectCodes]);

  const fight = async (t: Topic) => {
    setBusy(t.id);
    try { nav(`/rf/${await newBoss(t.id)}`); }
    catch (e) { toast(friendlyError(e)); setBusy(null); }
  };

  if (err) return <div className="page"><p className="card error">{err}</p></div>;
  if (!home || !cat) return <Spinner label="Loading Boss Battle" />;
  const r = home.rules;
  const list = topics.filter((t) => t.code === subject).sort((a, b) => a.name.localeCompare(b.name));

  return (
    <div className="page stack rf boss">
      <div className="row"><Link to="/practice" className="icon-btn" aria-label="Back to Practice"><IcBack /></Link><p className="eyebrow grow">Game mode</p></div>

      <section className="rf-hero boss-hero">
        <span className="rf-hero-ic" aria-hidden="true"><IcSwords /></span>
        <h1>Boss Battle</h1>
        <p>Your weakest topics are the bosses. Every right answer is a hit. Take its {r.boss_hp} HP before your {r.lives} lives run out.</p>
        <div className="rf-stats num">
          <div><b>{home.bosses_beaten}</b><span>Bosses beaten</span></div>
          <div><b>{home.bosses.reduce((n, b) => n + b.fights, 0)}</b><span>Fights</span></div>
          <div><b>{r.boss_hp}</b><span>Boss HP</span></div>
        </div>
      </section>

      {home.unfinished && (
        <Link to={`/rf/${home.unfinished}`} className="btn btn-block">You have a run going. Continue it (the clock kept running)</Link>
      )}

      <section className="stack-sm" aria-labelledby="boss-sug">
        <h2 id="boss-sug" className="rf-h2">Your bosses</h2>
        {suggested.length === 0 ? (
          <p className="card small muted">Practise a few topics first and KAIRO will find your weakest ones here. Or pick any topic below.</p>
        ) : suggested.map((t) => (
          <button key={t.id} type="button" className={`boss-card s-${t.code}`} disabled={busy != null} onClick={() => fight(t)}>
            <span className="boss-face" aria-hidden="true">👾</span>
            <span className="grow">
              <b>{t.name}</b>
              <span className="small muted">{NAMES[t.code]} · you get <b className="num">{t.acc}%</b> right here{t.beaten ? ' · beaten before' : ''}</span>
            </span>
            <span className="boss-go">{busy === t.id ? '…' : 'Fight'}</span>
          </button>
        ))}
      </section>

      <section className="card stack-sm">
        <h2 className="rf-h2">How it works</h2>
        <ul className="rf-rules">
          <li><b>The boss has {r.boss_hp} HP.</b> Every right answer takes 1. All questions come from that one topic.</li>
          <li><b>{r.lives} lives.</b> A wrong answer or running out of time costs one.</li>
          <li><b>{r.start_clock_sec} seconds</b> a question, {r.free_skips} free skips. Fast right answers score more points.</li>
          <li><b>Lose?</b> Every mistake is explained, and one tap revises the topic with Flashcards. Then come back for the rematch.</li>
        </ul>
      </section>

      <section className="stack-sm" aria-labelledby="boss-any">
        <h2 id="boss-any" className="rf-h2">Pick any topic</h2>
        <div className="chip-scroll" aria-label="Subject">
          {ORDER.map((c) => {
            const I = SUBJECT_ICONS[c];
            return <button key={c} type="button" aria-pressed={subject === c} className="chip" onClick={() => setSubject(c)}><I aria-hidden="true" width={16} height={16} /> {NAMES[c]}</button>;
          })}
        </div>
        <ul className="boss-list">
          {list.map((t) => (
            <li key={t.id}>
              <button type="button" disabled={busy != null} onClick={() => fight(t)}>
                <span className="grow">{t.beaten && <IcTrophy aria-label="Beaten" className="boss-won" />} {t.name}</span>
                {t.acc != null && <span className={`badge num ${t.acc < 50 ? 'low' : ''}`}>{t.acc}%</span>}
                <span className="small muted">{busy === t.id ? 'Loading…' : 'Fight'}</span>
              </button>
            </li>
          ))}
          {list.length === 0 && <li className="muted small">No topic in this subject has enough questions for a boss yet.</li>}
        </ul>
      </section>
      <p className="muted small rf-center">Needs internet while you play. Boss fights count for your streak and XP like any practice.</p>
    </div>
  );
}
