import { useEffect, useState } from 'react';
import { cbt } from './supabase';
import type { Assessment, LocalAttempt } from './types';

/**
 * Exam integrity ("lose focus" guard).
 *
 * On a guarded paper, leaving the KAIRO screen (switching app, opening another tab, split screen) is counted.
 * The student gets a warning each time, and on the MAX_LEAVES-th time the paper is submitted as it is.
 * The real numbers come from the database table cbt.integrity_config, so the founder can change them in the
 * Supabase table editor without touching this file. The values below are only used when the phone is offline.
 */
export type IntegritySettings = { focus_guard: boolean; max_leaves: number };
const FALLBACK: IntegritySettings = { focus_guard: true, max_leaves: 3 };
const KEY = 'kairo:integrity';

/** Which papers are guarded: CBT mocks, the daily Builder quiz, challenges, Rapid Fire, Operation 100 and anything ranked. */
export function isGuarded(att: Pick<LocalAttempt, 'type' | 'title'>, a?: Pick<Assessment, 'ranked' | 'event_config'> | null): boolean {
  if (a?.event_config?.log_tab_switch === false) return false; // a giveaway set up without the guard
  return att.type === 'mock' || att.type === 'daily_quiz' || att.type === 'challenge' || att.type === 'rapid_fire'
    || !!a?.ranked || (att.title ?? '').startsWith('Operation 100');
}

function cached(): IntegritySettings {
  try { const s = JSON.parse(localStorage.getItem(KEY) ?? 'null'); if (s && typeof s.max_leaves === 'number') return s; } catch { /* private mode */ }
  return FALLBACK;
}

export function useIntegritySettings(): IntegritySettings {
  const [s, setS] = useState<IntegritySettings>(cached);
  useEffect(() => {
    let live = true;
    cbt().rpc('integrity_settings').then(({ data }) => {
      if (!live || !data) return;
      const next = data as IntegritySettings;
      setS(next);
      try { localStorage.setItem(KEY, JSON.stringify(next)); } catch { /* private mode */ }
    }, () => {});
    return () => { live = false; };
  }, []);
  return s;
}

/** Records one departure on the server (fire and forget; offline it is kept on the phone only). */
export function logFocusLoss(attemptId: string, auto: boolean) {
  cbt().rpc('log_focus_loss', { p_attempt: attemptId, p_auto: auto }).then(() => {}, () => {});
}
