/**
 * Operation 100: post today's result to the WhatsApp group in one tap.
 *
 * Students must post their result in the group every morning. This makes a branded square card (score, subjects,
 * streak) plus a ready-made caption, and hands both to the phone's share sheet so the student just picks the group.
 * Where the browser cannot share files, the caption is copied, the card is saved and WhatsApp opens.
 */
import { subjectName } from '../../lib/subjects';
import { shortDate } from './api';

export interface Op100Share {
  name: string;
  day_no: number;
  day: string;               // yyyy-mm-dd
  score: number;
  total: number;
  on_time: boolean;
  is_mock?: boolean;
  streak?: number | null;
  days_done?: number | null;
  subjects: { subject: string; correct: number; total: number }[];
}

const pct = (c: number, t: number) => (t ? Math.round((100 * c) / t) : 0);

/** The caption that goes with the card (also what "Copy text" puts on the clipboard). */
export function op100Caption(s: Op100Share): string {
  const lines = [
    `✅ OPERATION 100 · DAY ${s.day_no}${s.is_mock ? ' · MOCK' : ''} (${shortDate(s.day)})`,
    s.name ? `👤 ${s.name}` : '',
    `🎯 ${s.score}/${s.total} (${pct(s.score, s.total)}%)`,
    s.subjects.length > 1 ? s.subjects.map((x) => `${subjectName(x.subject)} ${x.correct}/${x.total}`).join(' · ') : '',
    [s.streak ? `🔥 ${s.streak}-day streak` : '', s.days_done ? `${s.days_done} day${s.days_done > 1 ? 's' : ''} done` : ''].filter(Boolean).join(' · '),
    s.on_time ? 'Done on time. Still in the race 💪' : 'Caught up.',
    '#Operation100 #KAIRO',
  ];
  return lines.filter(Boolean).join('\n');
}

export async function copyText(text: string): Promise<boolean> {
  try { await navigator.clipboard.writeText(text); return true; }
  catch {
    // Older Android browsers: the textarea trick.
    try {
      const t = document.createElement('textarea'); t.value = text; t.style.position = 'fixed'; t.style.opacity = '0';
      document.body.appendChild(t); t.select(); const ok = document.execCommand('copy'); t.remove(); return ok;
    } catch { return false; }
  }
}

/** Card + caption to the share sheet. 'copied' = caption copied, card saved, WhatsApp opened (no file sharing). */
export async function shareOp100(s: Op100Share): Promise<'shared' | 'copied' | 'cancelled'> {
  const text = op100Caption(s);
  const nav = navigator as Navigator & { canShare?: (d: ShareData) => boolean };
  let blob: Blob | null = null;
  try { blob = await drawCard(s); } catch { blob = null; }
  const file = blob ? new File([blob], `operation-100-day-${s.day_no}.png`, { type: 'image/png' }) : null;
  if (nav.share) {
    try {
      if (file && nav.canShare?.({ files: [file] })) { await copyText(text); await nav.share({ files: [file], text }); return 'shared'; }
      await nav.share({ text }); return 'shared';
    } catch (e) { if ((e as DOMException).name === 'AbortError') return 'cancelled'; }
  }
  await copyText(text);
  if (blob) {
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob); a.download = `operation-100-day-${s.day_no}.png`; a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 4000);
  }
  window.open(`https://wa.me/?text=${encodeURIComponent(text)}`, '_blank', 'noopener');
  return 'copied';
}

async function drawCard(s: Op100Share): Promise<Blob> {
  const W = 1080, H = 1080;
  const c = document.createElement('canvas'); c.width = W; c.height = H;
  const g = c.getContext('2d')!;
  try { await document.fonts.load('800 120px Montserrat'); } catch { /* system font is fine */ }
  const bg = g.createRadialGradient(W * 0.85, H * 0.1, 50, W * 0.5, H * 0.5, W);
  bg.addColorStop(0, '#09476E'); bg.addColorStop(0.6, '#012748'); bg.addColorStop(1, '#011a31');
  g.fillStyle = bg; g.fillRect(0, 0, W, H);
  g.fillStyle = '#C9A227'; g.fillRect(0, H - 18, W, 18);
  const font = (w: number, px: number) => `${w} ${px}px Montserrat, "Source Sans 3", system-ui, sans-serif`;

  g.textAlign = 'left';
  g.fillStyle = '#C9A227'; g.font = font(800, 40); g.fillText('OPERATION 100 · KAIRO', 80, 120);
  g.fillStyle = '#F8F9FA'; g.font = font(800, 68);
  g.fillText(`Day ${s.day_no}${s.is_mock ? ' · Mock' : ''}`, 80, 210);
  g.fillStyle = '#98B0C4'; g.font = font(600, 40);
  g.fillText([shortDate(s.day), s.name].filter(Boolean).join(' · '), 80, 270, W - 160);

  // Score and ring
  const p = pct(s.score, s.total);
  g.fillStyle = '#F8F9FA'; g.font = font(900, 210); g.fillText(`${s.score}`, 80, 500);
  const sw = g.measureText(`${s.score}`).width;
  g.fillStyle = '#98B0C4'; g.font = font(700, 80); g.fillText(`/${s.total}`, 90 + sw, 500);
  const cx = W - 210, cy = 410, r = 120;
  g.lineWidth = 26; g.strokeStyle = 'rgba(255,255,255,0.12)'; g.beginPath(); g.arc(cx, cy, r, 0, Math.PI * 2); g.stroke();
  g.strokeStyle = p >= 70 ? '#2BB673' : p >= 50 ? '#C9A227' : '#E5534B';
  g.lineCap = 'round'; g.beginPath(); g.arc(cx, cy, r, -Math.PI / 2, -Math.PI / 2 + (Math.PI * 2 * p) / 100); g.stroke();
  g.textAlign = 'center'; g.fillStyle = '#F8F9FA'; g.font = font(800, 64); g.fillText(`${p}%`, cx, cy + 22);

  // Subject bars
  g.textAlign = 'left';
  let y = 590;
  const rows = s.subjects.slice(0, 4);
  for (const x of rows) {
    const q = pct(x.correct, x.total);
    g.fillStyle = '#F8F9FA'; g.font = font(700, 36); g.fillText(subjectName(x.subject), 80, y);
    g.textAlign = 'right'; g.fillText(`${x.correct}/${x.total}`, W - 80, y); g.textAlign = 'left';
    g.fillStyle = 'rgba(255,255,255,0.12)'; roundRect(g, 80, y + 16, W - 160, 16);
    g.fillStyle = q >= 70 ? '#2BB673' : q >= 50 ? '#C9A227' : '#E5534B'; roundRect(g, 80, y + 16, Math.max(16, ((W - 160) * q) / 100), 16);
    y += 82;
  }

  // Footer: streak and status
  g.textAlign = 'center';
  const foot = [s.streak ? `🔥 ${s.streak}-day streak` : '', s.on_time ? 'Done on time' : 'Caught up'].filter(Boolean).join('  ·  ');
  g.fillStyle = '#C9A227'; g.font = font(800, 48); g.fillText(foot, W / 2, Math.max(y + 40, 960));
  g.fillStyle = '#98B0C4'; g.font = font(700, 32); g.fillText('kairo.techmedng.com · Seize the moment.', W / 2, 1035);
  return new Promise((res, rej) => c.toBlob((b) => (b ? res(b) : rej(new Error('no image'))), 'image/png'));
}

function roundRect(g: CanvasRenderingContext2D, x: number, y: number, w: number, h: number) {
  const r = h / 2;
  g.beginPath(); g.moveTo(x + r, y); g.lineTo(x + w - r, y); g.arc(x + w - r, y + r, r, -Math.PI / 2, Math.PI / 2);
  g.lineTo(x + r, y + h); g.arc(x + r, y + r, r, Math.PI / 2, (Math.PI * 3) / 2); g.closePath(); g.fill();
}
