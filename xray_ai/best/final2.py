"""Second round: joins the first models with those taught with both sets, and tests before and after.

  python -m best.final2 --data <mopg7> --sets <answers> --other <other set> --others <answers there> --before <system.json> --to <folder>

Choices are made on MOPG-7's checking pictures only. The other set's checking and test pictures
come from other hospitals and taught nothing, so they show how it does on new machines. They
are drawn differently there, so there a finding counts when our box points at the right spot."""
import argparse, json, pathlib

from .common import KINDS, load, truth
from .join import System, again, show

THERE = {"missing": "gap", "rootCanal": "point", "caries": "point", "fractured": "point", "impacted": "box"}
PLACE = {"missing": "gap"}


def main():
    p = argparse.ArgumentParser()
    for w in ("data", "sets", "other", "others", "before", "to"):
        p.add_argument("--" + w, required=True, type=pathlib.Path)
    p.add_argument("--few", type=int, default=0)
    a = p.parse_args()
    members = {"own": (["own"], 1.0), "gaps": (["gaps"], 1.0)}
    for n in ("wide", "large", "wide2", "large2"):
        if (a.sets / f"{n}_test.npz").exists():
            members[n] = ([n, n + "_mirror"], 1.0)
    tags = [t for ts, _ in members.values() for t in ts]
    true = {s: [(b, k) for _, b, k in truth(a.data, s)[:a.few or None]] for s in ("val", "test")}
    read = lambda folder, split: {t: load(folder / f"{t}_{split}.npz")[:a.few or None] for t in tags}
    val = read(a.sets, "val")

    after, before = System(members), again(json.loads(a.before.read_text()))
    table = after.choose(val, true["val"])
    print("\nChecking pictures (val): the best ways to join, AP50")
    for k, row in table.items():
        print(f"  {k}: " + ", ".join(f"{v:.3f} {n}" for n, v in sorted(row.items(), key=lambda r: -r[1])[:4]))
    print("\nChosen on val:", {KINDS[c]: "+".join(p) for c, p in after.pick.items()}, flush=True)
    a.to.mkdir(parents=True, exist_ok=True)
    (a.to / "system.json").write_text(json.dumps(after.dump(), indent=1))
    out = dict(ways=table)
    for name, s in (("before", before), ("after", after)):
        out[f"val_{name}"] = s.score(val, true["val"])
        out[f"val_{name}"]["by place"] = s.score(val, true["val"], only=["missing"], rules=PLACE)["missing"]
        show(f"{name.upper()}, checking pictures (a little flattering)", out[f"val_{name}"])

    test = read(a.sets, "test")
    for name, s in (("before", before), ("after", after)):
        out[f"test_{name}"] = s.score(test, true["test"])
        out[f"test_{name}"]["by place"] = s.score(test, true["test"], only=["missing"], rules=PLACE)["missing"]
        show(f"{name.upper()}, test pictures", out[f"test_{name}"])
    marks, there = [], {t: [] for t in tags}
    for split in ("val", "test"):
        marks += [(b, k) for _, b, k in truth(a.other, split)[:a.few or None]]
        for t, rows in read(a.others, split).items():
            there[t] += rows
    for name, s in (("before", before), ("after", after)):
        out[f"outside_{name}"] = s.score(there, marks, only=list(THERE), rules=THERE)
        show(f"{name.upper()}, OTHER HOSPITALS, {len(marks)} pictures, by place", out[f"outside_{name}"])
    (a.to / "result.json").write_text(json.dumps(out, indent=1))


if __name__ == "__main__":
    main()
