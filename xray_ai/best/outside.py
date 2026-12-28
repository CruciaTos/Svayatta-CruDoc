"""What our own two finders say about another set (best/other.py), for the outside test.

  python -m best.outside --data <set> --weights <from zero> --gaps <gaps.pt> --to <folder>"""
import argparse, pathlib

import numpy as np
import torch

from .common import KINDS, save
from .ours import answers, net, own, trainer
from . import gaps


def main():
    p = argparse.ArgumentParser()
    for w in ("data", "weights", "gaps", "to"):
        p.add_argument("--" + w, required=True, type=pathlib.Path)
    p.add_argument("--few", type=int, default=0)
    a = p.parse_args()
    d = "cuda" if torch.cuda.is_available() else "cpu"
    a.to.mkdir(parents=True, exist_ok=True)
    findings, teeth = net(a.weights / "opg.pt", KINDS, d), net(a.weights / "teeth.pt", own.TEETH, d)
    judge = gaps.Judge()
    judge.load_state_dict(torch.load(a.gaps, map_location="cpu", weights_only=True)["net"])
    judge.eval()
    for split in ("val", "test"):
        px, _ = trainer.load(str(a.data), split)
        few = a.few or len(px)
        save(a.to / f"own_{split}.npz", answers(findings, px[:few], d, KINDS))
        rows = [gaps.missing(judge, *gaps.slots(r)) for r in answers(teeth, px[:few], d, own.TEETH)]
        save(a.to / f"gaps_{split}.npz", [(b, s, np.zeros(len(s), int)) for b, s in rows])
        print(f"our finders, outside {split}: {few} pictures read", flush=True)


if __name__ == "__main__":
    main()
