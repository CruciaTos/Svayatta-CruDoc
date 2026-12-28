"""Joins the models. Every choice is made on the checking pictures (val). The test
pictures are scored once, at the end, for the joined system as chosen."""
import itertools, json

import numpy as np
from scipy.optimize import minimize

from .common import KINDS, LEVEL, ap50, hits, same_gap


def honest(pairs):
    """Turns a model's score into a chance of being right: p = sigmoid(a * logit(score) + b), a >= 0."""
    if len(pairs) < 5 or len({r for _, r in pairs}) < 2:
        return 1.0, 0.0
    s, r = np.array([p[0] for p in pairs]), np.array([p[1] for p in pairs], float)
    z = np.log(s.clip(1e-4, 1 - 1e-4) / (1 - s.clip(1e-4, 1 - 1e-4)))

    def cost(w):
        q = np.exp(w[0]) * z + w[1]
        return (np.logaddexp(0, q) - r * q).mean() + 0.01 * (w[0] ** 2 + 0.1 * w[1] ** 2)
    a, b = minimize(cost, [0.0, 0.0]).x
    return float(np.exp(a)), float(b)


def chance(s, ab):
    s = np.clip(s, 1e-4, 1 - 1e-4)
    return 1 / (1 + np.exp(-(ab[0] * np.log(s / (1 - s)) + ab[1])))


def fuse(parts, over=0.5, rule="box"):
    """Weighted boxes fusion for one class of one picture. parts: [(boxes, chances, weight)].
    Boxes that agree become one; how many models agree decides its score."""
    total = sum(w for _, _, w in parts)
    rows = sorted(((p, k, w, b) for k, (bs, ps, w) in enumerate(parts) for b, p in zip(bs, ps)), key=lambda r: -r[0])
    if not rows:
        return np.zeros((0, 4), np.float32), np.zeros(0, np.float32)
    box, area = np.zeros((len(rows), 4)), np.zeros(len(rows))
    add, mass, who, n = np.zeros((len(rows), 4)), np.zeros(len(rows)), np.zeros((len(rows), len(parts)), bool), 0
    for p, k, w, b in rows:
        b = b.astype(np.float64)
        mine, at = (b[2] - b[0]) * (b[3] - b[1]), -1
        if n:
            g = box[:n]
            along = np.clip(np.minimum(g[:, 2], b[2]) - np.maximum(g[:, 0], b[0]), 0, None)
            shared = along * np.clip(
                np.minimum(g[:, 3], b[3]) - np.maximum(g[:, 1], b[1]), 0, None)
            v = shared / np.clip(area[:n] + mine - shared, 1e-12, None)
            if rule == "gap":  # thin strips: the same stretch of the same jaw, whatever the height
                v = along / np.clip(g[:, 2] - g[:, 0] + b[2] - b[0] - along, 1e-12, None)
                v[np.abs(g[:, 1] + g[:, 3] - b[1] - b[3]) / 2 > LEVEL] = 0
            v[who[:n, k]] = 0
            if v.max() > over:
                at = int(v.argmax())
        if at < 0:
            at, n = n, n + 1
        who[at, k] = True
        add[at] += b * (p * w)
        mass[at] += p * w
        box[at] = add[at] / mass[at]
        area[at] = (box[at, 2] - box[at, 0]) * (box[at, 3] - box[at, 1])
    box, score = box[:n].astype(np.float32), (mass[:n] / total).astype(np.float32)
    if rule == "gap" and n > 1:  # one strip for one gap: the surest
        order, keep = np.argsort(-score, kind="stable"), []
        same = same_gap(box, box) > over
        for i in order:
            if not any(same[i, j] for j in keep):
                keep.append(i)
        box, score = box[keep], score[keep]
    return box, score


def one(rows, c, few=60):
    """[(boxes, scores)] of class c, at most [few] a picture."""
    out = []
    for b, s, k in rows:
        m = np.flatnonzero(k == c)
        m = m[np.argsort(-s[m])][:few]
        out.append((b[m], s[m]))
    return out


class System:
    """members: {name: ([tags], weight)}; a tag is one set of answers, such as "a" and "a_mirror"."""

    def __init__(self, members, rules=None):
        self.rules = {"missing": "gap"} if rules is None else rules  # how a finding is joined and judged; else by box
        self.members, self.ab, self.pick, self.cut = members, {}, {}, {}

    def rule(self, c):
        return self.rules.get(KINDS[c], "box")

    def ready(self, name, c):
        return [t for t in self.members[name][0] if (t, c) in self.ab]

    def answer(self, sets, names, c):
        tags = [(t, self.members[n][1] / len(self.members[n][0])) for n in names for t in self.members[n][0] if (t, c) in self.ab]
        per = {t: one(sets[t], c) for t, _ in tags}
        n = len(next(iter(sets.values())))
        return [fuse([(per[t][i][0], chance(per[t][i][1], self.ab[t, c]), w) for t, w in tags], rule=self.rule(c)) for i in range(n)]

    def choose(self, sets, true, margin=0.015):
        """For each finding: all models together, unless fewer are clearly better on val."""
        table = {}
        for c, kind in enumerate(KINDS):
            marks = [b[k == c] for b, k in true]
            n = sum(map(len, marks))
            for name, (tags, _) in self.members.items():
                for t in tags:
                    if any((k == c).any() for _, _, k in sets[t]):
                        self.ab[t, c] = honest(hits(one(sets[t], c), marks, self.rule(c)))
            can = [m for m in self.members if self.ready(m, c)]
            row = {}

            def tried(names):
                if names not in row:
                    row[names] = ap50(hits(self.answer(sets, names, c), marks, self.rule(c)), n)
                return row[names]
            if len(can) <= 4:
                for r in range(1, len(can) + 1):
                    for names in itertools.combinations(can, r):
                        tried(names)
            else:  # too many ways, and the luckiest of many is not the best: add one model at a time
                has = ()
                while len(has) < len(can):
                    has = max((tuple(m for m in can if m in has or m == x) for x in can if x not in has), key=tried)
            whole, top = tuple(can), max(row, key=row.get)
            self.pick[c] = whole if row[whole] >= row[top] - margin else top
            table[kind] = {"+".join(k): round(v, 3) for k, v in row.items()}
            # Where to draw the line: the best balance of found and right on val.
            pairs = sorted(hits(self.answer(sets, self.pick[c], c), marks, self.rule(c)), reverse=True)
            tp = np.cumsum([p[1] for p in pairs])
            f = 2 * tp / (np.arange(1, len(pairs) + 1) + max(n, 1))
            self.cut[c] = pairs[int(f.argmax())][0] if pairs else 1.0
        return table

    def score(self, sets, true, rounds=500, only=KINDS, rules={}):
        """AP50 with a 95% range (by drawing pictures again), and found / right / false alarms at the cut.
        Judged by box, so that rounds can be compared, unless [rules] says otherwise."""
        out, n = {}, len(true)
        rng = np.random.default_rng(0)
        draws = [rng.integers(0, n, n) for _ in range(rounds)]
        every = np.full((rounds, len(KINDS)), np.nan)
        for c, kind in enumerate(KINDS):
            if kind not in only:
                continue
            marks = [b[k == c] for b, k in true]
            each = [hits([p], [t], rules.get(kind, "box")) for p, t in zip(self.answer(sets, self.pick[c], c), marks)]
            count = np.array([len(m) for m in marks])
            pairs = [p for e in each for p in e]
            for r, d in enumerate(draws):
                every[r, c] = ap50([p for i in d for p in each[i]], int(count[d].sum()))
            up = [p for p in pairs if p[0] >= self.cut[c]]
            ok = sum(p[1] for p in up)
            lo, hi = np.nanpercentile(every[:, c], [2.5, 97.5])
            out[kind] = dict(marks=int(count.sum()), ap50=round(ap50(pairs, int(count.sum())), 3), low=round(float(lo), 3), high=round(float(hi), 3),
                             found=round(ok / max(int(count.sum()), 1), 3), right=round(ok / max(len(up), 1), 3),
                             false_alarms=round((len(up) - ok) / n, 3), models="+".join(self.pick[c]))
        lo, hi = np.nanpercentile(np.nanmean(every, 1), [2.5, 97.5])
        out["average"] = dict(ap50=round(float(np.mean([out[k]["ap50"] for k in only])), 3), low=round(float(lo), 3), high=round(float(hi), 3))
        return out

    def dump(self):
        return dict(members=self.members, rules=self.rules, pick={KINDS[c]: list(p) for c, p in self.pick.items()},
                    cut={KINDS[c]: round(float(v), 4) for c, v in self.cut.items()},
                    scale={f"{t}|{KINDS[c]}": [round(x, 4) for x in ab] for (t, c), ab in self.ab.items()})


def again(said):
    """The System that dump() described."""
    s = System({n: (tags, w) for n, (tags, w) in said["members"].items()}, said.get("rules", {}))
    s.pick = {KINDS.index(k): tuple(p) for k, p in said["pick"].items()}
    s.cut = {KINDS.index(k): v for k, v in said["cut"].items()}
    s.ab = {(t.split("|")[0], KINDS.index(t.split("|")[1])): tuple(ab) for t, ab in said["scale"].items()}
    return s


def show(title, table):
    print(f"\n{title}", flush=True)
    for k, v in table.items():
        print(f"  {k:10s} " + "  ".join(f"{a} {b}" for a, b in v.items()), flush=True)
    return json.dumps(table)
