"""Per corpus set and engine, the numbers of the summary and the gate:
import failures, written and played mismatches, markings, collision spots,
and the compared spots of the engraving quality, with the pieces that have
none."""

from collections import Counter, defaultdict

import quality


def written_total(e):
    w = e.get("written") or {}
    if "confirmed" in w:
        return w["confirmed"]["total"], w["confirmed"]["kinds"]
    m = w.get("music21") or {}
    return m.get("total", 0), m.get("kinds", {})


def ref_played(piece):
    v = piece["engines"].get("verovio", {}).get("played") or {}
    return v.get("music21") if isinstance(v, dict) else None


def played_status(e, piece):
    """(bar-relative mismatches or None when the refs disagree, absolute
    timing mismatches or None, bar order wrong or None)."""
    p = e.get("played") or {}
    if not isinstance(p, dict) or "error" in p:
        return ("n/a", "n/a", "n/a")
    vm = ref_played(piece)
    ref = p.get("verovio")
    if not ref or not vm:
        return (None, None, None)
    ib_ok = vm.get("inBar") and vm["inBar"]["missing"] == 0 and vm["inBar"]["extra"] == 0
    abs_ok = vm["missing"] == 0 and vm["extra"] == 0 and vm.get("displaced", 0) == 0
    ib = (ref["inBar"]["missing"] + ref["inBar"]["extra"]) if ib_ok and ref.get("inBar") else None
    ab = (ref["missing"] + ref["extra"] + ref.get("displaced", 0)) if abs_ok else None
    bars = (not ref["barsEqual"]) if vm["barsEqual"] else None
    return (ib, ab, bars)


def summarize(res, engines):
    rows = {}
    for p in res["pieces"]:
        for name in engines:
            e = p["engines"].get(name) or {}
            r = rows.setdefault((p["set"], name), defaultdict(int, {"failures": [], "drop": Counter(), "extra": Counter(),
                                                                 "lint": Counter(), "wkinds": Counter()}))
            r["pieces"] += 1
            if not e.get("importOk") or not e.get("layoutOk"):
                r["failures"].append(p["piece"])
                continue
            t, kinds = written_total(e)
            r["written"] += t
            r["wkinds"].update(kinds)
            r["notes"] += e.get("notes", 0)
            if name != "verovio":
                ib, ab, bars = played_status(e, p)
                if ib is None:
                    r["ibDisputed"] += 1
                elif ib != "n/a":
                    r["played"] += ib
                    r["playedPieces"] += 1 if ib else 0
                if isinstance(ab, int):
                    r["timing"] += ab
                    r["timingPieces"] += 1 if ab else 0
                if bars is True:
                    r["barsWrong"] += 1
            else:
                vm = ref_played(p)
                if vm and vm.get("inBar"):
                    ib = vm["inBar"]["missing"] + vm["inBar"]["extra"]
                    r["played"] += ib
                    r["playedPieces"] += 1 if ib else 0
                    ab = vm["missing"] + vm["extra"] + vm.get("displaced", 0)
                    r["timing"] += ab
                    r["timingPieces"] += 1 if ab else 0
                    r["barsWrong"] += 0 if vm["barsEqual"] else 1
            for k, v in (e.get("marks") or {}).items():
                r["drop"][k] += v["dropped"]
                r["extra"][k] += v["extra"]
            r["lint"].update(e.get("lint") or {})
            if "quality" in e:
                r["quality"] = quality.merge(([r["quality"]] if "quality" in r else []) + [e["quality"]])
            elif name != "verovio":
                r["unmeasured"] += 1
    return rows
