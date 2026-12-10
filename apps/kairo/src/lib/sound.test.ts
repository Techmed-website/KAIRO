import { describe, expect, it } from 'vitest';
import { music, setSound, sfx, soundOn } from './sound';

describe('sound', () => {
  it('never throws where the browser has no Web Audio', () => {
    expect(() => { sfx.tap(); sfx.correct(4); sfx.wrong(); sfx.hit(2); sfx.victory(); sfx.flip(); sfx.reveal(); music.play(3); music.stop(); }).not.toThrow();
  });
  it('remembers the mute switch on the phone', () => {
    setSound(false);
    expect(soundOn()).toBe(false);
    expect(localStorage.getItem('kairo-sound')).toBe('off');
    setSound(true);
    expect(localStorage.getItem('kairo-sound')).toBe('on');
  });
});
