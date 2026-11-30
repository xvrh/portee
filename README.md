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

One package, `portee`, imported as `package:portee/portee.dart`.

| Path | What |
|---|---|
| `lib/src/model/` | The score model, the MusicXML import and the timeline |
| `lib/src/layout/` | The layout: systems, glyphs, spacing, collisions, hit tests |
| `fonts/` | Bravura, the music font the glyph table is measured from, declared for Flutter as `packages/portee/Bravura` |
| `test/` | The tests, and the snapshots of every corpus piece |
| `harness/` | An SVG writer over the layout's drawables, and probes |
| `tool/check/` | The check against Verovio: 95 pieces, notes, timing, markings, collisions, engraving quality |
| `tool/bench/` | The benchmark against Verovio: Mac, web and Linux; method and numbers |
| `tool/bravura/` | The generator of the glyph table from Bravura's metadata |
| `specs/` | Plans for unfinished work |
| `docs/` | The evaluation behind the choice of engine |
| `spike/` | Gitignored: the evaluation workspace, on the machine that ran it only |

It is one package rather than a model and a layout package because the layout
adds no dependency to the model (a server that only reads timelines pays
nothing: unused code is not compiled in), and what an app consumes spans both:
the display list carries the model's note ids. The model still never imports
the layout (`test/layering_test.dart`).

## Commands

```sh
fvm dart pub get                          # the workspace
fvm dart test                             # about 1 min (random scores)
# after a change that moves the snapshots, then read the diff:
UPDATE_SNAPSHOTS=1 fvm dart test test/snapshot_test.dart
fvm dart analyze
fvm dart format .                         # CI refuses unformatted code
tool/check/setup.sh                       # once: Python and Node for the check
tool/check/run.sh                         # about 30 s; out/check/summary.md, index.html
tool/bench/run.sh                         # about 10 min; out/bench/summary.md
```

The check needs `python3.14`, `node` and Google Chrome. A full run ends with
the gate (`tool/check/py/gate.py`): it fails when any number of
`tool/check/baseline.json` got worse. CI (`.github/workflows/ci.yaml`) runs the
formatter, the analyzer and the tests on Linux, the check with its gate on
macOS, and the benchmark, quickly, on macOS and Linux arm64.

## Licence

MIT (`LICENSE`). The engine started as khuur 0.7.0 by Tseku210, MIT; the first
commit is that release unchanged, so `git diff` from it shows everything changed
since. The Bravura font (`fonts/Bravura.otf`, shipped unmodified), its
metadata and the glyph table generated from it (Steinberg) are under the SIL
Open Font License 1.1 (`fonts/OFL.txt`). The pieces of
`tool/check/corpus/suite/` are the LilyPond project's MusicXML test suite, as
shipped in music21: MIT too, under their own copyright
(`tool/check/corpus/suite/LICENSE`).
