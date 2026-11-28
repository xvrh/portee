#!/bin/sh
# Once per checkout: the Python references (music21, Verovio) in .venv and
# puppeteer-core in node_modules. Needs python3.14, node and Google Chrome.
set -e
cd "$(dirname "$0")"
python3.14 -m venv .venv
.venv/bin/python -m pip install -q -r requirements.txt
npm ci --silent --no-audit --no-fund
