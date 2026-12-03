#!/usr/bin/env python3
"""Write the chat-assistant batch files for the questions students see most (content/explanations/batches/priority/).

The free Gemini API quota only explains a handful of questions a day, so the chat route (paste PROMPT.md, upload a
batch, drop the reply in content/explanations/inbox/) does the bulk. This picks what to do first: questions that
still lack a full TECHMED explanation, ordered by how often students answered (and missed) them in the last 60 days
(cbt.explanation_batch_export, same order as the automatic queue). Diagram questions are left out.

Files: P01_MTH.jsonl, P02_ENG.jsonl, ... (50 questions each, one subject per file, P01 = most important), in the same
line format as the year batches, so ingest.py and check_output.py load the replies unchanged.

Env: SUPABASE_SERVICE_ROLE_KEY (required unless --from-json), SUPABASE_URL (optional).
Usage: python3 -I tools/explanations/priority_batches.py [--limit 1500] [--per-file 50] [--from-json rows.json]
"""
import argparse, collections, glob, json, os, sys, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from make_batches import SUBJ, plain  # noqa: E402

OUT = os.path.join(HERE, "..", "..", "content", "explanations", "batches", "priority")


def fetch(limit):
    url = os.environ.get("SUPABASE_URL", "https://unbgborbhxzsotaieiun.supabase.co") + "/rest/v1/rpc/explanation_batch_export"
    key = os.environ["SUPABASE_SERVICE_ROLE_KEY"]
    req = urllib.request.Request(url, method="POST", data=json.dumps({"p_limit": limit}).encode(), headers={
        "apikey": key, "Authorization": f"Bearer {key}", "Content-Type": "application/json",
        "Content-Profile": "cbt", "Accept-Profile": "cbt"})
    with urllib.request.urlopen(req, timeout=120) as r:
        return json.loads(r.read())


def to_line(r):
    q = {"id": r["id"], "subject": SUBJ[r["subject"]], "year": r["year"], "topic": r.get("topic"),
         "question": plain(r["stem_html"]), "options": {o["key"]: plain(o["html"]) for o in r["options"]}}
    if r.get("passage_html"):
        q["passage"] = plain(r["passage_html"])
    q["key_given"] = r["key_given"]
    return q


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--limit", type=int, default=1500)
    ap.add_argument("--per-file", type=int, default=50)
    ap.add_argument("--from-json")
    a = ap.parse_args()
    rows = json.load(open(a.from_json, encoding="utf-8")) if a.from_json else fetch(a.limit)
    rows = [r for r in rows if r.get("options") and len(r["options"]) in (4, 5) and r.get("key_given")]

    # Chunk per subject in priority order, then order the chunks by their most important question.
    by_subj = collections.defaultdict(list)
    for i, r in enumerate(rows):
        by_subj[r["subject"]].append((i, r))
    chunks = []
    for subj, items in by_subj.items():
        for k in range(0, len(items), a.per_file):
            part = items[k:k + a.per_file]
            chunks.append((part[0][0], subj, [r for _, r in part]))
    chunks.sort()

    os.makedirs(OUT, exist_ok=True)
    for f in glob.glob(os.path.join(OUT, "P*.jsonl")):
        os.remove(f)
    index = []
    for n, (_, subj, part) in enumerate(chunks, 1):
        name = f"P{n:02d}_{subj}.jsonl"
        with open(os.path.join(OUT, name), "w", encoding="utf-8") as fh:
            for i, r in enumerate(part, 1):
                fh.write(json.dumps({"n": i, **to_line(r)}, ensure_ascii=False) + "\n")
        index.append((name, SUBJ[subj], len(part), sum(r.get("priority", 0) for r in part)))

    lines = ["# Priority batches (do these first)", "",
             "Questions students meet most that still have no full TECHMED explanation, most important first.",
             "Regenerated from the database; questions already explained drop out. How to run a batch: ../../README.md.",
             "Use the strongest model you have for Mathematics, Physics and Chemistry.", "",
             "| File | Subject | Questions | Student answers (60 days, misses count double) |", "|---|---|---|---|"]
    lines += [f"| {f} | {s} | {c} | {p} |" for f, s, c, p in index]
    open(os.path.join(OUT, "README.md"), "w", encoding="utf-8").write("\n".join(lines) + "\n")
    print(f"{len(rows)} questions in {len(index)} files -> {os.path.relpath(OUT)}")


if __name__ == "__main__":
    main()
