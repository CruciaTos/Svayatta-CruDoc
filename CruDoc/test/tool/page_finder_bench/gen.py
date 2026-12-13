"""Synthetic labelled frame set for benchmarking the CruDoc live page finder.

Run with the scratchpad venv (numpy, opencv-python-headless, pillow):
  python gen.py <out_dir>

Writes <out_dir>/frames/*.jpg (grey luma in SENSOR orientation, 1920x1080,
exactly like the Y plane the camera hands over when rotation = 90) and
<out_dir>/labels.json (ground-truth page corners in UPRIGHT 1080x1920 pixels).
Deterministic: every frame is seeded from its category and index.
"""
import json
import math
import os
import sys

import cv2
import numpy as np
from PIL import Image, ImageDraw, ImageFont

W, H = 1080, 1920  # upright portrait frame (sensor 1920x1080 rotated 90)
FONTS = "C:/Windows/Fonts/"


def font(name, size):
    return ImageFont.truetype(FONTS + name, size)


SYL = ["ra", "ma", "ti", "no", "su", "pa", "ve", "li", "do", "ka", "re", "an",
       "ex", "in", "or", "ta", "mi", "co", "bel", "den", "pro", "ser", "tion",
       "ly", "ar", "ent", "ul", "sta"]


def word(rng):
    return "".join(rng.choice(SYL, size=int(rng.integers(1, 4))))


def sentence(rng, n):
    return " ".join(word(rng) for _ in range(n))


# ---------------------------------------------------------------- pages ----
def make_page(kind, rng, pw=1240, ph=1754):
    paper = (int(rng.integers(238, 252)), int(rng.integers(236, 250)),
             int(rng.integers(224, 246)))
    im = Image.new("RGB", (pw, ph), paper)
    d = ImageDraw.Draw(im)
    ink = (int(rng.integers(10, 50)),) * 3
    if kind == "print":
        d.text((110, 90), sentence(rng, 3).title(), font=font("arialbd.ttf", 62), fill=ink)
        d.line([(110, 180), (pw - 110, 180)], fill=ink, width=4)
        y = 230
        f = font("times.ttf", 32)
        while y < ph - 160:
            if rng.random() < 0.15:
                d.text((110, y), sentence(rng, 2).title(), font=font("arialbd.ttf", 38), fill=ink)
                y += 70
                continue
            for _ in range(int(rng.integers(3, 7))):
                d.text((110, y), sentence(rng, int(rng.integers(8, 13))), font=f, fill=ink)
                y += 46
            y += 36
    elif kind == "table":
        d.text((110, 80), sentence(rng, 3).title(), font=font("arialbd.ttf", 56), fill=ink)
        cols, rows = 6, 19
        x0, y0, x1, y1 = 90, 200, pw - 90, ph - 120
        cw, rh = (x1 - x0) / cols, (y1 - y0) / rows
        d.rectangle([x0, y0, x1, y0 + rh], fill=(205, 208, 215))
        f = font("consola.ttf", 28)
        for r in range(rows + 1):
            d.line([(x0, y0 + r * rh), (x1, y0 + r * rh)], fill=(60, 60, 60), width=3)
        for c in range(cols + 1):
            d.line([(x0 + c * cw, y0), (x0 + c * cw, y1)], fill=(60, 60, 60), width=3)
        for r in range(rows):
            for c in range(cols):
                t = word(rng) if r == 0 or c == 0 else f"{rng.integers(0, 9999)}"
                d.text((x0 + c * cw + 14, y0 + r * rh + 12), t, font=f, fill=ink)
    elif kind == "hand":
        for y in range(160, ph - 80, 54):
            d.line([(70, y), (pw - 70, y)], fill=(170, 195, 225), width=2)
        d.line([(150, 0), (150, ph)], fill=(225, 130, 130), width=3)
        f = font("Inkfree.ttf", 46)
        blue = (30, 40, int(rng.integers(110, 170)))
        for y in range(120, ph - 120, 54):
            x = 175
            while x < pw - 200:
                w = word(rng)
                d.text((x, y + int(rng.integers(-4, 5))), w, font=f, fill=blue)
                x += int(d.textlength(w, font=f)) + 22
    else:  # rx: letterhead + handwritten body + stamp
        d.rectangle([0, 0, pw, 150], fill=(int(rng.integers(20, 90)), 120, 150))
        d.text((90, 40), "Dr. " + word(rng).title() + " Clinic", font=font("arialbd.ttf", 62), fill=(245, 245, 245))
        d.text((90, 210), "Rx", font=font("timesbd.ttf", 120), fill=ink)
        f = font("LHANDW.TTF", 40)
        for y in range(420, ph - 360, 72):
            d.text((120, y), sentence(rng, int(rng.integers(3, 6))), font=f, fill=(25, 30, 120))
        d.ellipse([pw - 420, ph - 380, pw - 120, ph - 80], outline=(150, 40, 40), width=6)
        d.text((pw - 380, ph - 260), "SEEN", font=font("arialbd.ttf", 70), fill=(150, 40, 40))
    a = np.asarray(im).astype(np.float32)
    a += rng.normal(0, 2.0, a.shape[:2])[..., None]  # paper grain
    # Broad paper tone drift.
    gy, gx = np.mgrid[0:ph, 0:pw].astype(np.float32)
    ang = rng.uniform(0, 2 * math.pi)
    a *= (1 + rng.uniform(0.03, 0.08) * ((gx * math.cos(ang) + gy * math.sin(ang)) / pw - 0.5))[..., None]
    return np.clip(a, 0, 255)


# ---------------------------------------------------------- backgrounds ----
def lowfreq(rng, amp, cells=6):
    n = rng.normal(0, 1, (cells, max(2, int(cells * W / H)) + 1)).astype(np.float32)
    return cv2.resize(n, (W, H), interpolation=cv2.INTER_CUBIC) * amp


def bg_wood(rng):
    base = np.array([rng.integers(110, 175), rng.integers(70, 115), rng.integers(35, 75)], np.float32)
    streak = cv2.resize(rng.normal(0, 1, (H // 2, 18)).astype(np.float32), (W * 2, H * 2),
                        interpolation=cv2.INTER_CUBIC)[:H, :W]
    yy = np.arange(H, dtype=np.float32)[:, None]
    rings = np.sin(yy / rng.uniform(8, 18) + 4 * streak[:, :1] + lowfreq(rng, 3))
    grain = 0.10 * streak + 0.06 * rings + 0.05 * cv2.resize(rng.normal(0, 1, (H // 2, W // 2)).astype(np.float32), (W, H))
    img = base[None, None, :] * (1 + grain[..., None])
    if rng.random() < 0.5:
        img = np.rot90(img, 1)[:H, :W] if False else img
    return img


def bg_dark(rng):
    v = rng.uniform(26, 48)
    img = np.full((H, W, 3), v, np.float32) + lowfreq(rng, 3.0)[..., None]
    img += rng.normal(0, 1.2, (H, W, 1))
    return img * rng.uniform(0.9, 1.1, 3)[None, None, :]


def bg_white(rng):
    v = rng.uniform(222, 232)
    img = np.full((H, W, 3), v, np.float32) + lowfreq(rng, 2.0)[..., None]
    return img * np.array([1.0, 0.995, 0.98], np.float32)


def bg_mat(rng):
    base = np.array([rng.integers(30, 90), rng.integers(80, 140), rng.integers(70, 120)], np.float32)
    n = cv2.resize(rng.normal(0, 1, (H // 3, W // 3)).astype(np.float32), (W, H))
    return base[None, None, :] * (1 + 0.06 * n[..., None] + 0.0)


def draw_clutter(img, rng, n=14, page_poly=None, avoid=False):
    u = np.clip(img, 0, 255).astype(np.uint8).copy()
    for _ in range(n):
        t = rng.integers(0, 6)
        col = tuple(int(c) for c in rng.integers(20, 240, 3))
        cx, cy = int(rng.integers(0, W)), int(rng.integers(0, H))
        if t == 0:  # book / box
            w, h = int(rng.integers(150, 420)), int(rng.integers(100, 300))
            rect = ((cx, cy), (w, h), float(rng.uniform(0, 180)))
            cv2.fillPoly(u, [cv2.boxPoints(rect).astype(np.int32)], col)
            cv2.polylines(u, [cv2.boxPoints(rect).astype(np.int32)], True, (20, 20, 20), 3)
        elif t == 1:  # mug
            r = int(rng.integers(50, 110))
            cv2.circle(u, (cx, cy), r, col, -1)
            cv2.circle(u, (cx, cy), int(r * 0.78), tuple(int(c * 0.5) for c in col), -1)
            cv2.circle(u, (cx, cy), r, (30, 30, 30), 3)
        elif t == 2:  # pen / cable
            a = rng.uniform(0, math.pi)
            L = rng.integers(200, 600)
            p1 = (int(cx - L / 2 * math.cos(a)), int(cy - L / 2 * math.sin(a)))
            p2 = (int(cx + L / 2 * math.cos(a)), int(cy + L / 2 * math.sin(a)))
            cv2.line(u, p1, p2, col, int(rng.integers(8, 20)))
        elif t == 3:  # keyboard grid
            x0, y0 = cx, cy
            for i in range(10):
                for j in range(4):
                    cv2.rectangle(u, (x0 + i * 42, y0 + j * 42), (x0 + i * 42 + 36, y0 + j * 42 + 36), (200, 200, 200), -1)
        elif t == 4:  # phone
            rect = ((cx, cy), (int(rng.integers(160, 220)), int(rng.integers(320, 420))), float(rng.uniform(0, 180)))
            b = cv2.boxPoints(rect).astype(np.int32)
            cv2.fillPoly(u, [b], (25, 25, 28))
            cv2.fillPoly(u, [cv2.boxPoints((rect[0], (rect[1][0] - 20, rect[1][1] - 40), rect[2])).astype(np.int32)],
                         (200, 200, 230))
        else:  # small white note (a distractor paper smaller than the page)
            rect = ((cx, cy), (int(rng.integers(160, 300)), int(rng.integers(200, 380))), float(rng.uniform(0, 180)))
            cv2.fillPoly(u, [cv2.boxPoints(rect).astype(np.int32)], (235, 235, 225))
            cv2.polylines(u, [cv2.boxPoints(rect).astype(np.int32)], True, (150, 150, 140), 1)
    return u.astype(np.float32)


def bg_room(rng):
    wall = rng.integers(150, 235, 3).astype(np.float32)
    img = np.ones((H, W, 3), np.float32) * wall + lowfreq(rng, 4.0)[..., None]
    u = np.clip(img, 0, 255).astype(np.uint8)
    # Floor strip with planks.
    fy = int(rng.integers(1200, 1500))
    u[fy:] = (rng.integers(80, 160, 3)).astype(np.uint8)
    for x in range(0, W, int(rng.integers(90, 170))):
        cv2.line(u, (x, fy), (x + int(rng.integers(-300, 300)), H), (50, 40, 30), 3)
    cv2.line(u, (0, fy), (W, fy), (230, 230, 230), 14)  # skirting
    # Window, door, pictures.
    for _ in range(int(rng.integers(2, 5))):
        x, y = int(rng.integers(0, W - 300)), int(rng.integers(0, fy - 400))
        w, h = int(rng.integers(220, 520)), int(rng.integers(250, 600))
        bright = rng.random() < 0.5
        cv2.rectangle(u, (x, y), (x + w, y + h), (245, 245, 250) if bright else tuple(int(c) for c in rng.integers(30, 200, 3)), -1)
        cv2.rectangle(u, (x, y), (x + w, y + h), (60, 50, 40), int(rng.integers(8, 20)))
        if bright:
            cv2.line(u, (x + w // 2, y), (x + w // 2, y + h), (60, 50, 40), 8)
    return u.astype(np.float32)


def bg_floor(rng):
    tile = int(rng.integers(120, 260))
    can = np.zeros((H * 2, W * 2, 3), np.uint8)
    base = rng.integers(80, 220, 3)
    for y in range(0, H * 2, tile):
        for x in range(0, W * 2, tile):
            c = np.clip(base + rng.integers(-18, 18, 3), 0, 255)
            can[y:y + tile, x:x + tile] = c
    can[::tile] = 60
    can[:, ::tile] = 60
    can = cv2.GaussianBlur(can, (0, 0), 1.2)
    ang = rng.uniform(0, 90)
    M = cv2.getRotationMatrix2D((W, H), ang, 1.0)
    can = cv2.warpAffine(can, M, (W * 2, H * 2))
    src = np.float32([[W - 540, H - 960], [W + 540, H - 960], [W + 540, H + 960], [W - 540, H + 960]])
    tilt = rng.uniform(40, 120)
    dst = np.float32([[tilt, 0], [W - tilt, 0], [W, H], [0, H]])
    out = cv2.warpPerspective(can, cv2.getPerspectiveTransform(src, dst), (W, H))
    return out.astype(np.float32)


def face_scene(rng):
    bgc = bg_room(rng)
    u = np.clip(bgc, 0, 255).astype(np.uint8)
    skin = tuple(int(c) for c in (rng.integers(180, 235), rng.integers(130, 180), rng.integers(100, 150)))
    cx, cy = W // 2 + int(rng.integers(-80, 80)), H // 2 + int(rng.integers(-150, 150))
    sh = tuple(int(c) for c in rng.integers(30, 220, 3))
    cv2.fillPoly(u, [np.array([[cx - 520, H], [cx - 380, cy + 520], [cx + 380, cy + 520], [cx + 520, H]])], sh)
    cv2.rectangle(u, (cx - 120, cy + 300), (cx + 120, cy + 560), skin, -1)
    cv2.ellipse(u, (cx, cy), (330, 430), 0, 0, 360, skin, -1)
    cv2.ellipse(u, (cx, cy - 250), (345, 250), 0, 180, 360, (30, 25, 20), -1)
    for ex in (-130, 130):
        cv2.ellipse(u, (cx + ex, cy - 40), (62, 34), 0, 0, 360, (245, 245, 245), -1)
        cv2.circle(u, (cx + ex, cy - 40), 24, (40, 30, 20), -1)
        cv2.line(u, (cx + ex - 70, cy - 110), (cx + ex + 70, cy - 120), (30, 25, 20), 12)
    cv2.line(u, (cx, cy - 20), (cx - 25, cy + 120), tuple(int(c * 0.8) for c in skin), 8)
    cv2.ellipse(u, (cx, cy + 230), (100, 36), 0, 0, 180, (150, 60, 70), -1)
    return cv2.GaussianBlur(u, (0, 0), 2.0).astype(np.float32)


def bg_bait_monitor(rng):
    base = bg_dark(rng) if rng.random() < 0.5 else bg_wood(rng)
    u = np.clip(base, 0, 255).astype(np.uint8)
    w, h = int(rng.integers(560, 880)), int(rng.integers(380, 560))
    cx, cy = int(rng.integers(w // 2 + 20, W - w // 2 - 20)), int(rng.integers(h // 2 + 100, H - h // 2 - 100))
    cv2.rectangle(u, (cx - w // 2, cy - h // 2), (cx + w // 2, cy + h // 2), (18, 18, 20), -1)
    cv2.rectangle(u, (cx - w // 2 + 22, cy - h // 2 + 22), (cx + w // 2 - 22, cy + h // 2 - 22), (200, 160, 70), -1)
    return u.astype(np.float32)


# --------------------------------------------------------------- geometry ----
def rot(ax, a):
    c, s = math.cos(a), math.sin(a)
    if ax == "x":
        return np.array([[1, 0, 0], [0, c, -s], [0, s, c]])
    if ax == "y":
        return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])
    return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]])


def area(p):
    x, y = p[:, 0], p[:, 1]
    return 0.5 * abs(np.dot(x, np.roll(y, -1)) - np.dot(y, np.roll(x, -1)))


def project_page(rng, tilt_deg, roll_rng, area_frac, landscape=False, out_of_frame=False):
    asp = 1.414
    m = 0.03 * W
    for _ in range(400):
        yaw = math.radians(rng.uniform(-tilt_deg, tilt_deg))
        pitch = math.radians(rng.uniform(-tilt_deg, tilt_deg))
        if math.degrees(math.hypot(yaw, pitch)) > tilt_deg * 1.15:
            continue
        roll = math.radians(rng.uniform(*roll_rng) + (90 if landscape else 0))
        c3 = np.array([[-.5, -asp / 2, 0], [.5, -asp / 2, 0], [.5, asp / 2, 0], [-.5, asp / 2, 0]])
        R = rot("z", roll) @ rot("x", pitch) @ rot("y", yaw)
        p = c3 @ R.T
        z = 2.5 + p[:, 2]
        pr = p[:, :2] / z[:, None]
        s = math.sqrt(area_frac * W * H / area(pr))
        pr = pr * s
        lo, hi = pr.min(0), pr.max(0)
        ext = hi - lo
        if out_of_frame:
            # push a chunk (8-22 %) of the page beyond one edge
            side = int(rng.integers(0, 4))
            ox = rng.uniform(m, W - m - ext[0]) if ext[0] < W - 2 * m else (W - ext[0]) / 2
            oy = rng.uniform(m, H - m - ext[1]) if ext[1] < H - 2 * m else (H - ext[1]) / 2
            cut = rng.uniform(0.08, 0.22)
            if side == 0:
                ox = -cut * ext[0]
            elif side == 1:
                ox = W - ext[0] * (1 - cut)
            elif side == 2:
                oy = -cut * ext[1]
            else:
                oy = H - ext[1] * (1 - cut)
            return pr - lo + np.array([ox, oy])
        if ext[0] > W - 2 * m or ext[1] > H - 2 * m:
            k = min((W - 2 * m) / ext[0], (H - 2 * m) / ext[1]) * 0.98
            pr, lo, hi = pr * k, lo * k, hi * k
            ext = hi - lo
        ox = rng.uniform(m, W - m - ext[0])
        oy = rng.uniform(m, H - m - ext[1])
        return pr - lo + np.array([ox, oy])
    raise RuntimeError("no placement")


def draw_page(frame, proj, tex, shadow=True, shade=0.0, rng=None):
    th, tw = tex.shape[:2]
    edge = np.mean([np.linalg.norm(proj[(i + 1) % 4] - proj[i]) for i in range(4)])
    k = min(1.0, edge / (0.5 * (tw + th)) * 1.3)
    if k < 1.0:
        tex = cv2.resize(tex, (int(tw * k), int(th * k)), interpolation=cv2.INTER_AREA)
        th, tw = tex.shape[:2]
    if shade:
        ang = rng.uniform(0, 2 * math.pi)
        gy, gx = np.mgrid[0:th, 0:tw].astype(np.float32)
        tex = tex * (1 + shade * ((gx * math.cos(ang) + gy * math.sin(ang)) / tw - 0.5))[..., None]
    src = np.float32([[0, 0], [tw, 0], [tw, th], [0, th]])
    Hm = cv2.getPerspectiveTransform(src, proj.astype(np.float32))
    warped = cv2.warpPerspective(tex.astype(np.float32), Hm, (W, H), flags=cv2.INTER_LINEAR)
    mask = cv2.warpPerspective(np.ones((th, tw), np.float32), Hm, (W, H), flags=cv2.INTER_LINEAR)
    mask = cv2.GaussianBlur(mask, (0, 0), 0.8)
    if shadow:
        sh = np.roll(mask, (14, 8), (0, 1))
        sh = cv2.GaussianBlur(sh, (0, 0), 11)
        frame = frame * (1 - 0.38 * sh)[..., None]
    return frame * (1 - mask[..., None]) + warped * mask[..., None]


def draw_hand(frame, proj, rng, cover_corner=False):
    u = np.clip(frame, 0, 255).astype(np.uint8).copy()
    skin = np.array([rng.integers(190, 235), rng.integers(135, 180), rng.integers(105, 150)])
    c = proj.mean(0)

    def finger(p, ang, L, wd):
        e = (int(p[0]), int(p[1]))
        cv2.ellipse(u, e, (int(L), int(wd)), math.degrees(ang), 0, 360, tuple(int(x) for x in skin), -1)
        cv2.ellipse(u, e, (int(L), int(wd)), math.degrees(ang), 0, 360, tuple(int(x * 0.7) for x in skin), 3)
    # thumbs over the left and right edge, middle height
    for a, b in ((0, 3), (1, 2)):
        mid = (proj[a] + proj[b]) / 2
        inward = c - mid
        inward /= np.linalg.norm(inward)
        outward = -inward
        p = mid + inward * 20 + outward * 120
        finger(p, math.atan2(outward[1], outward[0]) + math.pi, 150, 46)
    if cover_corner:
        i = int(rng.integers(0, 4))
        corner = proj[i]
        out = corner - c
        out /= np.linalg.norm(out)
        finger(corner + out * 20 - out * 30, math.atan2(out[1], out[0]), 150, 52)
    # fingers poking out beyond the bottom edge
    return cv2.GaussianBlur(u, (0, 0), 1.0).astype(np.float32)


# ----------------------------------------------------------------- effects ----
def poly_shadow(frame, rng, strength):
    ang = rng.uniform(0, 2 * math.pi)
    gy, gx = np.mgrid[0:H, 0:W].astype(np.float32)
    d = (gx - W / 2) * math.cos(ang) + (gy - H / 2) * math.sin(ang)
    edge = rng.uniform(-150, 150)
    soft = rng.uniform(25, 90)
    m = 1 / (1 + np.exp(-(d - edge) / soft))
    return frame * (1 - strength * m)[..., None]


def glare(frame, rng, proj):
    c = proj.mean(0) + rng.uniform(-150, 150, 2)
    gy, gx = np.mgrid[0:H, 0:W].astype(np.float32)
    s = rng.uniform(70, 150)
    g = np.exp(-(((gx - c[0]) ** 2 + (gy - c[1]) ** 2) / (2 * s * s)))
    return frame + 280 * g[..., None] * rng.uniform(0.7, 1.0)


def motion_blur(frame, rng, length):
    k = np.zeros((length, length), np.float32)
    a = rng.uniform(0, math.pi)
    c = length // 2
    cv2.line(k, (int(c - c * math.cos(a)), int(c - c * math.sin(a))),
             (int(c + c * math.cos(a)), int(c + c * math.sin(a))), 1.0, 1)
    k /= k.sum()
    return cv2.filter2D(frame, -1, k)


def finish(frame, rng, noise=1.5, gain=1.0, jpeg_q=None, blur=0.6):
    f = cv2.GaussianBlur(frame, (0, 0), blur) * gain
    f = np.clip(f, 0, 255)
    g = f @ np.array([0.114, 0.587, 0.299], np.float32) if False else f @ np.array([0.299, 0.587, 0.114], np.float32)
    g = g + rng.normal(0, noise, g.shape)
    g = np.clip(g, 0, 255).astype(np.uint8)
    if jpeg_q:
        ok, enc = cv2.imencode(".jpg", g, [cv2.IMWRITE_JPEG_QUALITY, jpeg_q])
        g = cv2.imdecode(enc, cv2.IMREAD_GRAYSCALE)
    return g


# ------------------------------------------------------------------ scene ----
# category: (difficulty, count, params)
CATS = {
    "wood_flat":      ("easy", 14, dict(bg="wood", tilt=8, roll=(-6, 6), af=(0.45, 0.70))),
    "dark_flat":      ("easy", 14, dict(bg="dark", tilt=8, roll=(-6, 6), af=(0.45, 0.70))),
    "tilt_15_35":     ("medium", 16, dict(bg="mixed", tilt=35, roll=(-12, 12), af=(0.35, 0.60), min_tilt=15)),
    "rotated":        ("medium", 12, dict(bg="mixed", tilt=12, roll=(-45, 45), af=(0.30, 0.50), landscape_p=0.3)),
    "shadow":         ("medium", 12, dict(bg="mixed", tilt=15, roll=(-8, 8), af=(0.40, 0.65), fx="shadow")),
    "glare":          ("medium", 12, dict(bg="mixed", tilt=15, roll=(-8, 8), af=(0.40, 0.65), fx="glare")),
    "low_light":      ("medium", 12, dict(bg="mixed", tilt=15, roll=(-8, 8), af=(0.40, 0.65), fx="lowlight")),
    "motion_blur":    ("medium", 10, dict(bg="mixed", tilt=12, roll=(-8, 8), af=(0.40, 0.65), fx="blur")),
    "noise_jpeg":     ("medium", 10, dict(bg="mixed", tilt=12, roll=(-8, 8), af=(0.40, 0.65), fx="noisejpeg")),
    "cluttered":      ("medium", 12, dict(bg="clutter", tilt=15, roll=(-10, 10), af=(0.35, 0.60))),
    "hand_holding":   ("hard", 12, dict(bg="mixed", tilt=15, roll=(-10, 10), af=(0.40, 0.65), fx="hand")),
    "white_on_white": ("hard", 12, dict(bg="white", tilt=12, roll=(-8, 8), af=(0.40, 0.65))),
    "partly_out":     ("partial", 10, dict(bg="mixed", tilt=12, roll=(-8, 8), af=(0.45, 0.70), out=True)),
    "two_pages":      ("hard", 10, dict(bg="mixed", tilt=12, roll=(-8, 8), af=(0.35, 0.55), fx="two")),
    "neg_room":       ("negative", 8, dict(neg="room")),
    "neg_face":       ("negative", 6, dict(neg="face")),
    "neg_floor":      ("negative", 8, dict(neg="floor")),
    "neg_empty_desk": ("negative", 6, dict(neg="desk")),
    "neg_bait_rect":  ("bait", 6, dict(neg="monitor")),
}


def background(kind, rng):
    if kind == "mixed":
        kind = ["wood", "dark", "mat", "wood", "dark"][int(rng.integers(0, 5))]
    return {"wood": bg_wood, "dark": bg_dark, "white": bg_white, "mat": bg_mat,
            "clutter": lambda r: draw_clutter(bg_wood(r) if r.random() < .5 else bg_dark(r), r, 14)}[kind](rng)


def scene(cat, idx, with_page=True):
    diff, _, P = CATS[cat]
    seed = (abs(hash_str(cat)) % 100000) * 1000 + idx
    rb, rp, rf = (np.random.default_rng(seed + o) for o in (1, 2, 3))
    label = dict(cat=cat, difficulty=diff, idx=idx)
    if "neg" in P:
        n = P["neg"]
        frame = {"room": bg_room, "face": face_scene, "floor": bg_floor, "monitor": bg_bait_monitor,
                 "desk": lambda r: draw_clutter(bg_wood(r) if r.random() < .5 else bg_dark(r), r, 12)}[n](rb)
        if n in ("room", "desk") and rf.random() < 0.5:
            frame = poly_shadow(frame, rf, rf.uniform(0.2, 0.5))
        label.update(has_page=False, expect="none", quad=None)
        return finish(frame, rf, noise=rf.uniform(1.2, 3.0), jpeg_q=int(rf.integers(70, 95))), label

    fx = P.get("fx")
    frame = background(P["bg"], rb)
    kind = ["print", "table", "hand", "rx"][int(rp.integers(0, 4))]
    tex = make_page(kind, rp)
    lo, hi = P["af"]
    land = rp.random() < P.get("landscape_p", 0.04)
    proj = project_page(rp, P["tilt"], P["roll"], rp.uniform(lo, hi), landscape=land,
                        out_of_frame=P.get("out", False))
    # Re-draw tilt until min tilt is met (tilt_15_35 should really be >= 15 deg).
    if "min_tilt" in P:
        for _ in range(60):
            q = project_page(rp, P["tilt"], P["roll"], rp.uniform(lo, hi), landscape=land)
            # keystone proxy: ratio of opposite side lengths
            s = [np.linalg.norm(q[(i + 1) % 4] - q[i]) for i in range(4)]
            if max(s[0] / s[2], s[2] / s[0], s[1] / s[3], s[3] / s[1]) > 1.12:
                proj = q
                break
    if with_page:
        if fx == "two":
            c = proj.mean(0)
            a = math.radians(rp.uniform(6, 18)) * rp.choice([-1, 1])
            Rm = np.array([[math.cos(a), -math.sin(a)], [math.sin(a), math.cos(a)]])
            off = rp.uniform(70, 200, 2) * rp.choice([-1, 1], 2)
            proj2 = (proj - c) @ Rm.T * rp.uniform(0.95, 1.1) + c + off
            frame = draw_page(frame, proj2, make_page(["print", "table", "hand", "rx"][int(rp.integers(0, 4))], rp) * np.array([0.93, 0.97, 1.0]),
                              shade=0.05, rng=rp)
        frame = draw_page(frame, proj, tex, shade=rp.uniform(0.0, 0.10), rng=rp)
        if fx == "hand":
            frame = draw_hand(frame, proj, rf, cover_corner=rf.random() < 0.4)
    if P.get("bg") == "clutter" and with_page:
        # a few items lying against the page afterwards
        pass
    noise, gain, jq, blur = rf.uniform(1.0, 2.2), 1.0, int(rf.integers(85, 96)), 0.6
    if fx == "shadow":
        frame = poly_shadow(frame, rf, rf.uniform(0.40, 0.62))
    elif fx == "glare" and with_page:
        frame = glare(frame, rf, proj)
    elif fx == "lowlight":
        gain, noise = rf.uniform(0.20, 0.32), rf.uniform(5, 9)
    elif fx == "blur":
        frame = motion_blur(frame, rf, int(rf.integers(14, 42)))
    elif fx == "noisejpeg":
        noise, jq = rf.uniform(8, 13), int(rf.integers(18, 36))
    elif fx is None and rf.random() < 0.3:
        frame = poly_shadow(frame, rf, rf.uniform(0.1, 0.25))  # mild natural light fall-off
    g = finish(frame, rf, noise=noise, gain=gain, jpeg_q=jq, blur=blur)
    label.update(has_page=True, expect="partial" if P.get("out") else "found",
                 quad=proj.round(2).tolist(), page_kind=kind)
    return g, label


def hash_str(s):
    h = 0
    for ch in s:
        h = (h * 131 + ord(ch)) % 1000003
    return h


def main(out):
    os.makedirs(out + "/frames", exist_ok=True)
    labels = []
    for cat, (diff, n, P) in CATS.items():
        for i in range(n):
            g, lab = scene(cat, i)
            name = f"{cat}_{i:02d}"
            sensor = np.ascontiguousarray(np.rot90(g, 1))  # upright -> sensor, rotation=90
            cv2.imwrite(f"{out}/frames/{name}.jpg", sensor, [cv2.IMWRITE_JPEG_QUALITY, 92])
            lab.update(id=name, file=f"frames/{name}.jpg")
            # stable-scene flag: first 2 frames of each page category, 1 of hard
            lab["stable"] = bool(lab["has_page"] and lab["expect"] == "found" and
                                 i < (1 if diff == "hard" else 2))
            if lab["stable"] and i == 0:
                g2, _ = scene(cat, i, with_page=False)
                cv2.imwrite(f"{out}/frames/{name}_empty.jpg", np.ascontiguousarray(np.rot90(g2, 1)),
                            [cv2.IMWRITE_JPEG_QUALITY, 92])
                lab["empty_file"] = f"frames/{name}_empty.jpg"
            labels.append(lab)
        print(cat, n, flush=True)
    json.dump(dict(width=W, height=H, sensor=[H, W], frames=labels), open(out + "/labels.json", "w"))
    print("frames:", len(labels), "stable:", sum(l["stable"] for l in labels))


if __name__ == "__main__":
    main(sys.argv[1])
