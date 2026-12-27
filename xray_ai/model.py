"""The OPG finder: a small ResNet with a feature pyramid that marks the centre
and size of each finding (CenterNet style). Written here and trained from
scratch, so no one else's weights or licence are involved."""
import torch
from torch import nn
from torch.nn import functional as F
from torchvision.models import resnet34

W, H, STRIDE = 1280, 640, 4
# The app's name for each MOPG-7 class (finding_kinds.dart). Class 6, "No
# Target Findings", is a whole-picture label, not something to look for.
KINDS = ["missing", "crown", "rootCanal", "caries", "fractured", "impacted"]
# The tooth finder's classes: FDI numbers, 11 to 18, 21 to 28, 31 to 38, 41 to 48.
TEETH = [str(10 * q + t) for q in (1, 2, 3, 4) for t in range(1, 9)]


def mirror(kinds):
    """For each class, the class it becomes when the picture is flipped left to
    right. Tooth 11 becomes 21 and 34 becomes 44; findings stay what they are."""
    other = {"1": "2", "2": "1", "3": "4", "4": "3"}
    return [kinds.index(other[k[0]] + k[1]) if k in TEETH else n for n, k in enumerate(kinds)]


class Finder(nn.Module):
    def __init__(self, classes=len(KINDS), width=128):
        super().__init__()
        b = resnet34(weights=None)
        b.conv1 = nn.Conv2d(1, 64, 7, 2, 3, bias=False)
        self.stem = nn.Sequential(b.conv1, b.bn1, b.relu, b.maxpool)
        self.stages = nn.ModuleList([b.layer1, b.layer2, b.layer3, b.layer4])
        self.side = nn.ModuleList([nn.Conv2d(c, width, 1) for c in (64, 128, 256, 512)])
        self.mix = nn.ModuleList([self._conv(width, width) for _ in range(3)])

        def head(n):
            return nn.Sequential(self._conv(width, width), nn.Conv2d(width, n, 1))

        self.heat, self.size, self.shift = head(classes), head(2 * classes), head(2)
        nn.init.constant_(self.heat[-1].bias, -4.6)  # findings are rare

    @staticmethod
    def _conv(a, b):
        return nn.Sequential(nn.Conv2d(a, b, 3, padding=1, bias=False), nn.BatchNorm2d(b), nn.ReLU(True))

    def forward(self, x):
        x, feats = self.stem(x), []
        for s in self.stages:
            x = s(x)
            feats.append(x)
        y = self.side[3](feats[3])
        for i in (2, 1, 0):
            y = F.interpolate(y, scale_factor=2.0, mode="nearest") + self.side[i](feats[i])
            y = self.mix[i](y)
        # Sizes are logs of heat-map cells, one pair for each kind.
        return self.heat(y).sigmoid(), self.size(y), self.shift(y)


@torch.no_grad()
def decode(heat, size, shift, top=100):
    """Per picture: boxes (x0 y0 x1 y1 as parts of the input), scores, classes."""
    b, c, h, w = heat.shape
    peak = heat * (F.max_pool2d(heat, 3, 1, 1) == heat)
    score, at = peak.flatten(1).topk(top)
    cls, cell = at // (h * w), at % (h * w)
    y, x = cell // w, cell % w
    n = torch.arange(b, device=heat.device)[:, None]
    dx, dy = shift[n, 0, y, x], shift[n, 1, y, x]
    bw, bh = size[n, 2 * cls, y, x].exp(), size[n, 2 * cls + 1, y, x].exp()
    cx, cy = x + dx, y + dy
    box = torch.stack([(cx - bw / 2) / w, (cy - bh / 2) / h, (cx + bw / 2) / w, (cy + bh / 2) / h], -1)
    return box.clamp(0, 1), score, cls


def letterbox(pil):
    """A grey WxH picture with the whole X-ray inside, and (scale, left, top)."""
    from PIL import Image
    im = pil.convert("L")
    k = min(W / im.width, H / im.height)
    nw, nh = max(1, round(im.width * k)), max(1, round(im.height * k))
    out = Image.new("L", (W, H))
    left, top = (W - nw) // 2, (H - nh) // 2
    out.paste(im.resize((nw, nh), Image.BILINEAR), (left, top))
    return out, (k, left, top)


def normal(x):
    """uint8 N1HW to float, each picture on its own mean and spread."""
    x = x.float() / 255
    m, s = x.mean((2, 3), keepdim=True), x.std((2, 3), keepdim=True)
    return (x - m) / (s + 1e-3)
