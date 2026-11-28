# The benchmark (to be written)

What the evaluation measured, so the benchmark of milestone 1 can measure the
same things and be compared with these numbers. The numbers below are of
khuur 0.7.0 as published, before any change in this repo.

## Pieces

- Small: `tool/check/corpus/ours/01_au_clair.musicxml` (flute and lyrics).
- Medium: `tool/check/corpus/ours/08_heidenroeslein.musicxml` (Schubert,
  voice and piano, three verses).
- Long: `pieces/long_flute_200.musicxml`, 200 bars, 680 notes, slurs,
  dynamics, hairpins, a repeat; written by `make_long.py` (music21, seeded).
- Large: `pieces/erlkoenig.musicxml`, Schubert's *Erlkönig* from OpenScore
  Lieder (CC0): 1.7 MB, 148 bars, 2,893 notes, voice and piano.

## Steps

Each per piece and engine:

- **init:** what runs once per process before the first piece (font
  metadata; Verovio's toolkit).
- **import:** MusicXML to the model.
- **layout:** the piece as one system.
- **re-layout after a setting change:** spacing ×1.5; staff lines, stems and
  ledgers ×2.5; staff size ×1.25. A size that the painter can scale needs no
  re-layout: say so instead of timing it.
- **timeline:** every attack, repeats unrolled.
- **warm:** median of 30–400 calls after warm-up, plus p90 for re-layout.
- **cold:** the first call, median over 15 fresh processes.
- **peak RSS** on the large piece, against a program that only reads the
  file (23 MB on the Mac).
- **code size** the engine adds: AOT snapshot over an empty program; on the
  web, brotli 11 over an empty program.

## Targets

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
