/**
 * The Rapid Fire result card: a square image made for WhatsApp status and chats, drawn on the phone.
 * Shared as a picture where the phone allows it (Android Chrome does); otherwise it downloads and opens WhatsApp.
 * The link inside opens the same questions for the friend ("beat my score"), and works without an account.
 */
export interface RfCard { points: number; level: number; correct: number; avgSec: string; streak: number; record: boolean; paper?: boolean; url: string; name: string }

export function shareText(c: RfCard): string {
  return `⚡ I scored ${c.points.toLocaleString()} points in KAIRO Rapid Fire (${c.paper ? 'full UTME paper' : `level ${c.level}`}, ${c.correct} right). `
    + `Same questions, same clock. Can you beat me? Every answer comes with a full explanation.\n${c.url}`;
}

export async function shareRfCard(c: RfCard): Promise<'shared' | 'downloaded' | 'cancelled'> {
  const blob = await draw(c);
  const text = shareText(c);
  const file = new File([blob], 'kairo-rapid-fire.png', { type: 'image/png' });
  const nav = navigator as Navigator & { canShare?: (d: ShareData) => boolean };
  if (nav.share && nav.canShare?.({ files: [file] })) {
    try { await nav.share({ files: [file], text }); return 'shared'; }
    catch (e) { if ((e as DOMException).name === 'AbortError') return 'cancelled'; }
  }
  const a = document.createElement('a');
  a.href = URL.createObjectURL(blob); a.download = 'kairo-rapid-fire.png'; a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 4000);
  window.open(`https://wa.me/?text=${encodeURIComponent(text)}`, '_blank', 'noopener');
  return 'downloaded';
}

async function draw(c: RfCard): Promise<Blob> {
  const W = 1080, H = 1080;
  const cv = document.createElement('canvas'); cv.width = W; cv.height = H;
  const g = cv.getContext('2d')!;
  try { await document.fonts.load('800 120px Montserrat'); } catch { /* system font is fine */ }
  const font = (w: number, px: number) => `${w} ${px}px Montserrat, "Source Sans 3", system-ui, sans-serif`;

  // TECHMED navy with a gold strip, same family as the Daily Builder card.
  const bg = g.createRadialGradient(W * 0.85, H * 0.1, 50, W * 0.5, H * 0.5, W);
  bg.addColorStop(0, '#09476E'); bg.addColorStop(0.6, '#012748'); bg.addColorStop(1, '#011a31');
  g.fillStyle = bg; g.fillRect(0, 0, W, H);
  g.fillStyle = '#C9A227'; g.fillRect(0, H - 18, W, 18);

  g.textAlign = 'left';
  g.fillStyle = '#C9A227'; g.font = font(800, 40); g.fillText('⚡ KAIRO · RAPID FIRE', 80, 130);
  g.fillStyle = '#F8F9FA'; g.font = font(800, 60); g.fillText(c.record ? `${c.name}'s new record` : `${c.name}'s run`, 80, 220, W - 160);

  g.textAlign = 'center';
  g.fillStyle = '#F8F9FA'; g.font = font(900, 250); g.fillText(c.points.toLocaleString(), W / 2, 530, W - 120);
  g.fillStyle = '#98B0C4'; g.font = font(700, 46); g.fillText('POINTS', W / 2, 600);

  // Three small stats
  const stats: [string, string][] = [[`Lv ${c.level}`, 'level'], [String(c.correct), 'right'], [c.avgSec, 'per answer']];
  stats.forEach(([v, l], i) => {
    const x = W / 6 + (i * W) / 3;
    g.fillStyle = '#F8F9FA'; g.font = font(800, 64); g.fillText(v, x, 730);
    g.fillStyle = '#98B0C4'; g.font = font(600, 34); g.fillText(l, x, 780);
  });

  g.fillStyle = '#C9A227'; g.font = font(800, 64); g.fillText('Can you beat my score?', W / 2, 900);
  g.fillStyle = '#98B0C4'; g.font = font(700, 34); g.fillText(c.url.replace(/^https?:\/\//, ''), W / 2, 975, W - 120);
  g.fillStyle = '#F8F9FA'; g.font = font(700, 30); g.fillText('Free. Every answer explained.', W / 2, 1035);
  return new Promise((res) => cv.toBlob((b) => res(b!), 'image/png'));
}
