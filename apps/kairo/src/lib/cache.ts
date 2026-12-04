import { useCallback, useEffect, useRef, useState } from 'react';
import { authStorageKey } from './supabase';
import { sharedSessionStorage } from './sharedSession';

/**
 * Show the last good answer at once, refresh in the background ("stale while revalidate").
 *
 * Screens used to wait for the network on every visit, so a slow connection meant a blank page or an endless
 * skeleton, and offline meant nothing at all. Now each screen's data is kept on the phone, per account, and shown
 * immediately; the fresh copy replaces it when it arrives. Offline, the saved copy simply stays.
 *
 * Small JSON only (summaries, cards, leaderboards). Question papers live in IndexedDB (lib/db.ts).
 */
const PREFIX = 'kc:';
const MAX_AGE = 14 * 86400_000; // older than this is not worth showing

function uid(): string {
  try { return (JSON.parse(sharedSessionStorage.getItem(authStorageKey) || 'null') as { user?: { id?: string } } | null)?.user?.id ?? 'anon'; }
  catch { return 'anon'; }
}
const slot = (key: string) => `${PREFIX}${uid()}:${key}`;

/**
 * Overall deadline for one screen load. Each fetch already has its own limit (lib/supabase.ts), but every request
 * first waits for a login refresh, and supabase-js keeps retrying that refresh on a dead connection; without this
 * a screen could wait behind it for minutes.
 */
const DEADLINE_MS = 20_000;
export function withDeadline<T>(p: Promise<T>, ms = DEADLINE_MS): Promise<T> {
  let timer: ReturnType<typeof setTimeout>;
  return Promise.race([p, new Promise<never>((_, reject) => { timer = setTimeout(() => reject(new Error('network timeout')), ms); })])
    .finally(() => clearTimeout(timer));
}

export function readCache<T>(key: string): { at: number; value: T } | null {
  try {
    const hit = JSON.parse(localStorage.getItem(slot(key)) || 'null') as { at: number; value: T } | null;
    return hit && Date.now() - hit.at < MAX_AGE ? hit : null;
  } catch { return null; }
}

export function writeCache(key: string, value: unknown) {
  const raw = JSON.stringify({ at: Date.now(), value });
  try { localStorage.setItem(slot(key), raw); }
  catch { // storage full: drop the oldest cached screens and try once more
    try {
      const keys = Object.keys(localStorage).filter((k) => k.startsWith(PREFIX));
      keys.sort((a, b) => (JSON.parse(localStorage.getItem(a) || '{}').at ?? 0) - (JSON.parse(localStorage.getItem(b) || '{}').at ?? 0));
      keys.slice(0, Math.ceil(keys.length / 2)).forEach((k) => localStorage.removeItem(k));
      localStorage.setItem(slot(key), raw);
    } catch { /* give up quietly */ }
  }
}

/** Fetch with a cached fallback: resolves with the fresh value, or with the saved one when the network fails. */
export async function cachedFetch<T>(key: string, fetcher: () => Promise<T>): Promise<T> {
  try { const v = await withDeadline(fetcher()); writeCache(key, v); return v; }
  catch (e) { const hit = readCache<T>(key); if (hit) return hit.value; throw e; }
}

export interface Cached<T> {
  /** Last value: saved copy first, then the fresh one. undefined = nothing yet. */
  data: T | undefined;
  /** The network refresh failed (data, if any, is the saved copy). */
  error: unknown;
  /** A refresh is in flight. */
  refreshing: boolean;
  /** When `data` was fetched (ms). */
  at: number | null;
  reload: () => Promise<void>;
}

/**
 * React hook for the pattern above. `key` null = do not load (e.g. not signed in yet).
 * Changing `key` loads the new key (with its own saved copy).
 */
export function useCached<T>(key: string | null, fetcher: () => Promise<T>): Cached<T> {
  const first = key ? readCache<T>(key) : null;
  const [state, setState] = useState<{ key: string | null; data: T | undefined; at: number | null }>(
    { key, data: first?.value, at: first?.at ?? null });
  const [error, setError] = useState<unknown>(null);
  const [refreshing, setRefreshing] = useState(false);
  const fn = useRef(fetcher); fn.current = fetcher;
  const seq = useRef(0);

  const reload = useCallback(async () => {
    if (!key) return;
    const n = ++seq.current;
    setRefreshing(true); setError(null);
    try {
      const v = await withDeadline(fn.current());
      if (n !== seq.current) return;
      writeCache(key, v);
      setState({ key, data: v, at: Date.now() });
    } catch (e) {
      if (n === seq.current) setError(e);
    } finally {
      if (n === seq.current) setRefreshing(false);
    }
  }, [key]);

  useEffect(() => {
    if (state.key !== key) { const hit = key ? readCache<T>(key) : null; setState({ key, data: hit?.value, at: hit?.at ?? null }); }
    reload();
  }, [key]); // eslint-disable-line react-hooks/exhaustive-deps

  // Back online or back to the tab after a while: refresh quietly.
  useEffect(() => {
    if (!key) return;
    let last = Date.now();
    const again = () => { if (document.visibilityState === 'visible' && Date.now() - last > 60_000) { last = Date.now(); reload(); } };
    const online = () => { last = Date.now(); reload(); };
    window.addEventListener('online', online);
    document.addEventListener('visibilitychange', again);
    return () => { window.removeEventListener('online', online); document.removeEventListener('visibilitychange', again); };
  }, [key, reload]);

  const data = state.key === key ? state.data : undefined;
  return { data, error, refreshing, at: state.key === key ? state.at : null, reload };
}

/** Sign-out: forget every cached screen of every account on this phone. */
export function clearCachedScreens() {
  try { Object.keys(localStorage).filter((k) => k.startsWith(PREFIX)).forEach((k) => localStorage.removeItem(k)); } catch { /* ignore */ }
}

/** Call a cbt RPC and return its data, throwing on error (for use with cachedFetch / useCached). */
export async function rpcData<T>(fn: string, args: Record<string, unknown> = {}): Promise<T> {
  const { cbt } = await import('./supabase');
  const { data, error } = await cbt().rpc(fn, args);
  if (error) throw error;
  return data as T;
}
