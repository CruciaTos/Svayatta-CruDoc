"""Classic OpenCV baseline (Python cv2) on the same static frames; same
pipeline as the opencv_dart spike: gray -> resize 480 -> blur -> Canny(40,120)
-> close -> external contours -> largest convex 4-point approxPolyDP >= 12 %
of the frame. Not the real opencv_dart pipeline.
  python cvbase.py <data_dir> <out_dir>
"""
import json
import os
import sys
import time

import cv2
import numpy as np

W, H = 1080, 1920


def order(pts):
    pts = sorted(pts, key=lambda p: p[0] + p[1])
    tl, br = pts[0], pts[3]
    mid = sorted(pts[1:3], key=lambda p: p[0] - p[1])
    return [tl, mid[1], br, mid[0]]  # TL, TR, BR, BL


def detect(sensor, otsu):
    small = cv2.resize(sensor, (480, 270), interpolation=cv2.INTER_AREA)
    blur = cv2.GaussianBlur(small, (5, 5), 0)
    k = cv2.getStructuringElement(cv2.MORPH_RECT, (5, 5))

    def tryedges(e):
        closed = cv2.morphologyEx(e, cv2.MORPH_CLOSE, k, iterations=2)
        cs, _ = cv2.findContours(closed, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
        best, ba, big = None, 0, False
        for c in cs:
            a = cv2.contourArea(c)
            if a < 0.12 * 480 * 270:
                continue
            big = True
            ap = cv2.approxPolyDP(c, 0.02 * cv2.arcLength(c, True), True)
            if len(ap) == 4 and cv2.isContourConvex(ap) and a > ba:
                best, ba = ap.reshape(4, 2), a
        if best is None:
            return ("none", None) if big else None
        up = [[270 - p[1], p[0]] for p in best.astype(float)]
        q = [[x * 4, y * 4] for x, y in order(up)]
        m = 0.01 * 1080
        inside = all(m < x < W - m and m < y < H - m for x, y in q)
        return ("found" if inside else "partial", q)
    r = tryedges(cv2.Canny(blur, 40, 120))
    if r is None and otsu:
        _, b = cv2.threshold(blur, 0, 255, cv2.THRESH_BINARY | cv2.THRESH_OTSU)
        r = tryedges(b)
    return r or ("none", None)


def main(data, out):
    labels = json.load(open(data + "/labels.json"))["frames"]
    for variant, otsu in (("pycv_canny", False), ("pycv_canny_otsu", True)):
        res = []
        for l in labels:
            g = cv2.imread(f"{data}/{l['file']}", 0)
            t = time.perf_counter()
            st, q = detect(g, otsu)
            ms = (time.perf_counter() - t) * 1000
            res.append(dict(id=l["id"], status=st, support=1.0, raw=q, final=q if st == "found" else None,
                            msDetect=ms, msDown=0.0, msFinal=0.0))
        os.makedirs(f"{out}/{variant}", exist_ok=True)
        json.dump(res, open(f"{out}/{variant}/static.json", "w"))
        print(variant, "done")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
