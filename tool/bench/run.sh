#!/bin/sh
# The benchmark of tool/bench/README.md. Outputs in out/bench/ at the repo
# root. Run tool/check/setup.sh once first (Verovio's wheel), and npm ci here.
#   tool/bench/run.sh [--targets=native,web,linux] [--quick]
set -e
cd "$(dirname "$0")"
[ -d node_modules ] || npm ci --silent --no-audit --no-fund
exec "${PYTHON:-../check/.venv/bin/python}" -I py/run.py "$@"
