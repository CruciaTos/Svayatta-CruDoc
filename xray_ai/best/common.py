"""What every part shares. All boxes live in one frame: the 2:1 letterboxed X-ray, 0 to 1."""
import json, pathlib, sys

import numpy as np
from PIL import Image

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from model import KINDS  # noqa: E402


def fit(w, h, size):
    """(scale, left, top) that puts a w x h picture inside size = (width, height)."""
    k = min(size[0] / w, size[1] / h)
    return k, (size[0] - max(1, round(w * k))) // 2, (size[1] - max(1, round(h * k))) // 2


def letterbox(im, size):
    """Grey, whole, and shrunk with proper averaging, so small marks fade but do not vanish."""
    im = im.convert("L")
    k, left, top = fit(im.width, im.height, size)
    out = Image.new("L", size)
    out.paste(im.resize((max(1, round(im.width * k)), max(1, round(im.height * k))), Image.LANCZOS if k < 1 else Image.BICUBIC), (left, top))
    return out


def truth(data, split, kinds=len(KINDS)):
    """[(file, boxes N x 4 in 0..1, classes N)] for a split of MOPG-7, or of a set put in its folders."""
    data = pathlib.Path(data)
    j = json.loads((data / "annotations" / f"instances_{split}.json").read_text(encoding="utf-8"))
    rows, at = [], {}
    for i in j["images"]:
        f = data / "images" / split / pathlib.Path(i["file_name"]).name
        with Image.open(f) as im:
            at[i["id"]] = (len(rows), fit(im.width, im.height, (2000, 1000)))
        rows.append((f, [], []))
    for a in j["annotations"]:
        if a["category_id"] >= kinds:
            continue  # "No Target Findings" is about the whole picture
        n, (k, left, top) = at[a["image_id"]]
        x, y, w, h = a["bbox"]
        rows[n][1].append([(x * k + left) / 2000, (y * k + top) / 1000, ((x + w) * k + left) / 2000, ((y + h) * k + top) / 1000])
        rows[n][2].append(a["category_id"])
    return [(f, np.array(b, np.float32).reshape(-1, 4), np.array(c, np.int64)) for f, b, c in rows]


def iou(a, b):
    lt, rb = np.maximum(a[:, None, :2], b[None, :, :2]), np.minimum(a[:, None, 2:], b[None, :, 2:])
    i = np.clip(rb - lt, 0, None).prod(-1)
    area = lambda z: (z[:, 2] - z[:, 0]) * (z[:, 3] - z[:, 1])
    return i / np.clip(area(a)[:, None] + area(b)[None] - i, 1e-12, None)


def mirrored(b):
    return np.stack([1 - b[:, 2], b[:, 1], 1 - b[:, 0], b[:, 3]], 1)


def hits(pred, true):
    """[(score, right)] for one class over all pictures. pred: [(boxes, scores)], true: [boxes].
    A box is right when it covers at least half of a mark (IoU 0.5) that no better box took."""
    out = []
    for (b, s), t in zip(pred, true):
        used, ov = set(), iou(b, t) if len(b) and len(t) else None
        for r in np.argsort(-s, kind="stable"):
            j = -1
            if ov is not None:
                q = max(range(len(t)), key=lambda q: -1 if q in used else ov[r, q])
                if q not in used and ov[r, q] >= 0.5:
                    j = q
                    used.add(j)
            out.append((float(s[r]), j >= 0))
    return out


def ap50(pairs, n):
    """Area under precision and recall, as in train.py."""
    if not n:
        return float("nan")
    pairs = sorted(pairs, key=lambda p: -p[0])
    if not pairs:
        return 0.0
    tp = np.cumsum([p[1] for p in pairs])
    prec, rec = tp / np.arange(1, len(pairs) + 1), tp / n
    best = np.maximum.accumulate(prec[::-1])[::-1]
    return float((best * np.diff(rec, prepend=0)).sum())


def save(file, rows):
    """rows: per picture (boxes, scores, classes)."""
    n = [len(r[1]) for r in rows]
    np.savez_compressed(file, pic=np.repeat(np.arange(len(rows)), n), pics=len(rows),
                        box=np.concatenate([r[0].reshape(-1, 4) for r in rows]).astype(np.float32),
                        score=np.concatenate([r[1] for r in rows]).astype(np.float32),
                        cls=np.concatenate([r[2] for r in rows]).astype(np.int64))


def load(file):
    z = np.load(file)
    return [(z["box"][m], z["score"][m], z["cls"][m]) for m in (z["pic"] == i for i in range(int(z["pics"])))]
