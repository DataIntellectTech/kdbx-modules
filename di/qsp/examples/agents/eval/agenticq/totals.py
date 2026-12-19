"""Totals for one run of the 42: correctness from scored.json and graded.json, and the model's
calls, tokens, time and cost from the run's records: each answer's cost as it recorded it - what a
router such as OpenRouter billed, or the model's list price on its token counts.
    python3 -I eval/totals.py RUNDIR"""
import json, sys, os
from pathlib import Path
d = sys.argv[1]
S = json.loads(Path(os.path.join(d, "single", "scored.json")).read_text())
C = json.loads(Path(os.path.join(d, "convo", "graded.json")).read_text())
recs_skip = ("graded.json", "checked.json")
recs = [json.loads(Path(os.path.join(d, "single", x["id"] + ".json")).read_text()) for x in S]
for f in sorted(os.listdir(os.path.join(d, "convo"))):
    if f.endswith(".json") and f not in ("graded.json", "checked.json"):
        recs += json.loads(Path(os.path.join(d, "convo", f)).read_text())["turns"]
u = lambda k: sum(r["usage"][k] for r in recs)
pt, ct, ot = u("prompt_tokens"), u("cached_tokens"), u("completion_tokens")
cost = sum(r["cost"] for r in recs)  # as each answer recorded it: billed, or gpt-5.5 list price
out = {"correct": sum(x["correct"] for x in S) + sum(x["correct"] for x in C), "single": sum(x["correct"] for x in S),
       "convo": sum(x["correct"] for x in C), "n": len(S) + len(C), "model_calls": u("calls"),
       "tool_calls": sum(len(r["tools"]) for r in recs), "refused": sum(r["refused"] for r in recs),
       "seconds": round(sum(r["seconds"] for r in recs), 1), "prompt_tokens": pt, "cached_tokens": ct,
       "output_tokens": ot, "reasoning_tokens": sum(r["usage"].get("reasoning_tokens", 0) for r in recs), "cost": round(cost, 2), "wrong": [x["id"] for x in S if not x["correct"]] +
       [f"{x['id']}-{x['turn']}" for x in C if not x["correct"]]}
print(json.dumps(out, indent=1))
Path(os.path.join(d, "totals.json")).write_text(json.dumps(out, indent=1))
