"""Ceph points: CephViT (Hou et al., ODIN 2026, licence OpenMDW 1.1), its network
written out here so that neither timm nor their code is needed.

  python ceph.py <unpacked .pt>     keeps the network only, as weights/ceph.pt

It learned from Aariz, real ceph films whose patients agreed to "educational and
research" use: ask a lawyer before selling with it. We have not measured it on our
own films, so its points are always sent as ones to check."""
import os, sys, threading

import numpy as np
import torch
from torch import nn
from torch.nn import functional as F

HERE = os.path.dirname(os.path.abspath(__file__))
# Their order (app.py) in the app's names (ceph_analysis.dart). None: not one of ours.
POINTS = ["A", "ANS", "B", "Me", "N", "Or", "Pog", "PNS", "Prn", None, "S", "Ar", "Co", "Gn", "Go",
          "Po", None, "L1T", None, None, "U1A", "U1T", None, "L1A", "Li", "Ls", None, "Pog'", "Sn"]
FAINT = 0.1  # a weaker peak is a guess: the point is left for the dentist
CHECK = 0.5  # the app marks anything under 0.6 as one to check


class Attention(nn.Module):
    def __init__(self, dim, heads):
        super().__init__()
        self.heads, self.qkv, self.proj = heads, nn.Linear(dim, dim * 3), nn.Linear(dim, dim)

    def forward(self, x):
        b, n, d = x.shape
        q, k, v = self.qkv(x).reshape(b, n, 3, self.heads, d // self.heads).permute(2, 0, 3, 1, 4)
        return self.proj(F.scaled_dot_product_attention(q, k, v).transpose(1, 2).reshape(b, n, d))


class Block(nn.Module):
    def __init__(self, dim, heads):
        super().__init__()
        self.norm1, self.attn = nn.LayerNorm(dim, eps=1e-6), Attention(dim, heads)
        self.norm2 = nn.LayerNorm(dim, eps=1e-6)
        self.mlp = nn.ModuleDict({"fc1": nn.Linear(dim, dim * 4), "fc2": nn.Linear(dim * 4, dim)})

    def forward(self, x):
        x = x + self.attn(self.norm1(x))
        return x + self.mlp["fc2"](F.gelu(self.mlp["fc1"](self.norm2(x))))


class Backbone(nn.Module):
    def __init__(self, dim, depth, heads, tokens):
        super().__init__()
        self.cls_token = nn.Parameter(torch.zeros(1, 1, dim))
        self.pos_embed = nn.Parameter(torch.zeros(1, tokens + 1, dim))
        self.patch_embed = nn.ModuleDict({"proj": nn.Conv2d(3, dim, 16, 16)})
        self.blocks = nn.ModuleList(Block(dim, heads) for _ in range(depth))
        self.norm = nn.LayerNorm(dim, eps=1e-6)

    def forward(self, x):
        x = self.patch_embed["proj"](x)
        h, w = x.shape[2:]
        x = torch.cat([self.cls_token.expand(len(x), -1, -1), x.flatten(2).transpose(1, 2)], 1) + self.pos_embed
        for b in self.blocks:
            x = b(x)
        return self.norm(x)[:, 1:].transpose(1, 2).unflatten(2, (h, w))


class CephNet(nn.Module):
    def __init__(self, dim=768, depth=12, heads=12, size=(512, 512), points=len(POINTS)):
        super().__init__()
        self.size = tuple(size)  # height, width
        self.backbone = Backbone(dim, depth, heads, size[0] // 16 * (size[1] // 16))
        self.conv_proj = nn.Conv2d(dim, 256, 1)
        up = lambda: nn.Upsample(scale_factor=2, mode="bilinear", align_corners=False)
        self.head = nn.Sequential(nn.Conv2d(256, 256, 3, padding=1), nn.ReLU(), up(),
                                  nn.Conv2d(256, 128, 3, padding=1), nn.ReLU(), up(),
                                  nn.Conv2d(128, 64, 3, padding=1), nn.ReLU(), nn.Conv2d(64, points, 1))

    def forward(self, x):
        return self.head(self.conv_proj(self.backbone(x)))


def peaks(heat):
    """[(x, y, height)] for each heat map [n, h, w]; x and y in parts of the picture.
    The top is placed between pixels from the slope around it (DARK), as they do."""
    n, h, w = heat.shape
    g = torch.exp(-(torch.arange(11.0) - 5) ** 2 / (2 * (11 / 6) ** 2))
    g = (g / g.sum()).to(heat)
    s = F.conv2d(F.pad(heat[:, None], (5, 5, 0, 0), mode="reflect"), g.view(1, 1, 1, 11))
    s = F.conv2d(F.pad(s, (0, 0, 5, 5), mode="reflect"), g.view(1, 1, 11, 1))[:, 0]
    s = s.clamp(min=1e-10).log().double().cpu().numpy()
    out = []
    for m, top in zip(s, heat.flatten(1).amax(1).tolist()):
        y, x = np.unravel_index(m.argmax(), m.shape)
        px, py = float(x), float(y)
        if 0 < x < w - 1 and 0 < y < h - 1:
            slope = np.array([m[y, x + 1] - m[y, x - 1], m[y + 1, x] - m[y - 1, x]]) / 2
            cross = (m[y + 1, x + 1] - m[y + 1, x - 1] - m[y - 1, x + 1] + m[y - 1, x - 1]) / 4
            bend = np.array([[m[y, x + 1] - 2 * m[y, x] + m[y, x - 1], cross],
                             [cross, m[y + 1, x] - 2 * m[y, x] + m[y - 1, x]]])
            if abs(np.linalg.det(bend)) >= 1e-6:
                move = -np.linalg.solve(bend, slope)
                if np.abs(move).max() <= 1.5:
                    px, py = px + move[0], py + move[1]
        out.append((min(1.0, max(0.0, px / w)), min(1.0, max(0.0, py / h)), top))
    return out


class Ceph:
    model = "CephViT"

    def __init__(self, net):
        self.net, self.lock = net, threading.Lock()

    def status(self):
        return {"model": self.model, "modalities": ["CEPH"], "unproven": True}

    @torch.no_grad()
    def heat(self, pil):
        at = next(self.net.parameters()).device
        x = torch.from_numpy(np.array(pil.convert("L"))).to(at)[None, None].float() / 255
        x = F.interpolate(x, self.net.size, mode="bilinear", align_corners=False)  # as cv2.resize
        return self.net(x.expand(-1, 3, -1, -1))[0].float()

    def read(self, pil, wanted):
        return [{"id": p, "x": round(x, 5), "y": round(y, 5), "confidence": round(min(CHECK, top), 3)}
                for p, (x, y, top) in zip(POINTS, peaks(self.heat(pil))) if p in wanted and top >= FAINT]


def load(folder):
    """The model from folder/ceph.pt, on the graphics card if there is one."""
    saved = torch.load(os.path.join(folder, "ceph.pt"), map_location="cpu", weights_only=True)
    net = CephNet(**saved["shape"])
    net.load_state_dict(saved["net"])
    return Ceph(net.to("cuda" if torch.cuda.is_available() else "cpu").eval())


def keep(path, folder):
    """Their checkpoint, without what only training needs."""
    saved = torch.load(path, map_location="cpu", weights_only=True)
    a, net = saved["args"], saved["model_state_dict"]
    print({k: v for k, v in saved.items() if k not in ("model_state_dict", "optimizer_state_dict")})
    dim = net["backbone.cls_token"].shape[-1]
    shape = {"dim": dim, "depth": 1 + max(int(k.split(".")[2]) for k in net if k.startswith("backbone.blocks.")),
             "heads": dim // 64, "size": [a["input_height"], a["input_width"]], "points": a["num_landmarks"]}
    CephNet(**shape).load_state_dict(net)  # every weight has its place, or this throws
    os.makedirs(folder, exist_ok=True)
    torch.save({"shape": shape, "net": net}, os.path.join(folder, "ceph.pt"))
    print("weights/ceph.pt", shape)


if __name__ == "__main__":
    keep(sys.argv[1], os.path.join(HERE, "weights"))
