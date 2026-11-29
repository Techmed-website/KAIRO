import { useEffect, useState } from 'react';
import { cbt } from '../../lib/supabase';
import type { EventConfig, EventPrize } from '../../lib/types';

/** The public card of a giveaway mock (cbt.public_quiz(slug) for an event). No answers, nothing personal. */
export interface EventCard {
  id: string; slug: string; title: string; description: string | null; type: string; status: string;
  question_count: number; time_limit_sec: number | null; opens_at: string | null; closes_at: string | null;
  guests_allowed: boolean; prize_text: string | null; max_winners: number | null; players: number;
  is_event?: boolean; require_phone?: boolean; attempts_allowed?: number | null; event?: EventConfig;
  sections?: { name: string; draw_count: number; subject_code: string | null }[]; entries?: number; event_url?: string;
}

export interface EventResultData {
  assessment_id: string; slug: string; title: string; status: string; reject_reason: string | null;
  score: number; total: number; pct: number; duration_sec: number | null;
  rank: number | null; players: number; band: 'pass' | 'neutral' | 'fail'; message_html: string | null;
  prize: EventPrize | null; prizes: EventPrize[]; closes_at: string | null; closed: boolean; flagged: boolean;
  display_name: string | null; phone_masked: string | null; links: Record<string, string>; share_text: string | null;
  show_leaderboard: boolean; event_url: string;
}

export interface BoardRow { rank: number; name: string; phone: string; score: number; total: number; duration_sec: number | null; is_me: boolean | null }
export interface EventBoardData { title: string; slug: string; status: string; opens_at: string | null; closes_at: string | null; prizes: EventPrize[]; players: number; rows: BoardRow[] }

export async function loadEvent(slug: string): Promise<EventCard | null> {
  const { data, error } = await cbt().rpc('public_quiz', { p_slug: slug });
  if (error) throw error;
  return (data as EventCard | null) ?? null;
}
export async function loadEventResult(attemptId: string): Promise<EventResultData> {
  const { data, error } = await cbt().rpc('event_result', { p_attempt: attemptId });
  if (error) throw error;
  return data as EventResultData;
}
export async function loadEventBoard(slug: string, limit = 50): Promise<EventBoardData | null> {
  const { data, error } = await cbt().rpc('event_leaderboard', { p_slug: slug, p_limit: limit });
  if (error) throw error;
  return (data as EventBoardData | null) ?? null;
}
/** Leaving the tab during an event is allowed but logged (fire and forget). */
export function logTabSwitch(attemptId: string) {
  cbt().rpc('event_tab_switch', { p_attempt: attemptId }).then(() => {}, () => {});
}

/** Same rules as cbt.norm_ng_phone: "+234 803…", "234803…", "803…" and "0803…" → "0803…"; null if not a Nigerian mobile. */
export function normPhone(raw: string): string | null {
  let d = raw.replace(/\D/g, '');
  if (/^234\d{10}$/.test(d)) d = '0' + d.slice(3);
  else if (/^[789][01]\d{8}$/.test(d)) d = '0' + d;
  return /^0[789][01]\d{8}$/.test(d) ? d : null;
}

export const naira = (n: number) => `₦${Math.round(n).toLocaleString('en-NG')}`;
export function ordinal(n: number) {
  const s = ['th', 'st', 'nd', 'rd'], v = n % 100;
  return n + (s[(v - 20) % 10] || s[v] || s[0]);
}
export const lagosTime = (iso: string | null, withDay = true) => iso ? new Date(iso).toLocaleString('en-NG', {
  ...(withDay ? { weekday: 'short', day: 'numeric', month: 'short' } : {}), hour: 'numeric', minute: '2-digit', timeZone: 'Africa/Lagos',
}) : '';

/** Seconds until a moment (ticks every second; null when there is no moment). */
export function useCountdown(iso: string | null | undefined): number | null {
  const [now, setNow] = useState(Date.now());
  useEffect(() => { if (!iso) return; const t = setInterval(() => setNow(Date.now()), 1000); return () => clearInterval(t); }, [iso]);
  return iso ? Math.max(0, Math.round((Date.parse(iso) - now) / 1000)) : null;
}
export function fmtCountdown(sec: number): string {
  const d = Math.floor(sec / 86400), h = Math.floor((sec % 86400) / 3600), m = Math.floor((sec % 3600) / 60), s = sec % 60;
  const pad = (x: number) => String(x).padStart(2, '0');
  return d > 0 ? `${d}d ${h}h ${pad(m)}m` : h > 0 ? `${h}:${pad(m)}:${pad(s)}` : `${m}:${pad(s)}`;
}

export function eventState(c: Pick<EventCard, 'status' | 'opens_at' | 'closes_at'>, now = Date.now()): 'draft' | 'upcoming' | 'live' | 'closed' {
  if (c.status === 'draft') return 'draft';
  if (c.status === 'closed' || c.status === 'archived' || (c.closes_at && Date.parse(c.closes_at) <= now)) return 'closed';
  if (c.opens_at && Date.parse(c.opens_at) > now) return 'upcoming';
  return 'live';
}

export function shareLink(c: { title: string; slug: string; prize_text?: string | null; closes_at?: string | null }) {
  const url = `https://kairo.techmedng.com/event/${c.slug}`;
  const text = [`🎁 ${c.title.replace(/^🎁\s*/, '')}`, c.prize_text ? `🏆 ${c.prize_text}` : '',
    c.closes_at ? `⌛ Closes ${lagosTime(c.closes_at)}` : '', `Free to take, no sign-up needed 👉 ${url}`].filter(Boolean).join('\n');
  return { url, text, wa: `https://wa.me/?text=${encodeURIComponent(text)}` };
}
