import { beforeEach, describe, expect, it, vi } from 'vitest';

vi.mock('../lib/supabase', () => ({ authStorageKey: 'sb-test-auth-token' }));
vi.mock('../lib/sharedSession', () => ({
  sharedSessionStorage: { getItem: () => JSON.stringify({ user: { id: 'u1' } }) },
}));
import { cachedFetch, clearCachedScreens, readCache, writeCache } from '../lib/cache';

describe('screen cache (stale while revalidate)', () => {
  beforeEach(() => localStorage.clear());

  it('keeps the last good answer per account', () => {
    writeCache('op100:info', { a: 1 });
    expect(readCache<{ a: number }>('op100:info')?.value).toEqual({ a: 1 });
    expect(Object.keys(localStorage)).toEqual(['kc:u1:op100:info']);
  });

  it('falls back to the saved copy when the network fails', async () => {
    writeCache('home:quiz', { id: 'q' });
    await expect(cachedFetch('home:quiz', () => Promise.reject(new Error('Failed to fetch')))).resolves.toEqual({ id: 'q' });
  });

  it('throws when there is nothing saved and the network fails', async () => {
    await expect(cachedFetch('nothing', () => Promise.reject(new Error('Failed to fetch')))).rejects.toThrow();
  });

  it('saves the fresh answer', async () => {
    await cachedFetch('board', () => Promise.resolve([1, 2]));
    expect(readCache('board')?.value).toEqual([1, 2]);
  });

  it('forgets everything on sign-out', () => {
    writeCache('x', 1); localStorage.setItem('other', 'keep');
    clearCachedScreens();
    expect(readCache('x')).toBeNull();
    expect(localStorage.getItem('other')).toBe('keep');
  });
});
