"""The references for one piece, written next to the engines' output.

  refs.py verovio PIECE.musicxml OUTDIR   -> verovio.json, verovio.svg
  refs.py source  PIECE.musicxml OUTDIR   -> source.json

`verovio`: Verovio 6.4.1 as one system: notes in written order from its MEI
(durations from @dur.ppq), played order from its timemap with expandAlways,
pitches from getMIDIValuesForElement. `source`: an independent reading of the
file: notes in written and played order from music21, and the markings the
file asks for, counted from the raw XML.
"""

import json
import re
import sys
import time
import xml.etree.ElementTree as ET
from collections import Counter
from fractions import Fraction
from pathlib import Path

VRV_OPTIONS = {
    "breaks": "none", "adjustPageWidth": True, "adjustPageHeight": True,
    "header": "none", "footer": "none", "svgViewBox": True, "xmlIdSeed": 1,
    "scale": 100,
}
MEI = "{http://www.music-encoding.org/ns/mei}"
XMLID = "{http://www.w3.org/XML/1998/namespace}id"


def q(fr):
    fr = Fraction(fr).limit_denominator(5000)
    return f"{fr.numerator}/{fr.denominator}"


def local(tag):
    return tag.split("}", 1)[-1]


# --------------------------------------------------------------- Verovio

def slurs_of(root):
    """Each slur of the MEI with the notes it starts and ends on, a chord's
    end standing for all of its notes."""
    chords = {c.get(XMLID): [n.get(XMLID) for n in c.iter(MEI + "note")] for c in root.iter(MEI + "chord")}

    def notes(ref):
        ref = (ref or "").lstrip("#")
        return chords.get(ref, [ref])

    return [{"id": s.get(XMLID), "from": notes(s.get("startid")), "to": notes(s.get("endid"))}
            for s in root.iter(MEI + "slur")]


def verovio_ref(path, out):
    import verovio
    res = {"engine": "verovio", "version": None, "import": {"ok": False}, "layout": {"ok": False},
           "notes": [], "played": None, "warnings": []}
    tk = verovio.toolkit()
    res["version"] = tk.getVersion()
    tk.setOptions(VRV_OPTIONS)
    t0 = time.perf_counter()
    ok = tk.loadFile(str(path))
    t1 = time.perf_counter()
    res["import"] = {"ok": bool(ok), "ms": 1000 * (t1 - t0)}
    log = tk.getLog().strip()
    if log:
        res["warnings"].append(log[:2000])
    if not ok:
        res["import"]["error"] = log[:500] or "loadFile returned false"
        return res
    pages = tk.getPageCount()
    t1 = time.perf_counter()
    svg = tk.renderToSVG(1)
    t2 = time.perf_counter()
    res["layout"] = {"ok": True, "ms": 1000 * (t2 - t1), "pages": pages}
    (out / "verovio.svg").write_text(svg)
    mei = tk.getMEI()
    tk.renderToTimemap({"includeMeasures": True})
    root = ET.fromstring(mei)
    measures = list(root.iter(MEI + "measure"))
    index_of = {m.get(XMLID): i for i, m in enumerate(measures)}
    ties_from, ties_to = set(), set()
    for t in root.iter(MEI + "tie"):
        ties_from.add((t.get("startid") or "").lstrip("#"))
        ties_to.add((t.get("endid") or "").lstrip("#"))
    for n in root.iter(MEI + "note"):
        if n.get("tie") in ("i", "m"):
            ties_from.add(n.get(XMLID))
        if n.get("tie") in ("m", "t"):
            ties_to.add(n.get(XMLID))
    graces = set()
    ppq = {}
    staff_order = []
    for sd in root.iter(MEI + "staffDef"):
        if sd.get("ppq"):
            ppq[sd.get("n")] = int(sd.get("ppq"))
        if sd.get("n") not in staff_order:
            staff_order.append(sd.get("n"))
    res["staves"] = len(staff_order)

    def midi_of(note):
        v = tk.getMIDIValuesForElement(note.get(XMLID))
        if isinstance(v, dict) and v.get("pitch"):
            return int(v["pitch"])
        pn = note.get("pname.ges") or note.get("pname")
        oc = note.get("oct.ges") or note.get("oct") or note.get("loc")
        if pn is None or oc is None:
            return None
        acc = note.get("accid.ges") or note.get("accid") or ""
        for a in note.iter(MEI + "accid"):
            acc = a.get("accid.ges") or a.get("accid") or acc
        alter = {"s": 1, "f": -1, "ss": 2, "x": 2, "ff": -2, "n": 0}.get(acc, 0)
        return 12 * (int(oc) + 1) + {"c": 0, "d": 2, "e": 4, "f": 5, "g": 7, "a": 9, "b": 11}[pn] + alter

    def dur_of(el, staff_n, ratio):
        if el.get("dur.ppq") and staff_n in ppq:
            return Fraction(int(el.get("dur.ppq")), ppq[staff_n])
        d = el.get("dur")
        if d is None or not d.isdigit():
            return Fraction(0)
        base = Fraction(4, int(d))
        dots = int(el.get("dots") or 0)
        total = base * (2 - Fraction(1, 2 ** dots))
        return total * ratio

    def emit(el, bar, on, dur, staff_n, grace):
        notes = [el] if local(el.tag) == "note" else list(el.iter(MEI + "note"))
        for n in notes:
            nid = n.get(XMLID)
            if grace:
                graces.add(nid)
            res["notes"].append({
                "bar": bar, "on": q(on), "dur": "0/1" if grace else q(dur), "midi": midi_of(n),
                "grace": grace, "tie": nid in ties_from, "staff": staff_order.index(staff_n) if staff_n in staff_order else None,
                "id": nid,
            })

    def walk(el, t, bar, staff_n, ratio, pending):
        for c in el:
            tag = local(c.tag)
            if tag in ("note", "chord"):
                if c.get("grace") or (local(el.tag) == "graceGrp"):
                    pending.append(c)
                    continue
                d = dur_of(c, staff_n, ratio)
                for g in pending:
                    emit(g, bar, t, 0, staff_n, True)
                pending.clear()
                emit(c, bar, t, d, staff_n, False)
                t += d
            elif tag in ("rest", "space"):
                t += dur_of(c, staff_n, ratio)
            elif tag == "tuplet":
                r = ratio
                if c.get("num") and c.get("numbase"):
                    r = ratio * Fraction(int(c.get("numbase")), int(c.get("num")))
                t = walk(c, t, bar, staff_n, r, pending)
            elif tag in ("beam", "graceGrp", "fTrem", "bTrem", "ligature"):
                t = walk(c, t, bar, staff_n, ratio, pending)
        return t

    for bar, m in enumerate(measures):
        for st in m.findall(MEI + "staff"):
            for layer in st.findall(MEI + "layer"):
                pending = []
                walk(layer, Fraction(0), bar, st.get("n"), Fraction(1), pending)
                for g in pending:
                    emit(g, bar, Fraction(0), 0, st.get("n"), True)
    for n in res["notes"]:
        n["drawn"] = f'id="{n["id"]}"' in svg
    res["slurs"] = slurs_of(root)

    tk2 = verovio.toolkit()
    tk2.setOptions({**VRV_OPTIONS, "expandAlways": True})
    tk2.loadFile(str(path))
    tk2.renderToSVG(1)
    tm = tk2.renderToTimemap({"includeMeasures": True})
    base = lambda i: re.sub(r"-rend\d+$", "", i)
    attacks, bars, in_bar = [], [], []
    bar_q = Fraction(0)
    for e in tm:
        qs = Fraction(e["qstamp"]).limit_denominator(1000)
        if "measureOn" in e:
            bars.append(index_of.get(base(e["measureOn"])))
            bar_q = qs
        for i in e.get("on", []):
            b = base(i)
            if b in graces or b in ties_to:
                continue
            v = tk2.getMIDIValuesForElement(i)
            if isinstance(v, dict) and v.get("pitch"):
                attacks.append([q(qs), int(v["pitch"])])
                in_bar.append([len(bars) - 1, q(qs - bar_q), int(v["pitch"])])
    res["played"] = {"bars": bars, "attacks": attacks, "inBar": in_bar}
    res["graceIds"] = sorted(graces)
    return res


# --------------------------------------------------------------- source

def _text(el):
    return "".join(el.itertext()).strip() if el is not None else ""


def count_source(path):
    """What the file asks to be drawn, from the raw MusicXML."""
    root = ET.parse(path).getroot()
    for el in root.iter():
        el.tag = local(el.tag)
    c = Counter()
    verses = set()
    parts = root.findall("part")
    for pi, part in enumerate(parts):
        clefs, key, meter = {}, None, None
        for m in part.findall("measure"):
            for at in m.findall("attributes"):
                for cl in at.findall("clef"):
                    n = cl.get("number", "1")
                    sig = (_text(cl.find("sign")), _text(cl.find("line")), _text(cl.find("clef-octave-change")))
                    if n in clefs and clefs[n] != sig:
                        c["clefChange"] += 1
                    clefs[n] = sig
                if pi == 0:
                    for k in at.findall("key"):
                        sig = _text(k.find("fifths"))
                        if key is not None and sig != key:
                            c["keyChange"] += 1
                        key = sig
                    for t in at.findall("time"):
                        sig = (_text(t.find("beats")), _text(t.find("beat-type")), t.get("symbol"))
                        if meter is not None and sig != meter:
                            c["timeChange"] += 1
                        meter = sig
            for note in m.iter("note"):
                if note.find("grace") is not None:
                    c["grace"] += 1
                for nt in note.findall("notations"):
                    for el in nt:
                        tag = el.tag
                        if tag == "slur" and el.get("type") == "start":
                            c["slur"] += 1
                        elif tag == "tied" and el.get("type") == "start":
                            c["tie"] += 1
                        elif tag == "tuplet" and el.get("type") == "start":
                            if el.get("show-number") != "none":
                                c["tuplet"] += 1
                        elif tag == "fermata":
                            c["fermata"] += 1
                        elif tag == "dynamics":
                            c["dynamics"] += 1
                        elif tag == "articulations":
                            for a in el:
                                k = {"staccato": "staccato", "accent": "accent", "tenuto": "tenuto",
                                     "strong-accent": "marcato", "staccatissimo": "staccatissimo",
                                     "spiccato": "staccatissimo", "breath-mark": "breath", "caesura": "breath",
                                     "detached-legato": "tenuto"}.get(a.tag, "articOther")
                                c[k] += 1
                                if a.tag == "detached-legato":
                                    c["staccato"] += 1
                        elif tag == "ornaments":
                            for o in el:
                                if o.tag in ("trill-mark", "turn", "inverted-turn", "delayed-turn",
                                             "delayed-inverted-turn", "vertical-turn", "mordent",
                                             "inverted-mordent", "shake", "schleifer", "haydn"):
                                    c["ornament"] += 1
                for ly in note.findall("lyric"):
                    n_text = sum(1 for t in ly.findall("text") if _text(t))
                    if n_text:
                        c["lyric"] += n_text
                        verses.add((pi, ly.get("number", "1")))
            for h in m.findall("harmony"):
                if h.get("print-object") != "no":
                    c["chordSymbol"] += 1
            for d in m.findall("direction"):
                types = [el for dt in d.findall("direction-type") for el in dt]
                tags = {el.tag for el in types}
                if "metronome" in tags:
                    c["tempo"] += 1
                elif any(el.tag == "words" and _text(el) for el in types):
                    if d.get("print-object") != "no":
                        c["text"] += 1
                for el in types:
                    # One holding only other-dynamics is words, checked as text.
                    if el.tag == "dynamics" and any(sign.tag != "other-dynamics" for sign in el):
                        c["dynamics"] += 1
                    elif el.tag == "wedge" and el.get("type") in ("crescendo", "diminuendo"):
                        c["hairpin"] += 1
                    elif el.tag in ("segno", "coda", "rehearsal"):
                        c["navigation"] += 1
            if pi == 0:
                for b in m.findall("barline"):
                    if b.find("repeat") is not None:
                        c["repeat"] += 1
                    e = b.find("ending")
                    if e is not None and e.get("type") == "start":
                        c["volta"] += 1
    c["verses"] = len(verses)
    return dict(c)


def music21_ref(path):
    from music21 import converter, stream, harmony, note as m21note, chord as m21chord
    res = {"notes": [], "played": None, "warnings": []}
    t0 = time.perf_counter()
    s = converter.parse(str(path))
    res["ms"] = 1000 * (time.perf_counter() - t0)

    def pitches_of(n):
        if isinstance(n, m21chord.Chord):
            out = []
            for sub in n.notes:
                if hasattr(sub, "pitch"):
                    out.append((sub.pitch.midi, sub.tie))
                else:
                    out.append((sub.displayPitch().midi, sub.tie))
            return out
        if isinstance(n, m21note.Unpitched):
            return [(n.displayPitch().midi, n.tie)]
        return [(n.pitch.midi, n.tie)]

    numbers = []
    for si, part in enumerate(s.parts):
        measures = list(part.getElementsByClass(stream.Measure))
        if si == 0:
            numbers = [m.number for m in measures]
        for bi, m in enumerate(measures):
            for n in m.recurse().notes:
                if isinstance(n, harmony.Harmony):
                    continue
                on = Fraction(n.getOffsetInHierarchy(m)).limit_denominator(5000)
                grace = n.duration.isGrace
                dur = Fraction(0) if grace else Fraction(n.duration.quarterLength).limit_denominator(5000)
                for midi, tie in pitches_of(n):
                    res["notes"].append({
                        "bar": bi, "on": q(on), "dur": q(dur), "midi": midi, "grace": grace,
                        "tie": tie is not None and tie.type in ("start", "continue"), "staff": si,
                    })
    res["staves"] = len(s.parts)
    try:
        ex = s.expandRepeats()
        attacks, bars, in_bar = [], [], []
        for si, part in enumerate(ex.parts):
            ms = list(part.getElementsByClass(stream.Measure))
            if si == 0:
                for m in ms:
                    bars.append(numbers.index(m.number) if m.number in numbers else None)
            for oi, m in enumerate(ms):
                for n in m.recurse().notes:
                    if n.duration.isGrace or isinstance(n, harmony.Harmony):
                        continue
                    on = Fraction(n.getOffsetInHierarchy(part)).limit_denominator(5000)
                    ob = Fraction(n.getOffsetInHierarchy(m)).limit_denominator(5000)
                    for midi, tie in pitches_of(n):
                        if tie is not None and tie.type in ("stop", "continue"):
                            continue
                        attacks.append([q(on), midi])
                        in_bar.append([oi, q(ob), midi])
        res["played"] = {"bars": bars, "attacks": attacks, "inBar": in_bar}
    except Exception as e:
        res["warnings"].append(f"expandRepeats failed: {type(e).__name__}: {e}"[:300])
    return res


def main():
    mode, path, out = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
    out.mkdir(parents=True, exist_ok=True)
    if mode == "verovio":
        t0 = time.perf_counter()
        try:
            res = verovio_ref(path, out)
        except Exception as e:
            res = {"engine": "verovio", "import": {"ok": False, "error": f"{type(e).__name__}: {e}"}, "layout": {"ok": False}}
        res["totalMs"] = 1000 * (time.perf_counter() - t0)
        (out / "verovio.json").write_text(json.dumps(res))
    else:
        res = {"counts": None}
        try:
            res["counts"] = count_source(path)
        except Exception as e:
            res["countError"] = f"{type(e).__name__}: {e}"
        try:
            res.update(music21_ref(path))
            res["ok"] = True
        except Exception as e:
            res["ok"] = False
            res["error"] = f"{type(e).__name__}: {e}"[:500]
        (out / "source.json").write_text(json.dumps(res))


if __name__ == "__main__":
    main()
