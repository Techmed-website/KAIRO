// Operation 100: tells a student the moment the rules remove them (push + email), once each.
// Called every 5 minutes by pg_cron with TECHMED's shared notify secret (x-techmed-notify).
//   POST {}                         send what is waiting (cbt.op100_notice_queue), mark each channel done
//   POST {dry_run: true}            say what would go out, send nothing
//   POST {test_to: "a@b.com"}       send one sample email (and nothing else) to that address; nothing is logged
//   POST {preview: true}            return the rendered texts for review
import { createClient } from "jsr:@supabase/supabase-js@2";

const APP_ID = "5983fe20-b980-4991-ab88-9bb3a1994bd2";
const OS_KEY = Deno.env.get("KAIRO_ONESIGNAL_REST_KEY") || "";
const RESEND = Deno.env.get("TECHMED_RESEND_API_KEY") || "";
const APP = "https://kairo.techmedng.com";
const SITE = "https://techmedng.com";
const WA = "2347044255045";
const FROM = "KAIRO by TECHMED <hello@auth.techmedng.com>";
const REPLY_TO = "admissions@techmedng.com";
const UNSUB_FN = `${Deno.env.get("SUPABASE_URL")}/functions/v1/kairo-mail`;

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const db = admin.schema("cbt");
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json" } });
const esc = (s: string) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));
const naira = (n: number) => `₦${n.toLocaleString("en-NG")}`;

export interface Notice {
  id: number; user_id: string; reason: string; first_name: string | null; email: string | null; unsub_all: string;
  subjects: number; reentry_price: number; excuse_open: boolean; push_due: boolean; email_due: boolean;
}

const WHY: Record<string, { push: string; mail: string }> = {
  missed_3_days_in_a_week: {
    push: "You missed your 3rd set this week, so the rules removed you.",
    mail: "You missed your 3rd set this week.",
  },
  unfinished_set_at_sunday_deadline: {
    push: "Your catch-up wasn't finished by Sunday 11:59 pm, so the rules removed you.",
    mail: "Your catch-up sets weren't finished by Sunday 11:59 pm.",
  },
};
const why = (r: string) => WHY[r] ?? WHY.missed_3_days_in_a_week;

export function pushText(n: Pick<Notice, "reason" | "excuse_open">) {
  const w = why(n.reason).push;
  return {
    title: "You're out of Operation 100",
    body: n.excuse_open
      ? `${w} If it was illness, school or an emergency, send an excuse before midnight tonight.`
      : `${w} You can come back by paying to re-enter. Open Operation 100 to see how.`,
  };
}

export function mailText(n: Notice) {
  const hi = `Hi ${n.first_name ?? "there"},`;
  const why1 = `KAIRO removed you from Operation 100 today. The reason: ${why(n.reason).mail}`;
  const excuse = "If something real got in the way (illness, a school exam or a family emergency), you can send an excuse before midnight tonight. Open Operation 100 in KAIRO and tap \"Send an excuse\". If it's approved, you're back in the race straight away and the days you waited don't count against you.";
  const back = `If you'd rather come back by paying: re-entry is ${naira(n.reentry_price)} (${naira(n.reentry_price / Math.max(n.subjects, 1))} per subject). You'd restart from the current day.`;
  const kept = "Your past results stay on your account.";
  return { subject: "You've been removed from Operation 100", hi, why1, excuse, back, kept };
}

function renderMail(n: Notice) {
  const t = mailText(n);
  const unsub = `${APP}/unsubscribe?t=${encodeURIComponent(n.unsub_all)}`;
  const btn = (href: string, label: string, bg: string, fg: string) =>
    `<a href="${href}" style="display:block;text-align:center;background:${bg};color:${fg};text-decoration:none;font-weight:800;font-size:16px;padding:15px 18px;border-radius:12px;margin:10px 0">${label}</a>`;
  const html = `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light"></head>
<body style="margin:0;background:#F1F4F7;font-family:Arial,Helvetica,sans-serif;color:#012748">
<div style="display:none;max-height:0;overflow:hidden;opacity:0">${esc(t.why1)}</div>
<div style="max-width:580px;margin:0 auto;padding:20px 12px">
<div style="background:#012748;border-radius:16px 16px 0 0;padding:18px 22px"><div style="font-weight:800;letter-spacing:.14em;font-size:13px;color:#C9A227">OPERATION 100</div><div style="font-size:11px;letter-spacing:.2em;color:#98B0C4;margin-top:4px">KAIRO BY TECHMED</div></div>
<div style="background:#ffffff;border-radius:0 0 16px 16px;padding:24px 22px;border:1px solid #e3e8ee;border-top:0;font-size:16px;line-height:1.55">
<p style="margin:0 0 14px">${esc(t.hi)}</p>
<p style="margin:0 0 14px">${esc(t.why1)}</p>
${n.excuse_open ? `<p style="margin:0 0 6px"><b>If something real got in the way</b> (illness, a school exam or a family emergency), you can send an excuse <b>before midnight tonight</b>. Open Operation 100 in KAIRO and tap "Send an excuse". If it's approved, you're back in the race straight away and the days you waited don't count against you.</p>${btn(`${APP}/op100`, "Send an excuse", "#C9A227", "#012748")}` : ""}
<p style="margin:14px 0 6px"><b>If you'd rather come back by paying:</b> re-entry is ${esc(naira(n.reentry_price))} (${esc(naira(n.reentry_price / Math.max(n.subjects, 1)))} per subject). You'd restart from the current day.</p>
${n.excuse_open ? "" : btn(`${APP}/op100`, "Re-enter Operation 100", "#C9A227", "#012748")}
<p style="margin:14px 0 0">${esc(t.kept)}</p>
<p style="margin:18px 0 0;font-weight:700">TECHMED</p>
</div>
<p style="font-size:12px;color:#6C87A0;text-align:center;line-height:1.6;margin:18px 8px">
TECHMED · <a href="${SITE}" style="color:#6C87A0">techmedng.com</a> · <a href="https://wa.me/${WA}" style="color:#6C87A0">WhatsApp 0704 425 5045</a><br>
You get this because you are in Operation 100.<br>
<a href="${unsub}" style="color:#6C87A0">Unsubscribe from all emails</a></p>
</div></body></html>`;
  const text = [t.hi, "", t.why1, "", ...(n.excuse_open ? [t.excuse, ""] : []), t.back, "", t.kept, "", "TECHMED", `${APP}/op100`].join("\n");
  return { subject: t.subject, html, text, headers: {
    "List-Unsubscribe": `<${UNSUB_FN}?unsub=${encodeURIComponent(n.unsub_all)}>, <mailto:${REPLY_TO}?subject=unsubscribe>`,
    "List-Unsubscribe-Post": "List-Unsubscribe=One-Click" } };
}

async function sendMail(to: string, m: ReturnType<typeof renderMail>, subjectPrefix = "") {
  const r = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: { Authorization: `Bearer ${RESEND}`, "Content-Type": "application/json" },
    body: JSON.stringify({ from: FROM, to, reply_to: REPLY_TO, subject: subjectPrefix + m.subject, html: m.html, text: m.text, headers: m.headers }),
  });
  if (!r.ok) console.error("[op100-notify] resend", r.status, (await r.text()).slice(0, 200));
  return r.ok;
}

async function sendPush(n: Notice) {
  const p = pushText(n);
  const r = await fetch("https://api.onesignal.com/notifications", {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: `Key ${OS_KEY}` },
    body: JSON.stringify({
      app_id: APP_ID, target_channel: "push", include_aliases: { external_id: [n.user_id] },
      headings: { en: p.title }, contents: { en: p.body }, url: `${APP}/op100`, web_push_topic: "op100-removed",
      chrome_web_icon: `${APP}/icons/icon-192.png`, ttl: 12 * 3600, priority: 10,
    }),
  });
  const out = await r.json().catch(() => ({})) as { errors?: unknown };
  if (!r.ok || out.errors) console.error("[op100-notify] onesignal", r.status, JSON.stringify(out).slice(0, 300));
  // OneSignal answers 200 with errors when the student has no subscribed phone: that is "nothing to send", not a failure.
  return r.ok;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  const { data: secret } = await admin.from("app_secrets").select("value").eq("name", "notify_hook_secret").maybeSingle();
  if (!secret?.value || req.headers.get("x-techmed-notify") !== secret.value) return json({ error: "forbidden" }, 403);
  const b = await req.json().catch(() => ({})) as { dry_run?: boolean; test_to?: string; preview?: boolean };

  const sample: Notice = { id: 0, user_id: "00000000-0000-0000-0000-000000000000", reason: "missed_3_days_in_a_week", first_name: "Wisdom", email: b.test_to ?? null,
    unsub_all: "preview", subjects: 4, reentry_price: 4000, excuse_open: true, push_due: true, email_due: true };
  if (b.preview) return json({ push: pushText(sample), email: { subject: mailText(sample).subject, text: renderMail(sample).text },
                              push_late: pushText({ ...sample, excuse_open: false }) });
  if (b.test_to) return json({ test: true, to: b.test_to, ok: RESEND ? await sendMail(b.test_to, renderMail(sample), "[TEST] ") : false });

  const { data, error } = await db.rpc("op100_notice_queue", { p_limit: 200 });
  if (error) return json({ error: error.message }, 500);
  const queue = (data ?? []) as Notice[];
  if (b.dry_run) return json({ dry_run: true, waiting: queue.length, push: queue.filter((n) => n.push_due).length, email: queue.filter((n) => n.email_due && n.email).length });

  let pushed = 0, mailed = 0;
  for (const n of queue) {
    if (n.push_due && OS_KEY && await sendPush(n)) { await db.rpc("op100_notice_done", { p_id: n.id, p_channel: "push" }); pushed++; }
    if (n.email_due && n.email && RESEND && await sendMail(n.email, renderMail(n))) { await db.rpc("op100_notice_done", { p_id: n.id, p_channel: "email" }); mailed++; }
  }
  return json({ waiting: queue.length, pushed, mailed });
});
