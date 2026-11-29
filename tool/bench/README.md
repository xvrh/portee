# The benchmark

The engine beside Verovio 6.4.1: what the evaluation measured, and how to
measure it again.

```bash
tool/check/setup.sh   # once: Verovio's wheel
```

```bash
tool/bench/run.sh     # --targets=native,web,linux --quick
```

Outputs `out/bench/summary.md` and `results.json`. `native` is an AOT build
for this machine, `web` needs Chrome (`$CHROME`) and node, `linux` Docker.
CI runs it with `--quick`, which shows that it all runs and measures little.

| Path | What |
|---|---|
| `dart/lib/steps.dart` | The steps, the same natively and on the web |
| `dart/bin/` | The native runner, and the two programs code size compares |
| `dart/web/`, `js/` | The web pages, served and visited by `js/web.mjs` |
| `py/verovio_steps.py` | Verovio's steps |
| `py/run.py` | Every target, and the tables |
| `linux/Dockerfile` | `ubuntu:24.04` with Verovio's wheel |

The engine measures text by its length in the benchmark, so its figures leave
out what an app's measurer costs; Verovio measures its own text.

## What is measured

### Pieces

- Small: `tool/check/corpus/ours/01_au_clair.musicxml` (flute and lyrics).
- Medium: `tool/check/corpus/ours/08_heidenroeslein.musicxml` (Schubert,
  voice and piano, three verses).
- Long: `pieces/long_flute_200.musicxml`, 200 bars, 680 notes, slurs,
  dynamics, hairpins, a repeat; written by `make_long.py` (music21, seeded).
- Large: `pieces/erlkoenig.musicxml`, Schubert's *Erlkönig* from OpenScore
  Lieder (CC0): 1.7 MB, 148 bars, 2,893 notes, voice and piano.

### Steps

Each per piece and engine:

- **init:** what runs once per process before the first piece (font
  metadata; Verovio's toolkit).
- **import:** MusicXML to the model.
- **layout:** the piece as one system, from a score not laid out before (this
  engine: a copy, which has no bar's view yet).
- **re-layout after a setting change:** spacing ×1.5; staff lines, stems and
  ledgers ×2.5; staff size ×1.25. A size that the painter can scale needs no
  re-layout: say so instead of timing it. This engine lays out the score
  already laid out, which keeps its bars' views.
- **timeline:** every attack, repeats unrolled.
- **warm:** median of 30–400 calls after warm-up, plus p90 for re-layout.
- **cold:** the first call, median over 15 fresh processes.
- **peak RSS** on the large piece, against a program that only reads the
  file (23 MB on the Mac).
- **code size** the engine adds: AOT snapshot over an empty program; on the
  web, brotli 11 over an empty program.

### Targets

- **Mac, AOT** (`dart compile exe`): the main numbers.
- **Web, headless Chrome:** the same benchmark compiled with
  `dart compile js -O4` and with `dart compile wasm`; loopback, cache off, a
  new browser context per visit, cross-origin isolated (5 µs timers); medians
  over 5 visits. Startup (script fetched, compiled, running), first ribbon,
  then warm.
- **Linux arm64, AOT:** `dart compile exe --target-os=linux --target-arch=arm64`,
  run in an `ubuntu:24.04` container.
- **Verovio 6.4.1** as the reference: natively through its Python wheel (the
  version `tool/check` pins), on the web through `verovio@6.4.1` from npm.
  With `breaks: "none"`, `redoLayout` does not apply a spacing or line-width
  change: only `loadData` again does, so that is what its re-layout costs.
  Its layout figure is the first `renderToSVG` (layout and SVG); writing
  `svgAdditionalAttribute` data more than doubles the SVG time, so time it
  without.

## Reference numbers (M4 Max, ms)

Mac AOT, warm median (cold in brackets):

| | import | layout | spacing ×1.5 | line widths | timeline | first ribbon, cold |
|---|---|---|---|---|---|---|
| khuur, small | 1.3 (2.1) | 0.12 (0.25) | 0.12 | 0.12 | 0.06 | 2.3 |
| khuur, medium | 6.0 (7.3) | 0.44 (0.70) | 0.44 | 0.44 | 0.52 | 8.0 |
| khuur, long | 14 (16) | 1.8 (2.9) | 1.8 | 1.8 | 1.4 | 19 |
| khuur, *Erlkönig* | 104 (108) | 6.1 (6.9) | 6.2 | 6.2 | 4.9 | 115 |
| Verovio, small | 0.99 | 3.7 | 4.8 | 4.8 | 2.2 | 7.9 |
| Verovio, medium | 4.1 | 16 | 21 | 21 | 16 | 24 |
| Verovio, long | 7.7 | 52 | 60 | 60 | 15 | 63 |
| Verovio, *Erlkönig* | 52 | 261 | 318 | 312 | 61 | 311 |

Peak RSS on *Erlkönig*: khuur +70 MB, Verovio +153 MB.

Web, khuur (Wasm / JS): download 175 / 148 KB brotli (+158 / +131 KB over an
empty program); startup 6 / 16 ms; first ribbon of *Erlkönig* 171 / 253 ms,
warm spacing change 6.3 / 11 ms. Verovio (Wasm): 1.74 MB, startup 60 ms, first
ribbon of *Erlkönig* 362 ms, warm spacing change 244 ms.

Linux arm64 in a container: within about 15 % of the Mac.

A tablet's core is estimated at 1.3× slower than an M4 Max's. Debug (JIT)
builds run warm code about as fast as AOT; only first calls are slower
(×4–40).

Where khuur's time goes: import is 63 % `package:xml`'s DOM (milestone 1's
streaming reader); layout is per bar (`layoutBar` 59 %, the bar's view of the
score 25 %).

## This engine (M5 Max, ms)

Another machine than the reference's, so compare engines within a table, and
with the reference only roughly. Other work ran on the machine meanwhile.

Mac AOT, warm median (cold in brackets):

| | import | layout | spacing ×1.5 | line widths | timeline | first ribbon, cold |
|---|---|---|---|---|---|---|
| portee, small | 0.34 (0.57) | 0.10 (0.23) | 0.08 | 0.09 | 0.03 | 0.80 |
| portee, medium | 1.6 (2.4) | 0.39 (0.56) | 0.32 | 0.30 | 0.30 | 3.0 |
| portee, long | 3.6 (4.8) | 1.6 (1.9) | 1.2 | 1.2 | 0.43 | 6.7 |
| portee, *Erlkönig* | 27 (28) | 5.3 (6.1) | 3.8 | 3.8 | 1.5 | 34 |
| Verovio, small | 0.84 | 1.8 | 2.6 | 2.5 | 1.9 | 18 |
| Verovio, medium | 3.3 | 7.3 | 11 | 11 | 1.4 | 51 |
| Verovio, long | 6.2 | 20 | 26 | 27 | 2.5 | 47 |
| Verovio, *Erlkönig* | 41 | 123 | 164 | 165 | 52 | 181 |

Peak RSS on *Erlkönig*: portee +45 MB, Verovio +77 MB. Code size: portee adds
1.4 MB of AOT snapshot.

Web, portee (Wasm / JS): download 135 / 116 KB brotli (+132 / +104 KB over an
empty program); startup 4 / 12 ms; first ribbon of *Erlkönig* 85 / 93 ms;
warm layout 5.6 / 11 ms, spacing change 4.0 / 7.2 ms, line widths 4.0 / 7.2 ms.
Verovio (Wasm): 1.74 MB, startup 64 ms, first ribbon 253 ms, warm spacing
change 170 ms.

Linux arm64 in a container: warm within about 10 % of the Mac; the cold first
ribbon of *Erlkönig* 45 ms.

Against khuur: import of *Erlkönig* 104 → 27 ms and its cold first ribbon
115 → 34 ms (the streaming reader), the timeline 4.9 → 1.5 ms, peak RSS
+70 → +45 MB, and a spacing change 6.2 → 3.8 ms (the M5 Max against the M4
Max). The bars' views being kept and assembly not hashing items took a spacing
change of *Erlkönig* on this machine from 7.0 to 3.8 ms natively, 13.6 to
7.2 ms in JS and 6.6 to 4.0 ms in Wasm, in two runs of the same day.

Where a re-layout of *Erlkönig* goes: about 70 % in `layoutBar`, 25 % in
assembling the system.

Two things to keep in mind:

- A tablet's core is estimated at 1.3× slower than an M4 Max's, and this
  machine's is faster than that one: a re-layout of *Erlkönig* should fit the
  8 ms frame there natively and in Wasm, and not in JS. Not measured on a
  tablet.
- Verovio's layout reads half the reference's (123 against 261 ms) where its
  import and timeline are within a quarter; no option was found to explain it.
