import { describe, expect, it } from 'vitest';
import { current, isDone, needsOptions, rate, startQueue, tally } from './cards';
import { deckUrl, parseDeckUrl } from './api';

describe('needsOptions', () => {
  it('hides options for a question that can be answered from memory', () => {
    expect(needsOptions('The DNA molecule is a chain of repeating')).toBe(false);
    expect(needsOptions('If an object just begins to slide on a surface inclined at 30º to the horizontal, the coefficient of friction is?')).toBe(false);
  });
  it('shows options when the question points at them', () => {
    expect(needsOptions('Which of the following is a noble gas?')).toBe(true);
    expect(needsOptions('Choose the option nearest in meaning to the underlined word.')).toBe(true);
    expect(needsOptions('All these are mammals EXCEPT')).toBe(true);
    expect(needsOptions('The boy ____ to school every day before the rain started.')).toBe(true);
    expect(needsOptions('<p>Which one is a <b>vector</b> quantity in physics?</p>')).toBe(true);
  });
  it('shows options for very short stems', () => { expect(needsOptions('Simplify 2<sup>3</sup>')).toBe(true); });
});

describe('session queue', () => {
  it('brings a "Not yet" card back once, at the end, and keeps the first rating', () => {
    let s = startQueue(['a', 'b', 'c']);
    s = rate(s, current(s)!, true);   // a: knew
    s = rate(s, current(s)!, false);  // b: not yet → comes back
    s = rate(s, current(s)!, true);   // c: knew
    expect(current(s)).toBe('b');
    s = rate(s, 'b', false);          // still not yet: not requeued a second time
    expect(isDone(s)).toBe(true);
    expect(s.first).toEqual({ a: true, b: false, c: true });
    expect(tally(s)).toEqual({ seen: 3, knew: 2 });
  });
  it('a card known on the second look still counts as not known first time', () => {
    let s = startQueue(['x']);
    s = rate(s, 'x', false);
    s = rate(s, 'x', true);
    expect(isDone(s)).toBe(true);
    expect(s.first.x).toBe(false);
  });
});

describe('deck links', () => {
  it('round-trips a topic deck', () => {
    const url = deckUrl({ deck: 'subject', subject: 'PHY', topic: 12 });
    expect(url).toBe('/flashcards/go?deck=subject&s=PHY&t=12');
    expect(parseDeckUrl(new URLSearchParams(url.split('?')[1]))).toEqual({ deck: 'subject', subject: 'PHY', topic: 12 });
  });
  it('falls back to the due deck', () => { expect(parseDeckUrl(new URLSearchParams('deck=nope')).deck).toBe('due'); });
});
