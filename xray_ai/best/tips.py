"""Infection at the root tip (periapical lesions): a finder of its own, from two public sets.

  python -m best.tips make  --hanoi <unpacked set> --panoradent <unpacked set> --to <new folder>
  python -m best.tips score --data <that folder> --sets <answers> --names wide large --to <folder>

Hanoi Medical University (Do, Le and others 2024, CC BY 4.0, doi.org/10.17632/kx52tk2ddj.3): every X-ray has
a lesion, boxed where two of three dentists agreed. PanoraDent (see other.py) gives X-rays from other
hospitals, most without one: without those the finder would learn that every mouth has a lesion.
Only the original pictures are used, never the ready-made turned and flipped copies: a copy of a
training picture among the test pictures would make the score a lie. About 60 X-rays are in the set
twice; those stay on one side of the split."""
import argparse, collections, json, pathlib, xml.etree.ElementTree as ET

import numpy as np
from PIL import Image

from .common import ap50, hits, load, truth
from .join import fuse
from .other import LEFT_OUT, SPLITS
from .review import cut_at

LESION, UNCLEAR = 7, 6  # PanoraDent's "Periapical Lesion" and "Periapical Abnormality"
ALARMS = (0.1, 0.2, 0.5, 1.0)  # false alarms an X-ray that are looked at


FRAME = (0.025, 0.04, 0.025, 0.05)  # Hanoi's machines draw a white frame: the finder must not learn "frame, so a lesion"


def inside(w, h):
    """[left, top, right, bottom] of a Hanoi picture without its frame, in pixels."""
    return [round(w * FRAME[0]), round(h * FRAME[1]), round(w * (1 - FRAME[2])), round(h * (1 - FRAME[3]))]


def look(im):
    """The picture as 256 yes or no answers: each spot brighter than the one to its right?"""
    a = np.asarray(im.convert("L").crop(inside(*im.size)).resize((17, 16), Image.BILINEAR), int)
    return (a[:, 1:] > a[:, :-1]).ravel()


def families(looks, same=20):
    """A number for each picture; pictures that look alike share one, so they stay on one side of the split."""
    a, at = np.array(looks, np.int32), list(range(len(looks)))

    def top(i):
        while at[i] != i:
            at[i] = at[at[i]]
            i = at[i]
        return i

    for i in range(len(a) - 1):
        for j in np.flatnonzero((a[i + 1:] != a[i]).sum(1) <= same) + i + 1:
            at[top(int(j))] = top(i)
    return [top(i) for i in range(len(a))]


def split(groups, seed=1, val=0.08, test=0.12):
    """train, val or test for each picture, whole families together."""
    names = sorted(set(groups))
    np.random.default_rng(seed).shuffle(names)
    size, out, n = collections.Counter(groups), {}, 0
    for g in names:
        out[g] = "test" if n < test * len(groups) else "val" if n < (test + val) * len(groups) else "train"
        n += size[g]
    return [out[g] for g in groups]


def boxes(xml):
    """[x0, y0, x1, y1] in pixels, and the size the marks were made on."""
    r = ET.parse(xml).getroot()
    size = [float(r.findtext(f"size/{k}") or 0) for k in ("width", "height")]
    out = []
    for o in r.iter("object"):
        x0, y0, x1, y1 = (float(o.findtext(f"bndbox/{k}")) for k in ("xmin", "ymin", "xmax", "ymax"))
        out.append([min(x0, x1), min(y0, y1), max(x0, x1), max(y0, y1)])
    return out, size


def hanoi(folder):
    """[(picture, boxes)] of the original pictures that have marks."""
    marks = {f.stem: f for f in sorted(folder.rglob("*.xml"), key=lambda f: "aug" in str(f).lower(), reverse=True)}
    seen, rows, odd = set(), [], []
    for f in sorted(folder.rglob("*")):
        if f.suffix.lower() not in (".jpg", ".jpeg", ".png") or "aug" in str(f.relative_to(folder)).lower() or f.stem in seen:
            continue
        seen.add(f.stem)
        if f.stem not in marks:
            odd.append(f"{f.name}: no marks")
            continue
        b, size = boxes(marks[f.stem])
        with Image.open(f) as im:
            w, h = im.size
        if size[0] and (abs(size[0] - w) > 1 or abs(size[1] - h) > 1):
            odd.append(f"{f.name}: marked on another size")
        elif not b or any(x0 < -1 or y0 < -1 or x1 > w + 1 or y1 > h + 1 or x1 - x0 < 3 or y1 - y0 < 3 for x0, y0, x1, y1 in b):
            odd.append(f"{f.name}: odd marks")
        else:
            rows.append((f, b))
    print(f"Hanoi: {len(rows)} pictures, {sum(len(b) for _, b in rows)} lesions; left out {len(odd)}: {odd[:5]}", flush=True)
    return rows


def panoradent(folder):
    """{split: [(picture, boxes)]}. Pictures with an unclear mark at a root tip are left out."""
    root, out = next(folder.rglob("data.yaml")).parent, {}
    for name, to in SPLITS.items():
        rows = []
        for n in (pathlib.PurePosixPath(x).name for x in (root / "splits" / f"{name}.txt").read_text().split()):
            f, stem = root / "images" / n, pathlib.Path(n).stem
            note = root / "labels" / f"{stem}.txt"
            marks = [line.split() for line in note.read_text().splitlines()] if note.exists() else []
            if stem in LEFT_OUT or any(int(m[0]) == UNCLEAR for m in marks):
                continue
            with Image.open(f) as im:
                w, h = im.size
            rows.append((f, [[(x - bw / 2) * w, (y - bh / 2) * h, (x + bw / 2) * w, (y + bh / 2) * h]
                             for c, *v in marks if int(c) == LESION for x, y, bw, bh in [map(float, v)]]))
        out[to] = rows
    return out


def make(a):
    home, away = hanoi(a.hanoi), panoradent(a.panoradent)
    looks = []
    for f, _ in home:
        with Image.open(f) as im:
            looks.append(look(im))
    groups = families(looks)
    print(f"{len(home) - len(set(groups))} pictures look like another one; the largest family has {max(collections.Counter(groups).values())}", flush=True)
    sides = split(groups)
    parts = {s: [r for r, t in zip(home, sides) if t == s] for s in ("train", "val", "test")}
    # "far": hospitals and machines apart from Hanoi's. Its val is for the cut-off, its test is scored once.
    parts.update(train=parts["train"] + away["train"], far_val=away["val"], far=away["test"])
    (a.to / "annotations").mkdir(parents=True)
    for s, rows in parts.items():
        (a.to / "images" / s).mkdir(parents=True)
        images, notes = [], []
        framed = {f for f, _ in home}
        for i, (f, b) in enumerate(rows):
            name = f"{i:05d}{f.suffix.lower()}"
            with Image.open(f) as im:
                w, h = im.size
                if f in framed:
                    x, y, right, low = inside(w, h)
                    im.convert("L").crop((x, y, right, low)).save(a.to / "images" / s / name, **({} if name.endswith("png") else {"quality": 97}))
                    w, h = right - x, low - y
                    b = [[max(0, c[0] - x), max(0, c[1] - y), min(w, c[2] - x), min(h, c[3] - y)] for c in b]
                    b = [c for c in b if c[2] - c[0] >= 3 and c[3] - c[1] >= 3]
                else:
                    (a.to / "images" / s / name).symlink_to(f.resolve())
            images.append(dict(id=i, file_name=name, width=w, height=h))
            notes += [dict(id=len(notes) + n, image_id=i, category_id=0, iscrowd=0, bbox=[x0, y0, x1 - x0, y1 - y0], area=(x1 - x0) * (y1 - y0))
                      for n, (x0, y0, x1, y1) in enumerate(b)]
        (a.to / "annotations" / f"instances_{s}.json").write_text(json.dumps(dict(
            images=images, annotations=notes, categories=[dict(id=0, name="rootTip")])))
        print(f"{s}: {len(images)} pictures, {len(notes)} lesions, {sum(not b for _, b in rows)} pictures without", flush=True)


def together(sets, names, s):
    """The answers of all finders, each read straight and mirrored, joined into one."""
    all_ = [load(pathlib.Path(sets) / f"{n}{t}_{s}.npz") for n in names for t in ("", "_mirror")]
    return [fuse([(b[k == 0], p[k == 0], 1.0) for b, p, k in rows]) for rows in zip(*all_)]


def score(a):
    said, true = {}, {}
    for s in ("val", "test", "far_val", "far"):
        said[s] = together(a.sets, a.names, s)
        true[s] = [b for _, b, _ in truth(a.data, s)][:len(said[s])]
    pairs = {s: hits(said[s], true[s], "point") for s in said}
    out = {"cut": {}}
    for s in ("test", "far"):
        n = sum(map(len, true[s]))
        out[s] = dict(pictures=len(true[s]), lesions=n, ap50=round(ap50(hits(said[s], true[s]), n), 3), by_place=round(ap50(pairs[s], n), 3))
        print(s, out[s], flush=True)
    for r in ALARMS:  # the cut-off comes from val: from far_val, where most mouths have no lesion
        cut = cut_at(pairs["far_val"], r * len(true["far_val"]))
        out["cut"][r] = dict(cut=cut)
        for s in ("test", "far"):
            up, n = [right for p, right in pairs[s] if p >= cut], sum(map(len, true[s]))
            out["cut"][r][s] = dict(found=round(sum(up) / max(n, 1), 3), alarms=round((len(up) - sum(up)) / len(true[s]), 3))
        print(f"cut for {r} false alarms: {out['cut'][r]}", flush=True)
    pathlib.Path(a.to).mkdir(parents=True, exist_ok=True)
    (pathlib.Path(a.to) / "tips.json").write_text(json.dumps(out, indent=1))


def main():
    p = argparse.ArgumentParser()
    p.add_argument("what", choices=["make", "score"])
    for w in ("hanoi", "panoradent", "to", "data", "sets"):
        p.add_argument("--" + w, type=pathlib.Path)
    p.add_argument("--names", nargs="+")
    a = p.parse_args()
    {"make": make, "score": score}[a.what](a)


if __name__ == "__main__":
    main()
