#!/bin/sh
# render.sh OUT_DIR [PIECE_FILTER]: every site/pieces/*.xml to OUT_DIR/NN.svg + .png + .bars.json
set -e
here=$(cd "$(dirname "$0")"; pwd)
root=$(cd "$here/../../.."; pwd)
out=$1; mkdir -p "$out"
files=$(ls "$root"/site/pieces/*${2:-}*.xml)
(cd "$here" && fvm dart run bin/svg.dart "$HOME/.pub-cache/hosted/pub.dev/khuur_sheet_music-0.7.0/fonts/Bravura.otf" "$out" $files)
for svg in "$out"/*.svg; do
  png="${svg%.svg}.png"
  wh=$(python3 -c "import json,sys;d=json.load(open(sys.argv[1]));print(d['width'],d['height'])" "${svg%.svg}.bars.json")
  "$here/svgshot.sh" "$svg" "$png" $wh
done
