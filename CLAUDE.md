# CLAUDE.md

## Who uses it stays out of it

This engine is generic. Nothing that identifies an app built on it, or the
people who use one, ever lands in this repo: not a name, a person, a school, a
path, a screenshot, sample data or a sheet of theirs. That covers code,
comments, tests, the corpus, commit messages and issues. Restate a need in
musical terms ("a one-line rhythm staff for rhythm reading", not who asked).
Real sheets from a user are not public domain: they never enter the corpus.

## Tooling

- **Always `fvm`:** `fvm dart`, `fvm flutter`. The pin is `.fvmrc`.
- **Comments: none by default.** Only a non-obvious *why*. No narration, no
  history ("used to", "now"), no references to sessions or experiments.
- The formatter is pinned (the SDK's, with the settings of
  `analysis_options.yaml`): run `fvm dart format .` before committing; CI
  refuses a file it would change. A reflow from a new SDK goes in a commit of
  its own.

## What the engine promises

- **Import never refuses a piece.** What the model cannot hold is approximated
  where it occurs and reported as an `ImportWarning`; a whole piece is never
  lost for one element.
- **The timeline is exact:** every attack of every note, its onset, its bar
  and pass, repeats unrolled, linked to the note's id.
- **A reader, not an editor:** no editing, no incremental re-layout, no sound
  synthesis. Layout is fast enough to redo whole: a setting change re-lays a
  long piece out inside one 120 Hz frame (8 ms) on a tablet.

## Changing the engine

The check against Verovio is the contract; every change that touches import,
model or layout follows it:

1. `tool/check/run.sh` before, keep `out/check/summary.md`.
2. Make the change with a test in the package's own style (behavioural
   names, numeric tolerances). The snapshots
   (`test/snapshots/`) hold what every corpus piece
   engraves to and plays: when the change moves one, update them
   (`UPDATE_SNAPSHOTS=1 fvm dart test test/snapshot_test.dart`), read the
   diff, and commit it with the change. A refactor moves none.
3. `tool/check/run.sh` after. Its gate fails when any number of
   `tool/check/baseline.json` went up (import failures, written and played
   mismatches, dropped and extra markings, collision spots, and engraving
   quality, per corpus set; quality is how far spacing, stem lengths, beam
   slants and slur heights are from Verovio's, the stems and slurs on its
   other side, the stems, beams and slurs only one of the two draws, how much
   taller and wider than Verovio's the line is, and the pieces left
   unmeasured);
   on `ours`, `beginner` and `omr` the first four stay at zero. A number that
   must go up for a good reason is raised in `baseline.json` in the same
   commit, the reason in its message; one that went down is locked in with
   `tool/check/.venv/bin/python tool/check/py/gate.py out/check --update`.
4. Look at the pieces that moved in `out/check/index.html`, next to Verovio;
   its table of engraving differences sorts them. The check catches wrong,
   colliding and unlike Verovio; only eyes catch ugly.

Verovio is the reference, not the truth: where it is wrong (it is, on some
repeats and long slurs), say so in the commit and keep ours right.

## Keeping the code ownable

- One package. `lib/src/model/` never imports `lib/src/layout/`.
- One place per rule. Before adding a constant or a formula, find the one that
  exists (spacing, stem direction, staff geometry).
- Functions stay short; a new one over about 60 lines is split. The few long
  ones inherited (`layoutBar`, `_placeRun`, `assembleSystem`) shrink when
  touched, never grow.
- Exhaustive switches over the model's enums are how a new element finds every
  place it must be handled: keep them exhaustive, no `default` that hides one.
- A new field on a model value is copied at every place that rebuilds it; grep
  the constructor before declaring it done.

## spike/

Gitignored, and only on the machine that ran the evaluation: its workspace
(the first benchmark, a Flutter painter of the display list, the other engine
compared, the briefs and reports). Nothing here depends on it; what the work
needs from it is in `docs/evaluation.md` and `tool/bench/README.md`.
