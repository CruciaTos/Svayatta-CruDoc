"""Missing teeth from tooth numbers. The dentists of MOPG-7 drew one box for each empty
site, however many teeth it once held. So: number the teeth, take each gap between them,
and let a small network learn which gaps are marked and how the box is drawn.

The tooth finder never saw MOPG-7, so what it says about the training pictures is as
honest as on new ones, and this can learn from them."""
import numpy as np
import torch
from torch import nn

from .common import iou

ARCHES = ([*range(18, 10, -1), *range(21, 29)], [*range(48, 40, -1), *range(31, 39)])  # left to right
SLOT = {n: i for i, n in enumerate(10 * q + t for q in (1, 2, 3, 4) for t in range(1, 9))}  # as in model.TEETH
WIDE = np.array([0.0, 0.95, 0.75, 0.85, 0.8, 0.8, 1.25, 1.2, 1.1])  # usual widths beside each other


def slots(found):
    """(scores 32, boxes 32 x 4) from one picture's (boxes, scores, classes): the best of each
    number, and one number for each tooth."""
    s, b = np.zeros(32, np.float32), np.zeros((32, 4), np.float32)
    for box, p, c in sorted(zip(*found), key=lambda r: r[1]):
        s[c], b[c] = p, box
    for c in np.argsort(-s):
        if s[c] <= 0:
            continue
        rest = [o for o in range(32) if o != c and 0 < s[o] < s[c]]
        if rest:
            same = iou(b[c][None], b[rest])[0] > 0.6
            s[np.array(rest)[same]] = 0
    return s, b


def sites(s, b, cuts=(0.2, 0.4, 0.6)):
    """Every gap that could be marked: (start box, what is known about it, arch)."""
    out, seen = [], set()
    there = s > 0.4
    size = [(b[SLOT[n]][2] - b[SLOT[n]][0]) / WIDE[n % 10] for a in ARCHES for n in a if there[SLOT[n]]]
    unit = float(np.median(size)) if size else 0.035
    tall = [b[i][3] - b[i][1] for i in range(32) if there[i]]
    tall = float(np.median(tall)) if tall else 0.17
    for jaw, arch in enumerate(ARCHES):
        ids = [SLOT[n] for n in arch]
        lines = [b[i] for i in ids if there[i]]
        other = [b[SLOT[n]] for n in ARCHES[1 - jaw] if there[SLOT[n]]]
        level = np.mean(lines, 0)[[1, 3]] if lines else (
            np.mean(other, 0)[[1, 3]] + (tall if jaw else -tall) if other else np.array([0.5, 0.67] if jaw else [0.33, 0.5]))
        for cut in cuts:
            have = [s[i] >= cut for i in ids]
            i = 0
            while i < 16:
                if have[i]:
                    i += 1
                    continue
                j = i
                while j + 1 < 16 and not have[j + 1]:
                    j += 1
                for p, q in {(i, j), (max(i, 1), j), (i, min(j, 14)), (max(i, 1), min(j, 14))}:
                    if p > q or (jaw, p, q) in seen:
                        continue
                    seen.add((jaw, p, q))
                    left = b[ids[i - 1]] if i > 0 else None
                    right = b[ids[j + 1]] if j < 15 else None
                    need = [WIDE[arch[k] % 10] * unit for k in range(i, j + 1)]
                    lead, tail = sum(need[:p - i]), sum(need[q - i + 1:])
                    width = sum(need[p - i:q - i + 1])
                    if left is not None and right is not None:
                        x0, x1 = left[2] + lead, right[0] - tail
                        if q == j and p == i:
                            x0, x1 = left[2], right[0]
                    elif left is not None:
                        x0 = left[2] + lead
                        x1 = x0 + width
                    elif right is not None:
                        x1 = right[0] - tail
                        x0 = x1 - width
                    else:
                        x0 = 0.5 - sum(need) / 2 + lead
                        x1 = x0 + width
                    space = x1 - x0
                    if space < 0.3 * unit:
                        m = (x0 + x1) / 2
                        x0, x1 = m - 0.15 * unit, m + 0.15 * unit
                    near = [n for n in (left, right) if n is not None]
                    y0, y1 = np.mean([[n[1], n[3]] for n in near], 0) if near else level
                    inside = s[ids[p:q + 1]]
                    teeth = [arch[k] % 10 for k in range(p, q + 1)]
                    know = [q - p + 1, space / unit, space / max(width, 1e-6), (x1 - x0) / unit, jaw,
                            abs((p + q) / 2 - 7.5) / 7.5, float(inside.max()), float(inside.mean()),
                            left is not None, right is not None,
                            s[ids[i - 1]] if i else 0, s[ids[j + 1]] if j < 15 else 0,
                            8 in teeth, all(t == 8 for t in teeth), 7 in teeth, 6 in teeth, min(teeth) <= 3,
                            there.sum() / 32, sum(have) / 16, unit * 20, tall * 5,
                            (near[0][3] - near[-1][3]) / tall if len(near) == 2 else 0, cut, p != i or q != j]
                    out.append((np.array([x0, y0, x1, y1], np.float32), np.array(know, np.float32), tall))
                i = j + 1
    return out


def shape(start, tall, move):
    """The start box, moved and sized by the four numbers the network gives."""
    w = start[:, 2] - start[:, 0]
    cx = (start[:, 0] + start[:, 2]) / 2 + move[:, 0] * w
    cy = (start[:, 1] + start[:, 3]) / 2 + move[:, 1] * tall
    w, h = w * np.exp(move[:, 2].clip(-2, 2)), tall * np.exp(move[:, 3].clip(-3, 1))
    return np.stack([cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2], 1).clip(0, 1).astype(np.float32)


def lesson(start, tall, marks):
    """For each candidate of a picture: 1 marked, 0 not, -1 unclear, and the four numbers to learn."""
    n = len(start)
    y, move = np.zeros(n, np.float32), np.zeros((n, 4), np.float32)
    if not n or not len(marks):
        return y, move
    over = np.clip(np.minimum(start[:, None, 2], marks[None, :, 2]) - np.maximum(start[:, None, 0], marks[None, :, 0]), 0, None)
    along = over / ((start[:, 2] - start[:, 0])[:, None] + (marks[:, 2] - marks[:, 0])[None] - over)
    cy = lambda z: (z[:, 1] + z[:, 3]) / 2
    along[np.abs(cy(start)[:, None] - cy(marks)[None]) > 0.75 * tall[:, None]] = 0
    m = along.argmax(1)
    best = along[np.arange(n), m]
    y[(best >= 0.3)] = -1
    y[best >= 0.5] = 1
    for g in range(len(marks)):  # each mark teaches at least its best gap
        k = along[:, g].argmax()
        if along[k, g] >= 0.25:
            y[k], m[k] = 1, g
    t = marks[m]
    w = start[:, 2] - start[:, 0]
    move = np.stack([((t[:, 0] + t[:, 2]) - (start[:, 0] + start[:, 2])) / 2 / w, (cy(t) - cy(start)) / tall,
                     np.log((t[:, 2] - t[:, 0]) / w), np.log((t[:, 3] - t[:, 1]) / tall)], 1).astype(np.float32)
    return y, move


class Judge(nn.Module):
    """Five small networks, each taught without a different fifth of the pictures."""

    def __init__(self, know=24, parts=5):
        super().__init__()
        self.register_buffer("mid", torch.zeros(know))
        self.register_buffer("wide", torch.ones(know))
        self.nets = nn.ModuleList(nn.Sequential(nn.Linear(know, 64), nn.SiLU(), nn.Dropout(0.1), nn.Linear(64, 64), nn.SiLU(),
                                                nn.Dropout(0.1), nn.Linear(64, 5)) for _ in range(parts))

    def forward(self, x):
        x = (x - self.mid) / self.wide
        return torch.stack([n(x) for n in self.nets])


def teach(pictures, marks, seed=0, steps=1500):
    """pictures: [(scores, boxes)] from slots(). marks: [missing boxes]. Returns the Judge."""
    torch.manual_seed(seed)
    X, Y, M, P = [], [], [], []
    for n, ((s, b), t) in enumerate(zip(pictures, marks)):
        c = sites(s, b)
        if not c:
            continue
        start, know, tall = np.stack([r[0] for r in c]), np.stack([r[1] for r in c]), np.array([r[2] for r in c], np.float32)
        y, m = lesson(start, tall, t)
        X.append(know), Y.append(y), M.append(m), P.append(np.full(len(c), n))
    X, Y, M, P = (torch.from_numpy(np.concatenate(z)) for z in (X, Y, M, P))
    j = Judge(X.shape[1])
    j.mid, j.wide = X.mean(0), X.std(0) + 1e-3
    for k, net in enumerate(j.nets):
        mine, held = (Y >= 0) & (P % len(j.nets) != k), (Y >= 0) & (P % len(j.nets) == k)
        x, y, m = (X[mine] - j.mid) / j.wide, Y[mine], M[mine]
        hx, hy, hm = (X[held] - j.mid) / j.wide, Y[held], M[held]
        opt = torch.optim.AdamW(net.parameters(), 2e-3, weight_decay=1e-2)
        best, keep = 1e9, None

        def cost(out, y, m):
            on = y > 0
            l = nn.functional.binary_cross_entropy_with_logits(out[:, 0], y)
            return l + (nn.functional.smooth_l1_loss(out[on, 1:], m[on], beta=0.1) * 2 if on.any() else 0)
        for step in range(steps):
            net.train()
            at = torch.randint(len(x), (256,))
            l = cost(net(x[at]), y[at], m[at])
            opt.zero_grad(), l.backward(), opt.step()
            if step % 50 == 49 and len(hx):
                net.eval()
                with torch.no_grad():
                    v = float(cost(net(hx), hy, hm))
                if v < best:
                    best, keep = v, {a: b.clone() for a, b in net.state_dict().items()}
        if keep:
            net.load_state_dict(keep)
    return j.eval()


@torch.no_grad()
def missing(judge, s, b):
    """(boxes, scores) of the empty sites in one picture."""
    c = sites(s, b)
    if not c:
        return np.zeros((0, 4), np.float32), np.zeros(0, np.float32)
    start, tall = np.stack([r[0] for r in c]), np.array([r[2] for r in c], np.float32)
    out = judge(torch.from_numpy(np.stack([r[1] for r in c])))
    p, box = out[..., 0].sigmoid().mean(0).numpy(), shape(start, tall, out[..., 1:].mean(0).numpy())
    keep = []
    for i in np.argsort(-p):
        if not keep or iou(box[i][None], box[keep]).max() < 0.3:
            keep.append(i)
    return box[keep], p[keep]


def by_number(pictures, true, cut):
    """Missing teeth by number alone, without wisdom teeth, at one cut for all numbers."""
    ask = [i for n, i in SLOT.items() if n % 10 != 8]
    gone = found = wrong = 0
    for (s, _), t in zip(pictures, true):
        for i in ask:
            here, said = i in t, s[i] >= cut
            gone += not here
            found += not here and not said
            wrong += here and not said
    return dict(missing=gone, found=found, wrong=wrong, pictures=len(pictures))
