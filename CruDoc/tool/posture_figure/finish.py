"""Turns the big renders into front/back/side.webp (720x960, same scale, same foot line) and check.png."""
import sys, io, numpy as np
from PIL import Image
src, out = sys.argv[1], sys.argv[2]; W, H = 720, 960; FOOT = 904; Q = int(sys.argv[3]) if len(sys.argv) > 3 else 88
res = {}
for v in ('front', 'back', 'side'):
    im = Image.open(f'{src}_{v}.png').convert('RGBA'); k = im.width / W
    a = np.asarray(im).astype(np.float32) / 255; a[..., :3] *= a[..., 3:]                       # premultiply, so edges stay clean
    al = a[..., 3] > .5; ys, xs = np.where(al.any(1))[0], np.where(al.any(0))[0]
    dy = FOOT * k - (ys[-1] + 1); dx = im.width / 2 - ((xs[0] + xs[-1] + 1) / 2 if v == 'side' else im.width / 2)
    ch = [Image.fromarray(a[..., i]).transform(im.size, Image.AFFINE, (1, 0, -round(dx), 0, 1, -round(dy))).resize((W, H), Image.LANCZOS) for i in range(4)]
    b = np.clip(np.stack([np.asarray(c) for c in ch], -1), 0, 1); al = b[..., 3:]; b[..., :3] = np.where(al > 1e-3, np.clip(b[..., :3] / np.maximum(al, 1e-3), 0, 1), 0)
    b[b[..., 3] < .012] = 0; im = Image.fromarray((b * 255 + .5).astype(np.uint8)); res[v] = im
    im.save(f'{out}/{v}.webp', quality=Q, alpha_quality=90, method=6, use_sharp_yuv=True)
    ys, xs = np.where(b[..., 3] > .5); import os; print(v, 'top', ys.min(), 'foot', ys.max() + 1, 'height %.1f%%' % ((ys.max() + 1 - ys.min()) / H * 100), 'x', xs.min(), xs.max(), os.path.getsize(f'{out}/{v}.webp'), 'bytes')
ck = Image.new('RGB', (W * 3, H * 2), '#EEF2F7'); ck.paste(Image.new('RGB', (W * 3, H), '#1B1D20'), (0, H))
for i, v in enumerate(res):
    m = Image.open(f'{out}/{v}.webp').convert('RGBA'); ck.paste(m, (i * W, 0), m); ck.paste(m, (i * W, H), m)
ck.save(out + '/check.png')
