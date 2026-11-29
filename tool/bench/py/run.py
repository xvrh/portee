"""Runs the benchmark of tool/bench/README.md and writes
out/bench/results.json and out/bench/summary.md.

  run.py [--targets=native,web,linux] [--quick]

`native` is an AOT build for this machine, `web` headless Chrome with JS and
Wasm builds, `linux` a Linux arm64 build in a container. Verovio is measured
beside it in each. `--quick` measures little, to show that all of it runs.
"""

import json
import platform
import shutil
import statistics
import subprocess
import sys
from pathlib import Path

BENCH = Path(__file__).resolve().parent.parent
ROOT = BENCH.parent.parent
OUT = ROOT / "out" / "bench"
PIECES = {
    "small": "tool/check/corpus/ours/01_au_clair.musicxml",
    "medium": "tool/check/corpus/ours/08_heidenroeslein.musicxml",
    "long": "tool/bench/pieces/long_flute_200.musicxml",
    "large": "tool/bench/pieces/erlkoenig.musicxml",
}
DART = ["fvm", "dart"] if shutil.which("fvm") else ["dart"]
IMAGE = "portee-bench-linux"


def run(command, **options):
    done = subprocess.run(command, cwd=ROOT, capture_output=True, text=True, **options)
    if done.returncode != 0:
        raise SystemExit(f"{' '.join(map(str, command))}\n{done.stdout}{done.stderr}")
    return done.stdout


def json_of(command):
    return json.loads(run(command).strip().splitlines()[-1])


def compile_dart(kind, source, output, *flags):
    output.parent.mkdir(parents=True, exist_ok=True)
    run([*DART, "compile", kind, *flags, f"tool/bench/dart/{source}", "-o", str(output)])


def medians(runs):
    return {key: statistics.median(r[key] for r in runs) for key in runs[0]}


def measure(engines, settings):
    """Every piece under every engine of [engines], each a command that takes
    a mode and a piece."""
    budget, colds = settings
    result = {}
    for engine, (command, path) in engines.items():
        pieces = {}
        for name, piece in PIECES.items():
            pieces[name] = {
                "warm": json_of([*command, "warm", path(piece), str(budget)]),
                "cold": medians([json_of([*command, "cold", path(piece)]) for _ in range(colds)]),
            }
        large = path(PIECES["large"])
        peak = statistics.median(json_of([*command, "rss", large])["rss"] for _ in range(3))
        read = statistics.median(json_of([*command, "read", large])["rss"] for _ in range(3))
        result[engine] = {"pieces": pieces, "rss": {"peak": peak, "read": read}}
    return result


def native(settings):
    binary = OUT / "native" / "bench"
    compile_dart("exe", "bin/bench.dart", binary)
    sizes = {}
    for name in ("size", "empty"):
        snapshot = OUT / "native" / f"{name}.aot"
        compile_dart("aot-snapshot", f"bin/{name}.dart", snapshot)
        sizes[name] = snapshot.stat().st_size
    python = ROOT / "tool/check/.venv/bin/python"
    result = measure(
        {
            "portee": ([str(binary)], str),
            "verovio": ([str(python), "-I", "tool/bench/py/verovio_steps.py"], str),
        },
        settings,
    )
    result["portee"]["code"] = sizes["size"] - sizes["empty"]
    package = run([str(python), "-I", "-c", "import verovio, pathlib; print(pathlib.Path(verovio.__file__).parent)"])
    result["verovio"]["code"] = sum(
        f.stat().st_size
        for f in Path(package.strip()).rglob("*")
        if f.is_file() and "__pycache__" not in f.parts
    )
    return result


def linux(settings):
    binary = OUT / "linux" / "bench"
    compile_dart("exe", "bin/bench.dart", binary, "--target-os=linux", "--target-arch=arm64")
    run(["docker", "build", "--platform=linux/arm64", "-t", IMAGE, "tool/bench/linux"])
    container = run([
        "docker", "run", "-d", "--rm", "--platform=linux/arm64",
        "-v", f"{ROOT}:/repo:ro", "-w", "/repo", IMAGE, "sleep", "3600",
    ]).strip()
    inside = ["docker", "exec", container]
    try:
        return measure(
            {
                "portee": ([*inside, "/repo/out/bench/linux/bench"], lambda p: f"/repo/{p}"),
                "verovio": ([*inside, "/venv/bin/python", "-I", "/repo/tool/bench/py/verovio_steps.py"],
                            lambda p: f"/repo/{p}"),
            },
            settings,
        )
    finally:
        run(["docker", "rm", "-f", container])


def web(settings):
    budget, colds = settings
    for name in ("main", "empty"):
        compile_dart("js", f"web/{name}.dart", OUT / "web/js" / f"{name}.dart.js", "-O4")
        compile_dart("wasm", f"web/{name}.dart", OUT / "web/wasm" / f"{name}.wasm")
    pieces = OUT / "web/pieces.json"
    pieces.write_text(json.dumps({name: str(ROOT / path) for name, path in PIECES.items()}))
    visits = 5 if colds > 5 else 1
    return json_of([
        "node", "tool/bench/js/web.mjs", str(OUT / "web"), str(pieces),
        f"--visits={visits}", f"--budget={min(budget, 300)}",
    ])


def ms(value):
    return f"{value:.0f}" if value >= 100 else f"{value:.1f}" if value >= 10 else f"{value:.2f}"


def table(header, rows):
    lines = ["| " + " | ".join(header) + " |", "|" + "---|" * len(header)]
    return "\n".join(lines + ["| " + " | ".join(row) + " |" for row in rows])


def native_tables(title, result):
    rows = []
    for engine, data in result.items():
        for piece, timed in data["pieces"].items():
            warm, cold = timed["warm"], timed["cold"]
            rows.append([
                f"{engine}, {piece}",
                *[f"{ms(warm[s]['median'])} ({ms(cold[s])})" for s in ("import", "layout")],
                *[f"{ms(warm[s]['median'])} / {ms(warm[s]['p90'])}" for s in ("spacing", "lines")],
                f"{ms(warm['timeline']['median'])} ({ms(cold['timeline'])})",
                ms(cold["first"]),
                ms(cold["init"]) if "init" in cold else "–",
            ])
    memory = ", ".join(
        f"{engine} +{(d['rss']['peak'] - d['rss']['read']) / 1e6:.0f} MB "
        f"(reading the file: {d['rss']['read'] / 1e6:.0f} MB)"
        for engine, d in result.items()
    )
    parts = [
        f"## {title}",
        "Warm median (cold in brackets), ms; re-layout as median / p90. A staff size is the painter's to scale.",
        table(
            ["", "import", "layout", "spacing ×1.5", "line widths ×2.5", "timeline", "first ribbon, cold", "init"],
            rows,
        ),
        f"Peak RSS on the large piece: {memory}.",
    ]
    if "code" in result["portee"]:
        parts.append(
            f"Code size: portee adds {result['portee']['code'] / 1024:.0f} KB of AOT snapshot; "
            f"Verovio's package is {result['verovio']['code'] / 1e6:.1f} MB."
        )
    return "\n\n".join(parts)


def web_tables(result):
    sizes = result["sizes"]
    head = []
    for kind in ("js", "wasm", "verovio"):
        added = sizes[kind].get("added")
        head.append([
            kind,
            f"{sizes[kind]['download'] / 1024:.0f} KB" + (f" (+{added / 1024:.0f})" if added else ""),
            ms(result[kind]["startup"]),
            ms(result[kind]["first"]),
        ])
    rows = []
    for kind in ("js", "wasm", "verovio"):
        for piece, warm in result[kind]["warm"].items():
            rows.append([
                f"{kind}, {piece}",
                *[ms(warm[s]["median"]) for s in ("import", "layout")],
                *[f"{ms(warm[s]['median'])} / {ms(warm[s]['p90'])}" for s in ("spacing", "lines")],
                ms(warm["timeline"]["median"]),
            ])
    return "\n\n".join([
        "## Web, headless Chrome",
        "`js` and `wasm` are portee. Download is brotli 11 (added over an empty program); times in ms.",
        table(["", "download", "startup", "first ribbon (large)"], head),
        table(["warm", "import", "layout", "spacing ×1.5", "line widths ×2.5", "timeline"], rows),
    ])


def machine():
    if sys.platform == "darwin":
        return run(["sysctl", "-n", "machdep.cpu.brand_string"]).strip()
    return platform.processor() or platform.machine()


def main():
    targets = ["native", "web", "linux"]
    quick = "--quick" in sys.argv
    for arg in sys.argv[1:]:
        if arg.startswith("--targets="):
            targets = arg.split("=", 1)[1].split(",")
        elif arg != "--quick":
            raise SystemExit(f"unknown argument {arg}")
    settings = (100, 3) if quick else (1000, 15)
    OUT.mkdir(parents=True, exist_ok=True)
    results = {"machine": machine(), "quick": quick}
    sections = [f"# Benchmark ({results['machine']}{', quick' if quick else ''})"]
    for target in targets:
        print(f"bench: {target}", flush=True)
        if target == "native":
            results[target] = native(settings)
            sections.append(native_tables(f"{platform.system()} {platform.machine()}, AOT", results[target]))
        elif target == "web":
            results[target] = web(settings)
            sections.append(web_tables(results[target]))
        elif target == "linux":
            results[target] = linux(settings)
            sections.append(native_tables("Linux arm64 in a container, AOT", results[target]))
        else:
            raise SystemExit(f"unknown target {target}")
        (OUT / "results.json").write_text(json.dumps(results, indent=1))
        (OUT / "summary.md").write_text("\n\n".join(sections) + "\n")
    print((OUT / "summary.md").read_text())


if __name__ == "__main__":
    main()
