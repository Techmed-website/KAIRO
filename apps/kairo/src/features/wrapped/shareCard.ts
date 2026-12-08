/**
 * KAIRO Wrapped share card: a 1080×1920 image (WhatsApp Status / Instagram story size) plus a caption with the
 * student's link. Shared through the phone's share sheet; where files cannot be shared, the image is saved and the
 * caption copied.
 */
import { copyText } from '../op100/share';
import type { WrappedData } from './api';
import { C, fmt, typeTitle } from './copy';

export async function shareWrapped(d: WrappedData, url: string): Promise<'shared' | 'copied' | 'cancelled'> {
  const text = C.shareText(d, url);
  const nav = navigator as Navigator & { canShare?: (x: ShareData) => boolean };
  let blob: Blob | null = null;
  try { blob = await drawWrappedCard(d, url); } catch { blob = null; }
  const file = blob ? new File([blob], 'kairo-wrapped.png', { type: 'image/png' }) : null;
  if (nav.share) {
    try {
      if (file && nav.canShare?.({ files: [file] })) { await copyText(text); await nav.share({ files: [file], text }); return 'shared'; }
      await nav.share({ text, url }); return 'shared';
    } catch (e) { if ((e as DOMException).name === 'AbortError') return 'cancelled'; }
  }
  await copyText(text);
  if (blob) {
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob); a.download = 'kairo-wrapped.png'; a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 4000);
  }
  return 'copied';
}

export async function drawWrappedCard(d: WrappedData, url: string): Promise<Blob> {
  const W = 1080, H = 1920;
  const c = document.createElement('canvas'); c.width = W; c.height = H;
  const g = c.getContext('2d')!;
  try { await document.fonts.load('800 120px Inter'); } catch { /* system font is fine */ }
  const font = (w: number, px: number) => `${w} ${px}px Inter, system-ui, sans-serif`;

  const bg = g.createLinearGradient(0, 0, W, H);
  bg.addColorStop(0, '#012748'); bg.addColorStop(0.65, '#011a31'); bg.addColorStop(1, '#09476E');
  g.fillStyle = bg; g.fillRect(0, 0, W, H);
  g.fillStyle = '#C9A227'; g.fillRect(0, 0, W, 14); g.fillRect(0, H - 14, W, 14);

  g.textAlign = 'left';
  g.fillStyle = '#C9A227'; g.font = font(800, 44); g.fillText(d.title.toUpperCase(), 90, 190);
  g.fillStyle = '#98B0C4'; g.font = font(600, 44); g.fillText(`${d.name || 'My'}${d.name ? '’s' : ''} type`, 90, 330);
  g.fillStyle = '#F8F9FA'; g.font = font(800, 104);
  wrap(g, typeTitle(d.type, d.time_of_day), 90, 450, W - 180, 116);

  const stats: [string, string][] = [
    [fmt(d.questions), 'questions answered'],
    [String(d.active_days), d.active_days === 1 ? 'day showed up' : 'days showed up'],
    [d.top_pct ? `Top ${d.top_pct}%` : `${d.accuracy}%`, d.top_pct ? 'on KAIRO' : 'accuracy'],
    [bestSubject(d) ?? `${d.longest_streak} days`, bestSubject(d) ? 'best subject' : 'best streak'],
  ];
  const boxW = (W - 180 - 40) / 2, boxH = 250;
  stats.forEach(([big, small], i) => {
    const x = 90 + (i % 2) * (boxW + 40), y = 760 + Math.floor(i / 2) * (boxH + 40);
    g.fillStyle = 'rgba(248,249,250,0.08)'; rr(g, x, y, boxW, boxH, 36);
    g.fillStyle = '#F8F9FA'; g.font = font(800, big.length > 9 ? 60 : 84); g.fillText(big, x + 40, y + 130, boxW - 80);
    g.fillStyle = '#C8D5E0'; g.font = font(600, 38); g.fillText(small, x + 40, y + 195, boxW - 80);
  });

  const days = Math.max(0, Math.ceil((new Date(`${d.utme_date}T08:00:00+01:00`).getTime() - Date.now()) / 864e5));
  g.fillStyle = '#C9A227'; g.font = font(800, 56);
  g.fillText(d.kind === 'season' ? 'UTME 2027: ready.' : `UTME in ${days} days. Still building.`, 90, 1430, W - 180);

  g.strokeStyle = 'rgba(152,176,196,0.35)'; g.lineWidth = 3; g.beginPath(); g.moveTo(90, 1560); g.lineTo(W - 90, 1560); g.stroke();
  g.fillStyle = '#C8D5E0'; g.font = font(600, 40); g.fillText('Get your own, free:', 90, 1650);
  g.fillStyle = '#F8F9FA'; g.font = font(800, 46); g.fillText(url.replace(/^https?:\/\//, '').replace(/\?.*$/, ''), 90, 1720, W - 180);
  g.fillStyle = '#98B0C4'; g.font = font(700, 34); g.fillText('KAIRO by TECHMED · Seize the moment.', 90, 1810);
  return new Promise((res, rej) => c.toBlob((b) => (b ? res(b) : rej(new Error('no image'))), 'image/png'));
}

export function bestSubject(d: WrappedData): string | null {
  const s = [...d.subjects].filter((x) => x.answered >= 20).sort((a, b) => b.pct - a.pct)[0] ?? d.subjects[0];
  return s?.name ?? null;
}

function wrap(g: CanvasRenderingContext2D, text: string, x: number, y: number, max: number, lh: number) {
  const words = text.split(' '); let line = ''; let yy = y;
  for (const w of words) {
    const t = line ? `${line} ${w}` : w;
    if (g.measureText(t).width > max && line) { g.fillText(line, x, yy); line = w; yy += lh; } else line = t;
  }
  if (line) g.fillText(line, x, yy);
}
function rr(g: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, r: number) {
  g.beginPath(); g.moveTo(x + r, y); g.arcTo(x + w, y, x + w, y + h, r); g.arcTo(x + w, y + h, x, y + h, r);
  g.arcTo(x, y + h, x, y, r); g.arcTo(x, y, x + w, y, r); g.closePath(); g.fill();
}
