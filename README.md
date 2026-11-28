# portee

A music engraver in pure Dart, for apps that read music rather than edit it.
MusicXML in; out, a laid-out score as a display list (every glyph, line, beam,
slur and text, tagged with its role and its note) and a timeline of every
note. It runs the same on a phone or tablet, a server and the web, with no
native code. Its first target is a reader that shows a piece as one long
scrolling line under a fixed marker, drawn with heavy lines and large notes
for low vision.

**Status:** being reshaped from [khuur](https://pub.dev/packages/khuur_score_layout)
0.7.0 into a reader. The plan is `specs/2026-11-28-reader.md`; why khuur, and
what was measured, is `docs/evaluation.md`.

## Layout

| Path | What |
|---|---|
| `khuur_score_model/` | The score model and the MusicXML import (to be renamed) |
| `khuur_score_layout/` | The layout: systems, glyphs, spacing, collisions, hit tests (to be renamed) |
| `harness/` | An SVG writer over the layout's drawables, and probes |
| `tool/check/` | The check against Verovio: 95 pieces, notes, timing, markings, collisions |
| `tool/bench/` | The benchmark's pieces, method and reference numbers (its code: milestone 1) |
| `specs/` | Plans for unfinished work |
| `docs/` | The evaluation behind the choice of engine |
| `spike/` | Gitignored: the evaluation workspace, on the machine that ran it only |

## Commands

```sh
fvm dart pub get                          # the workspace
(cd khuur_score_model && fvm dart test)   # about 6 s
(cd khuur_score_layout && fvm dart test)  # about 1 min (random walks)
# after a change that moves the snapshots, then read the diff:
(cd khuur_score_layout && UPDATE_SNAPSHOTS=1 fvm dart test test/snapshot_test.dart)
fvm dart analyze
fvm dart format .                         # CI refuses unformatted code
tool/check/setup.sh                       # once: Python and Node for the check
tool/check/run.sh                         # about 30 s; out/check/summary.md, index.html
```

The check needs `python3.14`, `node` and Google Chrome. A full run ends with
the gate (`tool/check/py/gate.py`): it fails when any number of
`tool/check/baseline.json` got worse. CI (`.github/workflows/ci.yaml`) runs the
formatter, the analyzer and the tests on Linux, and the check with its gate on
macOS.

## Licence

MIT (`LICENSE`). The engine started as khuur 0.7.0 by Tseku210, MIT; the first
commit is that release unchanged, so `git diff` from it shows everything changed
since. The Bravura font and its metadata (Steinberg) are under the SIL Open
Font License 1.1 (`khuur_score_layout/OFL.txt`, `tool/check/assets/OFL.txt`).
