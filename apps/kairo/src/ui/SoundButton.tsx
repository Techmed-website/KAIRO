import { unlockSound, useSound } from '../lib/sound';
import { IcMute, IcSound } from './icons';

/** The one mute switch for KAIRO's game sounds. The choice is remembered on this phone. */
export function SoundButton({ className = 'icon-btn' }: { className?: string }) {
  const [on, toggle] = useSound();
  return (
    <button type="button" className={className} aria-pressed={on} aria-label={on ? 'Sound on. Tap to mute' : 'Sound off. Tap to turn on'}
      onClick={() => { toggle(); unlockSound(); }}>
      {on ? <IcSound /> : <IcMute />}
    </button>
  );
}
