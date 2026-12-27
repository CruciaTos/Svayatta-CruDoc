"""python -m unittest test_train    (CPU, no network, no real X-rays)"""
import json, os, pathlib, tempfile, unittest
from unittest import mock

import numpy as np
import torch
from PIL import Image

import heat, train
from model import Finder, KINDS, TEETH, W, H, STRIDE, mirror
from prepare_teeth import problem


def folder(names, box=(10, 10, 20, 20)):
    """A tiny training folder: one box in each picture, moved along by its place."""
    d = tempfile.TemporaryDirectory()
    write(d.name, names, box)
    return d


def write(at, names, box=(10, 10, 20, 20)):
    p = pathlib.Path(at)
    (p / "images" / "train").mkdir(parents=True, exist_ok=True)
    (p / "annotations").mkdir(exist_ok=True)
    for n in names:
        if not (p / "images" / "train" / n).exists():
            Image.fromarray(np.full((64, 128), 20 * int(n[0]), np.uint8)).save(p / "images" / "train" / n)
    (p / "annotations" / "instances_train.json").write_text(json.dumps(dict(
        images=[dict(id=i, file_name=n, width=128, height=64) for i, n in enumerate(names)],
        annotations=[dict(id=i, image_id=i, category_id=0, bbox=[box[0] + int(n[0]), *box[1:]]) for i, n in enumerate(names)])))


def mouth():
    """All 32 teeth as boxes, placed as in a real OPG: patient's right on the left."""
    b = []
    for y, row in ((250, [*range(18, 10, -1), *range(21, 29)]), (380, [*range(48, 40, -1), *range(31, 39)])):
        for n, t in enumerate(row):
            x = 340 + n * 40
            b.append([x - 15, y - 40, x + 15, y + 40, TEETH.index(str(t))])
    return torch.tensor(b, dtype=torch.float32)


class Flip(unittest.TestCase):
    def test_numbers_change_sides_and_back(self):
        swap = mirror(TEETH)
        self.assertEqual([TEETH[swap[TEETH.index(t)]] for t in ("11", "18", "24", "36", "41")], ["21", "28", "14", "46", "31"])
        self.assertEqual([swap[s] for s in swap], list(range(32)))
        self.assertEqual(mirror(KINDS), list(range(len(KINDS))))

    def test_a_flipped_mouth_is_still_numbered_right(self):
        """After any flip, 18 must still be the leftmost upper tooth."""
        torch.manual_seed(1)
        x, turned = torch.zeros(16, 1, H, W), 0
        _, out = train.augment(x, [mouth()] * 16, mirror(TEETH))
        for b in out:
            at = {TEETH[int(c)]: (x0 + x1) / 2 for x0, _, x1, _, c in b.tolist()}
            for row in ([*range(18, 10, -1), *range(21, 29)], [*range(48, 40, -1), *range(31, 39)]):
                xs = [float(at[str(t)]) for t in row if str(t) in at]
                self.assertEqual(xs, sorted(xs))
        # And flips did happen: without the swap the order breaks.
        torch.manual_seed(1)
        _, plain = train.augment(x, [mouth()] * 16, list(range(32)))
        for b in plain:
            at = {TEETH[int(c)]: x0 for x0, _, _, _, c in b.tolist()}
            turned += at["11"] > at["21"]
        self.assertTrue(4 <= turned <= 12)

    def test_the_picture_moves_with_its_boxes(self):
        torch.manual_seed(3)
        x = torch.full((12, 1, H, W), -1.0)
        x[:, :, 210:290, 340:380] = 5
        box = torch.tensor([[340, 210, 380, 290, 0.0]])
        y, out = train.augment(x, [box] * 12, list(range(32)))
        for p, b in zip(y, out):
            ys, xs = torch.where(p[0] > p[0].min() + 0.6 * (p[0].max() - p[0].min()))
            x0, y0, x1, y1 = b[0, :4].tolist()
            self.assertLess(abs(xs.float().mean() - (x0 + x1) / 2), 2)
            self.assertLess(abs(ys.float().mean() - (y0 + y1) / 2), 2)

    def test_the_mirror_reading_agrees_with_the_plain_one(self):
        """A stand-in finder that numbers by place gives one full mouth, not two halves."""
        class ByPlace(torch.nn.Module):
            def forward(self, x):
                h, w = H // STRIDE, W // STRIDE
                n, heat_ = len(x), torch.zeros(len(x), 32, h, w)
                for i in range(n):
                    for x0, y0, x1, y1, c in mouth().tolist():
                        px, py = int((x0 + x1) / 2), int((y0 + y1) / 2)
                        heat_[i, int(c), py // STRIDE, px // STRIDE] = 0.9
                return heat_, torch.full((n, 64, h, w), 2.0), torch.zeros(n, 2, h, w)
        _, _, score, cls = next(train.seen(ByPlace(), torch.zeros(1, 1, H, W, dtype=torch.uint8), "cpu", TEETH))
        self.assertEqual({TEETH[c] for s, c in zip(score.tolist(), cls.tolist()) if s > 0.4}, set(TEETH))


class Cache(unittest.TestCase):
    def test_new_pictures_never_get_the_old_copy(self):
        with folder(["1.png", "2.png"]) as d, tempfile.TemporaryDirectory() as here, mock.patch.object(train, "HERE", here):
            first, _ = train.load(d, "train")
            again, _ = train.load(d, "train")
            self.assertTrue(torch.equal(first, again))
            self.assertEqual(len(os.listdir(os.path.join(here, "cache"))), 1)
            write(d, ["3.png", "1.png", "2.png"])
            px, boxes = train.load(d, "train")
            self.assertEqual([int(p.float().max()) for p in px], [60, 20, 40])
            self.assertEqual([round(float(b[0, 0])) for b in boxes], [130, 110, 120])

    def test_a_changed_picture_is_read_again(self):
        with folder(["1.png"]) as d, tempfile.TemporaryDirectory() as here, mock.patch.object(train, "HERE", here):
            train.load(d, "train")
            at = os.path.join(d, "images", "train", "1.png")
            Image.fromarray(np.full((64, 128), 200, np.uint8)).save(at)
            os.utime(at, (1, 1))
            self.assertEqual(int(train.load(d, "train")[0].max()), 200)


class Rest(unittest.TestCase):
    def test_no_temperature_means_no_work_and_says_what_to_do(self):
        with mock.patch.object(heat.ctypes, "CDLL", side_effect=OSError("no such file")):
            with self.assertRaisesRegex(RuntimeError, "--no-cooling"):
                heat.Cooler()

    def test_each_system_asks_for_its_own_library(self):
        for system, name in (("win32", "nvml.dll"), ("linux", "libnvidia-ml.so.1")):
            with mock.patch.object(heat.sys, "platform", system), \
                    mock.patch.object(heat.ctypes, "CDLL", side_effect=OSError) as lib:
                with self.assertRaises(RuntimeError):
                    heat.Cooler()
                lib.assert_called_once_with(name)

    def test_begin_keeps_the_body_and_starts_new_ends(self):
        with tempfile.TemporaryDirectory() as d:
            old, new = Finder(), Finder(32)
            torch.save(dict(net=old.state_dict()), os.path.join(d, "opg.pt"))
            fresh = new.heat[-1].weight.clone()
            train.begin(new, os.path.join(d, "opg.pt"))
            self.assertTrue(torch.equal(new.stem[0].weight, old.stem[0].weight))
            self.assertTrue(torch.equal(new.heat[-1].weight, fresh))

    def test_wrong_numbers_are_noticed(self):
        def row(*teeth):
            words = {1: "central incisor", 2: "lateral incisor", 3: "canine", 6: "molar"}
            return [(t, words.get((t or 6) % 10, "premolar"), (i * 10, 0, i * 10 + 8, 9)) for i, t in enumerate(teeth)]
        self.assertIsNone(problem(row(13, 12, 11, 21, 22, 23)))
        self.assertIsNone(problem(row(13, 11, 23)))  # gaps are fine
        self.assertIsNone(problem([]))               # so is no teeth at all
        self.assertIn("twice", problem(row(13, 12, 12)))
        self.assertIn("order", problem(row(12, 13, 11)))
        self.assertIn("no number", problem(row(13, None)))
        self.assertIn("called", problem([(11, "molar", (0, 0, 1, 1))]))


if __name__ == "__main__":
    unittest.main()
