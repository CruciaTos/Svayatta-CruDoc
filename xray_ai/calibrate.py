"""Turns the model's scores into how often it is right, on the validation
pictures, then decides what passes its mark on the test pictures, with the
cut-offs already fixed. Writes weights/release.json for server.py.

  python calibrate.py --data C:/.../mopg7/data"""
import argparse, json, math, os, time

import torch
from PIL import Image

from model import KINDS
from server import HERE, load_net, look, overlap, rate_at

STEP = 20        # fewest examples in one step of a curve
CUT_RATE = 0.30  # nothing is sent below the score where it is right this often

# docs/xray_ai_plan.md section 5 (OPG): (found at least, false alarms per X-ray at most).
# "impacted" is MOPG-7's wisdom tooth class, stuck or not; it is held to the
# "Impacted wisdom tooth" row, the only one for wisdom teeth, and sent as
# "Wisdom tooth" (server.SENT_AS). Section 5 has no mark for broken teeth, so
# "fractured" cannot pass.
MARKS = {
    "missing": (0.95, 0.2),
    "crown": (0.95, 0.2),
    "rootCanal": (0.95, 0.2),
    "impacted": (0.95, 0.05),
    "caries": (0.70, 0.5),
}


def curve(pairs, least=STEP):
    """[[score from, rate right]] rising with the score, from (score, right)
    pairs: pool adjacent violators, then no step under [least] examples."""
    same = {}
    for score, right in pairs:
        s = same.setdefault(score, [score, 0, 0])
        s[1] += bool(right)
        s[2] += 1
    blocks = []
    for s in sorted(same.values()):
        blocks.append(s)
        while len(blocks) > 1 and blocks[-2][1] * blocks[-1][2] >= blocks[-1][1] * blocks[-2][2]:
            _, right, n = blocks.pop()
            blocks[-1][1] += right
            blocks[-1][2] += n
    steps, open_ = [], None
    for start, right, n in blocks:
        open_ = [open_[0], open_[1] + right, open_[2] + n] if open_ else [start, right, n]
        if open_[2] >= least:
            steps.append(open_)
            open_ = None
    if open_ and steps:  # the few left at the top join the step below
        steps[-1][1] += open_[1]
        steps[-1][2] += open_[2]
    return [[start, right / n] for start, right, n in steps]


def at_least(found, truths):
    """The low end of the 95% range (Wilson) of found out of truths."""
    if not truths:
        return 0.0
    p, z = found / truths, 1.96
    spread = z * math.sqrt(p * (1 - p) / truths + z * z / (4 * truths * truths))
    return (p + z * z / (2 * truths) - spread) / (1 + z * z / truths)


def count(pairs, cut, truths, pictures):
    """What is sent from [cut] up, counted."""
    sent = [right for score, right in pairs if cut is not None and score >= cut]
    right = sum(sent)
    return {"truths": truths, "found_count": right, "alarm_count": len(sent) - right, "pictures": pictures,
            "found": round(right / max(truths, 1), 3),
            "false_alarms": round((len(sent) - right) / max(pictures, 1), 3),
            "right": round(right / len(sent), 3) if sent else 0.0}


def release(kind, val, test):
    """One kind's entry. val and test are (pairs, true boxes, pictures). The cut
    and the curve come from val alone; test only says whether the kind passes."""
    points = curve(val[0])
    usable = [start for start, rate in points if rate >= CUT_RATE]
    cut, mark = usable[0] if usable else None, MARKS.get(kind)
    if mark:  # the lowest cut that meets both marks, when one does
        for start in usable:
            n = count(val[0], start, *val[1:])
            if n["found_count"] >= mark[0] * n["truths"] and n["alarm_count"] <= mark[1] * n["pictures"]:
                cut = start
                break
    n = count(test[0], cut, *test[1:])
    passed = bool(cut is not None and mark and at_least(n["found_count"], n["truths"]) >= mark[0]
                  and n["alarm_count"] <= mark[1] * n["pictures"])
    return {"cut": cut, "points": points, "pass": passed, **n}


def match(predictions, truths):
    """(score, right) for one kind on one picture: half overlap, best score
    first, each true box used once (as train.measure)."""
    used, out = set(), []
    for score, box in sorted(predictions, reverse=True):
        best, k = max(((overlap(box, t), i) for i, t in enumerate(truths) if i not in used), default=(0, -1))
        if best >= 0.5:
            used.add(k)
        out.append((score, best >= 0.5))
    return out


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--data", required=True)
    p.add_argument("--weights", default=os.path.join(HERE, "weights"))
    p.add_argument("--out", help="default: release.json beside the weights")
    a = p.parse_args()
    torch.set_num_threads(min(4, os.cpu_count() or 1))
    net, epoch, sha = load_net(a.weights)

    val, test = read(net, a.data, "val"), read(net, a.data, "test")
    kinds = {kind: release(kind, (val[0][c], val[1][c], val[2]), (test[0][c], test[1][c], test[2]))
             for c, kind in enumerate(KINDS)}
    out = a.out or os.path.join(a.weights, "release.json")
    with open(out + ".tmp", "w", encoding="utf-8") as f:
        json.dump({"model": f"opg-1 (epoch {epoch})", "epoch": epoch, "weights_sha256": sha,
                   "pictures": val[2], "test_pictures": test[2], "kinds": kinds}, f, indent=1)
    os.replace(out + ".tmp", out)
    for kind, r in kinds.items():
        top = rate_at(r["points"], 1.0)
        print(f"{kind:10s} cut {'none' if r['cut'] is None else round(r['cut'], 3)!s:6s} "
              f"found {r['found']:.2f}  right {r['right']:.2f}  false alarms {r['false_alarms']:.2f}  "
              f"best step {top:.2f}  {'PASS' if r['pass'] else 'not passed'}")
    print("Wrote", out)


def read(net, data, split):
    """(score, right) pairs and true boxes for each kind, and the number of pictures."""
    with open(os.path.join(data, "annotations", f"instances_{split}.json"), encoding="utf-8") as f:
        notes = json.load(f)
    boxes = {}
    for n in notes["annotations"]:
        if n["category_id"] < len(KINDS):
            boxes.setdefault((n["image_id"], n["category_id"]), []).append(n["bbox"])

    pairs, truths, start = [[] for _ in KINDS], [0] * len(KINDS), time.time()
    for done, i in enumerate(notes["images"], 1):
        with Image.open(os.path.join(data, "images", split, os.path.basename(i["file_name"]))) as im:
            seen = look(net, im)
            w, h = im.size
        for c in range(len(KINDS)):
            true = [[x / w, y / h, (x + bw) / w, (y + bh) / h] for x, y, bw, bh in boxes.get((i["id"], c), [])]
            truths[c] += len(true)
            pairs[c] += match([(s, b) for k, s, b in seen if k == c], true)
        if done % 20 == 0:
            print(f"{split} {done}/{len(notes['images'])} pictures, {time.time() - start:.0f}s", flush=True)
    return pairs, truths, len(notes["images"])


if __name__ == "__main__":
    main()
