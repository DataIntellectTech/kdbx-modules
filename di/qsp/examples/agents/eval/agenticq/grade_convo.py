"""Grade agenticq's conversational replies exactly as the surveillance eval graded its own.

    SURV=~/projects/surveillance_ai_agent
    $SURV/.venv/bin/python -B eval/grade_convo.py --surveillance $SURV --rundir RUNDIR/convo

For each of the six acts, the checks are surveillance's own (scripts/demo_acts*.py), built from
the truth.json of its 21 Oct run of that act, and applied to our reply text. The judge is its
own too: the same system prompt and user prompt, a YES/NO answer, from gpt-5.5. A turn passes
when every check holds and the judge says YES, as in demo_ladder.py. -B: nothing is written into
the surveillance repository.
"""
import argparse, json, os, sys, urllib.request
from pathlib import Path

ap = argparse.ArgumentParser()
ap.add_argument("--surveillance", required=True)
ap.add_argument("--rundir", required=True)
ap.add_argument("--model", default="gpt-5.5")
ap.add_argument("--url", default="https://api.openai.com/v1/chat/completions", help="a Chat Completions endpoint: OpenAI, or a router such as OpenRouter (with --model openai/gpt-5.5)")
ap.add_argument("--key-env", default="OPENAI_API_KEY", help="the environment variable holding the key")
ap.add_argument("--checks-only", action="store_true", help="apply the checks only, without the judge (no model calls)")
o = ap.parse_args()
S = os.path.expanduser(o.surveillance)
sys.path[:0] = [os.path.join(S, "scripts"), os.path.join(S, "src")]
import demo_acts  # noqa: E402
import demo_ladder  # noqa: E402

RUNS = {  # the act -> surveillance's 21 Oct run of it, the one its 42/42 counts
    "correlation": "2026-10-21-1712-correlation", "investigation": "2026-10-21-1713-investigation",
    "markout": "2026-10-21-1812-markout", "book": "2026-10-21-1928-book",
    "boundary": "2026-10-21-1931-boundary", "complex": "2026-10-21-1933-complex",
}
acts = {}
for v in demo_acts.ACTS.values():
    for a in (v if isinstance(v, (list, tuple)) else [v]):
        acts[a.name] = a
for a in getattr(demo_acts, "EXTRA_ACTS", []) or []:
    acts.setdefault(a.name, a)
if len(acts) < 6:
    import demo_acts_extra
    for x in vars(demo_acts_extra).values():
        for a in (x if isinstance(x, (list, tuple)) else [x]):
            if isinstance(a, demo_acts.Act):
                acts.setdefault(a.name, a)

key = os.environ.get(o.key_env, "")


def judge(question, truth, reply):
    body = {"model": o.model, "max_completion_tokens": 2000, "messages": [
        {"role": "system", "content": demo_ladder._JUDGE_SYSTEM},
        {"role": "user", "content": f"Question: {question}\nTrue answer: {truth}\nReply:\n{reply[:6000]}\n\nSame conclusion?"}]}
    req = urllib.request.Request(o.url, data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json", "Authorization": f"Bearer {key}"})
    r = json.loads(urllib.request.urlopen(req, timeout=300).read())
    v = (r["choices"][0]["message"].get("content") or "").strip().upper()
    return True if v.startswith("YES") else False if v.startswith("NO") else None


rows = []
for name, run in RUNS.items():
    f = os.path.join(o.rundir, name + ".json")
    if not os.path.exists(f):
        continue
    truth = json.loads(Path(os.path.join(S, "documentation", "runs", run, "truth.json")).read_text())
    tc = acts[name].checks(truth)
    got = {t["turn"]: t for t in json.loads(Path(f).read_text())["turns"]}
    for i, (checks, truth_text) in enumerate(tc, 1):
        t = got.get(i)
        if not t:
            continue
        reply = t["reply"] or ""
        passed = {label: bool(fn(reply)) for label, fn in checks}
        j = None if o.checks_only else (judge(t["question"], truth_text, reply) if reply else False)
        ok = all(passed.values()) and (j is True or (o.checks_only and bool(reply)))
        rows.append({"id": name, "turn": i, "question": t["question"], "correct": ok, "checks": passed, "judge": j,
                     "cost": t["cost"], "seconds": t["seconds"], "refused": t["refused"], "turns": t["turns"], "usage": t["usage"]})
        print(f"{name:14} {i}  {'PASS' if ok else 'FAIL'}  judge={j}  {passed}" + ("" if reply else "  (no reply)"), flush=True)
Path(os.path.join(o.rundir, "checked.json" if o.checks_only else "graded.json")).write_text(json.dumps(rows, indent=1))
print(f"\n{'checks passed' if o.checks_only else 'correct'}: {sum(r['correct'] for r in rows)}/{len(rows)}")
