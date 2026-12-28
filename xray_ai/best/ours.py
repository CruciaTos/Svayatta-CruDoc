"""What our own two finders (trained from zero) say about MOPG-7, and the missing teeth
worked out from the tooth numbers.

  python -m best.ours --data <mopg7> --teeth <numbered set> --weights <folder> --to <folder>"""
import argparse, json, pathlib

import numpy as np
import torch

from .common import KINDS, save, truth
from . import gaps

import model as own  # noqa: E402  (common.py puts xray_ai/ on the path)
import train as trainer  # noqa: E402


def net(file, kinds, d):
    s = torch.load(file, map_location=d, weights_only=True)
    m = own.Finder(len(kinds)).to(d)
    m.load_state_dict(s["net"])
    return m.eval()


def answers(m, px, d, kinds):
    return [(b.numpy(), s.numpy(), c.numpy()) for _, b, s, c in trainer.seen(m, px, d, kinds)]


def main():
    p = argparse.ArgumentParser()
    for w in ("data", "teeth", "weights", "to"):
        p.add_argument("--" + w, required=True, type=pathlib.Path)
    p.add_argument("--few", type=int, default=0)
    a = p.parse_args()
    d = "cuda" if torch.cuda.is_available() else "cpu"
    a.to.mkdir(parents=True, exist_ok=True)
    findings, teeth = net(a.weights / "opg.pt", KINDS, d), net(a.weights / "teeth.pt", own.TEETH, d)

    numbered, marks = {}, {}
    for split in ("train", "val", "test"):
        px, _ = trainer.load(str(a.data), split)
        few = a.few or len(px)
        numbered[split] = [gaps.slots(r) for r in answers(teeth, px[:few], d, own.TEETH)]
        marks[split] = [b[k == 0] for _, b, k in truth(a.data, split)[:few]]
        if split != "train":
            save(a.to / f"own_{split}.npz", answers(findings, px[:few], d, KINDS))
        print(f"our finders: {split} read, {few} pictures", flush=True)
    judge = gaps.teach(numbered["train"], marks["train"])
    torch.save(dict(net=judge.state_dict()), a.to / "gaps.pt")
    for split in ("val", "test"):
        rows = [gaps.missing(judge, *s) for s in numbered[split]]
        save(a.to / f"gaps_{split}.npz", [(b, s, np.zeros(len(s), int)) for b, s in rows])

    # Missing teeth by number: one cut for all numbers, chosen on val, instead of 32 cuts.
    got = {}
    for split in ("val", "test"):
        px, boxes = trainer.load(str(a.teeth), split, 32)
        few = a.few or len(px)
        got[split] = [gaps.slots(r) for r in answers(teeth, px[:few], d, own.TEETH)], [set(b[:, 4].long().tolist()) for b in boxes[:few]]

    def cost(cut):
        r = gaps.by_number(*got["val"], cut)
        return r["missing"] - r["found"] + r["wrong"]
    cuts = np.arange(0.1, 0.71, 0.05)
    best = [c for c in cuts if cost(c) == min(map(cost, cuts))]
    cut = float(best[len(best) // 2])
    r = dict(cut=round(cut, 2), val=gaps.by_number(*got["val"], cut), test=gaps.by_number(*got["test"], cut))
    (a.to / "by_number.json").write_text(json.dumps(r))
    print("missing teeth by number", r, flush=True)


if __name__ == "__main__":
    main()
