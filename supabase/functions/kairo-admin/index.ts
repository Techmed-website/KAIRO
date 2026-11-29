// KAIRO admin API: lets TECHMED staff tools (and Claude) create and run giveaway mocks without the app.
// Auth: header `x-api-key: <KAIRO_ADMIN_API_KEY>` (an Edge Function secret). Deployed with verify_jwt = false because the
// key check below is the gate. The function calls the cbt admin_event_* RPCs with the service role; the service-role key
// never leaves Supabase.
//
//   GET    /events                          list events
//   POST   /events                          create (body: settings, see cbt.admin_event_save)
//   POST   /events/import                   create a whole event in one go: {event:{…}, sections:[{name, draw_count, subject,
//                                           questions:[…]}], publish?: true}
//   GET    /events/:id                      settings, sections, questions, issues
//   PATCH  /events/:id                      update settings, times, promo lines, result messages, prizes
//   POST   /events/:id/sections             [{name, draw_count, subject?, sort_order?, delete?}]
//   POST   /events/:id/questions            {section, questions:[{question_id} | {stem, options, correct, explanation, promo?}]} ≤ 100
//   PATCH  /events/:id/questions/:qid       {explanation?, promo?, stem?, options?, correct?}
//   DELETE /events/:id/questions/:qid
//   POST   /events/:id/publish              validate and schedule
//   POST   /events/:id/actions/:action      unpublish | close | reopen {closes_at} | archive | duplicate
//   GET    /events/:id/stats
//   GET    /events/:id/winners?top=5
//   GET    /events/:id/entries              every entry as JSON
//   GET    /events/:id/attempts.csv         every entry as CSV (names, WhatsApp numbers, scores, per-section scores)
//   POST   /attempts/:attempt/paid          {paid: true|false}
//   POST   /attempts/:attempt/flag          {flag: true|false, reason?}
import { createClient } from "jsr:@supabase/supabase-js@2";

const KEY = Deno.env.get("KAIRO_ADMIN_API_KEY") || "";
const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const db = admin.schema("cbt");

const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "content-type, x-api-key", "Access-Control-Allow-Methods": "GET, POST, PATCH, DELETE, OPTIONS" };
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...CORS, "Content-Type": "application/json" } });

function sameKey(a: string, b: string) {
  if (!a || !b || a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

class ApiError extends Error { constructor(public status: number, message: string, public code?: string) { super(message); } }
const STATUS: Record<string, number> = { "22023": 400, "22P02": 400, P0002: 404, P0001: 409, "55000": 409, "23505": 409, "42501": 403, "28000": 401 };

async function rpc(fn: string, args: Record<string, unknown>) {
  const { data, error } = await db.rpc(fn, args);
  if (error) throw new ApiError(STATUS[error.code ?? ""] ?? 500, error.message, error.code);
  return data;
}

// CSV with spreadsheet-formula protection (a cell starting with = + - @ is prefixed with ').
function csv(rows: Record<string, unknown>[], cols: string[]) {
  const cell = (v: unknown) => {
    let s = v == null ? "" : typeof v === "object" ? JSON.stringify(v) : String(v);
    if (/^[=+\-@]/.test(s)) s = "'" + s;
    return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
  };
  return [cols.join(","), ...rows.map((r) => cols.map((c) => cell(r[c])).join(","))].join("\n");
}

async function importEvent(body: { event?: Record<string, unknown>; sections?: Array<Record<string, unknown>>; publish?: boolean }) {
  if (!body?.event || !Array.isArray(body.sections) || body.sections.length === 0) throw new ApiError(400, "send {event:{…}, sections:[…]}");
  const created = await rpc("admin_event_save", { p: { ...body.event, publish: false } }) as { event: { id: string } };
  const id = created.event.id;
  await rpc("admin_event_sections", {
    p_id: id,
    p_sections: body.sections.map((s, i) => ({ name: s.name, draw_count: s.draw_count, subject: s.subject, sort_order: s.sort_order ?? i + 1 })),
  });
  const added: Record<string, unknown>[] = [];
  for (const s of body.sections) {
    const qs = Array.isArray(s.questions) ? s.questions : [];
    for (let i = 0; i < qs.length; i += 100) {
      added.push(await rpc("admin_event_add_questions", { p_id: id, p_section: s.name, p_questions: qs.slice(i, i + 100) }) as Record<string, unknown>);
    }
  }
  let published: unknown = null;
  if (body.publish) published = await rpc("admin_event_publish", { p_id: id });
  return { ...(await rpc("admin_event_detail", { p_id: id }) as Record<string, unknown>), import: added, published };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS });
  if (!KEY) return json({ error: "KAIRO_ADMIN_API_KEY is not set on this project" }, 503);
  if (!sameKey(req.headers.get("x-api-key") ?? "", KEY)) return json({ error: "missing or wrong x-api-key" }, 401);

  const url = new URL(req.url);
  const parts = url.pathname.split("/").filter(Boolean);
  const at = parts.indexOf("kairo-admin");
  const p = at >= 0 ? parts.slice(at + 1) : parts;
  const m = req.method;
  const body = m === "POST" || m === "PATCH" ? await req.json().catch(() => ({})) : {};

  try {
    if (p[0] === "events") {
      if (p.length === 1 && m === "GET") return json(await rpc("admin_event_list", {}));
      if (p.length === 1 && m === "POST") return json(await rpc("admin_event_save", { p: body }), 201);
      if (p[1] === "import" && m === "POST") return json(await importEvent(body), 201);
      const id = p[1];
      if (!id) throw new ApiError(404, "not found");
      if (p.length === 2 && m === "GET") return json(await rpc("admin_event_detail", { p_id: id }));
      if (p.length === 2 && m === "PATCH") return json(await rpc("admin_event_save", { p: { ...body, id } }));
      if (p[2] === "sections" && m === "POST") return json(await rpc("admin_event_sections", { p_id: id, p_sections: Array.isArray(body) ? body : body.sections }));
      if (p[2] === "questions" && p.length === 3 && m === "POST") {
        return json(await rpc("admin_event_add_questions", { p_id: id, p_section: body.section, p_questions: body.questions }), 201);
      }
      if (p[2] === "questions" && p[3] && m === "PATCH") return json(await rpc("admin_event_update_question", { p_id: id, p_question: p[3], p: body }));
      if (p[2] === "questions" && p[3] && m === "DELETE") return json(await rpc("admin_event_remove_question", { p_id: id, p_question: p[3] }));
      if (p[2] === "publish" && m === "POST") return json(await rpc("admin_event_publish", { p_id: id }));
      if (p[2] === "actions" && p[3] && m === "POST") {
        return json(await rpc("admin_event_action", { p_id: id, p_action: p[3], p_closes_at: body.closes_at ?? null }));
      }
      if (p[2] === "stats" && m === "GET") return json(await rpc("admin_event_stats", { p_id: id }));
      if (p[2] === "winners" && m === "GET") {
        const top = url.searchParams.get("top");
        return json(await rpc("admin_event_winners", { p_id: id, p_top: top ? Number(top) : null }));
      }
      if (p[2] === "entries" && m === "GET") return json(await rpc("admin_event_entries", { p_id: id }));
      if (p[2] === "attempts.csv" && m === "GET") {
        const rows = await rpc("admin_event_entries", { p_id: id }) as Record<string, unknown>[];
        const sections = [...new Set(rows.flatMap((r) => Object.keys((r.sections as Record<string, string>) ?? {})))];
        const flat = rows.map((r) => ({ ...r, ...Object.fromEntries(sections.map((s) => [s, (r.sections as Record<string, string>)?.[s] ?? ""])) }));
        const cols = ["rank", "name", "phone", "email", "guest", "status", "score", "total", "pct", "duration_sec", ...sections,
                      "tab_switches", "flagged", "flag_reason", "paid_at", "started_at", "submitted_at", "phone_raw", "attempt_id"];
        return new Response(csv(flat, cols), { headers: { ...CORS, "Content-Type": "text/csv; charset=utf-8", "Content-Disposition": `attachment; filename="event-${id}.csv"` } });
      }
    }
    if (p[0] === "attempts" && p[1]) {
      if (p[2] === "paid" && m === "POST") return json(await rpc("admin_event_mark_paid", { p_attempt: p[1], p_paid: body.paid ?? true }));
      if (p[2] === "flag" && m === "POST") return json(await rpc("admin_event_flag", { p_attempt: p[1], p_flag: !!body.flag, p_reason: body.reason ?? null }));
    }
    throw new ApiError(404, `no route for ${m} /${p.join("/")}`);
  } catch (e) {
    if (e instanceof ApiError) return json({ error: e.message, code: e.code }, e.status);
    return json({ error: String((e as Error)?.message ?? e) }, 500);
  }
});
