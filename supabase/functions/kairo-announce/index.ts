// One-off TECHMED announcements (email) to the same audiences and opt-outs as kairo-mail, without touching kairo-mail.
//   POST {template:"giveaway_live", campaign, audience: techmed_all|kairo_students|…, category: updates|classes|…,
//         test_to?, dry_run?, limit?}   header x-techmed-notify: <notify_hook_secret>
// Uses cbt.mail_audience (respects per-category and all-email opt-outs, skips anyone already logged for the campaign),
// logs every send with cbt.mail_logged, signed unsubscribe links + RFC 8058 one-click via kairo-mail.
import { createClient } from "jsr:@supabase/supabase-js@2";

const RESEND = Deno.env.get("TECHMED_RESEND_API_KEY") || "";
const FROM = "TECHMED <hello@auth.techmedng.com>";
const REPLY_TO = "admissions@techmedng.com";
const MAIL_FN = `${Deno.env.get("SUPABASE_URL")}/functions/v1/kairo-mail`;
const APP = "https://kairo.techmedng.com";
const SITE = "https://techmedng.com";
const WA = "2347044255045";

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const db = admin.schema("cbt");
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json" } });
const esc = (s: string) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));
const naira = (n: number) => `₦${n.toLocaleString("en-NG")}`;
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

interface Person { user_id: string; email: string; first_name: string | null; unsub: string; unsub_all: string }
interface Mail { from: string; to: string; subject: string; html: string; text: string; headers: Record<string, string> }
const unsubUrl = (t: string) => `${APP}/unsubscribe?t=${encodeURIComponent(t)}`;
const headers = (p: Person) => ({ "List-Unsubscribe": `<${MAIL_FN}?unsub=${encodeURIComponent(p.unsub)}>, <mailto:${REPLY_TO}?subject=unsubscribe>`, "List-Unsubscribe-Post": "List-Unsubscribe=One-Click" });

function layout(preheader: string, body: string, p: Person, categoryLabel: string) {
  return `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light"></head>
<body style="margin:0;background:#F1F4F7;font-family:Arial,Helvetica,sans-serif;color:#012748">
<div style="display:none;max-height:0;overflow:hidden;opacity:0">${esc(preheader)}&#847;&zwnj;&nbsp;&#847;&zwnj;&nbsp;</div>
<div style="max-width:580px;margin:0 auto;padding:20px 12px">
<div style="background:#012748;border-radius:16px 16px 0 0;padding:18px 22px"><div style="font-weight:800;letter-spacing:.14em;font-size:14px;color:#ffffff">TECHMED</div><div style="font-size:11px;letter-spacing:.2em;color:#C9A227;margin-top:4px">THINK SMART. PERFORM ELITE.</div></div>
<div style="background:#ffffff;border-radius:0 0 16px 16px;padding:24px 22px;border:1px solid #e3e8ee;border-top:0">${body}</div>
<p style="font-size:12px;color:#6C87A0;text-align:center;line-height:1.6;margin:18px 8px">
TECHMED · <a href="${SITE}" style="color:#6C87A0">techmedng.com</a> · <a href="https://wa.me/${WA}" style="color:#6C87A0">WhatsApp 0704 425 5045</a><br>
You get ${esc(categoryLabel)} because you have a TECHMED/KAIRO account.<br>
<a href="${unsubUrl(p.unsub)}" style="color:#6C87A0">Unsubscribe from ${esc(categoryLabel)}</a> ·
<a href="${unsubUrl(p.unsub_all)}" style="color:#6C87A0">Unsubscribe from all emails</a> ·
<a href="${APP}/profile/notifications" style="color:#6C87A0">Email preferences</a></p>
</div></body></html>`;
}
const btn = (href: string, label: string) =>
  `<a href="${href}" style="display:block;text-align:center;background:#C9A227;color:#012748;text-decoration:none;font-weight:800;font-size:16px;padding:15px 18px;border-radius:12px;margin:10px 0">${label}</a>`;

// ── Giveaway mock is live (29 Nov 2026, official home: QuizBoot). Main: the giveaway. Secondary: tonight's Orientation and the 20% offer. ──
const G = {
  url: "https://quizboot.com/quiz/rQFet42f6v",
  orientation: "https://t.me/+NhCn1qlO9NIxMWVk", prizes: [2000, 1500, 1000, 1000, 500], closes: "7:00 PM today",
  offerEnd: "Monday 7 December, 11:59 PM",
};
function giveawayLive(p: Person): Mail {
  const fn = p.first_name ? esc(p.first_name) : "Future scholar";
  const cells = G.prizes.map((a, i) => `<td style="padding:4px;width:20%"><div style="background:${i < 3 ? "#FDF3D7" : "#F2F6F9"};border-radius:10px;padding:10px 2px;text-align:center"><div style="font-size:11px;font-weight:800;color:#6C87A0">${["1ST", "2ND", "3RD", "4TH", "5TH"][i]}</div><div style="font-size:15px;font-weight:800;color:#012748">${naira(a)}</div></div></td>`).join("");
  const html = layout(`40 questions, 30 minutes, free. Top 5 win airtime. Closes ${G.closes}.`, `
<p style="margin:0 0 6px;font-size:13px;font-weight:800;letter-spacing:.12em;color:#C9A227">🎁 TECHMED GIVEAWAY MOCK · LIVE NOW</p>
<h1 style="margin:0 0 12px;font-size:24px;line-height:1.25;color:#012748">${fn}, the Giveaway Mock is open. The top 5 win airtime.</h1>
<p style="margin:0 0 12px;line-height:1.55"><b>40 questions</b> (English, Chemistry, Physics) · <b>30 minutes</b> · one attempt · free. Open until <b>${G.closes}</b>. Ranked by score, then fastest finish.</p>
<table role="presentation" style="width:100%;border-collapse:collapse;margin:6px 0 4px"><tr>${cells}</tr></table>
${btn(G.url, "Take the Giveaway Mock now")}
<div style="border-top:1px solid #e3e8ee;margin:18px 0 0;padding-top:14px">
<p style="margin:0 0 12px;line-height:1.55">🔴 <b>Tonight, 7:30 PM: TECHMED UTME 2027 Orientation</b> on Telegram. Winners are announced live, so be there to claim your prize. <a href="${G.orientation}" style="color:#09476E;font-weight:700">Join the Orientation</a></p>
<p style="margin:0;line-height:1.55">🎓 <b>20% off every UTME 2027 plan until ${G.offerEnd}.</b> Classes start Monday 30 November. Core from <s>₦7,000</s> ₦5,600/month. <a href="https://wa.me/${WA}?text=DISCOUNT" style="color:#09476E;font-weight:700">WhatsApp “DISCOUNT” to 07044255045</a></p>
</div>
<p style="margin:16px 0 0;line-height:1.55">Share the mock with every UTME 2027 candidate you know. Good luck! And practise free every day on <a href="${APP}" style="color:#09476E;font-weight:700">KAIRO</a>.<br><b>Wisdom &amp; the TECHMED team</b></p>`, p, "updates");
  const text = `${p.first_name ?? "Hi"}, the TECHMED Giveaway Mock is LIVE.
Top 5 win airtime: ${G.prizes.map(naira).join(" / ")}. 40 questions, 30 minutes, free, closes ${G.closes}.
Take it: ${G.url}
Tonight 7:30 PM: TECHMED Orientation, winners announced live: ${G.orientation}
20% off every UTME 2027 plan until ${G.offerEnd}. WhatsApp "DISCOUNT" to 07044255045: https://wa.me/${WA}?text=DISCOUNT
Unsubscribe from updates: ${unsubUrl(p.unsub)}`;
  return { from: FROM, to: p.email, subject: "🎁 The TechMed Giveaway Mock is live: top 5 win airtime", html, text, headers: headers(p) };
}
const TEMPLATES: Record<string, (p: Person) => Mail> = { giveaway_live: giveawayLive };

async function sendBatch(mails: Mail[]) {
  const r = await fetch("https://api.resend.com/emails/batch", {
    method: "POST", headers: { Authorization: `Bearer ${RESEND}`, "Content-Type": "application/json" },
    body: JSON.stringify(mails.map((m) => ({ from: m.from, to: m.to, reply_to: REPLY_TO, subject: m.subject, html: m.html, text: m.text, headers: m.headers }))),
  });
  return { ok: r.ok, status: r.status, error: r.ok ? undefined : `resend ${r.status}: ${(await r.text()).slice(0, 200)}` };
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  const { data: secret } = await admin.from("app_secrets").select("value").eq("name", "notify_hook_secret").maybeSingle();
  if (!secret?.value || req.headers.get("x-techmed-notify") !== secret.value) return json({ error: "forbidden" }, 403);
  const b = await req.json().catch(() => ({})) as { template?: string; campaign?: string; audience?: string; category?: string; test_to?: string; dry_run?: boolean; limit?: number };
  const make = TEMPLATES[b.template ?? ""];
  if (!make || !b.campaign || !b.audience || !b.category) return json({ error: "need template, campaign, audience, category" }, 400);
  if (!RESEND) return json({ error: "no_resend_key" }, 500);
  if (b.test_to) {
    const m = make({ user_id: "00000000-0000-0000-0000-000000000000", email: b.test_to, first_name: "Wisdom", unsub: "preview", unsub_all: "preview" });
    return json({ test: true, ...(await sendBatch([{ ...m, subject: `[TEST] ${m.subject}` }])) });
  }
  const { data, error } = await db.rpc("mail_audience", { p_audience: b.audience, p_category: b.category, p_campaign: b.campaign });
  if (error) return json({ error: error.message }, 500);
  const people = ((data ?? []) as Person[]).slice(0, b.limit ? Math.max(0, Number(b.limit)) : undefined);
  if (b.dry_run) return json({ dry_run: true, recipients: people.length });
  let sent = 0, failed = 0, quota = false;
  const log = (p: Person, ok: boolean, err?: string) =>
    db.rpc("mail_logged", { p_campaign: b.campaign, p_user: p.user_id, p_email: p.email, p_status: ok ? "sent" : "failed", p_error: err ?? null });
  outer: for (let i = 0; i < people.length; i += 50) {
    const chunk = people.slice(i, i + 50);
    const r = await sendBatch(chunk.map(make));
    if (r.ok) { for (const p of chunk) await log(p, true); sent += chunk.length; }
    else if (r.status === 429) { quota = true; break; }
    else for (const p of chunk) {
      const one = await sendBatch([make(p)]);
      if (one.status === 429) { quota = true; break outer; }
      await log(p, one.ok, one.error); if (one.ok) sent++; else failed++;
      await sleep(250);
    }
    await sleep(700);
  }
  return json({ campaign: b.campaign, waiting: people.length, sent, failed, quota_reached: quota });
});
