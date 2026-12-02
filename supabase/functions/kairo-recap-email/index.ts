// KAIRO weekly/monthly recap EMAILS through OneSignal email (TechMed app, sender domain kairo.techmedng.com), so recaps
// never use the Resend daily limit. Same copy and design as kairo-mail's recapMail (copied verbatim below); only delivery
// changes. Recap PUSH stays in kairo-mail.
//   POST {kind:"week"|"month", limit?, test_to?, dry_run?}   header x-techmed-notify: <notify_hook_secret>
// cbt.recap_queue respects every student's email opt-outs; each send is marked once with cbt.recap_mark.
import { createClient } from "jsr:@supabase/supabase-js@2";

const OS_APP = "25f06ed1-29ab-4da8-871a-2fb9f0aa35b5";           // OneSignal "Techmed app": email channel + verified domain
const OS_KEY = Deno.env.get("ONESIGNAL_REST_KEY") || "";
const FROM_NAME = "KAIRO by TECHMED";
const FROM_ADDRESS = "hello@kairo.techmedng.com";
const FROM_KAIRO = `${FROM_NAME} <${FROM_ADDRESS}>`;
const REPLY_TO = "admissions@techmedng.com";
const FN_URL = `${Deno.env.get("SUPABASE_URL")}/functions/v1/kairo-mail`;
const APP = "https://kairo.techmedng.com";
const SITE = "https://techmedng.com";
const WA = "2347044255045";

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const db = admin.schema("cbt");
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json" } });
const esc = (s: string) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

export interface Person { user_id: string; email: string; first_name: string | null; unsub: string; unsub_all: string; paid: boolean; kairo: boolean }
interface Mail { from: string; to: string; subject: string; html: string; text: string; headers: Record<string, string> }
const unsubUrl = (token: string) => `${APP}/unsubscribe?t=${encodeURIComponent(token)}`;
const oneClick = (token: string) => `${FN_URL}?unsub=${encodeURIComponent(token)}`;
function listHeaders(p: Person) {
  return { "List-Unsubscribe": `<${oneClick(p.unsub)}>, <mailto:${REPLY_TO}?subject=unsubscribe>`, "List-Unsubscribe-Post": "List-Unsubscribe=One-Click" };
}

// ───────────────────────── shared layout (verbatim from kairo-mail) ─────────────────────────
function layout(o: { brand: "TECHMED" | "KAIRO"; preheader: string; body: string; p: Person; categoryLabel: string }) {
  const head = o.brand === "KAIRO"
    ? `<div style="font-weight:800;letter-spacing:.14em;font-size:13px;color:#C9A227">KAIRO</div><div style="font-size:11px;letter-spacing:.2em;color:#98B0C4;margin-top:4px">SEIZE THE MOMENT</div>`
    : `<div style="font-weight:800;letter-spacing:.14em;font-size:14px;color:#ffffff">TECHMED</div><div style="font-size:11px;letter-spacing:.2em;color:#C9A227;margin-top:4px">THINK SMART. PERFORM ELITE.</div>`;
  return `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light"></head>
<body style="margin:0;background:#F1F4F7;font-family:Arial,Helvetica,sans-serif;color:#012748">
<div style="display:none;max-height:0;overflow:hidden;opacity:0">${esc(o.preheader)}&#847;&zwnj;&nbsp;&#847;&zwnj;&nbsp;&#847;&zwnj;&nbsp;</div>
<div style="max-width:580px;margin:0 auto;padding:20px 12px">
<div style="background:#012748;border-radius:16px 16px 0 0;padding:18px 22px">${head}</div>
<div style="background:#ffffff;border-radius:0 0 16px 16px;padding:24px 22px;border:1px solid #e3e8ee;border-top:0">${o.body}</div>
<p style="font-size:12px;color:#6C87A0;text-align:center;line-height:1.6;margin:18px 8px">
TECHMED · <a href="${SITE}" style="color:#6C87A0">techmedng.com</a> · <a href="https://wa.me/${WA}" style="color:#6C87A0">WhatsApp 0704 425 5045</a><br>
You get ${esc(o.categoryLabel)} because you have a TECHMED/KAIRO account.<br>
<a href="${unsubUrl(o.p.unsub)}" style="color:#6C87A0">Unsubscribe from ${esc(o.categoryLabel)}</a> ·
<a href="${unsubUrl(o.p.unsub_all)}" style="color:#6C87A0">Unsubscribe from all emails</a> ·
<a href="${APP}/profile/notifications" style="color:#6C87A0">Email preferences</a></p>
</div></body></html>`;
}
const btn = (href: string, label: string, bg = "#C9A227", fg = "#012748") =>
  `<a href="${href}" style="display:block;text-align:center;background:${bg};color:${fg};text-decoration:none;font-weight:800;font-size:16px;padding:15px 18px;border-radius:12px;margin:10px 0">${label}</a>`;


// ───────────────────────── weekly / monthly recap (verbatim from kairo-mail) ─────────────────────────
type Recap = { from: string; to: string; questions: number; prev_questions: number; correct: number; accuracy: number | null; prev_accuracy: number | null;
  minutes: number; active_days: number; day_map: boolean[] | null; sessions: number; daily_quizzes: number; mocks: number; xp: number;
  best_subject: { name: string; accuracy: number; n: number } | null; focus_topic: { name: string; code: string; accuracy: number; n: number } | null;
  strong_topic: { name: string; accuracy: number } | null; streak: { current: number; best: number }; badges: string[]; beat_pct: number | null;
  attendance: { held: number; attended: number; rate: number | null } | null };
export interface RecapPerson extends Person { kind: "week" | "month"; period_start: string; period_end: string; data: Recap }
const fmtD = (d: string, o: Intl.DateTimeFormatOptions) => new Date(`${d}T12:00:00Z`).toLocaleDateString("en-GB", { ...o, timeZone: "UTC" });
const nf = (n: number) => n.toLocaleString("en-NG");
function delta(cur: number, prev: number, unit = "") {
  if (!prev) return cur ? `<span style="color:#17714d;font-weight:700">new this ${unit || "period"}</span>` : "";
  const d = cur - prev; const pct = Math.round((100 * d) / prev);
  return d === 0 ? `<span style="color:#6C87A0">same as before</span>`
    : `<span style="color:${d > 0 ? "#17714d" : "#b23434"};font-weight:700">${d > 0 ? "▲" : "▼"} ${Math.abs(pct)}% vs last ${unit}</span>`;
}
const tile = (big: string, label: string, sub = "") => `<td style="width:50%;padding:6px"><div style="background:#F2F6F9;border-radius:12px;padding:12px 14px">
  <div style="font-size:24px;font-weight:800;color:#012748;line-height:1.1">${big}</div><div style="font-size:13px;color:#3d5a73;margin-top:2px">${label}</div>${sub ? `<div style="font-size:12px;margin-top:4px">${sub}</div>` : ""}</div></td>`;
function recapMail(p: RecapPerson): Mail {
  const r = p.data; const week = p.kind === "week"; const unit = week ? "week" : "month";
  const period = week ? `${fmtD(p.period_start, { day: "numeric", month: "short" })} – ${fmtD(p.period_end, { day: "numeric", month: "short" })}` : fmtD(p.period_start, { month: "long", year: "numeric" });
  const fn = p.first_name ? esc(p.first_name) : "Builder";
  const practise = r.focus_topic ? `${APP}/practice/${r.focus_topic.code}/topics` : `${APP}/practice`;
  const idle = r.questions === 0;
  const dots = week && r.day_map ? `<div style="margin:6px 0 2px">${["M","T","W","T","F","S","S"].map((d, i) => `<span style="display:inline-block;width:34px;text-align:center;margin-right:4px">
      <span style="display:block;width:28px;height:28px;margin:0 auto;border-radius:50%;background:${r.day_map![i] ? "#C9A227" : "#E3E8EE"};color:${r.day_map![i] ? "#012748" : "#8a99a8"};font-weight:800;line-height:28px;font-size:13px">${r.day_map![i] ? "✓" : ""}</span>
      <span style="font-size:11px;color:#6C87A0">${d}</span></span>`).join("")}</div>` : "";
  const body = idle ? `
<p style="margin:0 0 6px;font-size:13px;font-weight:800;letter-spacing:.12em;color:#C9A227">YOUR ${unit.toUpperCase()} ON KAIRO · ${esc(period).toUpperCase()}</p>
<h1 style="margin:0 0 12px;font-size:24px;line-height:1.25">${fn}, we missed you this ${unit}. 👀</h1>
<p style="line-height:1.55;margin:0 0 12px">No practice logged this ${unit}. UTME 2027 is closer than it looks, and 10 questions a day adds up to 3,600 by exam day.${r.streak.best ? ` Your best streak is <b>${r.streak.best} days</b>. Beat it.` : ""}</p>
${btn(`${APP}/quizzes`, "Take today’s 5-minute quiz")}
<p style="text-align:center;font-size:13px;color:#3d5a73;margin:6px 0 0">Or <a href="${APP}/practice" style="color:#09476E;font-weight:700">practise any topic</a>. Every question comes with an explanation.</p>`
  : `
<p style="margin:0 0 6px;font-size:13px;font-weight:800;letter-spacing:.12em;color:#C9A227">YOUR ${unit.toUpperCase()} ON KAIRO · ${esc(period).toUpperCase()}</p>
<h1 style="margin:0 0 4px;font-size:24px;line-height:1.25">${fn}, you answered <span style="color:#09476E">${nf(r.questions)} questions</span> this ${unit}. ${r.questions >= 200 ? "🔥" : "💪"}</h1>
<p style="margin:0 0 14px;font-size:14px">${delta(r.questions, r.prev_questions, unit)}${r.beat_pct != null && r.beat_pct >= 50 ? ` · <b>more than ${r.beat_pct}% of KAIRO students</b>` : ""}</p>
${dots}
<table role="presentation" style="width:100%;border-collapse:collapse;margin:8px 0">
<tr>${tile(r.accuracy != null ? `${r.accuracy}%` : "–", "accuracy", r.prev_accuracy != null && r.accuracy != null ? (r.accuracy >= r.prev_accuracy ? `<span style="color:#17714d;font-weight:700">▲ ${r.accuracy - r.prev_accuracy} pts</span>` : `<span style="color:#b23434;font-weight:700">▼ ${r.prev_accuracy - r.accuracy} pts</span>`) : "")}
    ${tile(`${nf(r.minutes)} min`, "focused practice")}</tr>
<tr>${tile(`${r.active_days}${week ? "/7" : ""}`, "days active")}${tile(`🔥 ${r.streak.current}`, "day streak", r.streak.best > r.streak.current ? `<span style="color:#6C87A0">best ${r.streak.best}</span>` : r.streak.current > 1 ? `<span style="color:#17714d;font-weight:700">your best yet</span>` : "")}</tr>
<tr>${tile(`+${nf(r.xp)}`, "XP earned")}${tile(nf(r.sessions), "sessions finished", r.mocks ? `<span style="color:#3d5a73">incl. ${r.mocks} full mock${r.mocks > 1 ? "s" : ""}</span>` : "")}</tr>
</table>
${p.paid && r.attendance && r.attendance.held > 0 ? `<div style="border:1px solid #dfe6ec;border-radius:12px;padding:12px 14px;margin:10px 0"><b>🎓 TECHMED classes:</b> you attended <b>${r.attendance.attended} of ${r.attendance.held}</b> live classes${r.attendance.rate != null ? ` (${r.attendance.rate}%)` : ""}.${r.attendance.attended < r.attendance.held ? " Check in at every class: consistency is the edge." : " Perfect attendance. Respect. 🙌"}</div>` : ""}
${r.best_subject ? `<p style="margin:12px 0 4px">💪 <b>Strongest subject:</b> ${esc(r.best_subject.name)} (${r.best_subject.accuracy}% on ${nf(r.best_subject.n)} questions)</p>` : ""}
${r.badges.length ? `<p style="margin:4px 0">🏅 <b>New badges:</b> ${r.badges.map(esc).join(", ")}</p>` : ""}
${r.focus_topic ? `<div style="background:#012748;color:#fff;border-radius:14px;padding:14px 16px;margin:14px 0">
  <div style="font-size:12px;font-weight:800;letter-spacing:.12em;color:#C9A227">YOUR NEXT MOVE</div>
  <div style="font-size:16px;font-weight:800;margin:4px 0">Fix “${esc(r.focus_topic.name)}”</div>
  <div style="font-size:14px;color:#c9d6e2">You got ${r.focus_topic.accuracy}% here this ${unit}. 10 targeted questions with explanations will move it fast.</div></div>
${btn(practise, `Practise ${esc(r.focus_topic.name)} now`)}` : btn(`${APP}/practice`, "Keep the run going")}
<p style="text-align:center;margin:6px 0 0;font-size:13px"><a href="${APP}/recap" style="color:#09476E;font-weight:700">See your full recap in KAIRO →</a></p>`;
  const subject = idle ? `${p.first_name ?? "Hey"}, your KAIRO streak is waiting 👀`
    : `📊 Your ${unit}: ${nf(r.questions)} questions${r.accuracy != null ? `, ${r.accuracy}% accuracy` : ""}${r.beat_pct != null && r.beat_pct >= 50 ? ` · top ${Math.max(1, 100 - r.beat_pct)}%` : ""}`;
  const html = layout({ brand: "KAIRO", p, categoryLabel: "weekly recaps", preheader: idle ? "10 questions today restarts your run." : `${r.active_days} active days, ${r.minutes} minutes, ${r.streak.current}-day streak.`, body });
  const text = idle ? `${p.first_name ?? "Hi"}, no KAIRO practice this ${unit}. Take today's quiz: ${APP}/quizzes`
    : `Your ${unit} on KAIRO (${period}): ${r.questions} questions, ${r.accuracy ?? "-"}% accuracy, ${r.minutes} min, ${r.active_days} active days, ${r.streak.current}-day streak.${r.focus_topic ? ` Next: practise ${r.focus_topic.name} ${practise}` : ""} Full recap: ${APP}/recap`;
  return { from: FROM_KAIRO, to: p.email, subject, html, text, headers: listHeaders(p) };
}
// ───────────────────────── delivery: OneSignal email ─────────────────────────
async function sendOneSignal(m: Mail, name: string): Promise<{ ok: boolean; status: number; error?: string }> {
  const r = await fetch("https://api.onesignal.com/notifications", {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: `Key ${OS_KEY}` },
    body: JSON.stringify({ app_id: OS_APP, target_channel: "email", email_to: [m.to], email_subject: m.subject, email_body: m.html,
      email_from_name: FROM_NAME, email_from_address: FROM_ADDRESS, email_reply_to_address: REPLY_TO, name }),
  });
  const out = await r.json().catch(() => ({})) as { id?: string; errors?: unknown };
  const ok = r.ok && !!out.id && !out.errors;
  return { ok, status: r.status, error: ok ? undefined : `onesignal ${r.status}: ${JSON.stringify(out).slice(0, 200)}` };
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  const { data: secret } = await admin.from("app_secrets").select("value").eq("name", "notify_hook_secret").maybeSingle();
  if (!secret?.value || req.headers.get("x-techmed-notify") !== secret.value) return json({ error: "forbidden" }, 403);
  if (!OS_KEY) return json({ error: "no_onesignal_key" }, 500);
  const b = await req.json().catch(() => ({})) as { kind?: string; limit?: number; test_to?: string; sample_email?: string; dry_run?: boolean };
  const kind = b.kind === "month" ? "month" : "week";
  const { data, error } = await db.rpc("recap_queue", { p_kind: kind, p_channel: "email", p_limit: Math.min(Math.max(Number(b.limit) || 300, 1), 1000) });
  if (error) return json({ error: error.message }, 500);
  const people = (data ?? []) as RecapPerson[];
  if (b.test_to) {
    // One real recap (sample_email's own, else the first in the queue) rendered and sent only to test_to. Nothing is marked.
    const sample = b.sample_email ? people.find((p) => p.email === b.sample_email!.toLowerCase()) : people[0];
    if (!sample) return json({ test: true, error: "no recap waiting to use as a sample" }, 404);
    const m = recapMail({ ...sample, email: b.test_to, first_name: "Wisdom", unsub: "preview", unsub_all: "preview" });
    return json({ test: true, to: b.test_to, ...(await sendOneSignal({ ...m, subject: `[TEST] ${m.subject}` }, `recap-${kind}-test`)) });
  }
  if (b.dry_run) return json({ dry_run: true, kind, waiting: people.length });
  let sent = 0, failed = 0; const errors: string[] = [];
  for (const p of people) {
    if (!p.email) continue;
    const r = await sendOneSignal(recapMail(p), `recap-${kind}-${p.period_start}`);
    if (r.ok) { await db.rpc("recap_mark", { p_user: p.user_id, p_kind: kind, p_period: p.period_start, p_channel: "email" }); sent++; }
    else { failed++; if (errors.length < 5) errors.push(r.error ?? "unknown"); if (r.status === 429) break; }
    await sleep(150);
  }
  return json({ kind, waiting: people.length, sent, failed, errors });
});
