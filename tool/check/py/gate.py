"""Fails when the engine got worse on any corpus set: OUT/results.json against
baseline.json. Lower is better for every number; a number that drops is
locked in with --update.

  gate.py OUT_DIR [--update]
"""

import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from quality import gated  # noqa: E402
from totals import summarize  # noqa: E402

ENGINE = "portee"
METRICS = ("failures", "written", "played", "timing", "barsWrong", "dropped", "extra", "collisions",
           "unmeasured", "spacingOff", "stemOff", "stemsFlipped", "beamOff", "slurOff", "slursFlipped",
           "stemsUnmatched", "beamsUnmatched", "slursUnmatched", "taller", "wider")

out = Path(sys.argv[1])
baseline_path = Path(__file__).parent.parent / "baseline.json"
res = json.loads((out / "results.json").read_text())

current = {}
for (s, name), r in sorted(summarize(res, res["engines"] + ["verovio"]).items()):
    if name != ENGINE:
        continue
    current[s] = {
        "failures": len(r["failures"]),
        "written": r["written"],
        "played": r["played"],
        "timing": r["timing"],
        "barsWrong": r["barsWrong"],
        "dropped": sum(r["drop"].values()),
        "extra": sum(r["extra"].values()),
        "collisions": sum(r["lint"].values()),
        "unmeasured": r["unmeasured"],
        **(gated(r["quality"]) if "quality" in r else {}),
    }

if "--update" in sys.argv:
    baseline_path.write_text(json.dumps(current, indent=2, sort_keys=True) + "\n")
    print(f"baseline updated: {baseline_path}")
    sys.exit(0)

if not baseline_path.exists():
    sys.exit(f"no {baseline_path.name} yet: run gate.py --update after a full run")
baseline = json.loads(baseline_path.read_text())
worse, better = [], []
for s in sorted(set(baseline) | set(current)):
    for m in METRICS:
        was, now = baseline.get(s, {}).get(m, 0), current.get(s, {}).get(m, 0)
        if now > was:
            worse.append(f"{s}: {m} {was} -> {now}")
        elif now < was:
            better.append(f"{s}: {m} {was} -> {now}")
for line in better:
    print(f"better  {line}")
for line in worse:
    print(f"WORSE   {line}")
if worse:
    sys.exit(1)
print("gate: nothing got worse" + (" (lock the gains in with gate.py --update)" if better else ""))
