"""Fine-tunes RF-DETR Large (Roboflow, Apache 2.0: github.com/roboflow/rf-detr) on MOPG-7.

  python -m best.detr make    --data <mopg7> --to <folder> --size 1280 640
  python -m best.detr train   --set <folder> --size 1280 640 --out <folder> --epochs 30 --batch 4
  python -m best.detr predict --data <mopg7> --size 1280 640 --weights <file> --to <folder> --name a

The test pictures are never put in the training folder."""
import argparse, json, os, pathlib, sys, time

import numpy as np
from PIL import Image

from .common import KINDS, letterbox, mirrored, save, truth
from .other import MORE, OWN, UNMARKED

# X-rays, not photos: small turns and shifts, a flip, light and noise. Nothing that shrinks first.
AUGMENT = {
    "HorizontalFlip": {"p": 0.5},
    "Affine": {"scale": (0.8, 1.25), "rotate": (-5, 5), "translate_percent": (-0.05, 0.05), "p": 0.8},
    "RandomBrightnessContrast": {"brightness_limit": 0.2, "contrast_limit": 0.3, "p": 0.6},
    "GaussNoise": {"std_range": (0.01, 0.04), "p": 0.3},
}


OTHER = 100000  # pictures of the other set are numbered from here


def make(a):
    """With --also, the other set (best/other.py) joins the training pictures, never the checking ones."""
    kinds_of = MORE if a.also or a.more else KINDS
    for split, name in (("train", "train"), ("val", "valid")):
        to = pathlib.Path(a.to) / name
        to.mkdir(parents=True, exist_ok=True)
        images, notes = [], []
        rows = list(enumerate(truth(a.data, split)[:a.few or None]))
        if a.also and split == "train":
            say = [n for n, k in enumerate(MORE) if k not in UNMARKED]
            rows += [(OTHER + i, (f, b[np.isin(k, say)], k[np.isin(k, say)]))
                     for i, (f, b, k) in enumerate(truth(a.also, split, len(MORE))[:a.few or None])]
        for i, (f, boxes, kinds) in rows:
            with Image.open(f) as im:
                letterbox(im, tuple(a.size)).convert("RGB").save(to / f"{i}.png", compress_level=1)
            images.append(dict(id=i, file_name=f"{i}.png", width=a.size[0], height=a.size[1]))
            for b, c in zip(boxes * np.tile(a.size, 2), kinds):
                w, h = float(b[2] - b[0]), float(b[3] - b[1])
                notes.append(dict(id=len(notes), image_id=i, category_id=int(c), iscrowd=0, area=w * h,
                                  bbox=[float(b[0]), float(b[1]), w, h]))
        with open(to / "_annotations.coco.json", "w") as f:
            json.dump(dict(images=images, annotations=notes,
                           categories=[dict(id=n, name=k, supercategory="none") for n, k in enumerate(kinds_of)]), f)
        print(f"{name}: {len(images)} pictures, {len(notes)} marks", flush=True)


def big_model(size, **more):
    from rfdetr import RFDETRLarge
    return RFDETRLarge(resolution=(size[1], size[0]), **more)


def silence(outputs, targets):
    """Neither set marks everything. Where a finding is not marked in a picture's set, the
    model must not be told "nothing here": its answer for that finding gets no lesson."""
    import torch
    logits = outputs["pred_logits"]
    quiet = logits.new_zeros((logits.shape[0], 1, logits.shape[2]), dtype=torch.bool)
    for n, t in enumerate(targets):
        for k in (UNMARKED if int(t["image_id"]) >= OTHER else OWN.values()):
            quiet[n, 0, MORE.index(k)] = True
    hush = lambda o: {**o, "pred_logits": o["pred_logits"].masked_fill(quiet, -20.0)}
    out = hush(outputs)
    if out.get("aux_outputs"):
        out["aux_outputs"] = [hush(o) for o in out["aux_outputs"]]
    if "enc_outputs" in out:
        out["enc_outputs"] = hush(out["enc_outputs"])
    return out



def two_sets(folder):
    """True if the training folder is made for a model of both sets."""
    with open(pathlib.Path(folder) / "train" / "_annotations.coco.json") as f:
        return len(json.load(f)["categories"]) == len(MORE)


def train(a):
    import pytorch_lightning as pl
    import rfdetr.training as stack
    import torch

    class Watch(pl.Callback):
        """Prints one line a round, times the steps, and stops in time."""

        def __init__(self):
            self.began, self.steps, self.last = time.time(), [], None

        def on_train_batch_start(self, trainer, *_):
            if self.last is None:
                self.last = time.time()

        def on_train_batch_end(self, trainer, *_):
            now = time.time()
            self.steps.append(now - self.last)
            self.last = now

        def on_validation_epoch_start(self, *_):
            self.val = time.time()

        def on_validation_end(self, trainer, *_):
            m = {k: round(float(v), 3) for k, v in trainer.callback_metrics.items()
                 if k in ("val/mAP_50", "val/mAP_50_95", "train/loss")}
            took, self.last = time.time() - self.val, None
            pace = float(np.median(self.steps[5:] or self.steps))
            print(f"round {trainer.current_epoch} {m} {pace:.2f}s a step, {took:.0f}s to check, "
                  f"{(time.time() - self.began) / 3600:.2f}h so far", flush=True)
            if a.probe:
                room = torch.cuda.max_memory_allocated() / 2 ** 30 if torch.cuda.is_available() else 0
                pathlib.Path(a.probe).write_text(json.dumps(dict(step=pace, check=took, memory=room)))
            if a.hours and time.time() - self.began > a.hours * 3600:
                print("stopped for time", flush=True)
                trainer.should_stop = True

    build = stack.build_trainer

    def with_watch(*args, **kw):
        kw["extra_callbacks"] = [*kw.get("extra_callbacks", ()), Watch()]
        if a.probe:
            kw.update(limit_train_batches=30, limit_val_batches=6)
        return build(*args, **kw)

    stack.build_trainer = with_watch
    if two_sets(a.set):
        from rfdetr.models.criterion import SetCriterion
        judge = SetCriterion.forward
        SetCriterion.forward = lambda self, outputs, targets, *w, **kw: judge(self, silence(outputs, targets), targets, *w, **kw)
    more = dict(pretrain_weights=a.start) if a.start else dict(pretrain_weights=None) if a.blank else {}
    if a.device:
        more["device"] = a.device
    model = big_model(a.size, gradient_checkpointing=a.thrifty, **more)
    model.train(
        dataset_dir=a.set, output_dir=a.out, epochs=1 if a.probe else a.epochs, batch_size=a.batch,
        grad_accum_steps=max(1, 8 // a.batch), eval_batch_size=max(1, a.batch), num_workers=a.workers,
        lr=1e-4 * a.speed, lr_encoder=1.5e-4 * a.speed, lr_scheduler="cosine", lr_scheduler_kwargs=dict(min_factor=0.05), warmup_epochs=1.0 if a.epochs > 3 else 0.0,
        drop_path=0.1, multi_scale=False, scale_jitter=False, aug_config=AUGMENT, use_ema=True,
        early_stopping=not a.probe, early_stopping_patience=10, early_stopping_use_ema=True,
        checkpoint_interval=1000, tensorboard=False, run_test=False, seed=a.seed, progress_bar=None,
        **(dict(device=a.device) if a.device else {}))


def boxes_of(d, size, kinds=len(KINDS)):
    """One picture's answer as unit boxes. RF-DETR has one more slot, for "nothing": drop it."""
    keep = d.class_id < kinds
    return (d.xyxy[keep] / np.tile(size, 2)).clip(0, 1).astype(np.float32), d.confidence[keep], d.class_id[keep]


def predict(a):
    from rfdetr import RFDETRLarge
    model = RFDETRLarge.from_checkpoint(a.weights, resolution=(a.size[1], a.size[0]), **(dict(device=a.device) if a.device else {}))
    for split in a.splits:
        rows = truth(a.data, split)[:a.few or None]
        for tag in ("", "_mirror"):
            out = []
            for s in range(0, len(rows), 4):
                ims = []
                for f, *_ in rows[s:s + 4]:
                    with Image.open(f) as im:
                        im = letterbox(im, tuple(a.size)).convert("RGB")
                    ims.append(im.transpose(Image.FLIP_LEFT_RIGHT) if tag else im)
                got = model.predict(ims, threshold=0.01, include_source_image=False)
                for d in got if isinstance(got, list) else [got]:
                    b, p, c = boxes_of(d, a.size, len(MORE if a.more else KINDS))
                    out.append((mirrored(b) if tag else b, p, c))
            save(pathlib.Path(a.to) / f"{a.name}{tag}_{split}.npz", out)
        print(f"{a.name} {split}: {len(rows)} pictures read", flush=True)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("what", choices=["make", "train", "predict"])
    for w in ("data", "to", "set", "out", "weights", "name", "probe", "device", "also", "start"):
        p.add_argument("--" + w)
    p.add_argument("--size", type=int, nargs=2, default=[1280, 640], help="width height, multiples of 32")
    p.add_argument("--epochs", type=int, default=30)
    p.add_argument("--batch", type=int, default=4)
    p.add_argument("--workers", type=int, default=2)
    p.add_argument("--seed", type=int, default=1)
    p.add_argument("--hours", type=float)
    p.add_argument("--speed", type=float, default=1.0, help="of learning: lower to finish off --start")
    p.add_argument("--splits", nargs="+", default=["val", "test"])
    p.add_argument("--few", type=int, default=0, help="rehearsal: only so many pictures")
    p.add_argument("--more", action="store_true", help="make: MOPG-7 alone, for finishing off a model taught with both sets; predict: keep its second heads")
    p.add_argument("--blank", action="store_true", help="rehearsal: no downloaded weights")
    p.add_argument("--thrifty", action="store_true", help="less memory, slower")
    a = p.parse_args()
    try:
        {"make": make, "train": train, "predict": predict}[a.what](a)
    except RuntimeError as e:
        if "out of memory" in str(e).lower():
            print("out of memory", flush=True)
            sys.exit(3)
        raise


if __name__ == "__main__":
    main()
