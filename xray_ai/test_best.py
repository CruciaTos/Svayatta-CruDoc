"""python -m unittest test_best    (no network, no graphics card, no real X-rays)"""
import argparse, json, pathlib, sys, tempfile, unittest

import numpy as np
import torch
from PIL import Image

import train
from best import both, gaps, join, reader, release, tips
from best.common import KINDS, ap50, fit, hits, iou, letterbox, load, mirrored, save, truth
from model import H, W, mirror


def world(seed, n=60, miss=0.2, noise=0.004, extra=2):
    """Made-up truth and a made-up finder's answers, for all classes."""
    r = np.random.default_rng(seed)
    true, said = [], []
    for i in range(n):
        g = np.random.default_rng(1000 + i)  # the same truth whatever the finder
        c = g.uniform(0.2, 0.8, (8, 2))
        b, k = np.concatenate([c - 0.03, c + 0.03], 1).astype(np.float32), g.integers(0, len(KINDS), 8)
        ok = r.random(8) > miss
        p = b[ok] + r.normal(0, noise, (ok.sum(), 4))
        w = r.uniform(0.1, 0.8, (extra, 2))
        true.append((b, k))
        said.append((np.concatenate([p, np.concatenate([w, w + 0.06], 1)]).astype(np.float32),
                     np.concatenate([r.uniform(0.4, 1, ok.sum()), r.uniform(0.05, 0.6, extra)]),
                     np.concatenate([k[ok], r.integers(0, len(KINDS), extra)])))
    return true, said


class Frame(unittest.TestCase):
    def test_marks_sit_on_the_picture_they_belong_to(self):
        """A white patch must be under its mark in the resized picture, for tall and wide X-rays."""
        for w, h in ((2876, 1646), (1200, 500), (454, 224)):
            with tempfile.TemporaryDirectory() as d:
                p = pathlib.Path(d)
                (p / "images" / "val").mkdir(parents=True)
                (p / "annotations").mkdir()
                x, y, bw, bh = int(w * 0.6), int(h * 0.3), int(w * 0.1), int(h * 0.2)
                a = np.zeros((h, w), np.uint8)
                a[y:y + bh, x:x + bw] = 255
                Image.fromarray(a).save(p / "images" / "val" / "a.png")
                (p / "annotations" / "instances_val.json").write_text(json.dumps(dict(
                    images=[dict(id=7, file_name="images/val/a.png", width=w, height=h)],
                    annotations=[dict(image_id=7, category_id=3, bbox=[x, y, bw, bh]), dict(image_id=7, category_id=6, bbox=[0, 0, w, h])])))
                (f, b, k), = truth(p, "val")
                self.assertEqual(k.tolist(), [3])  # the whole-picture label is left out
                for size in ((1280, 640), (1664, 832)):
                    ys, xs = np.where(np.asarray(letterbox(Image.open(f), size)) > 127)
                    got = np.array([[xs.min() / size[0], ys.min() / size[1], (xs.max() + 1) / size[0], (ys.max() + 1) / size[1]]])
                    self.assertGreater(iou(got, b)[0, 0], 0.93)

    def test_same_frame_as_our_own_finders(self):
        from model import letterbox as old
        im = Image.fromarray(np.random.default_rng(0).integers(0, 255, (900, 1500), np.uint8))
        _, (k, left, top) = old(im)
        self.assertEqual((k, left, top), fit(1500, 900, (W, H)))

    def test_mirror_twice_is_nothing(self):
        b = np.array([[0.1, 0.2, 0.3, 0.5]], np.float32)
        np.testing.assert_allclose(mirrored(b), [[0.7, 0.2, 0.9, 0.5]], atol=1e-6)
        np.testing.assert_allclose(mirrored(mirrored(b)), b, atol=1e-6)

    def test_save_and_load(self):
        rows = [(np.ones((2, 4)), np.array([0.5, 0.4]), np.array([1, 2])), (np.zeros((0, 4)), np.zeros(0), np.zeros(0, int)),
                (np.zeros((1, 4)), np.array([0.1]), np.array([5]))]
        with tempfile.TemporaryDirectory() as d:
            save(pathlib.Path(d) / "a.npz", rows)
            got = load(pathlib.Path(d) / "a.npz")
        self.assertEqual([len(r[1]) for r in got], [2, 0, 1])
        self.assertEqual(got[2][2].tolist(), [5])


class Score(unittest.TestCase):
    def test_the_same_score_as_train_py(self):
        """So the numbers can be set beside the ones we already have."""
        true, said = world(1)

        class Stand(torch.nn.Module):
            pass
        size = np.array([W, H, W, H], np.float32)
        old = train.seen
        train.seen = lambda *_: ((i, torch.tensor(b), torch.tensor(s, dtype=torch.float32), torch.tensor(c)) for i, (b, s, c) in enumerate(said))
        try:
            boxes = [torch.tensor(np.concatenate([b * size, k[:, None]], 1), dtype=torch.float32) for b, k in true]
            want = train.measure(Stand(), torch.zeros(len(true)), boxes, "cpu", KINDS)
        finally:
            train.seen = old
        for c, kind in enumerate(KINDS):
            marks = [b[k == c] for b, k in true]
            self.assertAlmostEqual(ap50(hits(join.one(said, c), marks), sum(map(len, marks))), want[kind]["ap50"], delta=0.012)

    def test_two_answers_for_one_mark_count_once(self):
        b = np.array([[0, 0, 1, 1]], np.float32)
        self.assertEqual([r for _, r in hits([(np.concatenate([b, b]), np.array([0.9, 0.8]))], [b])], [True, False])


class Join(unittest.TestCase):
    def test_agreeing_boxes_become_one(self):
        a, b = np.array([[0.1, 0.1, 0.2, 0.2]], np.float32), np.array([[0.11, 0.1, 0.21, 0.2], [0.6, 0.6, 0.7, 0.7]], np.float32)
        box, p = join.fuse([(a, np.array([0.8]), 1.0), (b, np.array([0.8, 0.8]), 1.0)])
        self.assertEqual(len(box), 2)
        np.testing.assert_allclose(box[0], [0.105, 0.1, 0.205, 0.2], atol=1e-5)
        np.testing.assert_allclose(p, [0.8, 0.4], atol=1e-6)  # one that only one model sees counts half

    def test_joined_is_better_than_each_on_new_pictures(self):
        true, a = world(1)
        _, b = world(2)
        _, c = world(3)
        s = join.System({"x": (["x"], 1.0), "y": (["y"], 1.0), "z": (["z"], 1.0)})
        s.choose(dict(x=a, y=b, z=c), true)
        fresh = dict(x=world(11)[1], y=world(12)[1], z=world(13)[1])
        whole = s.score(fresh, true, rounds=50)["average"]
        for n in "xyz":
            alone = np.mean([ap50(hits(join.one(fresh[n], c), [b[k == c] for b, k in true]), sum(int((k == c).sum()) for _, k in true))
                             for c in range(len(KINDS))])
            self.assertGreater(whole["ap50"], alone + 0.03)
        self.assertTrue(whole["low"] <= whole["ap50"] <= whole["high"])

    def test_a_useless_model_is_dropped(self):
        true, a = world(1, miss=0.05)
        r = np.random.default_rng(0)
        junk = [(r.uniform(0, 0.5, (30, 4)).astype(np.float32) + [0, 0, 0.3, 0.3], r.uniform(0, 1, 30), r.integers(0, 6, 30)) for _ in true]
        s = join.System({"good": (["good"], 1.0), "junk": (["junk"], 1.0)})
        s.choose(dict(good=a, junk=junk), true)
        self.assertTrue(all("good" in p for p in s.pick.values()))
        self.assertGreater(s.score(dict(good=a, junk=junk), true, rounds=20)["average"]["ap50"], 0.85)


def mouth(gone=()):
    """(scores, boxes) of a neat mouth without the teeth in [gone]."""
    s, b = np.zeros(32, np.float32), np.zeros((32, 4), np.float32)
    for jaw, arch in enumerate(gaps.ARCHES):
        for n, t in enumerate(arch):
            x = 0.22 + n * 0.036
            i = gaps.SLOT[t]
            b[i] = [x, 0.35 + jaw * 0.17, x + 0.034, 0.51 + jaw * 0.17]
            s[i] = 0.0 if t in gone else 0.95
    return s, b


class Gaps(unittest.TestCase):
    def test_numbers_match_the_tooth_finder(self):
        from model import TEETH
        self.assertEqual([TEETH[gaps.SLOT[n]] for n in (11, 28, 36, 48)], ["11", "28", "36", "48"])
        swap = mirror(TEETH)
        for a in gaps.ARCHES:  # an arch read backwards is the arch of the mirrored picture
            self.assertEqual([swap[gaps.SLOT[n]] for n in a], [gaps.SLOT[n] for n in reversed(a)])

    def test_a_run_of_empty_places_is_one_site(self):
        s, b = mouth(gone=(36, 37, 14))
        got = {tuple(r[0].round(3)) for r in gaps.sites(s, b)}
        two, one = b[[gaps.SLOT[36], gaps.SLOT[37]]], b[gaps.SLOT[14]]
        self.assertTrue(any(abs(x0 - (two[0][0] - 0.002)) < 0.003 and abs(x1 - (two[1][2] + 0.002)) < 0.003 for x0, _, x1, _ in got))
        self.assertTrue(any(abs(x0 - (one[0] - 0.002)) < 0.003 and abs(x1 - (one[2] + 0.002)) < 0.003 for x0, _, x1, _ in got))

    def test_full_and_empty_mouths_do_not_break_it(self):
        self.assertEqual(gaps.sites(*mouth()), [])
        everything = [t for a in gaps.ARCHES for t in a]
        for gone in (everything, everything[:16], everything[16:]):
            for box, know, _ in gaps.sites(*mouth(gone)):
                self.assertTrue(np.isfinite(box).all() and np.isfinite(know).all() and box[2] > box[0])

    def test_learns_the_way_marks_are_drawn(self):
        r = np.random.default_rng(0)
        inner = [n for a in gaps.ARCHES for n in a[1:-1]]
        rows, marks = [], []
        for _ in range(150):
            gone = r.choice(inner, r.integers(0, 4), replace=False)
            s, b = mouth(gone)
            rows.append((s, b))
            m, used = [], set()
            for jaw, a in enumerate(gaps.ARCHES):
                for n, t in enumerate(a):
                    if t in gone and t not in used:
                        e = n
                        while a[e] in gone:
                            used.add(a[e])
                            e += 1
                        m.append([b[gaps.SLOT[t]][0], 0.46 + jaw * 0.07, b[gaps.SLOT[a[e - 1]]][2], 0.50 + jaw * 0.07])
            marks.append(np.array(m, np.float32).reshape(-1, 4))
        judge = gaps.teach(rows[:100], marks[:100], steps=600)
        got = [gaps.missing(judge, *p) for p in rows[100:]]
        self.assertGreater(ap50(hits(got, marks[100:]), sum(map(len, marks[100:]))), 0.9)

    def test_one_tooth_keeps_one_number(self):
        b = np.array([[0.3, 0.4, 0.34, 0.5], [0.301, 0.4, 0.341, 0.5]], np.float32)
        s, _ = gaps.slots((b, np.array([0.9, 0.5]), np.array([4, 5])))
        self.assertEqual((round(float(s[4]), 2), float(s[5])), (0.9, 0.0))

    def test_counting_by_number(self):
        s, b = mouth(gone=(36,))
        r = gaps.by_number([(s, b)], [{i for n, i in gaps.SLOT.items() if n not in (36, 14)}], 0.5)
        self.assertEqual(r, dict(missing=2, found=1, wrong=0, pictures=1))


class Other(unittest.TestCase):
    def test_missing_neighbours_are_one_site(self):
        from best.other import sites
        row = [[100, 500, 150, 600], [155, 505, 205, 605], [212, 498, 262, 598]]
        alone, above = [400, 500, 450, 600], [150, 300, 200, 400]
        got = sites([alone, *row, above])
        self.assertEqual(len(got), 3)
        self.assertEqual(sorted((round(b[0]), round(b[2])) for b in got), [(100, 262), (150, 200), (400, 450)])
        self.assertEqual(sites([]).shape, (0, 4))

    def test_it_reads_like_mopg(self):
        import subprocess
        from best.common import truth
        with tempfile.TemporaryDirectory() as t:
            t = pathlib.Path(t)
            src = t / "in" / "PanoraDent"
            for d in ("images", "labels", "splits"):
                (src / d).mkdir(parents=True)
            (src / "data.yaml").write_text("x")
            for n, s in enumerate(("train", "valid", "test")):
                Image.new("L", (400, 200)).save(src / "images" / f"OPG_{n}.jpg")
                (src / "labels" / f"OPG_{n}.txt").write_text("2 0.5 0.5 0.1 0.2\n9 0.2 0.5 0.1 0.2\n8 0.9 0.5 0.1 0.1\n")
                (src / "splits" / f"{s}.txt").write_text(f"./images/OPG_{n}.jpg\n")
            subprocess.run([sys.executable, "-m", "best.other", "--from", t / "in", "--to", t / "out"], check=True,
                           cwd=pathlib.Path(__file__).parent, stdout=subprocess.DEVNULL)
            for s in ("train", "val", "test"):
                (_, b, c), = truth(t / "out", s)
                self.assertEqual(sorted(c.tolist()), sorted([KINDS.index("caries"), KINDS.index("fractured")]))
                np.testing.assert_allclose(b[c == KINDS.index("caries")][0], [0.45, 0.4, 0.55, 0.6], atol=1e-3)
                self.assertEqual(len(b), 2)


class BothSets(unittest.TestCase):
    def test_no_lesson_where_a_set_marks_nothing(self):
        from best.detr import OTHER, silence
        from best.other import MORE
        x = torch.zeros(2, 5, len(MORE) + 1, requires_grad=True)
        layer = {"pred_logits": x, "pred_boxes": torch.zeros(2, 5, 4)}
        out = silence({**layer, "aux_outputs": [layer], "enc_outputs": layer}, [{"image_id": torch.tensor([3])}, {"image_id": torch.tensor([OTHER + 3])}])
        sum(torch.nn.functional.softplus(o["pred_logits"]).sum() for o in (out, *out["aux_outputs"], out["enc_outputs"])).backward()
        taught = x.grad.abs().sum(1) > 0
        k = MORE.index
        self.assertEqual([n for n in range(len(MORE)) if not taught[0, n]], list(range(len(KINDS), len(MORE))))
        self.assertEqual([n for n in range(len(MORE)) if not taught[1, n]], [n for n in range(len(KINDS)) if n != k("impacted")])

    def test_a_system_comes_back_from_its_file(self):
        true, one = world(1)
        two = world(2)[1]
        s = join.System({"a": (["a"], 1.0), "b": (["b"], 1.0)})
        s.choose({"a": one, "b": two}, true)
        back = join.again(json.loads(json.dumps(s.dump())))
        x, y = (z.score({"a": one, "b": two}, true, rounds=5, only=["caries"])["caries"]["ap50"] for z in (s, back))
        self.assertAlmostEqual(x, y, places=2)

    def test_many_models_are_joined_one_at_a_time(self):
        true, _ = world(1)
        sets = {n: world(9 + i, miss=0.3)[1] for i, n in enumerate("abcdef")}
        s = join.System({n: ([n], 1.0) for n in sets})
        table = s.choose(sets, true)
        self.assertLessEqual(max(map(len, table.values())), 21)
        self.assertTrue(all("a+b+c+d+e+f" in row for row in table.values()))


class ByPlace(unittest.TestCase):
    strip = np.array([[0.2, 0.60, 0.3, 0.62]], np.float32)

    def test_a_strip_is_judged_by_its_gap(self):
        near, jaw, side = self.strip + [0, 0.04, 0, 0.04], self.strip - [0, 0.2, 0, 0.2], self.strip + [0.08, 0, 0.08, 0]
        one = np.array([0.9])
        got = lambda b, rule: hits([(b.astype(np.float32), one)], [self.strip], rule)[0][1]
        self.assertFalse(got(near, "box"))
        self.assertTrue(got(near, "gap"))
        self.assertFalse(got(jaw, "gap"))
        self.assertFalse(got(side, "gap"))

    def test_strips_of_one_gap_are_joined(self):
        parts = [(self.strip, np.array([0.8]), 1.0), (self.strip + np.float32([0, 0.04, 0, 0.04]), np.array([0.6]), 1.0)]
        self.assertEqual(len(join.fuse(parts)[0]), 2)
        b, s = join.fuse(parts, rule="gap")
        self.assertEqual(len(b), 1)
        self.assertAlmostEqual(float(s[0]), 0.7, places=5)
        twice = np.concatenate([self.strip, self.strip + np.float32([0, 0.04, 0, 0.04])])
        self.assertEqual(len(join.fuse([(twice, np.array([0.8, 0.5]), 1.0)], rule="gap")[0]), 1)

    def test_each_root_of_one_tooth_is_one_hit(self):
        tooth = np.array([[0.2, 0.2, 0.3, 0.4]])
        roots = np.array([[0.21, 0.3, 0.23, 0.39], [0.26, 0.3, 0.28, 0.39], [0.6, 0.3, 0.62, 0.39]], np.float32)
        self.assertEqual([r for _, r in hits([(roots, np.array([0.9, 0.8, 0.7]))], [tooth], "point")], [True, False])


class Review(unittest.TestCase):
    def test_every_disagreement_is_asked_about(self):
        from best.review import cut_at, spots
        t = np.array([[0.1, 0.1, 0.2, 0.2], [0.5, 0.5, 0.6, 0.6]])
        b = np.float32([[0.12, 0.12, 0.18, 0.18], [0.8, 0.8, 0.9, 0.9], [0.3, 0.3, 0.4, 0.4]])
        got = spots([(b, np.array([0.9, 0.8, 0.1]))], [t], "point", 0.5)
        self.assertEqual(sorted(g[2] for g in got), ["both", "marks", "model"])
        self.assertEqual(cut_at([(0.9, True), (0.8, False), (0.7, True), (0.6, False), (0.5, True)], 1), 0.7)

    def test_counting_again(self):
        from best.settle import alike, settle
        spots = {"0": dict(kind="crown", what="model"), "1": dict(kind="crown", what="model"), "2": dict(kind="crown", what="marks"), "3": dict(kind="crown", what="both")}
        key = dict(pictures=10, spots=spots, kinds={"crown": dict(both=8, model=2, marks=2)})
        sheet = lambda *v: dict(answers=dict(zip("0123", v)))
        three = [sheet("yes", "no", "no", "yes"), sheet("yes", "yes", "no", "yes"), sheet("no", "unsure", "yes", "yes")]
        r = settle(key, three)["crown"]
        self.assertEqual(r["before"], (0.8, 0.2))
        self.assertEqual(r["worst"], (0.9, 0.1))   # one of its two is real, one mark is not, one is open
        self.assertEqual(r["best"], (round(10 / 11, 3), 0.0))
        self.assertEqual(alike(three[:2]), 0.75)


class RootTips(unittest.TestCase):
    """The finder of infection at the root tip (best/tips.py)."""

    def picture(self, r):
        return Image.fromarray(np.kron(r.integers(20, 230, (16, 32)), np.ones((16, 16))).astype(np.uint8))

    def test_look_alikes_stay_on_one_side(self):
        r = np.random.default_rng(0)
        ims = [self.picture(r) for _ in range(80)]
        noisy = [Image.fromarray(np.clip(np.asarray(i) + r.normal(0, 3, (256, 512)), 0, 255).astype(np.uint8)) for i in ims[:40]]
        g = tips.families([tips.look(i) for i in ims + noisy])
        self.assertEqual(g[:40], g[80:])
        self.assertEqual(len(set(g)), 80)
        side = tips.split(g)
        self.assertEqual(side[:40], side[80:])
        self.assertEqual(set(side), {"train", "val", "test"})
        self.assertGreater(side.count("train"), 0.7 * len(side))

    def test_ready_made_copies_and_odd_marks_are_left_out(self):
        with tempfile.TemporaryDirectory() as d:
            d = pathlib.Path(d)
            for f in ("Original", "Augmentation", "Annotations"):
                (d / f).mkdir()
            r = np.random.default_rng(1)
            for n, (w, x1) in {"good": (512, 60), "outside": (512, 900), "resized": (1024, 60)}.items():
                self.picture(r).save(d / "Original" / f"{n}.jpg")
                self.picture(r).save(d / "Augmentation" / f"{n}_flip.jpg")
                for e in ("", "_flip"):
                    (d / "Annotations" / f"{n}{e}.xml").write_text(
                        f"<annotation><size><width>{w}</width><height>256</height></size><object><name>4</name><bndbox><xmin>20</xmin>"
                        f"<ymin>30</ymin><xmax>{x1}</xmax><ymax>70</ymax></bndbox></object></annotation>")
            (f, b), = tips.hanoi(d)
            self.assertEqual((f.name, b), ("good.jpg", [[20, 30, 60, 70]]))

    def test_the_frame_goes_and_the_marks_stay_on_their_spot(self):
        with tempfile.TemporaryDirectory() as d:
            d = pathlib.Path(d)
            pd = d / "pd"
            for f in ("hanoi/images", "hanoi/marks", "pd/images", "pd/labels", "pd/splits"):
                (d / f).mkdir(parents=True)
            r = np.random.default_rng(3)
            for i in range(30):
                a = np.array(self.picture(r).resize((1000, 500))) // 2
                a[:20] = a[-25:] = 255
                a[200:240, 300:360] = 255
                Image.fromarray(a).save(d / "hanoi" / "images" / f"{i}.png")
                (d / "hanoi" / "marks" / f"{i}.xml").write_text("<annotation><size><width>1000</width><height>500</height></size><object><name>4</name>"
                    "<bndbox><xmin>300</xmin><ymin>200</ymin><xmax>360</xmax><ymax>240</ymax></bndbox></object></annotation>")
            (pd / "data.yaml").write_text("")
            for n, s in enumerate(("train", "valid", "test")):
                self.picture(r).save(pd / "images" / f"p{n}.png")
                (pd / "splits" / f"{s}.txt").write_text(f"images/p{n}.png")
                (pd / "labels" / f"p{n}.txt").write_text("7 0.5 0.5 0.1 0.1" if n else "")
            tips.make(argparse.Namespace(hanoi=d / "hanoi", panoradent=pd, to=d / "set"))
            for s in ("train", "val", "test"):
                for f, b, _ in truth(d / "set", s)[:3]:
                    with Image.open(f) as im:
                        self.assertEqual(im.size, (950, 455))
                        x0, y0, x1, y1 = np.round(b[0] * [2000, 1000, 2000, 1000] / fit(950, 455, (2000, 1000))[0]
                                                  - np.tile(np.array(fit(950, 455, (2000, 1000))[1:]) / fit(950, 455, (2000, 1000))[0], 2)).astype(int)
                        a = np.asarray(im.convert("L"))
                        self.assertTrue((a[y0 + 1:y1 - 1, x0 + 1:x1 - 1] == 255).all())
                        self.assertLess(a.max(initial=0, where=np.pad(np.zeros((y1 - y0 + 2, x1 - x0 + 2), bool), ((y0 - 1, 455 - y1 - 1), (x0 - 1, 950 - x1 - 1)), constant_values=True)), 255)

    def test_cut_off_comes_from_val_alone(self):
        """Changing the test pictures' marks must not move the cut-off."""
        with tempfile.TemporaryDirectory() as d:
            d = pathlib.Path(d)
            (d / "annotations").mkdir()
            r, cuts = np.random.default_rng(2), []
            for s in ("val", "test", "far_val", "far"):
                (d / "images" / s).mkdir(parents=True)
                for i in range(6):
                    Image.new("L", (200, 100)).save(d / "images" / s / f"{i}.png")
                for tag in ("", "_mirror"):
                    b = np.array([[0.2, 0.2, 0.3, 0.4], [0.6, 0.6, 0.7, 0.8]], np.float32)
                    save(d / f"wide{tag}_{s}.npz", [(b, r.uniform(0.1, 0.9, 2), np.zeros(2, int)) for _ in range(6)])
            for x in (40, 120):
                for s in ("val", "test", "far_val", "far"):
                    at = x if s in ("test", "far") else 40
                    (d / "annotations" / f"instances_{s}.json").write_text(json.dumps(dict(
                        images=[dict(id=i, file_name=f"{i}.png") for i in range(6)],
                        annotations=[dict(image_id=i, category_id=0, bbox=[at, at / 2, 20, 20]) for i in range(6)])))
                tips.score(argparse.Namespace(data=d, sets=d, names=["wide"], to=d))
                cuts.append({k: v["cut"] for k, v in json.loads((d / "tips.json").read_text())["cut"].items()})
            self.assertEqual(*cuts)


class SecondHeads(unittest.TestCase):
    """Joining the answers given in the other hospitals' way (best/both.py)."""

    def test_empty_sites_side_by_side_become_one_strip(self):
        b = np.array([[0.30, 0.6, 0.35, 0.72], [0.35, 0.6, 0.40, 0.72], [0.70, 0.6, 0.75, 0.72], [0.30, 0.2, 0.35, 0.32]], np.float32)
        (got, s), = both.strips([(b, np.array([0.8, 0.6, 0.9, 0.05], np.float32))])
        rows = {round(float(x[0]), 2): (round(float(x[2]), 2), round(float(q), 2)) for x, q in zip(got[:2], s)}
        self.assertEqual(rows, {0.3: (0.4, 0.7), 0.7: (0.75, 0.9)})
        self.assertEqual(len(got), 3)  # the unlikely one stays as it is

    def test_agreeing_makes_surer_and_a_new_spot_is_added(self):
        main = [(np.array([[0.2, 0.2, 0.3, 0.3], [0.6, 0.6, 0.7, 0.7]], np.float32), np.array([0.5, 0.4], np.float32))]
        own = [(np.array([[0.19, 0.19, 0.32, 0.32], [0.8, 0.2, 0.9, 0.3]], np.float32), np.array([0.8, 0.6], np.float32))]
        (b, s), = both.merged(main, own, 0.5, "point")
        np.testing.assert_allclose(s, [1 - 0.5 * 0.6, 0.4, 0.3], atol=1e-6)
        np.testing.assert_allclose(b[2], own[0][0][1])
        self.assertIs(both.merged(main, own, 0, "point"), main)
        np.testing.assert_allclose(main[0][1], [0.5, 0.4])  # what came in is not changed

    def test_nothing_in_one_of_them(self):
        no = (np.zeros((0, 4), np.float32), np.zeros(0, np.float32))
        yes = (np.array([[0.2, 0.2, 0.3, 0.3]], np.float32), np.array([0.5], np.float32))
        for rule in ("point", "gap"):
            self.assertEqual(len(both.merged([no], [yes], 1, rule)[0][1]), 1)
            self.assertEqual(len(both.merged([yes], [no], 1, rule)[0][1]), 1)
        self.assertEqual(len(both.strips([no])[0][1]), 0)


class Release(unittest.TestCase):
    """The packed models as the app's server uses them (best/reader.py, best/release.py)."""
    KIND = {"nets": ["n"], "class": 3, "rule": "point", "scale": {}, "cut": 0.4, "points": [[0.4, 0.5], [0.7, 0.8]], "pass": False}

    def reader(self, found, unproven=True, **kind):
        """A Reader over one planted net. found: [(box in the 2:1 frame, score, class)]."""
        row = (np.array([f[0] for f in found], np.float32).reshape(-1, 4), np.array([f[1] for f in found], np.float32), np.array([f[2] for f in found], int))
        net = lambda pil: {"": row, "_mirror": row}
        return reader.Reader({"model": "m", "kinds": {"caries": {**self.KIND, **kind}}}, {"n": net}, unproven)

    def test_a_box_comes_back_on_its_spot_in_a_tall_and_a_wide_picture(self):
        for w, h in ((1000, 800), (3000, 900)):
            k, left, top = fit(w, h, (2000, 1000))
            b = [(0.2 * w * k + left) / 2000, (0.3 * h * k + top) / 1000, (0.4 * w * k + left) / 2000, (0.5 * h * k + top) / 1000]
            got = self.reader([(b, 0.75, 3)]).read(Image.new("L", (w, h)))
            self.assertEqual(len(got), 1)
            np.testing.assert_allclose(got[0]["box"], [0.2, 0.3, 0.4, 0.5], atol=1e-3)
            self.assertEqual((got[0]["kind"], got[0]["confidence"]), ("caries", 0.8))

    def test_below_the_cut_and_in_the_black_bars_nothing_is_said(self):
        r = self.reader([([0.4, 0.4, 0.5, 0.5], 0.39, 3), ([0.01, 0.4, 0.05, 0.5], 0.9, 3), ([0.4, 0.6, 0.5, 0.7], 0.9, 2)])
        self.assertEqual(r.read(Image.new("L", (1000, 1000))), [])

    def test_one_box_for_one_tooth_and_no_hopeless_guess(self):
        a, inside, beside = [0.4, 0.4, 0.5, 0.6], [0.42, 0.45, 0.49, 0.58], [0.51, 0.4, 0.6, 0.6]
        r = self.reader([(inside, 0.5, 3), (a, 0.9, 3), (beside, 0.5, 3)])
        self.assertEqual([f["confidence"] for f in r.read(Image.new("L", (2000, 1000)))], [0.8, 0.5])
        self.assertEqual(self.reader([(a, 0.9, 3)], points=[[0.4, 0.02]]).read(Image.new("L", (2000, 1000))), [])

    def test_unproven_is_said_and_without_leave_nothing_is_sent(self):
        spot = [([0.4, 0.4, 0.5, 0.5], 0.9, 3)]
        self.assertTrue(self.reader(spot).status()["unproven"])
        self.assertEqual(self.reader(spot, unproven=False).kinds, {})
        self.assertNotIn("unproven", self.reader(spot, unproven=False, **{"pass": True}).status())

    def test_other_weights_are_refused(self):
        with tempfile.TemporaryDirectory() as d:
            d = pathlib.Path(d)
            (d / "n.pth").write_bytes(b"other")
            for file in ("n.pth", "../n.pth"):
                (d / reader.NAME).write_text(json.dumps(dict(model="m", kinds={"caries": self.KIND}, nets={"n": dict(file=file, size=[64, 32], classes=6, sha256="0")})))
                with self.assertRaises(ValueError):
                    reader.open_reader(d, unproven=True)

    def test_a_pass_needs_two_places(self):
        rows = [(np.array([[0.4, 0.4, 0.5, 0.5]], np.float32), np.array([0.9], np.float32), np.array([3])) for _ in range(120)]
        marks, kind = [r[0] for r in rows], {k: self.KIND[k] for k in ("nets", "class", "rule", "scale")}
        good = [({"n": rows}, marks)] * 2
        self.assertFalse(release.verdict("caries", kind, {"home": good})["pass"])
        self.assertTrue(release.verdict("caries", kind, {"home": good, "other": good})["pass"])
        bad = [({"n": rows}, [m + 0.3 for m in marks])] * 2
        self.assertFalse(release.verdict("caries", kind, {"home": good, "other": bad})["pass"])


if __name__ == "__main__":
    unittest.main()
