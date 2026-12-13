"""Metrics + report tables from bench.dart / spike.dart / cvbase.py output.

  python analyze.py <data_dir> <report_dir> name=dir[:capturing_phase] ...
Each dir holds static.json (and optionally stable.json, leave_return.json).
Our engine's ScanPhase.capturing = 2 (default); the spike's tracker uses 4.
"""
import json
import os
import sys
from collections import defaultdict

import cv2
import numpy as np

W, H = 1080, 1920
DIAG = float(np.hypot(W, H))


def iou(a, b):
    ma = np.zeros((H, W), np.uint8)
    mb = np.zeros((H, W), np.uint8)
    cv2.fillPoly(ma, [np.round(np.array(a)).astype(np.int32)], 1)
    cv2.fillPoly(mb, [np.round(np.array(b)).astype(np.int32)], 1)
    i = int((ma & mb).sum())
    u = int((ma | mb).sum())
    return i / u if u else 0.0


def align_err(det, gt):
    """Per-corner distances (px) under the best of the 4 cyclic alignments
    (both winding directions), so corner order never counts as an error."""
    det = np.array(det, float)
    gt = np.array(gt, float)
    best = None
    for d in (det, det[::-1]):
        for r in range(4):
            e = np.linalg.norm(np.roll(d, r, 0) - gt, axis=1)
            if best is None or e.mean() < best.mean():
                best = e
    return best


def pct(a, p):
    return float(np.percentile(a, p)) if len(a) else float("nan")


GROUPS = {
    "easy": ["wood_flat", "dark_flat"],
    "medium": ["tilt_15_35", "rotated", "shadow", "glare", "low_light", "motion_blur", "noise_jpeg", "cluttered"],
    "hard": ["hand_holding", "white_on_white", "two_pages"],
    "partial": ["partly_out"],
    "neg_plain": ["neg_face", "neg_floor", "neg_empty_desk"],
    "neg_room": ["neg_room"],
    "bait": ["neg_bait_rect"],
}


def static_report(labels, st):
    by = {l["id"]: l for l in labels}
    rows = []
    for s in st:
        l = by[s["id"]]
        r = dict(id=s["id"], cat=l["cat"], diff=l["difficulty"], expect=l["expect"], status=s["status"],
                 ms=s["msDown"] + s["msDetect"], msFinal=s.get("msFinal", 0.0), support=s.get("support", 0))
        if l["quad"] is not None and s["status"] == "found" and s["final"]:
            r["iou"] = iou(s["final"], l["quad"])
            r["iou_raw"] = iou(s["raw"], l["quad"])
            r["err"] = (align_err(s["final"], l["quad"]) / DIAG * 100).tolist()
            r["err_raw"] = (align_err(s["raw"], l["quad"]) / DIAG * 100).tolist()
        rows.append(r)
    return rows


def group_stats(rows, cats, mode):
    sel = [r for r in rows if r["cat"] in cats]
    n = len(sel)
    if mode == "page":
        det = [r for r in sel if r["status"] == "found"]
        good = [r for r in det if r["iou"] >= 0.80]
        errs = [e for r in det for e in r["err"]]
        errs_raw = [e for r in det for e in r["err_raw"]]
        return dict(n=n, detected=len(det), det_rate=len(det) / n * 100, correct=len(good), correct_rate=len(good) / n * 100,
                    err_mean=float(np.mean(errs)) if errs else float("nan"), err_p95=pct(errs, 95),
                    err_raw_mean=float(np.mean(errs_raw)) if errs_raw else float("nan"),
                    iou_med=float(np.median([r["iou"] for r in det])) if det else float("nan"),
                    iou_med_raw=float(np.median([r["iou_raw"] for r in det])) if det else float("nan"))
    if mode == "neg":
        fp = [r for r in sel if r["status"] == "found"]
        return dict(n=n, fp=len(fp), fp_rate=len(fp) / n * 100, ids=[r["id"] for r in fp])
    # partial: correct = NOT reported as a complete page
    ok = [r for r in sel if r["status"] != "found"]
    return dict(n=n, rejected=len(ok), reject_rate=len(ok) / n * 100)


def stable_report(runs, labels, cap_phase):
    by = {l["id"]: l for l in labels}
    out = []
    for run in runs:
        gt = by[run["id"]]["quad"]
        rows = run["rows"]
        jd, jr, ws = [], [], []
        quads = [(r["k"], np.array(r["quad"]) - np.array(r["shift"])) for r in rows if r["quad"]]
        raws = [(r["k"], np.array(r["raw"]) - np.array(r["shift"])) for r in rows if r["raw"]]

        def jit(lst):
            if len(lst) < 5:
                return float("nan")
            a = np.stack([q for _, q in lst])  # frames x 4 x 2
            # std of each corner over frames (px, both axes pooled)
            sd = np.sqrt(a[:, :, 0].var(0) + a[:, :, 1].var(0))
            return float(sd.mean() / DIAG * 100)
        jq, jraw = jit(quads), jit(raws)
        first_q = quads[0][0] if quads else None
        cap = next((r for r in rows if r["captured"]), None)
        end = cap["k"] if cap else len(rows) - 1
        window = [r["hint"] for r in rows if first_q is not None and first_q <= r["k"] <= end]
        changes = sum(1 for a, b in zip(window, window[1:]) if a != b)
        flips = sum(1 for a, b, c in zip(window, window[1:], window[2:]) if a == c and a != b)
        per30 = changes / max(1, len(window)) * 30
        t_cap = next((r["k"] * 66 for r in rows if r["captured"]), None)
        t_capturing = next((r["k"] * 66 for r in rows if r["phase"] == cap_phase), None)
        wrong, cap_iou, cap_err = False, None, None
        if cap and cap["capQuad"]:
            gts = (np.array(gt) + np.array(cap["shift"])).tolist()
            cap_iou = iou(cap["capQuad"], gts)
            cap_err = float((align_err(cap["capQuad"], gts) / DIAG * 100).mean())
            wrong = cap_iou < 0.85
        out.append(dict(id=run["id"], amp=run["amp"], cat=by[run["id"]]["cat"], jit_shown=jq, jit_raw=jraw,
                        changes=changes, per30=per30, flips=flips, t_cap=t_cap, t_capturing=t_capturing,
                        captured=cap is not None, wrong=wrong, cap_iou=cap_iou, cap_err=cap_err,
                        missing_frames=sum(1 for r in rows if r["k"] >= (first_q or 0) and not r["raw"]),
                        ms=[r["ms"] for r in rows if not r["captured"]]))
    return out


def lr_report(lr, cap_phase):
    out = []
    for run in lr:
        rows = run["rows"]
        stint1 = [r for r in rows if r["k"] < 35]
        empty = [r for r in rows if 35 <= r["k"] < 47]
        stint2 = [r for r in rows if r["k"] >= 47]
        gone = next((r["k"] - 35 for r in empty if r["quad"] is None), None)
        back = next((r["k"] - 47 for r in stint2 if r["quad"] is not None), None)
        back_raw = next((r["k"] - 47 for r in stint2 if r["raw"] is not None), None)
        out.append(dict(id=run["id"], cap1=sum(r["captured"] for r in stint1), cap2=sum(r["captured"] for r in stint2),
                        ghost_raw=sum(1 for r in empty if r["raw"] is not None),
                        frames_until_quad_gone=gone, frames_until_raw_back=back_raw, frames_until_quad_back=back,
                        hints_empty=sorted(set(r["hint"] for r in empty)), quad_during_empty=sum(1 for r in empty if r["quad"])))
    return out


def fmt(x, d=2):
    return "nan" if x is None or (isinstance(x, float) and np.isnan(x)) else f"{x:.{d}f}"


def main():
    data, rep = sys.argv[1], sys.argv[2]
    os.makedirs(rep, exist_ok=True)
    labels = json.load(open(data + "/labels.json"))["frames"]
    allres = {}
    md = []
    for spec in sys.argv[3:]:
        name, rest = spec.split("=", 1)
        d, _, cp = rest.partition(":")
        cap_phase = int(cp) if cp else 2
        res = {}
        st = json.load(open(d + "/static.json"))
        rows = static_report(labels, st)
        res["rows"] = rows
        res["groups"] = {}
        for g, cats in GROUPS.items():
            mode = "page" if g in ("easy", "medium", "hard") else ("neg" if g.startswith("neg") or g == "bait" else "partial")
            res["groups"][g] = group_stats(rows, cats, mode)
        res["percat"] = {}
        for g in GROUPS.values():
            for c in g:
                mode = "page" if any(c in GROUPS[k] for k in ("easy", "medium", "hard")) else ("neg" if c.startswith("neg") else "partial")
                res["percat"][c] = group_stats(rows, [c], mode)
        em = [r for r in rows if r["cat"] in GROUPS["easy"] + GROUPS["medium"]]
        det = [r for r in em if r["status"] == "found"]
        errs = [e for r in det for e in r["err"]]
        res["easymed"] = dict(n=len(em), det_rate=len(det) / len(em) * 100, err_mean=float(np.mean(errs)), err_p95=pct(errs, 95),
                              iou_med=float(np.median([r["iou"] for r in det])), correct_rate=sum(1 for r in det if r["iou"] >= .8) / len(em) * 100)
        allp = [r for r in rows if r["expect"] == "found"]
        detp = [r for r in allp if r["status"] == "found"]
        errp = [e for r in detp for e in r["err"]]
        res["allpage"] = dict(n=len(allp), det_rate=len(detp) / len(allp) * 100, err_mean=float(np.mean(errp)), err_p95=pct(errp, 95),
                              iou_med=float(np.median([r["iou"] for r in detp])))
        ms = [r["ms"] for r in rows]
        msf = [r["ms"] + r["msFinal"] for r in rows if r["status"] == "found"]
        res["speed"] = dict(detect_med=float(np.median(ms)), detect_p95=pct(ms, 95), detect_final_med=float(np.median(msf)) if msf else None,
                            detect_final_p95=pct(msf, 95) if msf else None)
        if os.path.exists(d + "/stable.json"):
            sr = stable_report(json.load(open(d + "/stable.json")), labels, cap_phase)
            res["stable"] = sr
        if os.path.exists(d + "/leave_return.json"):
            res["lr"] = lr_report(json.load(open(d + "/leave_return.json")), cap_phase)
        allres[name] = res
    json.dump(allres, open(rep + "/results.json", "w"), default=float, indent=1)

    # ------------- markdown -------------
    names = list(allres)
    md.append("## Static detection (per group)\n")
    md.append("| group | n | " + " | ".join(f"{n}: detected % / correct(IoU>=.8) % / err mean% / p95% / IoU med" for n in names) + " |")
    md.append("|---|---|" + "---|" * len(names))
    for g in ("easy", "medium", "hard"):
        cells = []
        for n in names:
            s = allres[n]["groups"][g]
            cells.append(f"{fmt(s['det_rate'],0)} / {fmt(s['correct_rate'],0)} / {fmt(s['err_mean'])} / {fmt(s['err_p95'])} / {fmt(s['iou_med'],3)}")
        md.append(f"| {g} | {allres[names[0]]['groups'][g]['n']} | " + " | ".join(cells) + " |")
    md.append("\n| group | n | " + " | ".join(names) + " |")
    md.append("|---|---|" + "---|" * len(names))
    for g in ("partial",):
        md.append(f"| partly_out correctly NOT 'found' % | {allres[names[0]]['groups'][g]['n']} | " + " | ".join(fmt(allres[n]['groups'][g]['reject_rate'], 0) for n in names) + " |")
    for g in ("neg_plain", "neg_room", "bait"):
        md.append(f"| false positive % ({g}) | {allres[names[0]]['groups'][g]['n']} | " + " | ".join(fmt(allres[n]['groups'][g]['fp_rate'], 0) for n in names) + " |")
    md.append("\n## Easy+medium combined (threshold rows)\n")
    for n in names:
        s = allres[n]["easymed"]
        md.append(f"- {n}: detection {fmt(s['det_rate'],1)}%, correct {fmt(s['correct_rate'],1)}%, corner err mean {fmt(s['err_mean'],2)}% diag, p95 {fmt(s['err_p95'],2)}%, IoU median {fmt(s['iou_med'],3)}")
    md.append("\n## Per category (detected% / correct% / mean err% / p95 err% / IoU med  | negatives: FP count)\n")
    for c in allres[names[0]]["percat"]:
        line = f"- {c} (n={allres[names[0]]['percat'][c]['n']}): "
        parts = []
        for n in names:
            s = allres[n]["percat"][c]
            if "det_rate" in s:
                parts.append(f"{n} {fmt(s['det_rate'],0)}/{fmt(s['correct_rate'],0)}/{fmt(s['err_mean'])}/{fmt(s['err_p95'])}/{fmt(s['iou_med'],3)}")
            elif "fp" in s:
                parts.append(f"{n} FP {s['fp']}/{s['n']}")
            else:
                parts.append(f"{n} not-found {s['rejected']}/{s['n']}")
        md.append(line + " ; ".join(parts))
    md.append("\n## Speed (this PC, per frame, AOT/native)\n")
    for n in names:
        s = allres[n]["speed"]
        md.append(f"- {n}: detect only median {fmt(s['detect_med'])} ms, p95 {fmt(s['detect_p95'])} ms; with final-corner refine median {fmt(s['detect_final_med'])} ms p95 {fmt(s['detect_final_p95'])}")
    for n in names:
        if "stable" not in allres[n]:
            continue
        sr = allres[n]["stable"]
        md.append(f"\n## Stability: {n}\n")
        for amp in sorted(set(r["amp"] for r in sr)):
            rs = [r for r in sr if r["amp"] == amp]
            ok = [r for r in rs if not np.isnan(r["jit_shown"])]
            md.append(f"- jitter +-{amp:g}px (sensor), {len(rs)} scenes x 60 frames:")
            md.append(f"  - shown-quad jitter std (shift-compensated) mean {fmt(np.mean([r['jit_shown'] for r in ok]),3)}% diag, worst {fmt(max(r['jit_shown'] for r in ok),3)}; scenes <= 0.4%: {sum(1 for r in ok if r['jit_shown']<=0.4)}/{len(rs)}")
            ok2 = [r for r in rs if not np.isnan(r["jit_raw"])]
            md.append(f"  - raw per-frame detection jitter mean {fmt(np.mean([r['jit_raw'] for r in ok2]),3)}% diag, worst {fmt(max(r['jit_raw'] for r in ok2),3)}")
            md.append(f"  - hint changes per 30 frames: mean {fmt(np.mean([r['per30'] for r in rs]),1)}, median {fmt(np.median([r['per30'] for r in rs]),1)}, max {fmt(max(r['per30'] for r in rs),1)}; scenes <= 2: {sum(1 for r in rs if r['per30']<=2)}/{len(rs)}; A->B->A flips mean {fmt(np.mean([r['flips'] for r in rs]),1)}")
            caps = [r for r in rs if r["captured"]]
            md.append(f"  - auto-captured in 60 frames (4 s): {len(caps)}/{len(rs)}; median time to capture {fmt(np.median([r['t_cap'] for r in caps])/1000 if caps else float('nan'),2)} s; wrong captures (IoU<.85): {sum(1 for r in caps if r['wrong'])}; capture corner err mean {fmt(np.mean([r['cap_err'] for r in caps]) if caps else float('nan'),2)}% diag")
            allms = [m for r in rs for m in r["ms"]]
            md.append(f"  - engine/process ms per frame (non-capture): median {fmt(float(np.median(allms)))} p95 {fmt(pct(allms,95))}")
    for n in names:
        if "lr" not in allres[n]:
            continue
        md.append(f"\n## Leave and return: {n}\n")
        for r in allres[n]["lr"]:
            md.append(f"- {r['id']}: captures before leaving {r['cap1']}, after return {r['cap2']}; quad dropped after {r['frames_until_quad_gone']} empty frames, ghost raw detections on empty {r['ghost_raw']}/12, quad back after {r['frames_until_quad_back']} frames (raw {r['frames_until_raw_back']}); hints during empty {r['hints_empty']}")
    open(rep + "/report.md", "w").write("\n".join(md))
    print("\n".join(md))


if __name__ == "__main__":
    main()
