"""Verovio natively, one mode on one piece, printing JSON like dart/bin/bench.

  verovio_steps.py warm PIECE [budget-ms]
  verovio_steps.py cold PIECE
  verovio_steps.py rss PIECE
  verovio_steps.py read PIECE

Verovio keeps a timemap once made, so each timed one follows a fresh load.
With `breaks: "none"`, redoLayout does not apply a spacing or line width
change, so a setting change costs a loadData and a render. Layout is the
first renderToSVG after a loadData.
"""

import json
import resource
import sys
import time

OPTIONS = {
    "breaks": "none", "adjustPageWidth": True, "adjustPageHeight": True,
    "header": "none", "footer": "none",
}
# Spacing x1.5, and staff lines, stems and ledgers x2.5 up to Verovio's maxima.
SPACING = {"spacingLinear": 0.375}
LINES = {"staffLineWidth": 0.3, "stemWidth": 0.5, "ledgerLineThickness": 0.5}


def once(body):
    t = time.perf_counter()
    body()
    return 1000 * (time.perf_counter() - t)


def warm(body, budget, prepare=lambda: None):
    def timed():
        prepare()
        return once(body)

    spent, calls = 0.0, 0
    while calls < 5 or (spent < budget / 3 and calls < 400):
        spent += timed()
        calls += 1
    count = min(400, max(30, round(budget / (spent / calls))))
    times = sorted(timed() for _ in range(count))
    return {"median": times[len(times) // 2], "p90": times[len(times) * 9 // 10]}


def toolkit(options):
    import verovio

    verovio.enableLog(verovio.LOG_OFF)
    tk = verovio.toolkit()
    tk.setOptions(options)
    return tk


def warm_steps(xml, budget):
    tk = toolkit(OPTIONS)
    load = lambda: tk.loadData(xml)
    render = lambda: tk.renderToSVG(1)

    def relaid(change):
        changed = toolkit({**OPTIONS, **change})

        def body():
            changed.loadData(xml)
            changed.renderToSVG(1)

        return body

    unrolled = toolkit({**OPTIONS, "expandAlways": True})

    def drawn():
        unrolled.loadData(xml)
        unrolled.renderToSVG(1)

    return {
        "import": warm(load, budget),
        "layout": warm(render, budget, prepare=load),
        "spacing": warm(relaid(SPACING), budget),
        "lines": warm(relaid(LINES), budget),
        "timeline": warm(
            lambda: unrolled.renderToTimemap({"includeMeasures": True}),
            budget,
            prepare=drawn,
        ),
    }


def cold(xml):
    state = {}
    init = once(lambda: state.update(tk=toolkit({**OPTIONS, "expandAlways": True})))
    tk = state["tk"]
    load = once(lambda: tk.loadData(xml))
    layout = once(lambda: tk.renderToSVG(1))
    timeline = once(lambda: tk.renderToTimemap({"includeMeasures": True}))
    return {"init": init, "import": load, "layout": layout,
            "first": init + load + layout, "timeline": timeline}


def peak_rss():
    peak = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
    return peak if sys.platform == "darwin" else peak * 1024


def main():
    mode, path, *rest = sys.argv[1:]
    with open(path, encoding="utf-8") as file:
        xml = file.read()
    if mode == "warm":
        result = warm_steps(xml, float(rest[0]) if rest else 1000)
    elif mode == "cold":
        result = cold(xml)
    elif mode == "rss":
        tk = toolkit({**OPTIONS, "expandAlways": True})
        tk.loadData(xml)
        tk.renderToSVG(1)
        tk.renderToTimemap({"includeMeasures": True})
        result = {"rss": peak_rss()}
    elif mode == "read":
        result = {"rss": peak_rss(), "length": len(xml)}
    else:
        raise SystemExit(f"unknown mode {mode}")
    print(json.dumps(result))


if __name__ == "__main__":
    main()
