"""Reads one X-ray with the best models (RF-DETR Large, best/), for server.py.

A release is a folder with release_best.json and the weights it names. best/release.py makes it.
The joining here is the same code that was scored, so the server cannot do something untested."""
import hashlib, json, pathlib, threading

import numpy as np

from .both import merged, strips
from .common import fit, letterbox, mirrored
from .join import chance, fuse, one

NAME = "release_best.json"
VIEWS = ("", "_mirror")
KEEP = 60  # at most so many boxes of one kind go into the joining
LEAST = 0.1  # a guess that is right less often than this is not worth a dentist's look


def distinct(found):
    """One box for one spot: of two findings of a kind, the less sure one goes if either's middle
    lies in the other. found: [{kind, label, box, confidence}], the surest first."""
    keep = []
    middle = lambda b: ((b[0] + b[2]) / 2, (b[1] + b[3]) / 2)
    holds = lambda b, p: b[0] <= p[0] <= b[2] and b[1] <= p[1] <= b[3]
    for f in found:
        if not any(k["kind"] == f["kind"] and k["label"] == f["label"]
                   and (holds(k["box"], middle(f["box"])) or holds(f["box"], middle(k["box"]))) for k in keep):
            keep.append(f)
    return keep


def answer(sets, kind):
    """[(boxes, scores)] for one finding, a row for each picture. sets: {tag: rows as common.load gives them}.
    kind: {nets, class, rule, scale, own}: see best/release.py."""
    def head(c, scale):
        tags = [n + v for n in kind["nets"] for v in VIEWS if n + v in sets]
        per = [[(b, chance(p, scale[t]) if t in scale else p) for b, p in one(sets[t], c, KEEP)] for t in tags]
        return per

    joined = lambda per, rule: [fuse([(b, p, 1.0) for b, p in row], rule=rule) for row in zip(*per)]
    rows = joined(head(kind["class"], kind["scale"]), "gap" if kind["rule"] == "gap" else "box")
    own = kind.get("own")
    if own and own["count"]:
        more = joined(head(own["class"], own["scale"]), "box")
        rows = merged(rows, strips(more) if kind["rule"] == "gap" else more, own["count"], kind["rule"])
    return rows


def digest(file):
    h = hashlib.sha256()
    with open(file, "rb") as f:
        while piece := f.read(1 << 20):
            h.update(piece)
    return h.hexdigest()


class Net:
    """One set of weights, answering in the 2:1 frame of common.py."""

    def __init__(self, file, size, classes, device=None):
        import torch
        from rfdetr import RFDETRLarge
        device = device or ("cuda" if torch.cuda.is_available() else "cpu")
        self.size, self.classes = tuple(size), classes
        self.model = RFDETRLarge.from_checkpoint(str(file), resolution=(size[1], size[0]), device=device)

    def __call__(self, pil):
        """{view: (boxes, scores, classes)}: the picture, and its mirror turned back."""
        from PIL import Image
        from .detr import boxes_of
        im, out = letterbox(pil, self.size).convert("RGB"), {}
        for v in VIEWS:
            d = self.model.predict(im.transpose(Image.FLIP_LEFT_RIGHT) if v else im, threshold=0.01, include_source_image=False)
            b, p, c = boxes_of(d[0] if isinstance(d, list) else d, self.size, self.classes)
            out[v] = (mirrored(b) if v else b, p, c)
        return out


class Reader:
    """What server.py needs of a model: status() and read(picture)."""

    def __init__(self, release, nets, unproven=False, sent_as={}, listed_as={}):
        self.model, self.nets, self.lock = release["model"], nets, threading.Lock()
        self.kinds = {k: r for k, r in release["kinds"].items() if r.get("cut") is not None and (r.get("pass") or unproven)}
        self.unproven = any(not r.get("pass") for r in self.kinds.values())
        self.sent_as, self.listed_as = sent_as, listed_as

    def status(self):
        s = {"model": self.model, "modalities": ["OPG"], "kinds": [self.listed_as.get(k, k) for k in self.kinds]}
        if self.unproven:
            s["unproven"] = True
        return s

    def see(self, pil):
        """{kind: (boxes in the 2:1 frame, scores)}, everything, before any cut-off."""
        need = {n for r in self.kinds.values() for n in r["nets"]}
        sets = {n + v: [row] for n in self.nets if n in need for v, row in self.nets[n](pil).items()}
        return {k: answer(sets, r)[0] for k, r in self.kinds.items()}

    def read(self, pil):
        if not self.lock.acquire(timeout=20):  # the app gives up at 60 s
            raise Busy
        try:
            seen = self.see(pil)
        finally:
            self.lock.release()
        k, left, top = fit(pil.width, pil.height, (2000, 1000))
        out = []
        for kind, (boxes, scores) in seen.items():
            rule = self.kinds[kind]
            for b, s in zip(boxes, scores):
                if s < rule["cut"]:
                    continue
                box = ((b * [2000, 1000, 2000, 1000] - [left, top, left, top]) / k / [pil.width, pil.height, pil.width, pil.height]).clip(0, 1)
                if box[2] <= box[0] or box[3] <= box[1]:
                    continue  # in the black bars beside the picture
                sure = max((r for start, r in rule["points"] if s >= start), default=0.0)
                name, label = self.sent_as.get(kind, (kind, ""))
                if sure < LEAST:
                    continue
                out.append({"kind": name, "box": [round(float(v), 4) for v in box],
                            "confidence": round(min(0.99, sure), 3), "label": label, "tooth": ""})
        # Steps of the curve make many alike: then the wider box first, it shows the whole tooth or gap.
        return distinct(sorted(out, key=lambda f: (-f["confidence"], -(f["box"][2] - f["box"][0]) * (f["box"][3] - f["box"][1]))))


class Busy(Exception):
    pass


def open_reader(folder, unproven=False, device=None, **names):
    """The Reader of a release folder. Weights that are not the ones the numbers were made for are refused."""
    folder = pathlib.Path(folder)
    release = json.loads((folder / NAME).read_text(encoding="utf-8"))
    reader = Reader(release, {}, unproven, **names)
    need = {n for r in reader.kinds.values() for n in r["nets"]}
    for n, w in release["nets"].items():
        if n in need:
            if pathlib.Path(w["file"]).name != w["file"] or digest(folder / w["file"]) != w["sha256"]:
                raise ValueError(f"{w['file']} is not the file this release was made for")
            reader.nets[n] = Net(folder / w["file"], w["size"], w["classes"], device)
    return reader
