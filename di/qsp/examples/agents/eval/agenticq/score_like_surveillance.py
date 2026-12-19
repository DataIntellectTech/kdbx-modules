"""Score agenticq's single-question run with the surveillance eval's own scoring code.

    SURV=~/projects/surveillance_ai_agent
    $SURV/.venv/bin/python -B eval/score_like_surveillance.py --surveillance $SURV \
        --qsp ~/projects/qsp-mod/di/qsp --truth ~/projects/qsp/semantic/eval/resolved --rundir RUNDIR/single

The questions and their stored truths are the ones surveillance's 42/42 was scored against
(qsp/semantic/eval/resolved: questions.yaml and expected/<id>.<persona>.json). The verdict is its
own code: `score` (a number question passes when a figure in the reply is within tolerance; a
table falls back to the row counts), then, for a table, `replay_verdict`, which re-runs every
query the turn sent as its user and needs every sample row of the truth found by value and the
row count exactly equal. The replay goes through qsp-mod (replay.q), as surveillance's goes
through its gateway. -B: nothing is written into the surveillance repository.
"""
import argparse, asyncio, json, os, re, subprocess, sys, tempfile
from pathlib import Path

ap = argparse.ArgumentParser()
ap.add_argument("--surveillance", required=True)
ap.add_argument("--qsp", required=True)
ap.add_argument("--truth", required=True)
ap.add_argument("--rundir", required=True)
ap.add_argument("--db", default=None)
ap.add_argument("--policy", default=None)
o = ap.parse_args()
S = Path(os.path.expanduser(o.surveillance))
sys.path.insert(0, str(S / "src"))
from surveillance_ai_agent.evaluation.questions import load_questions, load_expected  # noqa: E402
from surveillance_ai_agent.evaluation.scoring import Outcome, score  # noqa: E402
from surveillance_ai_agent.evaluation.replay import replay_verdict, replay_queries  # noqa: E402

truth = Path(os.path.expanduser(o.truth))
qsp = os.path.expanduser(o.qsp)
db = o.db or f"{qsp}/examples/equities/largeequitiesdb"
policy = o.policy or f"{qsp}/examples/equities/policylargeequitiesdb"
questions = {q.id: q for q in load_questions(truth / "questions.yaml")}

recs = []
for f in sorted(Path(o.rundir).glob("h-*.json")):
    r = json.loads(Path(f).read_text())
    rows = []
    for c in r["calls"]:  # the rows each read returned, for the row-count fallback
        m = re.search(r'"rows":(\d+)', c.get("result") or "")
        if c["tool"] in ("query", "term") and c["ok"] and m:
            rows.append({"tool": c["tool"], "rows": int(m.group(1))})
    recs.append((r, rows))

# every distinct query, replayed once as its user
want = sorted({(r["persona"], q) for r, _ in recs for q in r["queries"] if q})
with tempfile.TemporaryDirectory() as d:
    fin, fout = os.path.join(d, "in.json"), os.path.join(d, "out.json")
    Path(fin).write_text(json.dumps([{"persona": p, "q": q} for p, q in want]))
    here = os.path.dirname(os.path.abspath(__file__))
    subprocess.run(["q", os.path.join(here, "replay.q"), "-qsp", qsp, "-db", db, "-policy", policy,
                    "-in", fin, "-out", fout, "-q"], stdin=subprocess.DEVNULL, check=True, cwd=d)
    replayed = {(x["persona"], x["q"]): x for x in json.loads(Path(fout).read_text())}


async def replay(q, persona):
    x = replayed[(persona, q)]
    if "error" in x:
        raise RuntimeError(x["error"])
    return x["rows"]


async def main():
    out = []
    for r, rows in recs:
        q = questions[r["id"]]
        exp = load_expected(truth / "expected", q.id, r["persona"])
        oc = Outcome(reply=r["answer"] or "", tool_calls=rows, error=r["stderr"] or None)
        s = score(q, exp, oc)
        correct, reason = s.correct, s.reason
        if exp is not None and not oc.error:
            rec = {"persona": r["persona"], "queries": [{"query": x} for x in r["queries"]]}
            v, _ = await replay_verdict(q, exp, rec, replay)
            if v is not None:
                correct, reason = v.correct, v.reason
        out.append({"id": q.id, "kind": q.kind, "correct": correct, "reason": reason, "turns": r["turns"],
                    "seconds": r["seconds"], "cost": r["cost"], "usage": r["usage"], "refused": r["refused"]})
        print(f"{q.id:5} {'yes' if correct else 'NO ':3} {q.kind:7} {reason[:110]}")
    Path(os.path.join(o.rundir, "scored.json")).write_text(json.dumps(out, indent=1))
    print(f"\ncorrect: {sum(x['correct'] for x in out)}/{len(out)}")

asyncio.run(main())
