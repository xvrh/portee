#!/bin/sh
# svgshot.sh IN.svg OUT.png WIDTH HEIGHT (own Chrome profile, so it never clashes with another run)
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --disable-gpu --no-first-run --user-data-dir="$(dirname "$0")/.chrome" --hide-scrollbars --default-background-color=FFFFFFFF --window-size=$3,$4 --screenshot="$2" "file://$(cd $(dirname $1); pwd)/$(basename $1)" >/dev/null 2>&1
