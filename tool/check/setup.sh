#!/bin/sh
# Once per checkout: the Python references (music21, Verovio) in .venv and
# puppeteer-core in node_modules. Needs Python 3.14 ($PYTHON), node and Google
# Chrome ($CHROME to point at another one).
set -e
cd "$(dirname "$0")"
"${PYTHON:-python3.14}" -m venv .venv
.venv/bin/python -m pip install -q -r requirements.txt
npm ci --silent --no-audit --no-fund
