import { createClient } from '@supabase/supabase-js';
import { sharedSessionStorage, watchSharedSession } from './sharedSession';

const url = import.meta.env.VITE_SUPABASE_URL as string;
const key = import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY as string;

/**
 * No request may hang forever. On a weak connection a fetch can stay open for minutes with no answer, which left
 * screens blank. Each request gets a deadline (longer for payments/Edge Functions); a timeout fails like being
 * offline, so every screen falls back to what it has cached and offers a retry.
 */
const TIMEOUT_MS = 15_000, SLOW_TIMEOUT_MS = 30_000;
export const timedFetch: typeof fetch = (input, init = {}) => {
  const href = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url;
  const limit = /\/functions\/v1\//.test(href) ? SLOW_TIMEOUT_MS : TIMEOUT_MS; // payments get longer
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(new DOMException('network timeout', 'TimeoutError')), limit);
  const outer = init.signal;
  if (outer) { if (outer.aborted) ctrl.abort(outer.reason); else outer.addEventListener('abort', () => ctrl.abort(outer.reason), { once: true }); }
  return fetch(input, { ...init, signal: ctrl.signal }).finally(() => clearTimeout(timer));
};

export const supabase = createClient(url, key, {
  // Session lives in a .techmedng.com cookie so the website and KAIRO share one login (see sharedSession.ts).
  auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true, flowType: 'pkce', storage: sharedSessionStorage },
  global: { fetch: timedFetch },
});
export const authStorageKey = `sb-${new URL(url).hostname.split('.')[0]}-auth-token`;
watchSharedSession(authStorageKey);
export const cbt = () => supabase.schema('cbt');

/** Turn a Postgres/PostgREST error into a sentence a student can act on. */
export function friendlyError(e: unknown): string {
  const err = e as { code?: string; message?: string } | null;
  const msg = err?.message ?? String(e);
  if (!navigator.onLine || /fetch|network|abort|timeout/i.test(msg)) return 'You seem to be offline. Check your data and try again.';
  if (err?.code === '54000') return 'You have started a lot of sessions this hour. Take a short break and try again.';
  if (err?.code === 'P0002' && /no questions/.test(msg)) return 'No questions match those choices yet. Try a wider range.';
  if (err?.code === 'PGRST106') return 'KAIRO is being set up. Please try again in a few minutes.';
  if (msg === 'members_only') return 'This quiz is for TECHMED class students. Enrol at techmedng.com/pricing to take it.';
  if (/JWT|not signed in/i.test(msg)) return 'Please sign in again.';
  return msg;
}
