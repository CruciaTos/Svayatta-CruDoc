"""Uses everything the second round learned. The models taught with both sets have a second answer for
four findings, in the way the other hospitals mark them (other.py, OWN). Until now it was thrown away.

  python -m best.both --data <mopg7> --sets <answers> --other <other set> --others <answers there> \\
      --own <answers with the second heads> --system <system.json> --to <folder>

Which models, and how much the second answer counts, is chosen on the checking pictures of both places.
One cut-off serves everywhere, and it must keep the false alarms within the limit in each place, not
on average: a clinic does not choose which hospital it is like. The test pictures are scored after."""
import argparse, functools, itertools, json, pathlib

import numpy as np

from .common import KINDS, RULES, ap50, hits, load, truth
from .join import again, chance, fuse, honest, one
from .other import MORE, OWN, sites
from .review import JUDGE, cut_at

COUNTS = (0.0, 0.3, 0.6, 1.0)
FINDINGS = [k for k in KINDS if k != "crown"]  # crowns are marked at home only: nothing to choose
MARGIN = 0.01


def strips(rows, least=0.2):
    """Neighbouring empty sites as one strip, the way a missing tooth is judged: the mean of the chances."""
    out = []
    for b, s in rows:
        up, new, chances = s >= least, [], []
        for g in sites((b[up] * [2000, 1000, 2000, 1000]).tolist()) / [2000, 1000, 2000, 1000]:
            x, y = (b[up][:, 0] + b[up][:, 2]) / 2, (b[up][:, 1] + b[up][:, 3]) / 2
            inside = (x >= g[0]) & (x <= g[2]) & (np.abs(y - (g[1] + g[3]) / 2) < (g[3] - g[1]) / 2)
            new.append(g)
            chances.append(s[up][inside].mean() if inside.any() else 0.0)
        out.append((np.concatenate([np.array(new).reshape(-1, 4), b[~up]]).astype(np.float32), np.concatenate([chances, s[~up]]).astype(np.float32)))
    return out


def merged(main, own, count, rule):
    """One answer out of two. A spot both point at gets surer; a spot only the second head sees is added,
    counting [count] of its chance."""
    if not count:
        return main
    out = []
    for (b, s), (b2, s2) in zip(main, own):
        s, extra = s.astype(float).copy(), []
        for q in np.argsort(-s2, kind="stable"):
            p = count * float(s2[q])
            if len(b):
                x = b2[q][None]
                near = RULES["gap"](b, x)[:, 0] if rule == "gap" else np.maximum(RULES["point"](b, x)[:, 0], RULES["point"](x, b)[0])
                r = int(np.argmax(np.where(near >= 0.5, s + 1, 0)))
                if near[r] >= 0.5:
                    s[r] = 1 - (1 - s[r]) * (1 - p)
                    continue
            extra.append((b2[q], p))
        out.append((np.concatenate([b, np.array([e[0] for e in extra], np.float32).reshape(-1, 4)]).astype(np.float32),
                    np.concatenate([s, [e[1] for e in extra]]).astype(np.float32)))
    return out


def main():
    p = argparse.ArgumentParser()
    for w in ("data", "sets", "other", "others", "own", "system", "to"):
        p.add_argument("--" + w, required=True, type=pathlib.Path)
    p.add_argument("--few", type=int, default=0)
    a = p.parse_args()
    few, now = a.few or None, again(json.loads(a.system.read_text()))
    places = {"home": (a.data, a.sets), "other": (a.other, a.others)}
    true = {(w, s): truth(d, s)[:few] for w, (d, _) in places.items() for s in ("val", "test")}
    tags = [t for ts, _ in now.members.values() for t in ts]
    said = {(w, s): {t: load(f / f"{t}_{s}.npz")[:few] for t in tags} for w, (_, f) in places.items() for s in ("val", "test")}
    heads = {n: [t for t in (n, n + "_mirror") if (a.own / f"home_{t}_test.npz").exists()] for n in ("wide2", "large2", "wide_both", "large_both")}
    second = {(w, s, t): load(a.own / f"{w}_{t}_{s}.npz")[:few] for w, s in true for ts in heads.values() for t in ts}
    groups = {g: [t for n in ns for t in heads[n]] for g, ns in
              {"finished": ("wide2", "large2"), "both": ("wide_both", "large_both"), "all four": tuple(heads)}.items()}
    groups = {g: ts for g, ts in groups.items() if ts}
    marks = lambda w, s, c: [b[k == c] for _, b, k in true[w, s]]
    found = lambda pairs, cut, n: sum(r for q, r in pairs if q >= cut) / max(n, 1)
    out = {}
    for kind in FINDINGS:
        c, (rule, limit) = KINDS.index(kind), JUDGE[kind]
        name = OWN.get(kind, kind)
        c2, count = MORE.index(name), lambda w, s: sum(map(len, marks(w, s, c)))
        scale = {t: honest(hits(one(second["other", "val", t], c2), [b[k == c2] for _, b, k in truth(a.other, "val", len(MORE))[:few]], "point"))
                 for ts in groups.values() for t in ts}

        def own(w, s, g):
            per = [one(second[w, s, t], c2) for t in groups[g]]
            rows = [fuse([(b, chance(q, scale[t]), 1.0) for t, (b, q) in zip(groups[g], r)]) for r in zip(*per)]
            return strips(rows) if rule == "gap" else rows

        mains = {"now": now.pick[c]}
        new = tuple(n for n in now.pick[c] if n.endswith("2"))
        if new and new != now.pick[c]:
            mains["taught with both"] = new
        first = {(m, w, s): now.answer(said[w, s], ns, c) for m, ns in mains.items() for w, s in true}
        extra = {(g, w, s): own(w, s, g) for g in groups for w, s in true}

        @functools.lru_cache(None)
        def pairs(way, w, s):
            m, g, n = way
            return hits(merged(first[m, w, s], extra[g, w, s], n, rule), marks(w, s, c), rule)

        def at(way, r=limit):  # the cut-off that keeps to the limit in both places
            return max(cut_at(pairs(way, w, "val"), r * len(true[w, "val"])) for w in places)

        def good(way):
            cut = at(way)
            return float(np.mean([found(pairs(way, w, "val"), cut, count(w, "val")) for w in places]))

        ways = [(m, g, n) for m, g, n in itertools.product(mains, groups, COUNTS) if n or g == next(iter(groups))]
        table = {w: good(w) for w in ways}
        start, best = ways[0], max(table, key=table.get)
        best = best if table[best] > table[start] + MARGIN else start
        print(f"\n{kind}: found on val, both places, with at most {limit} false alarms: {table[start]:.3f} now, {table[best]:.3f} with {best}", flush=True)
        row = out[kind] = dict(way=best, val=round(table[best], 3), val_before=round(table[start], 3), scale={t: list(map(float, x)) for t, x in scale.items()})
        for label, way in (("before", start), ("after", best)):
            for r in sorted({limit, 0.2, 0.5, 1.0}):
                cut = at(way, r)
                row[f"{label} at {r}"] = got = {"cut": round(float(cut), 4)}
                for w in places:
                    ps, n = pairs(way, w, "test"), len(true[w, "test"])
                    got[w] = dict(found=round(found(ps, cut, count(w, "test")), 3), alarms=round(sum(not x for q, x in ps if q >= cut) / n, 3))
                print(f"  test, {label}, limit {r}: " + "; ".join(f"{w} {got[w]['found']} at {got[w]['alarms']}" for w in places), flush=True)
            row[f"{label} ap50"] = {w: round(ap50(pairs(way, w, "test"), count(w, "test")), 3) for w in places}
            print(f"  test, {label}, whole curve: {row[f'{label} ap50']}", flush=True)
    a.to.mkdir(parents=True, exist_ok=True)
    (a.to / "both.json").write_text(json.dumps(out, indent=1))


if __name__ == "__main__":
    main()
