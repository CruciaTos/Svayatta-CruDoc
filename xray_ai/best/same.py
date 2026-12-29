"""Checks that a packed release says on a picture what the scored answers said.

  python -m best.same --release <folder> --data <mopg7> --sets <answers> --tips <root-tip set> --tipsets <answers>"""
import argparse, pathlib, time

import numpy as np
from PIL import Image

from .common import iou, load, truth
from .reader import VIEWS, answer, open_reader


def main():
    p = argparse.ArgumentParser()
    for w in ("release", "data", "sets", "tips", "tipsets"):
        p.add_argument("--" + w, required=True, type=pathlib.Path)
    p.add_argument("--pictures", type=int, default=4)
    p.add_argument("--edge", type=float, default=0.03)
    a = p.parse_args()
    reader, worst, lost, n, took, by = open_reader(a.release, unproven=True), 0.0, 0, 0, [], {}
    for data, tips in ((a.data, False), (a.tips, True)):
        nets = [x for x in reader.nets if ("tips" in x) == tips]
        said = {x + v: load(a.tipsets / f"{x[5:]}{v}_test.npz") if tips else load(a.sets / f"home_{x}{v}_test.npz") for x in nets for v in VIEWS}
        for i, (f, *_) in enumerate(truth(data, "test")[:a.pictures]):
            with Image.open(f) as im:
                began = time.time()
                seen = reader.see(im.convert("L"))
                took.append(time.time() - began)
            for kind, r in reader.kinds.items():
                if r["nets"][0] in nets:
                    (b, s), (b2, s2) = answer({t: [rows[i]] for t, rows in said.items()}, r)[0], seen[kind]
                    up = s >= max(0.0, r["cut"] + a.edge)  # not those on the edge
                    for x, q in zip(b[up], s[up]):
                        n += 1
                        near = iou(x[None], b2)[0] if len(b2) else np.zeros(1)
                        if near.max() < 0.8:
                            lost += 1
                            by[kind] = by.get(kind, 0) + 1
                        else:
                            worst = max(worst, abs(float(s2[near.argmax()]) - float(q)))
    print(f"Packed against scored: {n} findings, {lost} lost {by or ""}, scores at most {worst:.3f} apart; {np.median(took):.1f} s a picture", flush=True)
    if not n or lost > 0.03 * n or worst > 0.1:
        raise SystemExit("The packed models do not say what was scored.")


if __name__ == "__main__":
    main()
