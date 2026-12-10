/** Pure helpers for Flashcards (tested in cards.test.ts). */

const TAGS = /<[^>]*>/g;
export const plain = (html: string) => html.replace(TAGS, ' ').replace(/&nbsp;/g, ' ').replace(/\s+/g, ' ').trim();

/**
 * Does the front of the card need the options to make sense? "Which of the following…", "…best completes…", a blank
 * to fill, "nearest in meaning", "EXCEPT"… all do. A plain question ("The DNA molecule is a chain of repeating") can be
 * answered from memory first, which is the point of a flashcard; the student can still tap "Show options".
 */
const NEEDS = [
  /\bfollowing\b/i, /\boptions?\b/i, /\bwhich (one|of)\b/i, /\bexcept\b/i, /\bbest (completes?|describes?|explains?|fits?)\b/i,
  /\b(nearest|opposite|closest) in meaning\b/i, /\bodd one\b/i, /\b(true|correct|false|incorrect) (statement|about|of)\b/i,
  /\bis not\b/i, /\bNOT\b/, /_{2,}|\.{3,}|…/, /\bstress(ed)?\b/i, /\bvowel\b/i, /\brhymes?\b/i,
];
export function needsOptions(stemHtml: string): boolean {
  const t = plain(stemHtml);
  if (t.length < 25) return true;            // too short to stand alone ("Simplify 2³ × 2²", "Calculate x")
  return NEEDS.some((re) => re.test(t));
}

/**
 * The session queue. Each card is shown once; a card rated "Not yet" comes back once at the end of the session, so the
 * student meets it again while it is fresh. The first rating is the one saved (honest: you did not know it at first sight).
 */
export interface QueueState { order: string[]; pos: number; first: Record<string, boolean>; requeued: string[] }
export const startQueue = (ids: string[]): QueueState => ({ order: [...ids], pos: 0, first: {}, requeued: [] });
export function rate(s: QueueState, id: string, knew: boolean): QueueState {
  const first = id in s.first ? s.first : { ...s.first, [id]: knew };
  const again = !knew && !s.requeued.includes(id);
  return { order: again ? [...s.order, id] : s.order, pos: s.pos + 1, first, requeued: again ? [...s.requeued, id] : s.requeued };
}
export const current = (s: QueueState) => s.order[s.pos] ?? null;
export const isDone = (s: QueueState) => s.pos >= s.order.length;
/** How many different cards have been rated, and how many of those were known first time. */
export function tally(s: QueueState) {
  const v = Object.values(s.first);
  return { seen: v.length, knew: v.filter(Boolean).length };
}
