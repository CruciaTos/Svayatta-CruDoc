"""Makes the tooth finder's training folder from the numbered OPGs of Adnan et al.
(CC BY 4.0, zenodo.org/records/10538750, github.com/Niihhaa/Dataset).

  python prepare_teeth.py --from <unpacked Dataset-v1> --to <new folder>

About 90 of these pictures have the patient's name and date printed below the
jaw. That strip is painted black here, before anything else uses the picture.
Never share the originals."""
import argparse, json, os, pathlib, random

import numpy as np
from PIL import Image

from model import TEETH

STRIP = 0.93  # the printed line sits below this part of the height; no tooth reaches 0.87
TYPES = {1: "central incisor", 2: "lateral incisor", 3: "canine", 4: "premolar", 5: "premolar",
         6: "molar", 7: "molar", 8: "molar"}
ARCHES = ([*range(18, 10, -1), *range(21, 29)], [*range(48, 40, -1), *range(31, 39)])


def problem(teeth):
    """Why a picture's numbers can't be trusted, or None. teeth: (number, word, box)."""
    at = {}
    for number, word, (x0, _, x1, _) in teeth:
        if str(number) not in TEETH:
            return "a tooth has no number"
        if number in at:
            return f"{number} is used twice"
        if word != TYPES[number % 10]:
            return f"{number} is called a {word}"
        at[number] = (x0 + x1) / 2
    for arch in ARCHES:
        row = [n for n in arch if n in at]
        for a, b in zip(row, row[1:]):
            if at[a] > at[b]:
                return f"{a} and {b} are in the wrong order"
    return None


def read(file):
    """The teeth marked in one labelme file. Implants are not teeth."""
    out = []
    for s in json.loads(file.read_bytes())["shapes"]:
        if s["label"] == "implant":
            continue
        xs, ys = zip(*s["points"])
        out.append((s["group_id"], s["label"], (min(xs), min(ys), max(xs), max(ys))))
    return out


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--from", dest="src", required=True)
    p.add_argument("--to", required=True)
    a = p.parse_args()
    src, to = pathlib.Path(a.src), pathlib.Path(a.to)
    pictures = {(f.parent.parent.name, f.stem): f for f in src.rglob("*") if f.suffix.lower() in (".png", ".jpg")}
    good, left_out = [], []
    for file in sorted(src.rglob("*.json")):
        key = (file.parent.parent.name, file.stem)
        if key not in pictures:
            continue
        teeth = read(file)
        why = problem(teeth)
        if why:
            left_out.append((" ".join(key), why))
        else:
            good.append((key, teeth))
    if len(good) < 200:
        raise SystemExit(f"Only {len(good)} usable pictures found in {src}: is it the right folder?")
    random.Random(42).shuffle(good)
    n = len(good) // 10
    for split, part in (("val", good[:n]), ("test", good[n:2 * n]), ("train", good[2 * n:])):
        (to / "images" / split).mkdir(parents=True, exist_ok=True)
        (to / "annotations").mkdir(exist_ok=True)
        images, notes = [], []
        for i, (key, teeth) in enumerate(part):
            name = "_".join(key).replace(" ", "") + ".png"
            with Image.open(pictures[key]) as im:
                px = np.array(im.convert("L"))
            px[int(px.shape[0] * STRIP):] = 0
            Image.fromarray(px).save(to / "images" / split / name, compress_level=1)
            images.append(dict(id=i, file_name=name, width=px.shape[1], height=px.shape[0]))
            for number, _, (x0, y0, x1, y1) in teeth:
                notes.append(dict(id=len(notes), image_id=i, category_id=TEETH.index(str(number)),
                                  bbox=[x0, y0, x1 - x0, y1 - y0]))
        with open(to / "annotations" / f"instances_{split}.json", "w") as f:
            json.dump(dict(images=images, annotations=notes,
                           categories=[dict(id=c, name=t) for c, t in enumerate(TEETH)]), f)
        print(f"{split}: {len(images)} pictures, {len(notes)} teeth")
    print(f"left out, for a dentist to correct: {len(left_out)}")
    for name, why in left_out:
        print(" ", name, "-", why)


if __name__ == "__main__":
    main()
