"""The contact sheet: OUT/index.html from OUT/results.json and OUT/png/.
Also prints the summary tables (per corpus set and engine) as text.

  sheet.py OUT_DIR
"""

import html
import json
import sys
from collections import Counter, defaultdict
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from totals import summarize, written_total  # noqa: E402

out = Path(sys.argv[1])
res = json.loads((out / "results.json").read_text())
manifest = json.loads((out / "png/manifest.json").read_text()) if (out / "png/manifest.json").exists() else {}
ENG = res["engines"] + ["verovio"]
SHOW = 0.6
COLORS = {
    'text-note': '#e6194b', 'text-text': '#f58231', 'text-barline': '#911eb4', 'dynamics-note': '#3cb44b',
    'accidental-prev': '#4363d8', 'accidental-clash': '#000075', 'dot-next': '#42d4f4', 'mark-beam': '#f032e6',
    'curve-note': '#bfef45', 'hairpin-text': '#9a6324',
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
    return "\n".join(lines)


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
            body.append(f"<section id='{html.escape(key)}'><h3>{html.escape(key)}</h3>{piece_table(p)}{ribbons(key)}</section>")
    md_table = tables.replace("\n## ", "\n<h3>").replace("  (", "</h3><p>(")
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
pre{{white-space:pre-wrap;font-size:12px}}
</style></head><body>
<h1>Checks against Verovio — portee, Verovio {html.escape(str(next((p['engines']['verovio'].get('version') for p in res['pieces'] if p['engines'].get('verovio', {}).get('version')), '6.4.1')))}</h1>
<p>{len(res['pieces'])} pieces. Ribbons at the same staff size (rendered at {manifest.get('_px', 12)} px per staff space, shown at {SHOW:.0%}; open an image for full size), one system each; coloured boxes are lint hits.
Written mismatches count only notes where music21 and Verovio agree and the engine does not. Played mismatches compare attack onsets and pitches with repeats unrolled (Verovio expandAlways); "displaced" = same pitch, onset off by more than a sixteenth.</p>
<p>{nav}</p>
<details><summary>Rules</summary><p>{legend}</p></details>
<details open><summary>Summary per set</summary><pre>{html.escape(tables)}</pre></details>
{''.join(body)}
</body></html>"""
    (out / "index.html").write_text(doc)
    print("wrote", out / "index.html")


if __name__ == "__main__":
    main()
