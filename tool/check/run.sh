#!/bin/sh
# The check against Verovio, end to end: the engine on every corpus piece,
# the references (music21 and Verovio), Verovio's boxes measured in headless
# Chrome, the comparison and the collision lint, PNGs and a contact sheet.
# Outputs in out/check/ at the repo root. Run tool/check/setup.sh once first.
#   tool/check/run.sh [--only=set/piece-substring]
set -e
cd "$(dirname "$0")"
G=$(pwd)
OUT=${CHECK_OUT:-$G/../../out/check}
export CHECK_OUT=$OUT
DATA=$OUT/data
PY=$G/.venv/bin/python
ONLY="$1"
t0=$(date +%s)
(cd dart && fvm dart run bin/run.dart --jobs=6 $ONLY | tail -1)
$PY -I py/run_refs.py "$G" "$DATA" --jobs=8 $ONLY | tail -1
node js/measure.js "$DATA" $ONLY | tail -1
$PY -I py/compare.py "$DATA" "$OUT"
node js/shoot.js "$DATA" "$OUT/png" $ONLY | tail -1
$PY -I py/sheet.py "$OUT"
echo "full run: $(( $(date +%s) - t0 )) s, results in $OUT/summary.md and $OUT/index.html"
