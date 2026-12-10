// KAIRO's own sounds, made in the browser with Web Audio: no sound files to download, so they cost no data and no storage.
// Used only where KAIRO is a game (Rapid Fire, Boss Battle, Flashcards) and in Wrapped. Exams and mocks stay silent.
//
// The KAIRO signature: a gold bell that rises a fifth (the "ding-DING") for a right answer, climbing a step with
// every answer in a row; a soft low two-note drop for a wrong one, never harsh. One switch mutes everything, and the
// choice is remembered on the phone.
import { useEffect, useState } from 'react';

const KEY = 'kairo-sound';
type Listener = (on: boolean) => void;
const listeners = new Set<Listener>();

let on = (() => { try { return localStorage.getItem(KEY) !== 'off'; } catch { return true; } })();
let ctx: AudioContext | null = null;
let master: GainNode | null = null;
let verb: ConvolverNode | null = null;

export const soundOn = () => on;
export function setSound(v: boolean) {
  on = v;
  try { localStorage.setItem(KEY, v ? 'on' : 'off'); } catch { /* private mode */ }
  if (!v) music.stop(0.3);
  listeners.forEach((l) => l(v));
}
/** [is sound on, toggle] for a mute button anywhere. */
export function useSound(): [boolean, () => void] {
  const [v, setV] = useState(on);
  useEffect(() => { listeners.add(setV); return () => { listeners.delete(setV); }; }, []);
  return [v, () => setSound(!on)];
}

/** The audio engine, made on first use. Browsers only allow sound after a tap, so callers run from a tap or after one. */
function ac(): AudioContext | null {
  if (!on || typeof window === 'undefined') return null;
  try {
    if (!ctx) {
      const C = window.AudioContext ?? (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext;
      if (!C) return null;
      ctx = new C();
      const comp = ctx.createDynamicsCompressor();
      comp.threshold.value = -14; comp.ratio.value = 4;
      master = ctx.createGain(); master.gain.value = 1.4;
      master.connect(comp).connect(ctx.destination);
      // A small room, so the bell rings instead of beeping. The echo is made from noise, not loaded.
      verb = ctx.createConvolver();
      const len = Math.floor(ctx.sampleRate * 1.6), ir = ctx.createBuffer(2, len, ctx.sampleRate);
      for (let c = 0; c < 2; c++) { const d = ir.getChannelData(c); for (let i = 0; i < len; i++) d[i] = (Math.random() * 2 - 1) * Math.pow(1 - i / len, 3.2); }
      verb.buffer = ir;
      const wet = ctx.createGain(); wet.gain.value = 0.22;
      verb.connect(wet).connect(master);
      document.addEventListener('visibilitychange', () => {
        if (!ctx) return;
        if (document.visibilityState === 'hidden') ctx.suspend().catch(() => {}); else ctx.resume().catch(() => {});
      });
    }
    if (ctx.state === 'suspended') ctx.resume().catch(() => {});
    return ctx;
  } catch { return null; }
}
/** Call from a tap so phones (iPhone especially) let sound play later on. */
export const unlockSound = () => { ac(); };

const hz = (midi: number) => 440 * Math.pow(2, (midi - 69) / 12);

/** One note with an envelope. `to` is the output (master by default); `send` adds some room echo. */
function tone(c: AudioContext, o: { f: number; t?: number; dur: number; type?: OscillatorType; vol?: number; a?: number; glide?: number; send?: number; to?: AudioNode; lp?: number }) {
  const t = c.currentTime + (o.t ?? 0);
  const osc = c.createOscillator(), g = c.createGain();
  osc.type = o.type ?? 'sine';
  osc.frequency.setValueAtTime(o.f, t);
  if (o.glide) osc.frequency.exponentialRampToValueAtTime(o.glide, t + o.dur);
  const vol = o.vol ?? 0.2, a = o.a ?? 0.004;
  g.gain.setValueAtTime(0.0001, t);
  g.gain.exponentialRampToValueAtTime(vol, t + a);
  g.gain.exponentialRampToValueAtTime(0.0001, t + o.dur);
  let out: AudioNode = g;
  if (o.lp) { const f = c.createBiquadFilter(); f.type = 'lowpass'; f.frequency.value = o.lp; g.connect(f); out = f; }
  osc.connect(g);
  out.connect(o.to ?? master!);
  if (o.send && verb) { const s = c.createGain(); s.gain.value = o.send; out.connect(s).connect(verb); }
  osc.start(t); osc.stop(t + o.dur + 0.05);
}
/** A bell: a pure tone plus the bright, fast-fading overtone that makes it sound like metal. */
function bell(c: AudioContext, f: number, t = 0, vol = 0.16, dur = 0.9, to?: AudioNode) {
  tone(c, { f, t, dur, vol, send: 0.6, to });
  tone(c, { f: f * 2.76, t, dur: dur * 0.35, vol: vol * 0.35, send: 0.4, to });
  tone(c, { f: f * 5.4, t, dur: dur * 0.12, vol: vol * 0.12, to });
}
function noise(c: AudioContext, o: { t?: number; dur: number; vol?: number; hp?: number; lp?: number; sweep?: number; to?: AudioNode }) {
  const t = c.currentTime + (o.t ?? 0);
  const len = Math.max(1, Math.floor(c.sampleRate * o.dur));
  const b = c.createBuffer(1, len, c.sampleRate), d = b.getChannelData(0);
  for (let i = 0; i < len; i++) d[i] = Math.random() * 2 - 1;
  const src = c.createBufferSource(); src.buffer = b;
  const f = c.createBiquadFilter();
  f.type = o.hp ? 'highpass' : 'lowpass'; f.frequency.setValueAtTime(o.hp ?? o.lp ?? 2000, t);
  if (o.sweep) f.frequency.exponentialRampToValueAtTime(o.sweep, t + o.dur);
  const g = c.createGain();
  g.gain.setValueAtTime(o.vol ?? 0.1, t); g.gain.exponentialRampToValueAtTime(0.0001, t + o.dur);
  src.connect(f).connect(g).connect(o.to ?? master!);
  src.start(t);
}
const buzz = (ms: number | number[]) => { try { if (on) navigator.vibrate?.(ms); } catch { /* not supported */ } };

// Major pentatonic on E: each answer in a row lifts the bell one step, up to an octave and a bit.
const STEPS = [0, 2, 4, 7, 9, 12, 14, 16];

export const sfx = {
  /** The instant a student taps an option: a small click, before the server has marked it. */
  tap() { const c = ac(); if (c) tone(c, { f: 1800, dur: 0.03, vol: 0.05, type: 'triangle' }); },
  /** Right: the KAIRO ding-DING. `streak` = answers in a row (1 for the first). */
  correct(streak = 1) {
    const c = ac(); if (!c) return;
    const base = 76 + STEPS[Math.min(STEPS.length - 1, Math.max(0, streak - 1))];   // E5 upwards
    bell(c, hz(base), 0, 0.13, 0.6);
    bell(c, hz(base + 7), 0.075, 0.16, 1.0);
  },
  /** Wrong (or time up): a soft low drop and a short buzz on phones that can. */
  wrong() {
    const c = ac(); if (!c) return;
    tone(c, { f: hz(51), dur: 0.18, type: 'triangle', vol: 0.22, lp: 900 });
    tone(c, { f: hz(46), t: 0.11, dur: 0.32, type: 'triangle', vol: 0.22, lp: 700, glide: hz(45) });
    buzz(40);
  },
  /** The last seconds on the clock. */
  tick(urgent = false) { const c = ac(); if (c) tone(c, { f: urgent ? 1320 : 990, dur: 0.05, vol: urgent ? 0.1 : 0.07, type: 'square', lp: 3000 }); },
  /** A level up: a quick rising run. */
  levelUp() {
    const c = ac(); if (!c) return;
    [64, 68, 71, 76, 80].forEach((m, i) => bell(c, hz(m), i * 0.07, 0.1, 0.7));
  },
  /** A right answer in Boss Battle: a hit, then the bell. */
  hit(streak = 1) {
    const c = ac(); if (!c) return;
    tone(c, { f: 150, dur: 0.18, vol: 0.4, glide: 45 });
    noise(c, { dur: 0.12, vol: 0.18, lp: 2500, sweep: 300 });
    sfx.correct(streak);
  },
  /** Won: a boss beaten, a new record. */
  victory() {
    const c = ac(); if (!c) return;
    [64, 68, 71].forEach((m, i) => bell(c, hz(m), i * 0.1, 0.12, 0.6));
    [76, 80, 83, 88].forEach((m) => bell(c, hz(m), 0.34, 0.09, 1.8));
    tone(c, { f: hz(40), t: 0.34, dur: 1.2, vol: 0.18, type: 'triangle', lp: 600 });
  },
  /** Run over without a win: gentle, three notes down. */
  over() {
    const c = ac(); if (!c) return;
    [67, 64, 60].forEach((m, i) => tone(c, { f: hz(m), t: i * 0.16, dur: 0.5, type: 'triangle', vol: 0.12, lp: 1400, send: 0.3 }));
  },
  /** A flashcard turning over. */
  flip() { const c = ac(); if (c) noise(c, { dur: 0.14, vol: 0.06, hp: 1200, sweep: 5000 }); },
  /** "Not yet" on a flashcard: one soft low note, no buzz. It is not a punishment. */
  soft() { const c = ac(); if (c) tone(c, { f: hz(57), dur: 0.3, type: 'triangle', vol: 0.1, lp: 900 }); },
  /** Wrapped: moving to the next slide. */
  swish() { const c = ac(); if (c) noise(c, { dur: 0.22, vol: 0.035, lp: 600, sweep: 3500 }); },
  /** Wrapped: the reveal of the type. */
  reveal() {
    const c = ac(); if (!c) return;
    noise(c, { dur: 0.5, vol: 0.12, lp: 8000, sweep: 400 });
    tone(c, { f: 110, dur: 0.6, vol: 0.35, glide: 40 });
    [62, 66, 69, 74, 78, 81].forEach((m, i) => bell(c, hz(m), 0.02 + i * 0.045, 0.08, 2.2));
  },
};

// ───────────────────────── Wrapped music ─────────────────────────
// A warm, slow loop (D major, 92 beats a minute) played live, so it costs nothing to download.
// `level` sets how full it is: 0 a soft pad, 1 + bass and a bell line, 2 + hi-hats, 3 + the kick. Each slide picks one.
const BPM = 92, BEAT = 60 / BPM;
const CHORDS = [[62, 66, 69, 73], [59, 62, 66, 69], [55, 59, 62, 66], [57, 61, 64, 69]];   // Dmaj7 Bm7 Gmaj7 A
const ROOTS = [38, 35, 31, 33];
const MELODY = [0, 2, 1, 3, 2, 1, 0, 2];   // which chord note the bell plays on each half-beat (when it plays)
let mBus: GainNode | null = null, mFilter: BiquadFilterNode | null = null, timer = 0, nextAt = 0, step = 0, level = 1, riser = false;

function scheduleStep(c: AudioContext, t: number, s: number) {
  const bar = Math.floor(s / 8) % 4, half = s % 8, chord = CHORDS[bar], at = t - c.currentTime, to = mFilter!;
  if (half === 0) {
    // the pad: four soft detuned voices held for the bar
    chord.forEach((m) => [-6, 6].forEach((det) => {
      const o = c.createOscillator(), g = c.createGain();
      o.type = 'sawtooth'; o.frequency.value = hz(m); o.detune.value = det;
      g.gain.setValueAtTime(0.0001, t); g.gain.linearRampToValueAtTime(0.018, t + 0.8); g.gain.linearRampToValueAtTime(0.0001, t + BEAT * 4 + 0.6);
      o.connect(g).connect(to); o.start(t); o.stop(t + BEAT * 4 + 0.7);
    }));
  }
  if (level >= 1 && (half === 0 || half === 4 || half === 7)) tone(c, { f: hz(ROOTS[bar]), t: at, dur: half === 7 ? BEAT * 0.5 : BEAT * 1.6, type: 'triangle', vol: 0.16, lp: 500, to });
  if (level >= 1 && (s * 5 + bar) % 3 !== 1) bell(c, hz(chord[MELODY[half]] + 12), at, 0.035, 0.9, to);
  if (level >= 2 && half % 2 === 1) noise(c, { t: at, dur: 0.05, vol: 0.05, hp: 7000, to });
  if (level >= 3 && (half === 0 || half === 4 || (bar % 2 === 1 && half === 6))) {
    tone(c, { f: 130, t: at, dur: 0.28, vol: 0.4, glide: 42, to });
  }
  if (riser && half === 0 && s % 16 === 0) noise(c, { t: at, dur: BEAT * 8, vol: 0.05, lp: 300, sweep: 9000, to });
}

export const music = {
  /** Start (or keep) the loop at a fullness level. Safe to call on every slide. */
  play(lv: number, opts: { dark?: boolean; rise?: boolean } = {}) {
    const c = ac(); if (!c) return;
    level = lv; riser = !!opts.rise;
    if (!mBus) {
      mBus = c.createGain(); mBus.gain.value = 0.0001;
      mFilter = c.createBiquadFilter(); mFilter.type = 'lowpass'; mFilter.frequency.value = 2600;
      mFilter.connect(mBus).connect(master!);
      const send = c.createGain(); send.gain.value = 0.25; mFilter.connect(send).connect(verb!);
    }
    mFilter!.frequency.setTargetAtTime(opts.dark ? 900 : lv === 0 ? 1400 : 2600, c.currentTime, 0.4);
    mBus.gain.setTargetAtTime(0.75, c.currentTime, 0.5);
    if (!timer) {
      nextAt = c.currentTime + 0.1; step = 0;
      timer = window.setInterval(() => {
        if (!ctx || !mFilter) return;
        while (nextAt < ctx.currentTime + 0.25) { scheduleStep(ctx, nextAt, step++); nextAt += BEAT / 2; }
      }, 60);
    }
  },
  /** Fade out and stop. */
  stop(fade = 0.8) {
    if (timer) { clearInterval(timer); timer = 0; }
    if (ctx && mBus) { const b = mBus; b.gain.setTargetAtTime(0.0001, ctx.currentTime, fade / 4); mBus = null; mFilter = null; setTimeout(() => b.disconnect(), fade * 1000 + 600); }
  },
};
