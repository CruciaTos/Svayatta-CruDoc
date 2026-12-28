"""Joins every model's answers and scores the result.

  python -m best.final --data <mopg7> --sets <folder> --to <folder>"""
import argparse, json, pathlib

from .common import KINDS, load, truth
from .join import System, show


def main():
    p = argparse.ArgumentParser()
    for w in ("data", "sets", "to"):
        p.add_argument("--" + w, required=True, type=pathlib.Path)
    p.add_argument("--few", type=int, default=0)
    a = p.parse_args()
    members = {"own": (["own"], 1.0), "gaps": (["gaps"], 1.0)}
    for n in ("wide", "large"):
        if (a.sets / f"{n}_test.npz").exists():
            members[n] = ([n, n + "_mirror"], 1.0)
    tags = [t for ts, _ in members.values() for t in ts]
    true = {s: [(b, k) for _, b, k in truth(a.data, s)[:a.few or None]] for s in ("val", "test")}
    val = {t: load(a.sets / f"{t}_val.npz") for t in tags}

    s = System(members)
    table = s.choose(val, true["val"])
    print("\nChecking pictures (val): every way to join, AP50")
    for k, row in table.items():
        print(f"  {k}")
        for names, v in sorted(row.items(), key=lambda r: -r[1]):
            print(f"    {v:.3f}  {names}")
    print("\nChosen on val:", {KINDS[c]: "+".join(p) for c, p in s.pick.items()}, flush=True)
    seen = s.score(val, true["val"])
    show("Joined system, checking pictures (chosen on these, so a little flattering)", seen)
    a.to.mkdir(parents=True, exist_ok=True)
    (a.to / "system.json").write_text(json.dumps(s.dump(), indent=1))

    # Only now the test pictures.
    test = {t: load(a.sets / f"{t}_test.npz") for t in tags}
    alone = {}
    for n in members:
        one = System({n: members[n]})
        one.ab, one.cut = s.ab, s.cut
        one.pick = {c: (n,) if one.ready(n, c) else () for c in range(len(KINDS))}
        kinds = [c for c in one.pick if one.pick[c]]
        alone[n] = {}
        from .common import ap50, hits
        for c in kinds:
            marks = [b[k == c] for b, k in true["test"]]
            alone[n][KINDS[c]] = round(ap50(hits(one.answer(test, (n,), c), marks), sum(map(len, marks))), 3)
        if len(kinds) == len(KINDS):
            alone[n]["average"] = round(sum(alone[n].values()) / len(KINDS), 3)
    show("Each model by itself, test pictures (AP50)", alone)
    result = s.score(test, true["test"])
    show("JOINED SYSTEM, test pictures", result)
    (a.to / "result.json").write_text(json.dumps(dict(val=seen, test=result, alone=alone, ways=table), indent=1))


if __name__ == "__main__":
    main()
