"""Jaws, upper teeth, lower teeth and nerve canals in a CBCT: DentalSegmentator
(Dot et al., CC BY 4.0, zenodo.org/records/10829675), an nnU-Net v2 model. Its
network and nnU-Net's own way of using it are written out here, so nnunetv2 is
not needed.

  python dentalseg.py <folder with plans.json and fold_0>   keeps the network only,
                                                            as weights/parts.pt

Left out on purpose: nnU-Net also reads each block mirrored and averages the 8
answers. That would take 8 times as long. We have not measured this model."""
import itertools, json, math, os, re, sys

import numpy as np
import torch
from torch import nn

from parts import mark_pulps, standard, way_round

HERE = os.path.dirname(os.path.abspath(__file__))
MAX_VOXELS = 180_000_000  # at the model's spacing, about 21 cm each way: 2.5 GB of answers
SURE = 16                 # steps of `sure` for one unit of the network's answer
SLAB = 32                 # slices worked on at once where the whole scan would not fit


class Stopped(Exception):
    """The caller did not want the answer any more, or it took too long."""


# ---------------------------------------------------------------- the network

def convs(a, b, stride=1):
    """Two convolutions, each with its norm: one stage of the U."""
    step = lambda i, s: [nn.Conv3d(i, b, 3, s, 1), nn.InstanceNorm3d(b, affine=True), nn.LeakyReLU(0.01, True)]
    return nn.Sequential(*step(a, tuple(stride) if stride != 1 else 1), *step(b, 1))


class SegNet(nn.Module):
    """nnU-Net's PlainConvUNet, without the extra outputs only training uses."""

    def __init__(self, features, strides, classes):
        super().__init__()
        self.down = nn.ModuleList(convs(a, b, s) for a, b, s in zip([1, *features], features, strides))
        ways = [(low, high, tuple(s)) for low, high, s in zip(features[1:], features, strides[1:])][::-1]
        self.up = nn.ModuleList(nn.ConvTranspose3d(low, high, s, s) for low, high, s in ways)
        self.join = nn.ModuleList(convs(2 * high, high) for _, high, _ in ways)
        self.out = nn.Conv3d(features[0], classes, 1)

    def forward(self, x):
        kept = []
        for stage in self.down:
            x = stage(x)
            kept.append(x)
        kept.pop()
        for up, join in zip(self.up, self.join):
            x = join(torch.cat([up(x), kept.pop()], 1))
        return self.out(x)


# ---------------------------------------------------------------- resampling, as nnU-Net's (skimage's resize)

def places(old, new):
    """Where the middle of each new voxel falls among the old ones."""
    return (np.arange(new) + 0.5) * old / new - 0.5


def cubic(old, new):
    """The matrix [new, old] of cubic spline resizing with the edge repeated."""
    pad = 12  # as scipy: beyond this the edge has no say left
    n = old + 2 * pad
    spline = np.eye(n) * 4 / 6 + (np.eye(n, k=1) + np.eye(n, k=-1)) / 6
    spline[0, 1] = spline[-1, -2] = 2 / 6
    at = places(old, new) + pad
    first = np.floor(at).astype(int)
    f = at - first
    weights = np.zeros((new, n))
    for i, w in enumerate(((1 - f) ** 3, 3 * f**3 - 6 * f**2 + 4, -3 * f**3 + 3 * f**2 + 3 * f + 1, f**3)):
        weights[np.arange(new), first + i - 1] = w / 6
    full = np.linalg.solve(spline.T, weights.T).T
    inner = full[:, pad:-pad].copy()
    inner[:, 0] += full[:, :pad].sum(1)
    inner[:, -1] += full[:, -pad:].sum(1)
    return inner


def nearest(old, new):
    return np.eye(old)[np.floor(places(old, new) + 0.5).astype(int).clip(0, old - 1)]


def between(x, axis, new, rows=slice(None), straight=True):
    """x resized to [new] along one axis, straight lines (or the nearest) between
    voxels; only the new [rows]."""
    old = x.shape[axis]
    at = places(old, new)[rows].clip(0, old - 1)
    pick = lambda which: x.index_select(axis, torch.from_numpy(which.astype(np.int64)).to(x.device))
    if not straight:
        return pick(np.floor(at + 0.5))
    low = np.floor(at)
    w = torch.from_numpy((at - low).astype(np.float32)).to(x.device).view([-1] + [1] * (x.dim() - axis - 1))
    return torch.lerp(pick(low).float(), pick(np.minimum(low + 1, old - 1)).float(), w)


def coarse(spacing):
    """The axis with slices over 3 times as far apart as its voxels are wide:
    nnU-Net takes the nearest slice there. None for a cone beam scan."""
    far = [a for a in range(3) if spacing[a] == max(spacing)]
    return far[0] if max(spacing) > 3 * min(spacing) and len(far) == 1 else None


# ---------------------------------------------------------------- the scan

def starts(size, patch):
    """Where the blocks begin along one axis: at most half a block apart."""
    steps = math.ceil((size - patch) / (patch / 2)) + 1
    return [round((size - patch) / max(steps - 1, 1) * i) for i in range(steps)]


def bell(patch):
    """How much each voxel of a block counts: most in the middle. The floor keeps
    the far corners of the scan, seen by one block only, inside half precision."""
    line = [torch.exp(-((torch.arange(float(p)) - p // 2) ** 2) / (2 * (p / 8) ** 2)) for p in patch]
    return (10 * torch.einsum("i,j,k->ijk", *line)).clamp(min=1e-3)


class Segmenter:
    model = "DentalSegmentator"

    def __init__(self, net, plan):
        self.net, self.plan = net, plan

    def status(self):
        return {"model": self.model, "unproven": True}

    def new_shape(self, shape, spacing):
        """nnU-Net's order of axes in and out."""
        return [max(1, round(n * s / t)) for n, s, t in zip(shape, spacing, self.plan["spacing"])]

    def refuse(self, geo):
        """'' if the scan can be read, else why not. Before the upload is taken in."""
        try:
            index, _ = way_round(geo["direction"])
        except ValueError:
            return "tilted"
        index = [index[a] for a in self.plan["axes"]]
        new = self.new_shape([geo["dims"][a] for a in index], [geo["spacing"][a] for a in index])
        return "too large" if math.prod(max(n, p) for n, p in zip(new, self.plan["patch"])) > MAX_VOXELS else ""

    def prepare(self, scan, offset, new, skip):
        """Clipped, evened out and resized, a few slices at a time: the whole scan
        is never held as floats."""
        p = self.plan
        fit = [torch.from_numpy((nearest if a == skip else cubic)(o, n)).float()
               for a, (o, n) in enumerate(zip(scan.shape, new))]
        out, low, high = torch.zeros(new[0], new[1] * new[2]), math.inf, -math.inf
        for i in range(0, len(scan), SLAB):
            x = torch.from_numpy(scan[i:i + SLAB].astype(np.float32, "C")) + offset
            x = x.clamp_(*p["clip"]).sub_(p["mean"]).div_(p["std"])
            low, high = min(low, x.min().item()), max(high, x.max().item())
            x = fit[1] @ (x @ fit[2].T)
            out.addmm_(fit[0][:, i:i + SLAB], x.flatten(1))
        return out.clamp_(low, high).view(new)  # a spline can swing past the real values

    def answers(self, x, check):
        """The network over overlapping blocks: [classes, *x.shape], half precision."""
        patch, size = self.plan["patch"], x.shape
        short = [max(0, p - n) for p, n in zip(patch, size)]
        x = nn.functional.pad(x, [v for s in reversed(short) for v in (s // 2, s - s // 2)])
        at, count = next(self.net.parameters()).device, bell(patch)
        total = torch.zeros(self.net.out.out_channels, *x.shape, dtype=torch.half)
        seen = torch.zeros(x.shape, dtype=torch.half)
        for corner in itertools.product(*(starts(n, p) for n, p in zip(x.shape, patch))):
            check()
            block = tuple(slice(c, c + p) for c, p in zip(corner, patch))
            with torch.autocast("cuda", enabled=at.type == "cuda"):
                y = self.net(x[block][None, None].to(at))[0]
            total[(slice(None), *block)] += y.float().cpu() * count
            seen[block] += count
        total /= seen
        return total[(slice(None), *(slice(s // 2, s // 2 + n) for s, n in zip(short, size)))]

    @torch.inference_mode()
    def read(self, scan, spacing, offset=0, check=lambda: None):
        """(labels, sure) for an array and its spacing in the order nnU-Net is given
        them: z, y, x. sure: how far each voxel's answer is ahead of the next best,
        which tells parts.surface where between two voxels the part ends."""
        axes = self.plan["axes"]
        scan, spacing = scan.transpose(axes), [spacing[a] for a in axes]
        labels, sure = np.zeros(scan.shape, np.uint8), np.zeros(scan.shape, np.uint8)
        home = lambda: tuple(v.transpose(np.argsort(axes)) for v in (labels, sure))
        # Only the box that holds values other than 0, as nnU-Net does.
        there = scan != -offset
        used = [np.flatnonzero(there.any(axis=tuple(b for b in range(3) if b != a))) for a in range(3)]
        del there
        if not len(used[0]):
            return home()
        box = tuple(slice(u[0], u[-1] + 1) for u in used)
        scan, skip = scan[box], coarse(spacing)
        x = self.prepare(scan, offset, self.new_shape(scan.shape, spacing), skip)
        found = self.answers(x, check)
        del x
        at = next(self.net.parameters()).device
        for i in range(0, len(scan), SLAB):
            check()
            rows = slice(i, min(i + SLAB, len(scan)))
            y = between(found, 1, scan.shape[0], rows, skip != 0).to(at)
            for a in (1, 2):
                y = between(y, a + 1, scan.shape[a], straight=a != skip)
            best, which = y.float().topk(2, 0)
            labels[box][rows] = which[0].to(torch.uint8).cpu().numpy()
            sure[box][rows] = ((best[0] - best[1]) * SURE).clamp_(0, 255).to(torch.uint8).cpu().numpy()
        return home()

    def __call__(self, voxels, geo, check=lambda: None):
        """(labels, sure) for a scan indexed [k, j, i], the scan's own way round."""
        turned, spacing, back = standard(voxels, geo)
        labels, sure = self.read(turned, spacing, geo.get("valueOffset", 0), check)
        mark_pulps(labels, turned, spacing)
        return back(labels), back(sure)


# ---------------------------------------------------------------- the weights

def load(folder):
    """The model from folder/parts.pt, on the graphics card if there is one."""
    saved = torch.load(os.path.join(folder, "parts.pt"), map_location="cpu", weights_only=True)
    net = SegNet(**saved["shape"])
    net.load_state_dict(saved["net"])
    net.to(memory_format=torch.channels_last_3d)  # a third faster on a processor
    return Segmenter(net.to("cuda" if torch.cuda.is_available() else "cpu").eval(), saved["plan"])


def renamed(theirs):
    """Their weights under our names. Their file holds most of them twice or three
    times over; each copy must be the same, and nothing may be left unexplained."""
    ours, last = {}, max(int(k.split(".")[2]) for k in theirs if k.startswith("decoder.seg_layers."))
    for name, w in theirs.items():
        short = re.sub(r"\.all_modules\.([01])\.", lambda m: (".conv.", ".norm.")[int(m[1])], name)
        short = short.removeprefix("decoder.") if short.startswith("decoder.encoder.") else short
        for theirs_, our in ((r"encoder\.stages\.(\d+)\.0", "down"), (r"decoder\.stages\.(\d+)", "join")):
            short = re.sub(theirs_ + r"\.convs\.(\d)\.(conv|norm)",
                           lambda m: f"{our}.{m[1]}.{3 * int(m[2]) + (m[3] == 'norm')}", short)
        short = short.replace("decoder.transpconvs.", "up.")
        side = re.fullmatch(r"decoder\.seg_layers\.(\d+)\.(weight|bias)", short)
        if side and int(side[1]) < last:
            continue  # a blurred answer at a smaller size, for training only
        short = "out." + side[2] if side else short
        if not torch.equal(ours.setdefault(short, w), w):
            raise ValueError(f"two different weights for {short}")
    return ours


def keep(source, folder):
    """nnU-Net's checkpoint, without what only training needs."""
    with open(os.path.join(source, "plans.json"), encoding="utf-8") as f:
        plans = json.load(f)
    # The checkpoint also holds a score and its settings as NumPy numbers: these exact types only.
    allowed = [(np._core.multiarray.scalar, "numpy.core.multiarray.scalar"), np.dtype,
               type(np.dtype("f4")), type(np.dtype("f8"))]
    with torch.serialization.safe_globals(allowed):
        saved = torch.load(os.path.join(source, "fold_0", "checkpoint_final.pth"), map_location="cpu", weights_only=True)
    c = plans["configurations"][saved["init_args"]["configuration"]]
    if (c["UNet_class_name"], c["normalization_schemes"], c["use_mask_for_norm"]) != ("PlainConvUNet", ["CTNormalization"], [False]) \
            or {2} != {*c["n_conv_per_stage_encoder"], *c["n_conv_per_stage_decoder"]} \
            or {3} != {k for s in c["conv_kernel_sizes"] for k in s}:
        raise ValueError("not the network written here")
    net = renamed(saved["network_weights"])
    strides = c["pool_op_kernel_sizes"]
    shape = {"features": [min(c["UNet_base_num_features"] << i, c["unet_max_num_features"]) for i in range(len(strides))],
             "strides": strides, "classes": len(net["out.bias"])}
    v = plans["foreground_intensity_properties_per_channel"]["0"]
    plan = {"axes": plans["transpose_forward"], "patch": c["patch_size"], "spacing": c["spacing"],
            "clip": [v["percentile_00_5"], v["percentile_99_5"]], "mean": v["mean"], "std": v["std"]}
    SegNet(**shape).load_state_dict(net)  # every weight has its place, or this throws
    os.makedirs(folder, exist_ok=True)
    torch.save({"shape": shape, "plan": plan, "net": {k: w.clone() for k, w in net.items()}}, os.path.join(folder, "parts.pt"))
    print("weights/parts.pt", len(net), "tensors", shape, plan)


if __name__ == "__main__":
    keep(sys.argv[1], os.path.join(HERE, "weights"))
