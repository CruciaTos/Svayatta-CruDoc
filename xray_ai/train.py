"""Trains the OPG finder on MOPG-7, and tests it once at the end.

  python train.py --data C:/.../mopg7/data --epochs 90      (runs again from the last epoch)
  python train.py --data ... --test                          (test pictures, final numbers)

The tooth finder, on the folder that prepare_teeth.py makes:

  python train.py --find teeth --data ... --epochs 400 --check 10 --start weights/opg.pt
  python train.py --find teeth --data ... --test

Cut-offs are picked on the validation pictures only."""
import argparse, hashlib, json, math, os, time
import numpy as np
import torch
from PIL import Image
from torch.nn import functional as F
from heat import Cooler
from model import Finder, KINDS, TEETH, W, H, STRIDE, decode, letterbox, mirror, normal

HERE = os.path.dirname(os.path.abspath(__file__))
cool = None  # set in main() when the graphics card is used


def cache_name(data, split, images):
    """The saved copy's name carries a mark of the exact pictures in it, in order,
    so other or changed pictures never get an old copy (and its wrong boxes)."""
    mark = hashlib.sha256()
    for i in images:
        at = os.stat(os.path.join(data, "images", split, os.path.basename(i["file_name"])))
        mark.update(f"{i['file_name']}|{at.st_size}|{at.st_mtime_ns}\n".encode())
    return f"{split}_{W}x{H}_{mark.hexdigest()[:12]}.npy"


def load(data, split, classes=len(KINDS)):
    with open(os.path.join(data, "annotations", f"instances_{split}.json"), encoding="utf-8") as f:
        j = json.load(f)
    cache = os.path.join(HERE, "cache", cache_name(data, split, j["images"]))
    fit = []
    fresh = not os.path.exists(cache)
    px = np.zeros((len(j["images"]), H, W), np.uint8) if fresh else np.load(cache)
    for n, i in enumerate(j["images"]):
        with Image.open(os.path.join(data, "images", split, os.path.basename(i["file_name"]))) as im:
            if fresh:
                out, f = letterbox(im)
                px[n] = np.asarray(out)
            else:
                k = min(W / im.width, H / im.height)
                f = (k, (W - max(1, round(im.width * k))) // 2, (H - max(1, round(im.height * k))) // 2)
        fit.append(f)
    if fresh:
        os.makedirs(os.path.dirname(cache), exist_ok=True)
        with open(cache + ".tmp", "wb") as f:
            np.save(f, px)
        os.replace(cache + ".tmp", cache)
    at = {i["id"]: n for n, i in enumerate(j["images"])}
    boxes = [[] for _ in at]
    for a in j["annotations"]:
        if a["category_id"] >= classes:
            continue
        n = at[a["image_id"]]
        k, l, t = fit[n]
        x, y, w, h = a["bbox"]
        boxes[n].append([x * k + l, y * k + t, (x + w) * k + l, (y + h) * k + t, a["category_id"]])
    return torch.from_numpy(px)[:, None], [torch.tensor(b, dtype=torch.float32).reshape(-1, 5) for b in boxes]


def augment(x, boxes, swap):
    """Flip, shift, resize, a small turn, contrast, noise: on the graphics card.
    [swap] is model.mirror(kinds): what each class becomes in a flipped picture."""
    n, d = len(x), x.device
    s = torch.empty(n, device=d).uniform_(0.8, 1.25)
    a = torch.empty(n, device=d).uniform_(-4, 4) * math.pi / 180
    flip = (torch.rand(n, device=d) < 0.5).float() * -2 + 1
    tx, ty = torch.empty(n, device=d).uniform_(-60, 60), torch.empty(n, device=d).uniform_(-50, 50)
    # In pixels from the middle: new = R(a) * s * flip * old + t
    c, q = a.cos() * s, a.sin() * s
    m = torch.stack([torch.stack([c * flip, -q], 1), torch.stack([q * flip, c], 1)], 1)
    t = torch.stack([tx, ty], 1)
    inv = torch.linalg.inv(m)
    half = torch.tensor([W / 2, H / 2], device=d)
    # grid_sample wants old from new, in parts of the half size.
    th = torch.cat([inv * half[None, None] / half[None, :, None], -(inv @ t[..., None]) / half[None, :, None]], 2)
    x = F.grid_sample(x, F.affine_grid(th, x.shape, align_corners=False), align_corners=False)
    out = []
    for i, b in enumerate(boxes):
        if len(b):
            mid = torch.stack([(b[:, 0] + b[:, 2]) / 2, (b[:, 1] + b[:, 3]) / 2], 1) - half
            wh = torch.stack([b[:, 2] - b[:, 0], b[:, 3] - b[:, 1]], 1) * s[i]
            mid = mid @ m[i].T + t[i] + half
            ok = (mid[:, 0] > 4) & (mid[:, 0] < W - 4) & (mid[:, 1] > 4) & (mid[:, 1] < H - 4)
            kind = b[:, 4:]
            if flip[i] < 0:
                kind = torch.tensor(swap, device=d, dtype=b.dtype)[kind.long()]
            b = torch.cat([mid - wh / 2, mid + wh / 2, kind], 1)[ok]
        out.append(b)
    x = x * torch.empty(n, 1, 1, 1, device=d).uniform_(0.7, 1.4) + torch.empty(n, 1, 1, 1, device=d).uniform_(-0.3, 0.3)
    return x + torch.randn_like(x) * 0.05, out


def targets(boxes, d, classes=len(KINDS)):
    h, w, n = H // STRIDE, W // STRIDE, len(boxes)
    heat = torch.zeros(n, classes, h, w, device=d)
    pick = []
    ys, xs = torch.arange(h, device=d)[:, None], torch.arange(w, device=d)[None]
    for i, b in enumerate(boxes):
        for x0, y0, x1, y1, c in b.tolist():
            cx, cy = (x0 + x1) / 2 / STRIDE, (y0 + y1) / 2 / STRIDE
            bw, bh = max((x1 - x0) / STRIDE, 0.5), max((y1 - y0) / STRIDE, 0.5)
            ix, iy, c = min(int(cx), w - 1), min(int(cy), h - 1), int(c)
            sx, sy = max(bw / 6, 0.7), max(bh / 6, 0.7)
            g = torch.exp(-((xs - ix) ** 2 / (2 * sx * sx) + (ys - iy) ** 2 / (2 * sy * sy)))
            heat[i, c] = torch.maximum(heat[i, c], g)
            pick.append([i, c, iy, ix, cx - ix, cy - iy, math.log(bw), math.log(bh)])
    return heat, torch.tensor(pick, device=d, dtype=torch.float32).reshape(-1, 8)


def loss(out, boxes):
    heat, size, shift = (o.float() for o in out)
    want, p = targets(boxes, heat.device, heat.shape[1])
    heat = heat.clamp(1e-4, 1 - 1e-4)
    hit = want > 0.999
    l = -torch.where(hit, (1 - heat) ** 2 * heat.log(), (1 - want) ** 4 * heat ** 2 * (1 - heat).log()).sum()
    k = max(len(p), 1)
    if not len(p):
        return l / k
    i, c, y, x = p[:, :4].long().T
    ls = F.l1_loss(torch.stack([size[i, 2 * c, y, x], size[i, 2 * c + 1, y, x]], 1), p[:, 6:], reduction="sum")
    lo = F.l1_loss(shift[i, :, y, x], p[:, 4:6], reduction="sum")
    return (l + ls + lo) / k


def iou(a, b):
    lt, rb = torch.maximum(a[:, None, :2], b[None, :, :2]), torch.minimum(a[:, None, 2:4], b[None, :, 2:4])
    i = (rb - lt).clamp(0).prod(-1)
    area = lambda z: (z[:, 2] - z[:, 0]) * (z[:, 3] - z[:, 1])
    return i / (area(a)[:, None] + area(b)[None] - i + 1e-6)


@torch.no_grad()
def seen(net, px, d, kinds):
    """(picture number, boxes, scores, classes) for each picture."""
    net.eval()
    swap = mirror(kinds)
    for s in range(0, len(px), 8):
        if cool:
            cool()
        x = normal(px[s:s + 8].to(d))
        # The picture and its mirror, averaged.
        with torch.autocast("cuda", enabled=d == "cuda"):
            o, f = net(x), net(x.flip(3))
        # Shift is not mirrored cleanly: only the heat is averaged.
        # In the mirror a tooth goes by its partner's number: put that back too.
        heat = (o[0].float() + f[0].float().flip(3)[:, swap]) / 2
        bx, sc, cl = (t.cpu() for t in decode(heat, o[1].float(), o[2].float()))
        for i in range(len(x)):
            yield s + i, bx[i], sc[i], cl[i]


def measure(net, px, boxes, d, kinds, cuts=None):
    """For each kind: AP at half overlap, and found / right at a cut-off."""
    every = [[] for _ in kinds]
    for i, bx, sc, cl in seen(net, px, d, kinds):
        truth = boxes[i]
        for c in range(len(kinds)):
            m = (cl == c) & (sc > 0.02)
            t = truth[truth[:, 4] == c][:, :4]
            pb = bx[m] * torch.tensor([W, H, W, H])
            used, ov = set(), iou(pb, t) if len(t) and len(pb) else None
            for r, v in enumerate(sc[m].tolist()):
                j = -1
                if ov is not None:
                    best, k = max((0 if q in used else ov[r, q].item(), q) for q in range(len(t)))
                    j = k if best >= 0.5 else -1
                used.add(j)
                every[c].append((v, j >= 0))
    res = {}
    for c, kind in enumerate(kinds):
        n = sum(int((b[:, 4] == c).sum()) for b in boxes)
        e = sorted(every[c], reverse=True)
        tp = np.cumsum([ok for _, ok in e]) if e else np.zeros(1)
        prec, rec = tp / np.arange(1, len(tp) + 1), tp / max(n, 1)
        env = np.maximum.accumulate(prec[::-1])[::-1]
        ap = float(np.sum(np.diff(np.concatenate([[0], rec])) * env))
        f1 = 2 * prec * rec / np.maximum(prec + rec, 1e-9)
        k = int(f1.argmax())
        cut = e[k][0] if e else 1.0
        if cuts:
            cut = cuts[kind]
            k = sum(v >= cut for v, _ in e) - 1
        res[kind] = dict(n=n, ap50=round(ap, 3), cut=round(cut, 3), found=round(float(rec[k]) if k >= 0 else 0, 3), right=round(float(prec[k]) if k >= 0 else 0, 3))
    return res


def gaps(net, px, boxes, d, cuts):
    """Missing teeth, worked out from the numbers that were not found. Wisdom
    teeth are left out: many people never had them."""
    ask = [c for c, k in enumerate(TEETH) if k[1] != "8"]
    gone = found = wrong = 0
    for i, _, sc, cl in seen(net, px, d, TEETH):
        there = {c for s, c in zip(sc.tolist(), cl.tolist()) if s >= cuts[TEETH[c]]}
        true = {int(c) for c in boxes[i][:, 4]}
        gone += sum(c not in true for c in ask)
        found += sum(c not in true and c not in there for c in ask)
        wrong += sum(c in true and c not in there for c in ask)
    return dict(missing=gone, found=round(found / max(gone, 1), 3), false_alarms=round(wrong / max(len(px), 1), 3))


def begin(net, file):
    """Takes every part that fits from another finder's weights. The last layers,
    one output for each class, do not fit and start new."""
    old, new = torch.load(file, map_location="cpu", weights_only=True)["net"], net.state_dict()
    fits = {k: v for k, v in old.items() if k in new and v.shape == new[k].shape}
    net.load_state_dict({**new, **fits})
    print(f"started from {os.path.basename(file)}: {len(fits)} of {len(new)} parts", flush=True)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--data", required=True)
    p.add_argument("--epochs", type=int, default=90)
    p.add_argument("--batch", type=int, default=6)
    p.add_argument("--test", action="store_true")
    p.add_argument("--find", choices=["findings", "teeth"], default="findings")
    p.add_argument("--start", help="first run only: weights of another finder to begin from")
    p.add_argument("--check", type=int, default=3, help="score on the checking pictures every so many epochs")
    p.add_argument("--hours", type=float, help="stop cleanly before this long; run again to go on")
    p.add_argument("--out", default=os.path.join(HERE, "weights"), help="where the weights go")
    p.add_argument("--no-cooling", action="store_true",
                   help="for rented computers that cool their own cards. Never on your own PC")
    a = p.parse_args()
    began = time.time()
    teeth = a.find == "teeth"
    kinds, name = (TEETH, "teeth") if teeth else (KINDS, "opg")
    swap = mirror(kinds)
    d = "cuda" if torch.cuda.is_available() else "cpu"
    torch.backends.cudnn.benchmark = True
    global cool
    cool = Cooler() if d == "cuda" and not a.no_cooling else None
    out = a.out
    os.makedirs(out, exist_ok=True)
    best, last = os.path.join(out, name + ".pt"), os.path.join(out, "teeth_last.pt" if teeth else "last.pt")
    net = Finder(len(kinds)).to(d)
    if cool:
        cool.cut(net)
    if a.test:
        s = torch.load(best, map_location=d, weights_only=True)
        net.load_state_dict(s["net"])
        px, bx = load(a.data, "test", len(kinds))
        cuts = {k: v["cut"] for k, v in s["val"].items()}
        r = measure(net, px, bx, d, kinds, cuts)
        res = dict(epoch=s["epoch"], val=s["val"], test=r)
        if teeth:
            res["gaps"] = gaps(net, px, bx, d, cuts)
        with open(os.path.join(out, "teeth_scores.json" if teeth else "scores.json"), "w") as f:
            json.dump(res, f, indent=1)
        for k, v in r.items():
            print(k, v)
        if teeth:
            print("missing teeth, from the numbers", res["gaps"])
        return
    (px, bx), (vx, vb) = load(a.data, "train", len(kinds)), load(a.data, "val", len(kinds))
    if a.start and not os.path.exists(last):
        begin(net, a.start)
    slow = Finder(len(kinds)).to(d)  # a running average of the weights: steadier
    slow.load_state_dict(net.state_dict())
    if cool:
        cool.cut(slow)
    opt = torch.optim.AdamW(net.parameters(), 1e-3, weight_decay=1e-2)
    scale = torch.amp.GradScaler(d)
    first, top = 0, 0.0
    if os.path.exists(last):
        s = torch.load(last, map_location=d, weights_only=True)
        net.load_state_dict(s["net"]); slow.load_state_dict(s["slow"]); opt.load_state_dict(s["opt"]); scale.load_state_dict(s["scale"])
        first, top = s["epoch"] + 1, s["top"]
    steps = len(px) // a.batch
    for ep in range(first, a.epochs):
        net.train()
        t0, tot = time.time(), 0.0
        order = torch.randperm(len(px))
        for k in range(steps):
            z = ep + k / steps
            for g in opt.param_groups:
                g["lr"] = 1e-3 * (min(1, (z + 0.02) / 2) if z < 2 else 0.5 + 0.5 * math.cos(math.pi * z / a.epochs)) + 1e-6
            if cool:
                cool()
            at = order[k * a.batch:(k + 1) * a.batch]
            x, b = augment(normal(px[at].to(d)), [bx[i].to(d) for i in at.tolist()], swap)
            with torch.autocast("cuda", enabled=d == "cuda"):
                o = net(x)
            l = loss(o, b)
            opt.zero_grad(set_to_none=True)
            scale.scale(l).backward()
            scale.unscale_(opt)
            torch.nn.utils.clip_grad_norm_(net.parameters(), 20)
            scale.step(opt)
            scale.update()
            keep = min(0.998, (1 + ep * steps + k) / (10 + ep * steps + k))
            with torch.no_grad():
                for u, v in zip(slow.state_dict().values(), net.state_dict().values()):
                    u.lerp_(v, 1 - keep) if u.is_floating_point() else u.copy_(v)
            tot += l.item()
        line = f"epoch {ep} loss {tot / steps:.3f} {time.time() - t0:.0f}s"
        if cool:
            line += " " + cool.report()
        if ep % a.check == a.check - 1 or ep == a.epochs - 1:
            r = measure(slow, vx, vb, d, kinds)
            m = sum(v["ap50"] for v in r.values()) / len(r)
            line += f" val {m:.3f}" + ("" if teeth else " " + " ".join(f"{k}:{v['ap50']}" for k, v in r.items()))
            if m > top or not os.path.exists(best):
                top = m
                torch.save(dict(net=slow.state_dict(), epoch=ep, val=r), best)
        print(line, flush=True)
        # Room for two more epochs, or it stops here and the next run goes on.
        full = a.hours and time.time() - began + 2 * (time.time() - t0) > a.hours * 3600
        if full or len(px) > 1000 or ep % a.check == a.check - 1 or ep == a.epochs - 1:  # the file is big
            torch.save(dict(net=net.state_dict(), slow=slow.state_dict(), opt=opt.state_dict(), scale=scale.state_dict(), epoch=ep, top=top), last + ".tmp")
            os.replace(last + ".tmp", last)
        if full and ep < a.epochs - 1:
            print(f"stopped for time after epoch {ep} of {a.epochs}. Run again to go on.", flush=True)
            return


if __name__ == "__main__":
    main()
