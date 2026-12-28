"""Puts PanoraDent (Kohinoor, Mohsin, Rahman, Hossain, Sayem 2026, CC BY 4.0,
doi.org/10.17632/2w8ppb94s4.1) in the folders and the six findings of MOPG-7.

  python -m best.other --from <unpacked PanoraDent> --to <new folder>

The two sets draw differently. MOPG-7: a root canal is the filling in one root, a missing
tooth a thin strip along the empty site, broken teeth and caries are tight. PanoraDent: a root
canal is the whole tooth, a missing tooth the whole space of one tooth, the rest is wide. So
its marks are taught under names of their own (OWN), all but impacted teeth, which both draw
alike. Crowns are not marked in it at all: never score them here, and never teach from it that
a crown is nothing."""
import argparse, json, pathlib, shutil

import numpy as np
from PIL import Image

from .common import KINDS

FROM = {2: "caries", 3: "rootCanal", 4: "impacted", 5: "missing", 9: "fractured", 10: "fractured"}
OWN = {"missing": "missingTooth", "rootCanal": "rootCanalTooth", "caries": "cariesWide", "fractured": "fracturedWide"}
MORE = [*KINDS, *OWN.values()]
UNMARKED = [k for k in KINDS if k != "impacted"]  # not taught from here: not marked, or marked in another way
# Two look like children's X-rays (the set is meant to hold adults only) and one is upside down.
LEFT_OUT = {"OPG_0634", "OPG_0741", "OPG_0489"}
SPLITS = {"train": "train", "valid": "val", "test": "test"}


def sites(b, near=0.6):
    """Joins the boxes (N x 4, pixels) of missing teeth that stand side by side in one jaw."""
    b = [np.asarray(x, float) for x in b]
    if not b:
        return np.zeros((0, 4))
    wide, tall = np.median([x[2] - x[0] for x in b]), np.median([x[3] - x[1] for x in b])
    left = sorted(b, key=lambda x: x[0])
    out = []
    for x in left:
        for g in out:
            last = g[-1]
            level = abs((x[1] + x[3]) - (last[1] + last[3])) / 2 < 0.5 * tall
            if level and x[0] - last[2] < near * wide:
                g.append(x)
                break
        else:
            out.append([x])
    return np.array([[min(x[0] for x in g), np.mean([x[1] for x in g]), max(x[2] for x in g), np.mean([x[3] for x in g])] for g in out])


def read(file, w, h):
    """{finding: boxes in pixels} of one YOLO label file."""
    got = {k: [] for k in MORE}
    for line in file.read_text().splitlines() if file.exists() else []:
        c, *v = line.split()
        if int(c) in FROM and len(v) == 4:
            x, y, bw, bh = (float(z) for z in v)
            b = [(x - bw / 2) * w, (y - bh / 2) * h, (x + bw / 2) * w, (y + bh / 2) * h]
            got[FROM[int(c)]].append(b)
    for k, name in OWN.items():
        got[name] = got[k]
    got["missing"] = sites(got["missing"]).tolist()
    return got


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--from", dest="src", required=True, type=pathlib.Path)
    p.add_argument("--to", required=True, type=pathlib.Path)
    a = p.parse_args()
    root = next(a.src.rglob("data.yaml")).parent
    (a.to / "annotations").mkdir(parents=True)
    for name, split in SPLITS.items():
        images, notes = [], []
        (a.to / "images" / split).mkdir(parents=True)
        names = [pathlib.PurePosixPath(line).name for line in (root / "splits" / f"{name}.txt").read_text().split()]
        for i, n in enumerate(n for n in names if pathlib.Path(n).stem not in LEFT_OUT):
            f = root / "images" / n
            with Image.open(f) as im:
                w, h = im.size
            shutil.copy(f, a.to / "images" / split / f.name)
            images.append(dict(id=i, file_name=f.name, width=w, height=h))
            for k, boxes in read(root / "labels" / f"{f.stem}.txt", w, h).items():
                for x0, y0, x1, y1 in boxes:
                    notes.append(dict(id=len(notes), image_id=i, category_id=MORE.index(k), iscrowd=0,
                                      bbox=[x0, y0, x1 - x0, y1 - y0], area=(x1 - x0) * (y1 - y0)))
        (a.to / "annotations" / f"instances_{split}.json").write_text(json.dumps(dict(
            images=images, annotations=notes, categories=[dict(id=n, name=k) for n, k in enumerate(MORE)])))
        count = {k: sum(n["category_id"] == c for n in notes) for c, k in enumerate(MORE)}
        print(f"{split}: {len(images)} pictures, {count}", flush=True)


if __name__ == "__main__":
    main()
