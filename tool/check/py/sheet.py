"""The contact sheet: OUT/index.html from OUT/results.json, OUT/png/ and
OUT/crops/. Also prints the summary tables (per corpus set and engine) as
text.

  sheet.py OUT_DIR
"""

import html
import json
import sys
from collections import Counter, defaultdict
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import quality  # noqa: E402
from totals import summarize, written_total  # noqa: E402

out = Path(sys.argv[1])
res = json.loads((out / "results.json").read_text())
manifest = json.loads((out / "png/manifest.json").read_text()) if (out / "png/manifest.json").exists() else {}
ENG = res["engines"] + ["verovio"]
SHOW = 0.6
COLORS = {
    'text-note': '#e6194b', 'text-text': '#f58231', 'text-barline': '#911eb4', 'dynamics-note': '#3cb44b',
    'accidental-prev': '#4363d8', 'accidental-clash': '#000075', 'dot-next': '#42d4f4', 'mark-beam': '#f032e6',
    'curve-note': '#bfef45', 'hairpin-text': '#9a6324', 'head-head': '#808000', 'rest-head': '#800000',
}


def fmt_counter(c, n=6):
    items = [(k, v) for k, v in c.most_common() if v]
    return ", ".join(f"{k} {v}" for k, v in items[:n]) + (" …" if len(items) > n else "") if items else "–"


def text_tables(rows):
    sets = sorted({s for s, _ in rows})
    lines = []
    for s in sets:
        lines.append(f"\n## {s}  ({rows[(s, 'verovio')]['pieces']} pieces)")
        lines.append("| engine | import/layout failures | written mismatches (confirmed) | played: notes per played bar | played: timing | markings dropped | markings extra | collision spots |")
        lines.append("|---|---|---|---|---|---|---|---|")
        for name in ENG:
            r = rows[(s, name)]
            fails = f"{len(r['failures'])}" + (f" ({', '.join(r['failures'][:4])})" if r["failures"] else "")
            wr = f"{r['written']}" + (f" ({fmt_counter(r['wkinds'], 4)})" if r["written"] else "")
            pl = f"{r['played']} in {r['playedPieces']} pieces" + (f", bar order wrong in {r['barsWrong']}" if r["barsWrong"] else "") + \
                (f" (refs disagree on {r['ibDisputed']})" if r.get("ibDisputed") else "")
            tm = f"{r['timing']} in {r['timingPieces']} pieces"
            lint = sum(r["lint"].values())
            lines.append(f"| {name} | {fails} | {wr} | {pl} | {tm} | {fmt_counter(r['drop'])} | {fmt_counter(r['extra'])} | {lint} ({fmt_counter(r['lint'], 4)}) |")
        for name in res["engines"]:
            if "quality" in rows[(s, name)]:
                lines += quality_tables(name, rows[(s, name)]["quality"])
    return "\n".join(lines)


def num(value, form="{:.2f}"):
    return "–" if value is None else form.format(value)


def sizes(m):
    return f"{num(m['ours'])} / {num(m['vrv'])} sp"


def only_one(m, name):
    ours, vrv = m["unmatched"]
    return f"{ours} only in {name}, {vrv} only in Verovio"


def quality_tables(name, q):
    """The engraving quality of one set: the four measures, then the room each
    duration gets."""
    n = quality.numbers(q)
    sp, st, be, sl = n["spacing"], n["stems"], n["beams"], n["slurs"]
    lines = [
        f"\nEngraving quality, {name} against Verovio, matched note by note (sp = staff space):\n",
        f"| measure | compared | typical: {name} / Verovio | mean difference | also |",
        "|---|---|---|---|---|",
        f"| spacing per duration | {sp['n']} gaps | {num(sp['ratio'])} × Verovio's room | {num(sp['off'], '{:.0f} %')} | room per duration below |",
        f"| stem length | {st['n']} stems | {sizes(st)} | {num(st['off'])} sp | {st['flipped']} point the other way, "
        f"{st['seen']} differ by over {quality.STEM_SEEN} sp, {only_one(st, name)} |",
        f"| beam slant (rise end to end) | {be['n']} beams | {sizes(be)} | {num(be['off'])} sp | "
        f"{be['otherWay']} lean otherwise, {only_one(be, name)} |",
        f"| slur height (arch) | {sl['n']} slurs | {sizes(sl)} | {num(sl['off'])} sp | "
        f"{sl['flipped']} on the other side, {only_one(sl, name)} |",
        f"\nThe line against Verovio's (median): {num(n['size']['height'])} × as tall, "
        f"{num(n['size']['width'])} × as wide.",
    ]
    durations = quality.per_duration(q)
    shown = {d: v for d, v in durations.items() if v[0] >= 5} or durations
    if shown:
        lines += [
            "\n| median room after a | " + " | ".join(shown) + " |",
            "|---|" + "---|" * len(shown),
            f"| {name}, sp | " + " | ".join(f"{v[1]:.2f}" for v in shown.values()) + " |",
            "| Verovio, sp | " + " | ".join(f"{v[2]:.2f}" for v in shown.values()) + " |",
            "| gaps | " + " | ".join(str(v[0]) for v in shown.values()) + " |",
        ]
    return lines


# Per column of the differences table: its head, and one piece's value.
COLUMNS = (
    ("taller, %", lambda n: n["size"]["heightOver"], "{:.0f}"),
    ("wider, %", lambda n: n["size"]["widthOver"], "{:.0f}"),
    ("room after a note, % off", lambda n: n["spacing"]["off"], "{:.0f}"),
    ("stem length, sp off", lambda n: n["stems"]["off"], "{:.2f}"),
    ("stems flipped", lambda n: n["stems"]["flipped"], "{}"),
    ("stems in one only", lambda n: sum(n["stems"]["unmatched"]), "{}"),
    ("beam slant, sp off", lambda n: n["beams"]["off"], "{:.2f}"),
    ("beams in one only", lambda n: sum(n["beams"]["unmatched"]), "{}"),
    ("slur height, sp off", lambda n: n["slurs"]["off"], "{:.2f}"),
    ("slurs other side", lambda n: n["slurs"]["flipped"], "{}"),
)


def differences(pieces):
    """One row per piece, sortable on each measure, the cells shaded against
    the largest of their column."""
    rows = []
    for p in pieces:
        e = p["engines"].get(res["engines"][0]) or {}
        if "quality" in e:
            n = quality.numbers(e["quality"])
            rows.append((f"{p['set']}/{p['piece']}", [(get(n), form) for _, get, form in COLUMNS]))
    if not rows:
        return ""
    most = [max((r[1][i][0] or 0 for r in rows), default=0) for i in range(len(COLUMNS))]
    head = "<th>piece</th>" + "".join(f"<th>{html.escape(c[0])}</th>" for c in COLUMNS)
    body = []
    for key, values in rows:
        cells = "".join(
            f"<td data-v='{v if v is not None else -1}' style='background:rgba(230,25,75,{0.45 * (v or 0) / (top or 1):.2f})'>{num(v, form)}</td>"
            for (v, form), top in zip(values, most))
        body.append(f"<tr><td><a href='#{html.escape(key)}'>{html.escape(key)}</a></td>{cells}</tr>")
    return (f"<h2 id='quality'>Where the engraving differs from Verovio</h2><p>Click a head to sort.</p>"
            f"<table id='diff'><thead><tr>{head}</tr></thead><tbody>{''.join(body)}</tbody></table>")


def caption(kind, row, name):
    """What differs at one spot."""
    if row.get("flipped"):
        up, down = ("up", "down") if kind == "stem direction" else ("above", "below")
        ours, vrv = (up, down) if row["up"] else (down, up)
    else:
        ours = row["ours"]
        vrv = f"{row['vrv']} sp" + (f" after a note of {row['dur']} quarters" if "dur" in row else "")
    return f"bar {row['bar']}: {name} {ours}, Verovio {vrv}"


def worst_spots():
    """The crops js/shoot.js took of the spots that differ most."""
    path = out / "crops/spots.json"
    if not path.exists():
        return ""
    parts = []
    for kind, spots in json.loads(path.read_text()).items():
        items = []
        for i, s in enumerate(spots):
            key = f"{s['set']}/{s['piece']}"
            what = caption(kind, s["row"], res["engines"][0])
            imgs = "".join(
                f"<figure><img loading='lazy' src='crops/{quality.crop_file(kind, i, e)}'><figcaption>{e}</figcaption></figure>"
                for e in (res["engines"][0], "verovio"))
            items.append(f"<div class='spot'><a href='#{html.escape(key)}'>{html.escape(key)}</a> {html.escape(what)}<div class='pair'>{imgs}</div></div>")
        parts.append(f"<details><summary>{html.escape(kind)} ({len(spots)} pieces)</summary>{''.join(items)}</details>")
    return "<h3>The spot that differs most, piece by piece</h3>" + "".join(parts)


SORT = """<script>
for (const [i, th] of [...document.querySelectorAll('#diff th')].entries()) {
  th.onclick = () => {
    const body = document.querySelector('#diff tbody');
    const value = (r) => (i ? Number(r.cells[i].dataset.v) : r.cells[0].textContent);
    body.append(...[...body.rows].sort((a, b) => (i ? value(b) - value(a) : value(a).localeCompare(value(b)))));
  };
}
</script>"""


def piece_table(p):
    h = ["<table class='res'><tr><th>engine</th><th>import / layout ms</th><th>written ≠ (confirmed)</th>"
         "<th>played ≠ (vs Verovio)</th><th>markings dropped</th><th>markings extra</th><th>collision spots</th></tr>"]
    for name in ENG:
        e = p["engines"].get(name) or {}
        if not e.get("importOk") or not e.get("layoutOk"):
            h.append(f"<tr class='fail'><td>{name}</td><td colspan=6>FAILED: {html.escape(str(e.get('error'))[:220])}</td></tr>")
            continue
        t, kinds = written_total(e)
        pl = e.get("played") or {}
        if isinstance(pl, dict) and "error" not in pl:
            ref = pl.get("verovio") or pl.get("music21")
            ib = (ref or {}).get("inBar") or {}
            pls = "–" if not ref else (
                f"per bar: {ib.get('missing', '?')} missing, {ib.get('extra', '?')} extra · timing: {ref['missing']} missing, {ref['extra']} extra, {ref.get('displaced', 0)} displaced, {ref.get('shifted', 0)} shifted"
                + ("" if ref["barsEqual"] else " · bar order differs"))
        else:
            pls = "–"
        marks = e.get("marks") or {}
        drop = ", ".join(f"{k} {v['dropped']}/{v['source']}" for k, v in marks.items() if v["dropped"])
        extra = ", ".join(f"{k} +{v['extra']}" for k, v in marks.items() if v["extra"])
        lint = e.get("lint") or {}
        lints = " ".join(f"<span class='chip' style='border-color:{COLORS.get(k, '#888')}'>{k} {v}</span>" for k, v in lint.items())
        ms = f"{(e.get('importMs') or 0):.1f} / {(e.get('layoutMs') or 0):.1f}"
        h.append(f"<tr><td>{name}</td><td>{ms}</td><td>{t or '–'} {html.escape(json.dumps(kinds)) if t else ''}</td>"
                 f"<td>{html.escape(pls)}</td><td>{html.escape(drop) or '–'}</td><td>{html.escape(extra) or '–'}</td><td>{lints or '–'}</td></tr>")
    h.append("</table>")
    return "".join(h)


def piece_spots(p):
    """Per kind of difference, how many spots of one piece show it and the
    bars of the worst ones."""
    e = p["engines"].get(res["engines"][0]) or {}
    if "quality" not in e:
        return ""
    parts = []
    for kind in quality.WORST:
        found = quality.spots_in(e["quality"], kind)
        if found:
            bars = list(dict.fromkeys(r["bar"] for r in found))
            listed = ", ".join(str(b) for b in bars[:8]) + (" …" if len(bars) > 8 else "")
            parts.append(f"<b>{kind}</b> {len(found)} (bar {listed})")
    return f"<p>Engraving differs, bars counted from 1, worst first: {' · '.join(parts)}</p>" if parts else ""


def ribbons(key):
    m = manifest.get(key) or {}
    parts = []
    for name in ENG:
        tiles = m.get(name)
        if not tiles:
            parts.append(f"<div class='row'><div class='lab'>{name}</div><div class='none'>no ribbon</div></div>")
            continue
        imgs = "".join(f"<img loading='lazy' src='png/{t['file']}' width='{round(t['w'] * SHOW)}' height='{round(t['h'] * SHOW)}'>" for t in tiles)
        parts.append(f"<div class='row'><div class='lab'>{name}</div><div class='strip'>{imgs}</div></div>")
    return "<div class='scroll'>" + "".join(parts) + "</div>"


def main():
    rows = summarize(res, ENG)
    tables = text_tables(rows)
    print(tables)
    (out / "summary.md").write_text(tables)
    legend = " ".join(f"<span class='chip' style='border-color:{c}'>{k}</span> <small>{html.escape(res['rules'].get(k, ''))}</small><br>"
                      for k, c in COLORS.items())
    body = []
    by_set = defaultdict(list)
    for p in res["pieces"]:
        by_set[p["set"]].append(p)
    nav = " · ".join(f"<a href='#set-{s}'>{s} ({len(v)})</a>" for s, v in sorted(by_set.items()))
    for s, pieces in sorted(by_set.items()):
        body.append(f"<h2 id='set-{s}'>{s}</h2>")
        for p in pieces:
            key = f"{p['set']}/{p['piece']}"
            body.append(f"<section id='{html.escape(key)}'><h3>{html.escape(key)}</h3>{piece_table(p)}{piece_spots(p)}{ribbons(key)}</section>")
    doc = f"""<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Golden checks</title>
<style>
:root{{--bg:#fff;--fg:#1d1d1f;--muted:#666;--line:#ddd;--fail:#fdecea}}
@media (prefers-color-scheme: dark){{:root:not([data-theme="light"]){{--bg:#1c1c1e;--fg:#eee;--muted:#aaa;--line:#444;--fail:#4a2020}}}}
body{{background:var(--bg);color:var(--fg);font:14px/1.45 -apple-system,system-ui,sans-serif;margin:0 16px 40px}}
h1{{font-size:22px}} h2{{margin-top:40px;border-bottom:2px solid var(--line)}} h3{{margin:24px 0 6px;font-size:15px}}
table{{border-collapse:collapse;margin:6px 0;font-size:12px}} td,th{{border:1px solid var(--line);padding:3px 6px;vertical-align:top;text-align:left}}
tr.fail td{{background:var(--fail)}}
.chip{{display:inline-block;border:2px solid;border-radius:4px;padding:0 4px;margin:1px;font-size:11px}}
.scroll{{overflow-x:auto;border:1px solid var(--line);background:#fff;max-width:100%}}
.row{{display:flex;align-items:flex-start;border-bottom:1px dashed #ccc}} .lab{{position:sticky;left:0;background:#fffc;color:#000;font-weight:600;padding:2px 6px;z-index:1;min-width:60px}}
.strip{{display:flex}} .strip img{{display:block;max-width:none}} .none{{color:#900;padding:4px}}
#diff th{{cursor:pointer;vertical-align:bottom}} .spot{{margin:12px 0}}
.pair{{display:flex;gap:8px;overflow-x:auto;align-items:flex-start}} .pair figure{{margin:4px 0;background:#fff;color:#000;border:1px solid var(--line)}}
.pair img{{display:block}} figcaption{{font-size:11px;padding:0 4px}}
pre{{white-space:pre-wrap;font-size:12px}}
</style></head><body>
<h1>Checks against Verovio — portee, Verovio {html.escape(str(next((p['engines']['verovio'].get('version') for p in res['pieces'] if p['engines'].get('verovio', {}).get('version')), '6.4.1')))}</h1>
<p>{len(res['pieces'])} pieces. Ribbons at the same staff size (rendered at {manifest.get('_px', 12)} px per staff space, shown at {SHOW:.0%}; open an image for full size), one system each; coloured boxes are lint hits.
Written mismatches count only notes where music21 and Verovio agree and the engine does not. Played mismatches compare attack onsets and pitches with repeats unrolled (Verovio expandAlways); "displaced" = same pitch, onset off by more than a sixteenth.</p>
<p>{nav} · <a href='#quality'>engraving quality</a></p>
<details><summary>Rules</summary><p>{legend}</p></details>
<details open><summary>Summary per set</summary><pre>{html.escape(tables)}</pre></details>
{differences(res['pieces'])}
{worst_spots()}
{''.join(body)}
{SORT}
</body></html>"""
    (out / "index.html").write_text(doc)
    print("wrote", out / "index.html")


if __name__ == "__main__":
    main()
