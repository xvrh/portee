"""Engraving quality, ours against Verovio, on what a reader sees: the room
after each note, the length of each stem, the slant of each beam and the arch
of each slur. Both are read from their drawn ink by the same code and matched
note by note, so each number compares one spot of the music with itself.

All lengths are in staff spaces. Bars count from 1 in file order.
"""

from collections import defaultdict
from fractions import Fraction
from math import hypot
from statistics import mean, median

# A beam rising less than this from end to end reads as level.
LEVEL = 0.1
# Stem lengths further apart than this read as different.
STEM_SEEN = 0.5

DURATIONS = {
    Fraction(4): "whole", Fraction(3): "half.", Fraction(2): "half", Fraction(3, 2): "quarter.",
    Fraction(1): "quarter", Fraction(3, 4): "8th.", Fraction(1, 2): "8th", Fraction(3, 8): "16th.",
    Fraction(1, 4): "16th", Fraction(1, 8): "32nd", Fraction(1, 16): "64th",
    Fraction(2, 3): "quarter triplet", Fraction(1, 3): "8th triplet", Fraction(1, 6): "16th triplet",
}


# ------------------------------------------------------------------ one engine

def union(boxes):
    boxes = list(boxes)
    return [min(b[0] for b in boxes), min(b[1] for b in boxes),
            max(b[2] for b in boxes), max(b[3] for b in boxes)]


def mid_y(item):
    return (item["b"][1] + item["b"][3]) / 2


class Beam:
    def __init__(self, item):
        pts = sorted(item["p"])
        left, right = pts[:2], pts[-2:]
        self.x0, self.x1 = left[0][0], right[-1][0]
        self.top = (min(p[1] for p in left), min(p[1] for p in right))
        self.bottom = (max(p[1] for p in left), max(p[1] for p in right))
        self.box = item["b"]

    def at(self, edge, x):
        t = (x - self.x0) / (self.x1 - self.x0) if self.x1 > self.x0 else 0
        return edge[0] + (edge[1] - edge[0]) * min(1, max(0, t))

    def rise(self):
        """How far it climbs from its left end to its right end."""
        return (self.top[0] + self.bottom[0] - self.top[1] - self.bottom[1]) / 2


def beams_on(beams, x, tip, up):
    """The beams a stem at [x] ending at [tip] carries: none, or the one at
    its tip and the inner ones."""
    inward = 1 if up else -1
    near = []
    for k, b in enumerate(beams):
        if b.x0 - 0.15 <= x <= b.x1 + 0.15:
            depth = inward * ((b.at(b.top, x) + b.at(b.bottom, x)) / 2 - tip)
            if -0.4 <= depth <= 2.5:
                near.append((depth, k))
    return [k for _, k in near] if near and min(d for d, _ in near) <= 0.6 else []


def heads_on(heads, x, top, bottom):
    """The heads a stem from [top] to [bottom] at [x] touches."""
    return [h for h in heads
            if min(abs(h["b"][0] - x), abs(h["b"][2] - x)) < 0.3 and top - 0.6 <= mid_y(h) <= bottom + 0.6]


def stems_of(ink, heads, beams):
    """Every stem with the heads on it. A beamed stem ends at its beam's
    outer edge, wherever inside the beam the engine stops the line. A note
    whose head another voice's covers is not drawn: its stem keeps its id and
    hangs on the head there is."""
    by_owner = defaultdict(list)
    for h in heads:
        by_owner[h.get("o")].append(h)
    out = []
    for s in ink:
        if s["k"] != "stem":
            continue
        x = (s["p"][0][0] + s["p"][1][0]) / 2
        top, bottom = sorted((s["p"][0][1], s["p"][1][1]))
        own = by_owner.get(s.get("o"))
        on = heads_on(own or heads, x, top, bottom)
        if not on:
            continue
        ys = [mid_y(h) for h in on]
        up = mean(ys) > (top + bottom) / 2
        tip = top if up else bottom
        carried = beams_on(beams, x, tip, up)
        if carried:
            edges = [beams[k].at(beams[k].top if up else beams[k].bottom, x) for k in carried]
            tip = min(edges) if up else max(edges)
        out.append({"notes": {h["nid"] for h in on} if own else {s.get("o")},
                    "up": up, "length": abs(tip - (min(ys) if up else max(ys))),
                    "beams": carried, "box": union([h["b"] for h in on] + [[x, min(tip, top), x, max(tip, bottom)]])})
    return out


def beam_groups(beams, stems):
    """The beams that share stems, each with its stems and the slant of its
    longest beam."""
    parent = list(range(len(beams)))

    def root(k):
        while parent[k] != k:
            k = parent[k] = parent[parent[k]]
        return k

    for s in stems:
        for k in s["beams"][1:]:
            parent[root(k)] = root(s["beams"][0])
    members = defaultdict(list)
    for i, s in enumerate(stems):
        if s["beams"]:
            members[root(s["beams"][0])].append(i)
    out = []
    for group, on in members.items():
        if len(on) < 2:
            continue
        own = [b for k, b in enumerate(beams) if root(k) == group]
        primary = max(own, key=lambda b: b.x1 - b.x0)
        out.append({"stems": frozenset(on), "rise": primary.rise(),
                    "box": union([b.box for b in own] + [stems[i]["box"] for i in on])})
    return out


def arch(points):
    """How far a curve stands off the line between its ends, and whether it
    bulges above that line."""
    a, b = sorted((points[0], points[-1]))
    dx, dy = b[0] - a[0], b[1] - a[1]
    length = hypot(dx, dy) or 1
    off = max((((p[1] - a[1]) * dx - (p[0] - a[0]) * dy) / length for p in points), key=abs)
    return abs(off), off < 0


class Drawn:
    """One engine's ink of one piece, read into heads, stems, beams and slurs."""

    def __init__(self, ink, slurs, grace_ids=frozenset()):
        heads = [i for i in ink if i["k"] == "notehead" and i.get("nid")
                 and not i.get("grace") and i["nid"] not in grace_ids]
        self.heads = {h["nid"]: h for h in heads}
        beams = [Beam(i) for i in ink if i["k"] == "beam" and len(i.get("p") or ()) >= 4]
        self.stems = stems_of(ink, heads, beams)
        self.beams = beam_groups(beams, self.stems)
        # A note whose head another voice's covers is drawn by its stem alone.
        drawn = {n: s["box"] for s in self.stems for n in s["notes"]}
        drawn.update({n: h["b"] for n, h in self.heads.items()})
        curves = {i.get("m"): i for i in ink if i["k"] == "slur"}
        self.slurs = []
        for s in slurs:
            item = curves.get(s["id"])
            start, end = set(s["from"]) & drawn.keys(), set(s["to"]) & drawn.keys()
            if item and start and end:
                height, above = arch(item.get("cl") or item["p"])
                self.slurs.append({"from": set(s["from"]), "to": set(s["to"]), "height": height, "above": above,
                                   "box": union([drawn[n] for n in start | end] + [item["b"]])})


# ------------------------------------------------------------------ matching

def pair_notes(ours, theirs):
    """{our note id: Verovio's} for the notes both read: by bar, onset, staff,
    pitch and duration, which tells two voices on one head apart; then without
    the duration; then without the staff, as Verovio files a note that crosses
    staves under its voice's. A note Verovio gives no pitch, percussion, goes
    by its place. A note the two read differently stays alone."""
    pairs, taken = {}, set()

    def at(n):
        return n["bar"], Fraction(n["on"]), n["grace"]

    passes = (
        (lambda n: (*at(n), n["staff"], n["midi"], Fraction(n["dur"])), theirs),
        (lambda n: (*at(n), n["staff"], n["midi"]), theirs),
        (lambda n: (*at(n), n["midi"]), theirs),
        (lambda n: (*at(n), n["staff"]), [n for n in theirs if n["midi"] is None]),
    )
    for key, candidates in passes:
        pool = defaultdict(list)
        for n in candidates:
            if n["id"] not in taken:
                pool[key(n)].append(n["id"])
        for n in sorted(ours, key=lambda n: n["midi"] or 0):
            if n["id"] not in pairs and pool[key(n)]:
                pairs[n["id"]] = pool[key(n)].pop(0)
                taken.add(pairs[n["id"]])
    return pairs


def spacing(notes, pairs, ours, vrv):
    """The distance from one onset of a bar to the next, where the shortest
    note starting at the first ends at the second: the room that duration got."""
    bars = defaultdict(lambda: defaultdict(list))
    for n in notes:
        a, b = ours.heads.get(n["id"]), vrv.heads.get(pairs.get(n["id"]))
        if a and b and not n["grace"]:
            bars[n["bar"]][Fraction(n["on"])].append((Fraction(n["dur"]), a, b))
    out = []
    for bar, slices in sorted(bars.items()):
        onsets = sorted(slices)
        for t, u in zip(onsets, onsets[1:]):
            if min(d for d, _, _ in slices[t]) != u - t:
                continue
            gap = [median(h[i]["b"][0] for h in slices[u]) - median(h[i]["b"][0] for h in slices[t])
                   for i in (1, 2)]
            if gap[1] <= 0:
                continue
            box = [union(h[i]["b"] for h in slices[t] + slices[u]) for i in (1, 2)]
            out.append({"bar": bar + 1, "dur": str(u - t), "ours": round(gap[0], 3), "vrv": round(gap[1], 3),
                        "box": box[0], "vbox": box[1]})
    return out


def match_stems(ours, vrv, back):
    """{index of our stem: index of Verovio's} through the notes on them."""
    by_note = {back[n]: i for i, s in enumerate(vrv.stems) for n in s["notes"] if n in back}
    out = {}
    for i, s in enumerate(ours.stems):
        found = next((by_note[n] for n in s["notes"] if n in by_note), None)
        if found is not None:
            out[i] = found
    return out


def compared(bar_of, a, b, key, **extra):
    return {"bar": bar_of, "ours": round(a[key], 3), "vrv": round(b[key], 3),
            "box": a["box"], "vbox": b["box"], **extra}


def stems(ours, vrv, matched, bar_of):
    """The stems on the same notes in both, and how many of each engine's have
    no such counterpart."""
    out = []
    for i, j in matched.items():
        a, b = ours.stems[i], vrv.stems[j]
        out.append(compared(bar_of(a["notes"]), a, b, "length", up=a["up"], flipped=a["up"] != b["up"]))
    return out, [len(ours.stems) - len(out), len(vrv.stems) - len(set(matched.values()))]


def beams(ours, vrv, matched, bar_of):
    """Beam groups over the same stems in both, and how many of each engine's
    have no such counterpart."""
    theirs = {g["stems"]: g for g in vrv.beams}
    out = []
    for g in ours.beams:
        other = theirs.pop(frozenset(matched.get(i) for i in g["stems"]), None)
        if other:
            out.append(compared(bar_of(ours.stems[min(g["stems"])]["notes"]), g, other, "rise"))
    return out, [len(ours.beams) - len(out), len(theirs)]


def slurs(ours, vrv, back, bar_of):
    """Slurs from and to the same notes in both, and how many of each
    engine's have no such counterpart."""
    left = [(s, {back.get(n) for n in s["from"]}, {back.get(n) for n in s["to"]}) for s in vrv.slurs]
    out = []
    for a in ours.slurs:
        for k, (b, start, end) in enumerate(left):
            if a["from"] & start and a["to"] & end:
                out.append(compared(bar_of(a["from"]), a, b, "height", up=a["above"],
                                    flipped=a["above"] != b["above"]))
                del left[k]
                break
    return out, [len(ours.slurs) - len(out), len(left)]


def extent(ink):
    """The width and height of everything drawn."""
    left, top, right, bottom = zip(*(i["b"] for i in ink))
    return max(right) - min(left), max(bottom) - min(top)


def measure(engine, verovio, verovio_ink):
    """Every compared spot of one piece, from the engine's and Verovio's
    results."""
    ours = Drawn(engine.get("ink") or [], engine.get("slurs") or [])
    vrv = Drawn(verovio_ink.get("ink") or [], verovio.get("slurs") or [], set(verovio.get("graceIds") or ()))
    notes = engine.get("notes") or []
    pairs = pair_notes(notes, verovio.get("notes") or [])
    back = {v: o for o, v in pairs.items()}
    bars = {n["id"]: n["bar"] + 1 for n in notes}

    def bar_of(ids):
        return min((bars[i] for i in ids if i in bars), default=0)

    matched = match_stems(ours, vrv, back)
    stem_rows, stems_alone = stems(ours, vrv, matched, bar_of)
    beam_rows, beams_alone = beams(ours, vrv, matched, bar_of)
    slur_rows, slurs_alone = slurs(ours, vrv, back, bar_of)
    return {"spacing": spacing(notes, pairs, ours, vrv), "stems": stem_rows, "beams": beam_rows,
            "slurs": slur_rows, "stemsUnmatched": stems_alone, "beamsUnmatched": beams_alone,
            "slursUnmatched": slurs_alone,
            "size": [[*extent(engine["ink"]), *extent(verovio_ink["ink"])]]}


# ------------------------------------------------------------------ numbers

def merge(pieces):
    """The compared spots of several pieces as one."""
    out = {k: [r for p in pieces for r in p[k]] for k in ("spacing", "stems", "beams", "slurs", "size")}
    for k in ("stemsUnmatched", "beamsUnmatched", "slursUnmatched"):
        out[k] = [sum(p[k][i] for p in pieces) for i in (0, 1)]
    return out


def spacing_off(row):
    """How far our room is from Verovio's, as a share of Verovio's."""
    return abs(row["ours"] / row["vrv"] - 1)


def direction(rise):
    return 0 if abs(rise) < LEVEL else 1 if rise > 0 else -1


def average(values, of=mean):
    values = list(values)
    return of(values) if values else None


def side_by_side(rows, size=abs):
    """How many spots, the typical size on each side and how far apart they
    are on average; None where there is nothing to compare."""
    return {"n": len(rows), "ours": average((size(r["ours"]) for r in rows), median),
            "vrv": average((size(r["vrv"]) for r in rows), median),
            "off": average(abs(r["ours"] - r["vrv"]) for r in rows)}


def numbers(q):
    """One piece's or one set's quality, measure by measure. A flipped stem or
    slur is counted, and left out of the lengths, whose two sides would not
    measure the same thing."""
    stems = side_by_side([r for r in q["stems"] if not r["flipped"]])
    stems["seen"] = sum(abs(r["ours"] - r["vrv"]) > STEM_SEEN for r in q["stems"] if not r["flipped"])
    stems["flipped"] = sum(r["flipped"] for r in q["stems"])
    stems["n"] = len(q["stems"])
    stems["unmatched"] = q["stemsUnmatched"]
    beams = side_by_side(q["beams"])
    beams["otherWay"] = sum(direction(r["ours"]) != direction(r["vrv"]) for r in q["beams"])
    beams["unmatched"] = q["beamsUnmatched"]
    slurs = side_by_side([r for r in q["slurs"] if not r["flipped"]])
    slurs["flipped"] = sum(r["flipped"] for r in q["slurs"])
    slurs["unmatched"] = q["slursUnmatched"]
    slurs["n"] = len(q["slurs"])
    spacing = {"n": len(q["spacing"]), "off": average(100 * spacing_off(r) for r in q["spacing"]),
               "ratio": average((r["ours"] / r["vrv"] for r in q["spacing"]), median)}
    size = {}
    for name, at in (("width", 0), ("height", 1)):
        ratios = [r[at] / r[at + 2] for r in q["size"]]
        size[name] = average(ratios, median)
        size[f"{name}Over"] = average(100 * max(0, r - 1) for r in ratios)
    return {"spacing": spacing, "stems": stems, "beams": beams, "slurs": slurs, "size": size}


def per_duration(q):
    """{duration name: (how many, our median room, Verovio's)} for the note
    values and triplets, longest first."""
    by = defaultdict(list)
    for r in q["spacing"]:
        by[Fraction(r["dur"])].append(r)
    return {DURATIONS[d]: (len(rows), median(r["ours"] for r in rows), median(r["vrv"] for r in rows))
            for d, rows in sorted(by.items(), reverse=True) if d in DURATIONS}


def gated(q):
    """The gate's numbers, whole and lower is better: spacing in percent,
    lengths in hundredths of a staff space, the rest counts. A stem, beam or
    slur only one engine draws is counted, so that none leaves the means
    unseen."""
    n = numbers(q)

    def whole(value, scale=1):
        return 0 if value is None else round(value * scale)

    return {
        "spacingOff": whole(n["spacing"]["off"]),
        "stemOff": whole(n["stems"]["off"], 100),
        "stemsFlipped": n["stems"]["flipped"],
        "beamOff": whole(n["beams"]["off"], 100),
        "slurOff": whole(n["slurs"]["off"], 100),
        "slursFlipped": n["slurs"]["flipped"],
        "stemsUnmatched": sum(n["stems"]["unmatched"]),
        "beamsUnmatched": sum(n["beams"]["unmatched"]),
        "slursUnmatched": sum(n["slurs"]["unmatched"]),
        "taller": whole(n["size"]["heightOver"]),
        "wider": whole(n["size"]["widthOver"]),
    }


# ------------------------------------------------------------------ worst spots

# Each kind of difference: its measure, which rows count, how bad one is, and
# from how bad a reader would see it.
WORST = {
    "spacing": ("spacing", lambda r: True, spacing_off, 0.25),
    "stem length": ("stems", lambda r: not r["flipped"], lambda r: abs(r["ours"] - r["vrv"]), STEM_SEEN),
    "stem direction": ("stems", lambda r: r["flipped"], lambda r: r["ours"], 0),
    "beam slant": ("beams", lambda r: True, lambda r: abs(r["ours"] - r["vrv"]), 0.3),
    "slur height": ("slurs", lambda r: not r["flipped"], lambda r: abs(r["ours"] - r["vrv"]), 0.5),
    "slur side": ("slurs", lambda r: r["flipped"], lambda r: r["vrv"], 0),
}


def spots_in(q, kind):
    """The spots of one piece where a difference of [kind] shows, worst
    first."""
    measure_of, counts, badness, seen = WORST[kind]
    return sorted((r for r in q[measure_of] if counts(r) and badness(r) > seen), key=lambda r: -badness(r))


def worst(pieces, n=6):
    """For each kind of difference, the [n] pieces where one spot differs
    most, each with that spot. [pieces] is (set, piece, quality) triples."""
    out = {}
    for kind, (_, _, badness, _) in WORST.items():
        spots = [{"set": set_name, "piece": piece, "row": found[0]}
                 for set_name, piece, q in pieces if (found := spots_in(q, kind))]
        out[kind] = sorted(spots, key=lambda s: -badness(s["row"]))[:n]
    return out


def crop_file(kind, index, engine):
    return f"{kind.replace(' ', '-')}-{index}-{engine}.png"


def crops(spots, name):
    """The crop list of js/shoot.js for those spots, [name]'s and Verovio's,
    with each crop's file name."""
    out = []
    for kind, found in spots.items():
        for i, s in enumerate(found):
            for engine, key in ((name, "box"), ("verovio", "vbox")):
                box = s["row"][key]
                cx, half = (box[0] + box[2]) / 2, max(7, (box[2] - box[0]) / 2 + 3)
                out.append({"set": s["set"], "piece": s["piece"], "engine": engine, "px": 10,
                            "box": [cx - half, box[1] - 3, cx + half, box[3] + 3],
                            "file": crop_file(kind, i, engine)})
    return out
