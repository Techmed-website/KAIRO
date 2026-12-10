/**
 * FLASHCARDS: talking to the server.
 *
 * A session is two calls: flash_deck (up to 30 cards, answers included: a card is for revision, not a test) and
 * flash_save (the ratings, at the end or every 10 cards). Ratings that could not be saved wait in this phone's storage
 * and go with the next save, so a dropped connection never loses a session.
 * The server keeps the schedule (Leitner boxes: back after 1, 3, 7, 16, 35 days). Nothing here earns XP or streaks.
 */
import { cbt } from '../../lib/supabase';
import type { OptionKey, SubjectCode } from '../../lib/types';

export type Deck = 'due' | 'mistakes' | 'subject';
export interface FlashCard {
  id: string; subject: SubjectCode; topic_id: number | null; topic: string | null; year: number | null; source: string | null;
  stem_html: string; options: { key: OptionKey; html: string }[]; media_url: string | null;
  correct_option: OptionKey; explanation_html: string | null;
  /** null for a card the student has never rated. */
  box: number | null;
  /** The wrong option the student picked last time they met this question (mistake cards). */
  my_pick: OptionKey | null;
}
export interface FlashHome { due: number; total: number; known: number; reviewed_today: number; mistakes: number }
export interface Rating { q: string; knew: boolean; mistake: boolean }
export interface DeckRequest { deck: Deck; subject?: SubjectCode; topic?: number | null; n?: number }

async function rpc<T>(fn: string, args: Record<string, unknown> = {}): Promise<T> {
  const { data, error } = await cbt().rpc(fn, args);
  if (error) throw error;
  return data as T;
}

const PENDING = 'kairo-flash-pending';
const readPending = (): Rating[] => { try { return JSON.parse(localStorage.getItem(PENDING) || '[]') as Rating[]; } catch { return []; } };
const writePending = (r: Rating[]) => { try { if (r.length) localStorage.setItem(PENDING, JSON.stringify(r.slice(-60))); else localStorage.removeItem(PENDING); } catch { /* storage blocked */ } };

export const loadFlashHome = () => rpc<FlashHome>('flash_home');
export const loadDeck = async (req: DeckRequest) => (await rpc<{ cards: FlashCard[] }>('flash_deck', { p: req })).cards ?? [];

/** Save ratings (plus any left over from an earlier session). On failure they are kept for next time. */
export async function saveRatings(ratings: Rating[]): Promise<FlashHome | null> {
  const all = [...readPending(), ...ratings];
  if (!all.length) return null;
  // One result per card, the latest wins; the server accepts at most 60 at a time.
  const byQ = new Map(all.map((r) => [r.q, r]));
  const batch = [...byQ.values()].slice(-60);
  try {
    const home = await rpc<FlashHome>('flash_save', { p: { results: batch } });
    writePending([]);
    return home;
  } catch {
    writePending(batch);
    return null;
  }
}
/** Ratings left over from a session that could not reach the server. */
export const hasPending = () => readPending().length > 0;

/** Where a deck is played: /flashcards/go?deck=subject&s=PHY&t=12 */
export function deckUrl(req: DeckRequest) {
  const q = new URLSearchParams({ deck: req.deck });
  if (req.subject) q.set('s', req.subject);
  if (req.topic) q.set('t', String(req.topic));
  return `/flashcards/go?${q}`;
}
export function parseDeckUrl(search: URLSearchParams): DeckRequest {
  const deck = (['due', 'mistakes', 'subject'] as Deck[]).find((d) => d === search.get('deck')) ?? 'due';
  const s = search.get('s')?.toUpperCase() as SubjectCode | undefined;
  const t = Number(search.get('t')) || null;
  return { deck, subject: s || undefined, topic: t };
}
