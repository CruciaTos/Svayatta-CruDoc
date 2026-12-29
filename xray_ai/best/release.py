"""Packs the best models for the app's server, with a cut-off, a curve and a verdict for each finding.

  python -m best.release --data <mopg7> --other <other set> --sets <answers> --tips <root-tip set> --tipsets <answers> \\
      --weights wide2=<file> large2=<file> tips_wide=<file> tips_large=<file> --to <folder>

Cut-offs and curves come from the checking pictures of both places. The cut-off keeps the false
alarms within the plan's limit in each place, not on average. A finding passes only if it meets
its mark on the test pictures of two places or more: crowns are marked in one place only, so
they cannot pass yet. This is a first gate. The plan (section 5) asks for Indian X-rays."""
import argparse, datetime, json, pathlib

from calibrate import MARKS, at_least, count, curve

from .both import COUNTS, MARGIN
from .common import KINDS, hits, load, truth
from .join import honest, one
from .other import MORE, OWN
from .reader import NAME, VIEWS, answer, digest
from .review import cut_at

LIMIT = {**{k: m[1] for k, m in MARKS.items()}, "fractured": 0.2, "periapical": 0.3}
FOUND = {**{k: m[0] for k, m in MARKS.items()}, "periapical": 0.75}  # broken teeth have no mark in the plan
MAIN, TIPS = ("wide2", "large2"), ("tips_wide", "tips_large")
SHOW = 0.5  # the cut-off used while a finding is unproven may let through this many false alarms


def verdict(kind, recipe, places):
    """Fills in cut, points, pass and the test numbers. places: {name: ((sets, marks) of val, (sets, marks) of test)}."""
    pairs = {w: [hits(answer(sets, recipe), marks, recipe["rule"]) for sets, marks in both] for w, both in places.items()}
    size = {w: [(sum(map(len, m)), len(m)) for _, m in both] for w, both in places.items()}
    strict = max(cut_at(pairs[w][0], LIMIT[kind] * size[w][0][1]) for w in places)
    loose = max(cut_at(pairs[w][0], max(SHOW, LIMIT[kind]) * size[w][0][1]) for w in places)
    test = {w: count(pairs[w][1], strict, *size[w][1]) for w in places}
    good = [bool(kind in FOUND and at_least(t["found_count"], t["truths"]) >= FOUND[kind] and t["alarm_count"] <= LIMIT[kind] * t["pictures"])
            for t in test.values()]
    passed = len(good) > 1 and all(good)
    cut = strict if passed else loose
    return {**recipe, "cut": float(cut), "points": curve([p for w in places for p in pairs[w][0]]), "pass": passed,
            "test": {w: count(pairs[w][1], cut, *size[w][1]) for w in places}, "test_at_the_plan_limit": test}


def found(kind, recipe, places):
    """Found on val, the mean of the places, at the cut-off for the plan's limit."""
    pairs = {w: hits(answer(both[0][0], recipe), both[0][1], recipe["rule"]) for w, both in places.items()}
    cut = max(cut_at(pairs[w], LIMIT[kind] * len(places[w][0][1])) for w in places)
    return sum(sum(r for q, r in pairs[w] if q >= cut) / max(sum(map(len, places[w][0][1])), 1) for w in places) / len(places)


def main():
    p = argparse.ArgumentParser()
    for w in ("data", "other", "sets", "tips", "tipsets", "to"):
        p.add_argument("--" + w, required=True, type=pathlib.Path)
    p.add_argument("--weights", nargs="+", required=True)
    p.add_argument("--few", type=int, default=0)
    a = p.parse_args()
    few, weights = a.few or None, dict(w.split("=", 1) for w in a.weights)
    SPLIT = ("val", "test")
    sets = {(w, s): {n + v: load(a.sets / f"{w}_{n}{v}_{s}.npz")[:few] for n in MAIN for v in VIEWS} for w in ("home", "other") for s in SPLIT}
    true = {(w, s): truth(d, s, len(MORE))[:few] for w, d in (("home", a.data), ("other", a.other)) for s in SPLIT}
    kinds = {}
    for c, kind in enumerate(KINDS):
        rule = "gap" if kind == "missing" else "point"
        marks = lambda w, s, c: [b[k == c] for _, b, k in true[w, s]]
        places = {w: [(sets[w, s], marks(w, s, c)) for s in SPLIT] for w in ("home", "other") if kind != "crown" or w == "home"}
        learn = "home" if kind != "impacted" else "other"  # both sets mark impacted teeth alike; the other has more
        tags = [n + v for n in MAIN for v in VIEWS]
        fitted = lambda w, c, rule: {t: honest(hits(one(sets[w, "val"][t], c), marks(w, "val", c), rule)) for t in tags}
        recipe = {"nets": list(MAIN), "class": c, "rule": rule, "scale": fitted(learn, c, "gap" if rule == "gap" else "box")}
        ways = {0.0: recipe}
        if kind in OWN:
            c2 = MORE.index(OWN[kind])
            own = {"class": c2, "scale": fitted("other", c2, "point")}
            ways.update({n: {**recipe, "own": {**own, "count": n}} for n in COUNTS if n})
        table = {n: found(kind, r, places) for n, r in ways.items()}
        best = max(table, key=table.get)
        best = best if table[best] > table[0.0] + MARGIN else 0.0
        kinds[kind] = verdict(kind, ways[best], places)
    tip = lambda s: {f"tips_{n}{v}": load(a.tipsets / f"{n}{v}_{s}.npz")[:few] for n in ("wide", "large") for v in VIEWS}
    spots = lambda s: [b for _, b, _ in truth(a.tips, s)[:few]]
    kinds["periapical"] = verdict("periapical", {"nets": list(TIPS), "class": 0, "rule": "point", "scale": {}},
                                  {"hanoi": [(tip(s), spots(s)) for s in SPLIT], "far": [(tip(s), spots(s)) for s in ("far_val", "far")]})

    import torch
    a.to.mkdir(parents=True, exist_ok=True)
    nets = {}
    for n, file in weights.items():
        saved = torch.load(file, map_location="cpu", weights_only=False)  # our own file
        # Whole numbers, not half the size: rounding the weights moved some answers.
        torch.save({k: saved[k] for k in ("model", "args", "model_name", "model_config", "rfdetr_version") if k in saved}, a.to / f"{n}.pth")
        nets[n] = dict(file=f"{n}.pth", size=[1280, 640] if "wide" in n else [1664, 832], classes=1 if "tips" in n else len(MORE), sha256=digest(a.to / f"{n}.pth"))
        print(f"{n}: {(a.to / f'{n}.pth').stat().st_size / 1e6:.0f} MB", flush=True)
    day = datetime.date.today()
    (a.to / NAME).write_text(json.dumps(dict(model=f"opg-2 ({day.day} {day:%b %Y})", nets=nets, kinds=kinds), indent=1), encoding="utf-8")
    for kind, r in kinds.items():
        said = "; ".join(f"{w} {t['found']} at {t['false_alarms']}" for w, t in r["test"].items())
        print(f"{kind:10s} cut {r['cut']:.3f} own {r.get('own', {}).get('count', 0)}  test found / false alarms: {said}  {'PASS' if r['pass'] else 'unproven'}", flush=True)


if __name__ == "__main__":
    main()
