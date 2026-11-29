"""Zoomed crops of lint hits, for checking the rules by eye.

  crops.py DATA_DIR OUT_DIR SET/PIECE ENGINE [RULE] [N] [--box=l,t,r,b]
Writes a crops list and runs js/shoot.js --crops on it.
"""

import json
import subprocess
import sys
from pathlib import Path

data, out = Path(sys.argv[1]), Path(sys.argv[2])
piece, engine = sys.argv[3], sys.argv[4]
args = [a for a in sys.argv[5:] if not a.startswith("--")]
opts = dict(a[2:].split("=", 1) for a in sys.argv[5:] if a.startswith("--"))
rule = args[0] if args else None
n = int(args[1]) if len(args) > 1 else 6
set_name, name = piece.split("/")
lint_file = data / set_name / name / f"lint.{engine}.json"
hits = json.loads(lint_file.read_text()) if lint_file.exists() else []
crops = []
def bar_box(engine, bars, pad=1.5):
    """x-range of written bars [a, b] in an engine's ribbon, from its noteheads."""
    d = data / set_name / name
    a, b = bars
    if engine == "verovio":
        notes = json.loads((d / "verovio.json").read_text())["notes"]
        ids = {n["id"] for n in notes if a <= n["bar"] <= b}
        ink = json.loads((d / "verovio.ink.json").read_text())["ink"]
        xs = [i["b"][0] for i in ink if i["k"] == "notehead" and i.get("nid") in ids] + \
             [i["b"][2] for i in ink if i["k"] == "notehead" and i.get("nid") in ids]
        ys = [i["b"][1] for i in ink] + [i["b"][3] for i in ink]
    else:
        j = json.loads((d / f"{engine}.json").read_text())
        xs = [n["x"] for n in j["notes"] if a <= n["bar"] <= b and "x" in n]
        ys = [i["b"][1] for i in j["ink"]] + [i["b"][3] for i in j["ink"]]
    return [min(xs) - pad, min(ys) - 0.5, max(xs) + pad + 1.5, max(ys) + 0.5]


if "bars" in opts:
    a, b = (int(v) for v in opts["bars"].split(","))
    for eng in opts.get("engines", "portee,verovio").split(","):
        try:
            hits_e = json.loads((data / set_name / name / f"lint.{eng}.json").read_text())
            box = bar_box(eng, (a, b))
        except Exception as e:
            print("skip", eng, e)
            continue
        if "ybox" in opts:
            y0, y1 = (float(v) for v in opts["ybox"].split(","))
            box[1], box[3] = y0, y1
        crops.append({"set": set_name, "piece": name, "engine": eng, "box": box, "hits": hits_e,
                      "out": str(out / f"{name}_bars{a}-{b}_{eng}.png"), "px": float(opts.get("px", 14))})
elif "box" in opts:
    box = [float(v) for v in opts["box"].split(",")]
    crops.append({"set": set_name, "piece": name, "engine": engine, "box": box, "hits": hits,
                  "out": str(out / f"{name}_{engine}_box.png"), "px": float(opts.get("px", 20))})
else:
    sel = [h for h in hits if rule in (None, "all", h["rule"])][:n]
    for i, h in enumerate(sel):
        b = h["box"]
        cx, cy = (b[0] + b[2]) / 2, (b[1] + b[3]) / 2
        box = [cx - 7, cy - 5, cx + 7, cy + 5]
        crops.append({"set": set_name, "piece": name, "engine": engine, "box": box, "hits": [h],
                      "out": str(out / f"{name}_{engine}_{h['rule']}_{i}.png"), "px": float(opts.get("px", 24))})
        print(i, h["rule"], h["a"], h["b"], h["box"])
lst = out / "crops.json"
out.mkdir(parents=True, exist_ok=True)
lst.write_text(json.dumps(crops))
subprocess.run(["node", str(Path(__file__).resolve().parent.parent / "js/shoot.js"), str(data), str(out), f"--crops={lst}"],
               check=True, capture_output=True)
if "montage" in opts and crops:
    subprocess.run(["magick", "montage", *[c["out"] for c in crops], "-tile", opts.get("tile", "4x"), "-geometry", "+4+4",
                    "-background", "#888", opts["montage"]], check=True)
    print("montage", opts["montage"])
