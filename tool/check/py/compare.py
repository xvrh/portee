"""Compares every engine with the references, piece by piece.

  compare.py DATA_DIR OUT_DIR [--engines=portee]

Reads, per piece folder: source.json (raw-XML counts, music21 notes),
verovio.json + verovio.ink.json (Verovio), <engine>.json (each Dart engine).
Writes OUT_DIR/results.json, OUT_DIR/crops/{spots,list}.json (the spots where
the engraving differs most, and what js/shoot.js crops of them) and, per
piece and engine, lint.<engine>.json (the collision hits, for the contact
sheet's outlines).
"""

import json
import sys
from collections import Counter, defaultdict
from fractions import Fraction
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import quality  # noqa: E402

data, outdir = Path(sys.argv[1]), Path(sys.argv[2])
opts = dict(a[2:].split("=", 1) for a in sys.argv[3:] if a.startswith("--"))
ENGINES = opts.get("engines", "portee").split(",")
ALL = ENGINES + ["verovio"]

NOTE_INK = {"notehead", "stem", "flag", "accidental", "dot", "rest", "beam", "ledger"}
TEXT = {"lyric", "chordSymbol", "tempo", "text"}
MARK_KINDS = ["slur", "tie", "dynamics", "hairpin", "staccato", "accent", "tenuto", "marcato",
              "staccatissimo", "fermata", "breath", "ornament", "lyric", "verses", "chordSymbol",
              "tempo", "text", "volta", "repeat", "clefChange", "keyChange", "timeChange", "tuplet", "grace"]


def load(p):
    try:
        return json.loads(p.read_text())
    except Exception:
        return None


# ------------------------------------------------------------------ notes

def key(n):
    return (n["bar"], Fraction(n["on"]), n["midi"], bool(n["grace"]))


def multiset(notes):
    c = Counter()
    for n in notes:
        if n.get("midi") is not None:
            c[key(n)] += 1
    return c


def pair(a, b):
    """Pairs notes of a and b with equal keys; returns pairs and leftovers."""
    by = defaultdict(list)
    for n in b:
        if n.get("midi") is not None:
            by[key(n)].append(n)
    pairs, left_a = [], []
    for n in a:
        if n.get("midi") is None:
            continue
        lst = by.get(key(n))
        if lst:
            pairs.append((n, lst.pop(0)))
        else:
            left_a.append(n)
    left_b = [n for lst in by.values() for n in lst]
    return pairs, left_a, left_b


def classify(left_e, left_r):
    """Names leftover differences: pitch, octave, onset, missing, extra."""
    kinds = Counter()
    examples = []
    e_by = defaultdict(list)
    for n in left_e:
        e_by[(n["bar"], Fraction(n["on"]), n["grace"])].append(n)
    rest_r = []
    for r in left_r:
        lst = e_by.get((r["bar"], Fraction(r["on"]), r["grace"]))
        if lst:
            e = min(lst, key=lambda x: abs(x["midi"] - r["midi"]))
            lst.remove(e)
            k = "octave" if (e["midi"] - r["midi"]) % 12 == 0 else "pitch"
            kinds[("grace-" if r["grace"] else "") + k] += 1
            examples.append((k, r, e))
        else:
            rest_r.append(r)
    rest_e = [n for lst in e_by.values() for n in lst]
    e_by2 = defaultdict(list)
    for n in rest_e:
        e_by2[(n["bar"], n["midi"], n["grace"])].append(n)
    for r in rest_r:
        lst = e_by2.get((r["bar"], r["midi"], r["grace"]))
        if lst:
            e = lst.pop(0)
            kinds[("grace-" if r["grace"] else "") + "onset"] += 1
            examples.append(("onset", r, e))
        else:
            kinds[("grace-" if r["grace"] else "") + "missing"] += 1
            examples.append(("missing", r, None))
    for lst in e_by2.values():
        for e in lst:
            kinds[("grace-" if e["grace"] else "") + "extra"] += 1
            examples.append(("extra", None, e))
    return kinds, examples


def compare_written(e_notes, m_notes, v_notes):
    """Engine against the two references. A difference counts as confirmed
    when music21 and Verovio agree on that note and the engine does not."""
    m_set, v_set = multiset(m_notes), multiset(v_notes)
    disputed = {k for k in set(m_set) | set(v_set) if m_set[k] != v_set[k]}
    out = {}
    for ref_name, ref in (("music21", m_notes), ("verovio", v_notes)):
        pairs, le, lr = pair(e_notes, ref)
        kinds, _ = classify(le, lr)
        for en, rn in pairs:
            if not en["grace"] and Fraction(en["dur"]) != Fraction(rn["dur"]):
                kinds["duration"] += 1
            if bool(en["tie"]) != bool(rn["tie"]):
                kinds["tie"] += 1
        out[ref_name] = {"matched": len(pairs), "kinds": dict(kinds), "total": sum(kinds.values())}
    e_ok = [n for n in e_notes if n.get("midi") is not None and key(n) not in disputed]
    m_ok = [n for n in m_notes if key(n) not in disputed]
    v_by = defaultdict(list)
    for n in v_notes:
        v_by[key(n)].append(n)
    pairs, le, lr = pair(e_ok, m_ok)
    kinds, examples = classify(le, lr)
    for en, rn in pairs:
        vn = v_by.get(key(rn), [None])[0]
        if not en["grace"] and Fraction(en["dur"]) != Fraction(rn["dur"]) and (vn is None or Fraction(vn["dur"]) == Fraction(rn["dur"])):
            kinds["duration"] += 1
            examples.append(("duration", rn, en))
        if bool(en["tie"]) != bool(rn["tie"]) and (vn is None or bool(vn["tie"]) == bool(rn["tie"])):
            kinds["tie"] += 1
            examples.append(("tie", rn, en))
    not_drawn = [n for n in e_notes if n.get("drawn") is False]
    if not_drawn:
        kinds["notDrawn"] += len(not_drawn)
        examples += [("notDrawn", None, n) for n in not_drawn[:5]]
    out["confirmed"] = {"kinds": dict(kinds), "total": sum(kinds.values()),
                        "disputedKeys": len(disputed),
                        "examples": [{"kind": k, "ref": r, "engine": e} for k, r, e in examples[:12]]}
    return out


def in_bar_diff(a, b):
    """Played bars in order, each note by (played bar, onset in that bar,
    pitch): what is played when, independent of how long each bar lasts."""
    if a is None or b is None:
        return None
    ca = Counter((x[0], Fraction(x[1]), x[2]) for x in a)
    cb = Counter((x[0], Fraction(x[1]), x[2]) for x in b)
    miss = sorted((cb - ca).elements())
    pool = defaultdict(list)
    for o, on, m in sorted((ca - cb).elements()):
        pool[(o, m)].append(on)
    missing = shifted = 0
    first = []
    for o, on, m in miss:
        near = [x for x in pool[(o, m)] if abs(x - on) <= Fraction(1, 4)]
        if near:
            pool[(o, m)].remove(min(near, key=lambda x: abs(x - on)))
            shifted += 1
        else:
            missing += 1
            if len(first) < 4:
                first.append([o, str(on), m])
    return {"missing": missing, "extra": sum(len(v) for v in pool.values()), "shifted": shifted, "firstMissing": first}


def compare_played(e, refs):
    out = {}
    if not e or not e.get("attacks"):
        return {"error": "no played timeline"}
    ea = Counter((Fraction(a[0]), a[1]) for a in e["attacks"])
    for name, r in refs.items():
        if not r or not r.get("attacks"):
            out[name] = None
            continue
        ra = Counter((Fraction(a[0]), a[1]) for a in r["attacks"])
        miss = sorted((ra - ea).elements())
        extr = sorted((ea - ra).elements())
        shifted = displaced = 0
        pool = defaultdict(list)
        for on, m in extr:
            pool[m].append(on)
        rest_miss = []
        for on, m in miss:
            near = [x for x in pool[m] if abs(x - on) <= 4]
            if near:
                x = min(near, key=lambda x: abs(x - on))
                pool[m].remove(x)
                if abs(x - on) <= Fraction(1, 4):
                    shifted += 1
                else:
                    displaced += 1
            else:
                rest_miss.append((on, m))
        missing = len(rest_miss)
        extra = sum(len(v) for v in pool.values())
        seq_e = [m for _, m in sorted(ea.elements())]
        seq_r = [m for _, m in sorted(ra.elements())]
        out[name] = {"attacks": sum(ra.values()), "engineAttacks": sum(ea.values()),
                     "missing": missing, "extra": extra, "shifted": shifted, "displaced": displaced,
                     "firstMissing": [[str(a), b] for a, b in rest_miss[:4]],
                     "timingOnly": bool(missing and seq_e == seq_r),
                     "inBar": in_bar_diff(e.get("inBar"), r.get("inBar")),
                     "barsEqual": e.get("bars") == r.get("bars"),
                     "bars": e.get("bars") if e.get("bars") != r.get("bars") else None,
                     "refBars": r.get("bars") if e.get("bars") != r.get("bars") else None}
    return out


# ------------------------------------------------------------------ markings

ARTIC = [("articTenutoStaccato", ["tenuto", "staccato"]), ("articTenutoAccent", ["tenuto", "accent"]),
         ("articAccentStaccato", ["accent", "staccato"]), ("articMarcatoStaccato", ["marcato", "staccato"]),
         ("articStaccatissimo", ["staccatissimo"]), ("articStaccato", ["staccato"]),
         ("articAccent", ["accent"]), ("articTenuto", ["tenuto"]), ("articMarcato", ["marcato"])]


def clusters(items, gap=0.4, same_row=True):
    items = sorted(items, key=lambda i: i["b"][0])
    groups = []
    for i in items:
        for g in groups:
            b = g["b"]
            vert = not same_row or (i["b"][1] < b[3] and i["b"][3] > b[1])
            if vert and i["b"][0] <= b[2] + gap and i["b"][2] >= b[0] - gap:
                g["b"] = [min(b[0], i["b"][0]), min(b[1], i["b"][1]), max(b[2], i["b"][2]), max(b[3], i["b"][3])]
                g["items"].append(i)
                break
        else:
            groups.append({"b": list(i["b"]), "items": [i]})
    return groups


def count_by_mark(items, fallback_gap=0.4):
    if items and all(i.get("m") for i in items):
        return len({i["m"] for i in items})
    with_m = {i["m"] for i in items if i.get("m")}
    return len(with_m) + len(clusters([i for i in items if not i.get("m")], fallback_gap))


def norm_text(s):
    return " ".join((s or "").replace(" ", " ").split()).lower()


def drawn_marks(ink, staves):
    by = defaultdict(list)
    for i in ink:
        by[i["k"]].append(i)
    c = Counter()
    for k in ("slur", "tie", "hairpin"):
        c[k] = count_by_mark(by[k])
    for i in by["articulation"]:
        g = i.get("g") or ""
        for prefix, kinds in ARTIC:
            if g.startswith(prefix):
                for k in kinds:
                    c[k] += 1
                break
        else:
            c["articOther"] += 1
    c["fermata"] = len(by["fermata"])
    c["breath"] = len(by["breath"])
    c["ornament"] = len([i for i in by["ornament"] if not i.get("g") or i["g"].startswith("ornament")])
    c["dynamics"] = count_by_mark(by["dynamics"], 0.05)
    c["chordSymbol"] = count_by_mark(by["chordSymbol"], 0.3)
    syl = [i for i in by["lyric"] if (i.get("t") or "").strip() not in ("", "-", "_", "–")]
    c["lyric"] = len(syl)
    rows_c = defaultdict(list)
    for i in syl:
        rows_c[i.get("s")].append(i["b"][3])
    verses = 0
    for ys in rows_c.values():
        ys.sort()
        verses += 1 + sum(1 for a, b in zip(ys, ys[1:]) if b - a > 0.6)
    c["verses"] = verses
    equals = [i for i in by["tempo"] if "=" in (i.get("t") or "")]
    c["tempo"] = len(equals) if equals else len(
        [g for g in clusters(by["tempo"], 0.6) if any((i.get("g") or "").startswith("met") for i in g["items"])])
    c["text"] = len(clusters(by["text"], 0.6))
    c["volta"] = len(clusters([i for i in by["volta"] if i.get("t") or i.get("g")], 1.0, False))
    c["repeat"] = len(clusters(by["repeat"], 0.3, False))
    firsts = [i["b"][0] for i in ink if i["k"] in ("notehead", "rest")]
    start = min(firsts) if firsts else 0
    for kind, name, gap in (("clef", "clefChange", 0.3), ("keySig", "keyChange", 1.2), ("timeSig", "timeChange", 0.5)):
        late = [i for i in by[kind] if i["b"][0] > start]
        if kind == "clef":
            c[name] = len(clusters(late, gap, True))
        else:
            c[name] = len(clusters(late, gap, False))
    c["tuplet"] = count_by_mark(by["tuplet"], 0.2)
    c["grace"] = len([i for i in by["notehead"] if i.get("grace")])
    runs = [norm_text(i.get("t")) for i in ink if i.get("t")]
    # A text broken or wrapped into lines draws one run a line, in order.
    texts = " | ".join(runs) + " | " + " ".join(runs)
    return dict(c), texts


def source_words(path):
    import xml.etree.ElementTree as ET
    root = ET.parse(path).getroot()
    words = []
    for d in root.iter():
        if d.tag.split("}")[-1] != "direction":
            continue
        tags = {e.tag.split("}")[-1] for dt in d for e in dt}
        if "metronome" in tags and "words" not in tags:
            continue
        for e in d.iter():
            if e.tag.split("}")[-1] in ("words", "other-dynamics") and (e.text or "").strip():
                words.append(norm_text(e.text))
    return words


def compare_marks(src_counts, drawn, words, texts):
    res = {}
    for k in MARK_KINDS:
        s = src_counts.get(k, 0) if src_counts else 0
        d = drawn.get(k, 0)
        if k == "text":
            missing = [w for w in words if w and w not in texts]
            res[k] = {"source": len(words), "drawn": len(words) - len(missing), "dropped": len(missing),
                      "extra": 0, "missingText": missing[:5]}
            continue
        res[k] = {"source": s, "drawn": d, "dropped": max(0, s - d), "extra": max(0, d - s)}
    return res


# ------------------------------------------------------------------ lint

def boxes_overlap(a, b, eps):
    return min(a[2], b[2]) - max(a[0], b[0]) > eps and min(a[3], b[3]) - max(a[1], b[1]) > eps


def seg_box(p, q, box, pad):
    """Does segment pq come within pad of box (Liang-Barsky on the padded box)?"""
    x0, y0, x1, y1 = box[0] - pad, box[1] - pad, box[2] + pad, box[3] + pad
    dx, dy = q[0] - p[0], q[1] - p[1]
    t0, t1 = 0.0, 1.0
    for pp, qq in ((-dx, p[0] - x0), (dx, x1 - p[0]), (-dy, p[1] - y0), (dy, y1 - p[1])):
        if pp == 0:
            if qq < 0:
                return False
        else:
            t = qq / pp
            if pp < 0:
                t0 = max(t0, t)
            else:
                t1 = min(t1, t)
            if t0 > t1:
                return False
    return True


def poly_box(poly, box, eps):
    """Convex polygon against box, separating axes, with eps of slack."""
    b = [box[0] + eps, box[1] + eps, box[2] - eps, box[3] - eps]
    if b[0] >= b[2] or b[1] >= b[3]:
        return False
    corners = [(b[0], b[1]), (b[2], b[1]), (b[2], b[3]), (b[0], b[3])]
    xs = [p[0] for p in poly]
    ys = [p[1] for p in poly]
    if max(xs) < b[0] or min(xs) > b[2] or max(ys) < b[1] or min(ys) > b[3]:
        return False
    n = len(poly)
    for i in range(n):
        p, q = poly[i], poly[(i + 1) % n]
        ax, ay = -(q[1] - p[1]), q[0] - p[0]
        pa = [ax * x + ay * y for x, y in poly]
        pb = [ax * x + ay * y for x, y in corners]
        if max(pa) < min(pb) or max(pb) < min(pa):
            return False
    return True


def shape_hits(a, b, eps):
    """a is a box item; b may be box, polygon (beam) or polyline (curve, line)."""
    if not boxes_overlap(a["b"], b["b"], -0.0001):
        return False
    if "p" in b and b["k"] == "beam":
        return poly_box(b["p"], a["b"], eps)
    if "p" in b and b.get("w") is not None and len(b["p"]) > 1:
        pad = b["w"] / 2 - eps
        return any(seg_box(b["p"][i], b["p"][i + 1], a["b"], pad) for i in range(len(b["p"]) - 1))
    return boxes_overlap(a["b"], b["b"], eps)


def curve_core(item, frac=0.15):
    p = item["p"]
    n = len(p)
    lo, hi = int(n * frac), n - int(n * frac)
    return p[lo:max(lo + 2, hi)]


RULES = {
    "text-note": "text (lyric, chord symbol, tempo, words) over a notehead, stem, flag, accidental, dot, rest, beam or ledger",
    "text-text": "text or dynamics over other text or dynamics",
    "text-barline": "text over a barline",
    "dynamics-note": "dynamics over a notehead, stem, flag, accidental, dot, rest, beam or ledger",
    "accidental-prev": "accidental touching the previous note (head, dot, stem, flag)",
    "accidental-clash": "two accidentals drawn over each other",
    "dot-next": "augmentation dot touching the next note (head, accidental, stem)",
    "mark-beam": "articulation, fermata, ornament, tuplet number or text crossing a beam",
    "curve-note": "slur or tie crossing a notehead, accidental, dot or stem away from its ends",
    "hairpin-text": "hairpin over dynamics or text",
    "head-head": "two noteheads drawn over each other, unless two voices may share the head "
                 "(one place, glyph, pitch and number of dots, and not a whole note)",
    "rest-head": "a rest over a notehead or another rest",
}


def head_sharing(ink, notes):
    """Whether two noteheads that overlap are one head two voices may share."""
    midi = {n.get("id"): n.get("midi") for n in notes}
    dots = defaultdict(set)
    for i in ink:
        if i["k"] == "dot" and i.get("o"):
            dots[i["o"]].add(round(i["b"][0], 1))

    def shared(a, b):
        return (a.get("g") == b.get("g") and "Whole" not in (a.get("g") or "")
                and all(abs(x - y) < 0.1 for x, y in zip(a["b"], b["b"]))
                and len(dots.get(a.get("o"), ())) == len(dots.get(b.get("o"), ()))
                and midi.get(a.get("nid")) == midi.get(b.get("nid")))

    return shared


def overlaps(a, b, x, y):
    """Whether two boxes overlap by more than x across and y down."""
    return min(a[2], b[2]) - max(a[0], b[0]) > x and min(a[3], b[3]) - max(a[1], b[1]) > y


def lint(ink, notes):
    shared = head_sharing(ink, notes)
    items = [i for i in ink if all(map(lambda v: v == v and abs(v) < 1e6, i["b"]))]
    for idx, i in enumerate(items):
        i["_i"] = idx
    grid = defaultdict(list)
    col = 2.0
    for i in items:
        for c in range(int(i["b"][0] // col), int(i["b"][2] // col) + 1):
            grid[c].append(i)

    def near(a):
        seen = set()
        for c in range(int(a["b"][0] // col) - 1, int(a["b"][2] // col) + 2):
            for b in grid.get(c, ()):
                if b["_i"] != a["_i"] and b["_i"] not in seen:
                    seen.add(b["_i"])
                    yield b

    hits = []
    seen_pairs = set()

    def hit(rule, a, b):
        k = (rule, min(a["_i"], b["_i"]), max(a["_i"], b["_i"]))
        if k in seen_pairs:
            return
        seen_pairs.add(k)
        box = [max(a["b"][0], b["b"][0]), max(a["b"][1], b["b"][1]), min(a["b"][2], b["b"][2]), min(a["b"][3], b["b"][3])]
        if box[0] > box[2]:
            box[0], box[2] = box[2], box[0]
        if box[1] > box[3]:
            box[1], box[3] = box[3], box[1]
        hits.append({"rule": rule, "a": [a["k"], a.get("t") or a.get("g")], "b": [b["k"], b.get("t") or b.get("g")],
                     "box": [round(v, 3) for v in box],
                     "abox": [round(v, 3) for v in a["b"]], "bbox": [round(v, 3) for v in b["b"]]})

    for a in items:
        k = a["k"]
        if k in TEXT:
            for b in near(a):
                if b["k"] in NOTE_INK and shape_hits(a, b, 0.08):
                    hit("text-note", a, b)
                elif (b["k"] in TEXT or b["k"] == "dynamics") and b["_i"] > a["_i"]:
                    same = a.get("m") and a.get("m") == b.get("m")
                    if not same and boxes_overlap(a["b"], b["b"], 0.05):
                        hit("text-text", a, b)
                elif b["k"] == "barline" and shape_hits(a, b, 0.03):
                    hit("text-barline", a, b)
                elif b["k"] == "beam" and k != "lyric" and shape_hits(a, b, 0.05):
                    pass
        elif k == "dynamics":
            for b in near(a):
                if b["k"] in NOTE_INK and shape_hits(a, b, 0.05):
                    hit("dynamics-note", a, b)
                elif b["k"] == "dynamics" and b["_i"] > a["_i"]:
                    same = a.get("m") and a.get("m") == b.get("m")
                    if not same and boxes_overlap(a["b"], b["b"], 0.05):
                        hit("text-text", a, b)
        elif k == "accidental":
            cx = (a["b"][0] + a["b"][2]) / 2
            for b in near(a):
                if b["k"] == "accidental" and b["_i"] > a["_i"] and boxes_overlap(a["b"], b["b"], 0.08):
                    hit("accidental-clash", a, b)
                    continue
                if b["k"] in ("notehead", "dot", "stem", "flag", "accidental") and b.get("o") != a.get("o") \
                        and (b["b"][0] + b["b"][2]) / 2 < cx and shape_hits(a, b, -0.02):
                    hit("accidental-prev", a, b)
        elif k == "dot":
            cx = (a["b"][0] + a["b"][2]) / 2
            for b in near(a):
                if b["k"] in ("notehead", "accidental", "stem") and b.get("o") != a.get("o") \
                        and (b["b"][0] + b["b"][2]) / 2 > cx and shape_hits(a, b, -0.02):
                    hit("dot-next", a, b)
        if k in ("articulation", "fermata", "ornament", "tuplet", "text", "tempo", "chordSymbol", "dynamics"):
            for b in near(a):
                if b["k"] == "beam" and shape_hits(a, b, 0.03):
                    hit("mark-beam", a, b)
        if k in ("slur", "tie") and "p" in a and len(a["p"]) > 2:
            pts = a["p"]
            ends = (pts[0], pts[-1])
            pad = (a.get("w") or 0.1) / 2
            for b in near(a):
                if b["k"] in ("notehead", "accidental", "dot", "stem", "flag") and boxes_overlap(a["b"], b["b"], 0):
                    if any(b["b"][0] - 0.4 <= e[0] <= b["b"][2] + 0.4 and b["b"][1] - 0.4 <= e[1] <= b["b"][3] + 0.4 for e in ends):
                        continue
                    bb = [b["b"][0] + 0.05, b["b"][1] + 0.05, b["b"][2] - 0.05, b["b"][3] - 0.05]
                    if bb[0] < bb[2] and bb[1] < bb[3] and any(seg_box(pts[j], pts[j + 1], bb, pad) for j in range(len(pts) - 1)):
                        hit("curve-note", a, b)
        if k == "hairpin":
            for b in near(a):
                if b["k"] in ("dynamics", "text") and shape_hits(b, a, 0.05):
                    hit("hairpin-text", b, a)
        if k == "notehead":
            # Heads a second apart may overlap by a stem's width.
            for b in near(a):
                if b["k"] == "notehead" and b["_i"] > a["_i"] and overlaps(a["b"], b["b"], 0.2, 0.1) \
                        and not shared(a, b):
                    hit("head-head", a, b)
        if k == "rest":
            for b in near(a):
                other_rest = b["k"] == "rest" and b["_i"] > a["_i"] and a.get("o") != b.get("o")
                if (b["k"] == "notehead" or other_rest) and overlaps(a["b"], b["b"], 0.1, 0.1):
                    hit("rest-head", a, b)
    for i in items:
        i.pop("_i", None)
    return hits


def spots(hits):
    """Hits of one rule whose outlines overlap count as one spot a reader sees."""
    out = {}
    by = defaultdict(list)
    for h in hits:
        b = [min(h["abox"][0], h["bbox"][0]), min(h["abox"][1], h["bbox"][1]),
             max(h["abox"][2], h["bbox"][2]), max(h["abox"][3], h["bbox"][3])]
        by[h["rule"]].append({"b": [h["box"][0] - 0.3, h["box"][1] - 0.3, h["box"][2] + 0.3, h["box"][3] + 0.3]})
    for rule, items in by.items():
        out[rule] = len(clusters(items, 0.0, True))
    return out


# ------------------------------------------------------------------ main

def write_crops(results):
    """Where ENGINES[0] differs most from Verovio, for the sheet to show."""
    measured = [(p["set"], p["piece"], p["engines"][ENGINES[0]]["quality"])
                for p in results["pieces"] if "quality" in p["engines"].get(ENGINES[0], {})]
    spots = quality.worst(measured)
    folder = (outdir / "crops").resolve()
    folder.mkdir(exist_ok=True)
    for old in folder.glob("*.png"):
        old.unlink()
    crops = quality.crops(spots, ENGINES[0])
    for c in crops:
        c["out"] = str(folder / c["file"])
    (folder / "list.json").write_text(json.dumps(crops))
    (folder / "spots.json").write_text(json.dumps(spots))


def main():
    results = {"engines": ENGINES, "rules": RULES, "pieces": []}
    for piece_dir in sorted(p for p in data.glob("*/*") if p.is_dir()):
        set_name, piece = piece_dir.parent.name, piece_dir.name
        src = load(piece_dir / "source.json") or {}
        vr = load(piece_dir / "verovio.json") or {}
        vink = load(piece_dir / "verovio.ink.json") or {}
        corpus_file = Path(__file__).resolve().parent.parent / "corpus" / set_name / f"{piece}.musicxml"
        try:
            words = source_words(corpus_file)
        except Exception:
            words = []
        row = {"set": set_name, "piece": piece, "sourceOk": src.get("ok"), "sourceError": src.get("error"),
               "sourceCounts": src.get("counts"), "engines": {}}
        m_notes = src.get("notes") or []
        v_notes = vr.get("notes") or []
        grace_ids = set(vr.get("graceIds") or [])
        for i in vink.get("ink") or []:
            if i["k"] == "notehead" and i.get("nid") in grace_ids:
                i["grace"] = True
        engines = {e: load(piece_dir / f"{e}.json") for e in ENGINES}
        engines["verovio"] = {**vr, "ink": vink.get("ink") or [], "staves": len(vink.get("ink") and
                              {i.get("s") for i in vink["ink"] if i["k"] == "staffLine"} or [])}
        for name in ALL:
            e = engines.get(name)
            r = {"importOk": False}
            if not e:
                r["error"] = "no output"
                row["engines"][name] = r
                continue
            imp, lay = e.get("import") or {}, e.get("layout") or {}
            r.update({"importOk": bool(imp.get("ok")), "layoutOk": bool(lay.get("ok")),
                      "importMs": imp.get("warmMs", imp.get("ms")), "layoutMs": lay.get("warmMs", lay.get("ms")),
                      "importFirstMs": imp.get("ms"), "layoutFirstMs": lay.get("ms"),
                      "error": imp.get("error") or lay.get("error"), "warnings": (e.get("warnings") or [])[:3]})
            if name == "verovio" and vink.get("error"):
                r["measureError"] = vink["error"]
            notes = e.get("notes") or []
            r["notes"] = len(notes)
            if name != "verovio" and imp.get("ok"):
                r["written"] = compare_written(notes, m_notes, v_notes)
                if lay.get("ok") and vink.get("ink"):
                    r["quality"] = quality.measure(e, vr, vink)
                r["played"] = compare_played(e.get("played"), {"music21": src.get("played"), "verovio": vr.get("played")})
            elif name == "verovio" and imp.get("ok"):
                pairs, le, lr = pair(v_notes, m_notes)
                kinds, ex = classify(le, lr)
                for en, rn in pairs:
                    if not en["grace"] and Fraction(en["dur"]) != Fraction(rn["dur"]):
                        kinds["duration"] += 1
                r["written"] = {"music21": {"matched": len(pairs), "kinds": dict(kinds), "total": sum(kinds.values())},
                                "examples": [{"kind": k, "ref": a, "engine": b} for k, a, b in ex[:8]]}
                r["played"] = compare_played(vr.get("played"), {"music21": src.get("played")})
            ink = e.get("ink") or []
            if ink and lay.get("ok"):
                drawn, texts = drawn_marks(ink, e.get("staves") or 1)
                r["marks"] = compare_marks(src.get("counts"), drawn, words, texts)
                hits = lint(ink, notes)
                r["lintHits"] = dict(Counter(h["rule"] for h in hits))
                r["lint"] = spots(hits)
                (piece_dir / f"lint.{name}.json").write_text(json.dumps(hits))
                r["width"] = (e.get("size") or vink.get("size") or [None])[0]
            row["engines"][name] = r
        results["pieces"].append(row)
    outdir.mkdir(parents=True, exist_ok=True)
    (outdir / "results.json").write_text(json.dumps(results, indent=1, default=str))
    write_crops(results)
    print(f"compared {len(results['pieces'])} pieces")


if __name__ == "__main__":
    main()
