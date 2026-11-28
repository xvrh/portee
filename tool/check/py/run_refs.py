"""Runs refs.py (verovio, source) on every corpus piece, one process each.

  run_refs.py GOLDEN OUTDATA [--only=SUBSTR] [--jobs=6] [--modes=verovio,source]
"""

import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

golden, outdata = Path(sys.argv[1]), Path(sys.argv[2])
opts = dict(a[2:].split("=", 1) for a in sys.argv[3:] if a.startswith("--"))
only = opts.get("only")
jobs = int(opts.get("jobs", 6))
modes = opts.get("modes", "verovio,source").split(",")
py = str(golden / ".venv/bin/python")
script = str(golden / "py/refs.py")

pieces = sorted(p for p in (golden / "corpus").glob("*/*.musicxml")
                if not only or only in f"{p.parent.name}/{p.stem}")
tasks = [(m, p) for p in pieces for m in modes]


def run(task):
    mode, p = task
    out = outdata / p.parent.name / p.stem
    t0 = time.perf_counter()
    try:
        r = subprocess.run([py, "-I", script, mode, str(p), str(out)], capture_output=True, text=True, timeout=300)
        status = "ok" if r.returncode == 0 else f"exit {r.returncode}: {r.stderr.strip()[-300:]}"
        if r.returncode != 0 and mode == "verovio":
            (out / "verovio.json").write_text(
                '{"engine":"verovio","import":{"ok":false,"error":"process died: exit %d"},"layout":{"ok":false}}' % r.returncode)
    except subprocess.TimeoutExpired:
        status = "timeout"
    return f"{p.parent.name}/{p.stem} {mode} {1000 * (time.perf_counter() - t0):.0f} ms {status}"


t0 = time.perf_counter()
with ThreadPoolExecutor(jobs) as ex:
    for line in ex.map(run, tasks):
        print(line, flush=True)
print(f"refs done in {time.perf_counter() - t0:.1f} s")
