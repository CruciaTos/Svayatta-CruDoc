"""python -m unittest test_server   (run in xray_ai; CPU, no network)"""
import base64, contextlib, gzip, http.client, io, json, os, shutil, socket, struct, sys, tempfile, threading, time, types, unittest, zlib
from unittest import mock

import numpy as np
import torch
from PIL import Image

import calibrate, dentalseg, parts, server
from model import Finder, KINDS

torch.set_num_threads(min(4, os.cpu_count() or 1))


class Planted:
    """A net that answers with the heat map planted in it."""

    def __init__(self, *found):  # (kind, score, box in parts of the 1280x640 input)
        self.found = found

    def __call__(self, x):
        heat = torch.zeros(1, len(KINDS), 160, 320)
        size, shift = torch.zeros(1, 2 * len(KINDS), 160, 320), torch.zeros(1, 2, 160, 320)
        for kind, score, (x0, y0, x1, y1) in self.found:
            c = KINDS.index(kind)
            cx, cy = (x0 + x1) / 2 * 320, (y0 + y1) / 2 * 160
            ix, iy = int(cx), int(cy)
            heat[0, c, iy, ix] = score
            size[0, 2 * c, iy, ix], size[0, 2 * c + 1, iy, ix] = np.log((x1 - x0) * 320), np.log((y1 - y0) * 160)
            shift[0, 0, iy, ix], shift[0, 1, iy, ix] = cx - ix, cy - iy
        return torch.cat([heat, heat.flip(3)]), size.repeat(2, 1, 1, 1), shift.repeat(2, 1, 1, 1)


def on_input(box, width, height):
    """A box in parts of a picture -> parts of the letterboxed input."""
    k = min(1280 / width, 640 / height)
    nw, nh = round(width * k), round(height * k)
    left, top = (1280 - nw) // 2, (640 - nh) // 2
    x0, y0, x1, y1 = box
    return ((left + x0 * nw) / 1280, (top + y0 * nh) / 640, (left + x1 * nw) / 1280, (top + y1 * nh) / 640)


def release(**kinds):
    return {"model": "opg-1 (epoch 5)", "kinds": kinds}


PASSES = {"cut": 0.3, "points": [[0.3, 0.4], [0.6, 0.8]], "pass": True}


def png(width=1000, height=800, mode="L", fill=80, kind="PNG"):
    out = io.BytesIO()
    Image.new(mode, (width, height), fill).save(out, kind)
    return out.getvalue()


def b64(data):
    return base64.b64encode(data).decode()


class Running:
    def __init__(self, app, quiet=True):
        self.server = server.Server(("127.0.0.1", 0), app, quiet=quiet)
        self.port = self.server.server_address[1]
        threading.Thread(target=self.server.serve_forever, kwargs={"poll_interval": 0.02}, daemon=True).start()

    def call(self, method, path, body=None, headers=None, token="alice"):
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=20)
        h = {"Authorization": f"Bearer {token}"} if token else {}
        h.update(headers or {})
        if isinstance(body, dict):
            body = json.dumps(body)
        c.request(method, path, body, h)
        r = c.getresponse()
        data = r.read()
        c.close()
        return r.status, (json.loads(data) if r.headers["Content-Type"] == "application/json" else data)

    def close(self):
        self.server.shutdown()
        self.server.server_close()


def verify(token):
    if token not in ("alice", "bob"):
        raise ValueError
    return token


class Base(unittest.TestCase):
    def serve(self, **kw):
        kw.setdefault("verify", verify)
        s = Running(server.App(**kw))
        self.addCleanup(s.close)
        return s


class CephTest(Base):
    AT = {"S": (0.25, 0.375), "Pog'": (0.7, 0.8), "U1T": (0.6, 0.6)}

    def start(self, tops=1.0):
        size, order = 128, server.ceph_points.POINTS

        class Planted(torch.nn.Module):
            size = (512, 512)
            def __init__(me):
                super().__init__()
                me.at = torch.nn.Parameter(torch.zeros(1))
            def forward(me, x):
                me.seen = x
                y, x = torch.meshgrid(torch.arange(128.0), torch.arange(128.0), indexing="ij")
                heat = torch.zeros(1, len(order), size, size)
                for name, (px, py) in self.AT.items():
                    heat[0, order.index(name)] = tops * torch.exp(-((x - px * size) ** 2 + (y - py * size) ** 2) / 8)
                return heat

        self.net = Planted()
        return self.serve(ceph=server.ceph_points.Ceph(self.net))

    def ask(self, s, landmarks=("S", "Pog'", "Ba"), image=None):
        return s.call("POST", "/v1/ceph", {"image": image or b64(png()), "landmarks": landmarks})

    def test_contract(self):
        s = self.start()
        self.assertEqual(s.call("GET", "/v1/status")[1]["ceph"],
                         {"model": "CephViT", "modalities": ["CEPH"], "unproven": True})
        status, body = self.ask(s)
        self.assertEqual((status, body["model"]), (200, "CephViT"))
        got = {p["id"]: p for p in body["landmarks"]}
        self.assertEqual(set(got), {"S", "Pog'"})  # only what was asked for, and only what it knows
        for name, p in got.items():
            np.testing.assert_allclose((p["x"], p["y"]), self.AT[name], atol=1e-3)
            self.assertLess(p["confidence"], 0.6)  # the app shows it as one to check
        self.assertEqual(tuple(self.net.seen.shape), (1, 3, 512, 512))

    def test_a_guess_is_left_out(self):
        self.assertEqual(self.ask(self.start(tops=0.05))[1]["landmarks"], [])

    def test_refuses(self):
        s = self.start()
        for bad in (None, "S", [1], {"S": 1}):
            self.assertEqual(self.ask(s, landmarks=bad)[0], 400)
        self.assertEqual(self.ask(s, image="!!")[0], 400)

    def test_off_unless_testing(self):
        with tempfile.TemporaryDirectory() as d, contextlib.redirect_stdout(io.StringIO()):
            self.assertIsNone(server.open_ceph(d, True))
            open(os.path.join(d, "ceph.pt"), "wb").close()
            self.assertIsNone(server.open_ceph(d, False))
            self.assertIsNone(server.open_ceph(d, True))  # not a model


class FindingsTest(Base):
    def start(self, net=None, **rules):
        net = net or Planted(("crown", 0.9, on_input((0.25, 0.5, 0.35, 0.7), 1000, 800)))
        return self.serve(findings=server.Findings(net, release(**(rules or {"crown": PASSES}))))

    def ask(self, s, image=None, modality="Panoramic (OPG)", **kw):
        return s.call("POST", "/v1/findings", {"image": image or b64(png()), "modality": modality}, **kw)

    def test_contract(self):
        s = self.start()
        self.assertEqual(s.call("GET", "/v1/status", token=None), (200, {
            "findings": {"model": "opg-1 (epoch 5)", "modalities": ["OPG"], "kinds": ["crown"]},
            "ceph": None, "parts": None, "teeth": None, "films": None, "scan-report": None, "talk": None}))
        status, body = self.ask(s)
        self.assertEqual(status, 200)
        self.assertEqual(body["model"], "opg-1 (epoch 5)")
        (f,) = body["findings"]
        self.assertEqual((f["kind"], f["tooth"], f["label"]), ("crown", "", ""))
        self.assertEqual(f["confidence"], 0.8)  # the measured rate, not the 0.9 score
        np.testing.assert_allclose(f["box"], [0.25, 0.5, 0.35, 0.7], atol=2e-3)
        self.assertEqual(self.ask(s, modality="OPG")[0], 200)

    def test_names_no_wider_than_the_model(self):
        net = Planted(("impacted", 0.9, (0.1, 0.4, 0.2, 0.5)), ("fractured", 0.8, (0.5, 0.4, 0.6, 0.5)))
        found = server.Findings(net, release(impacted=PASSES, fractured=PASSES))
        self.assertEqual([(f["kind"], f["label"]) for f in found.read(Image.new("L", (1280, 640)))],
                         [("other", "Wisdom tooth"), ("fractured", "Broken-down tooth")])
        self.assertEqual(found.status()["kinds"], ["fractured", "wisdomTooth"])

    def test_one_picture_at_a_time_for_each_user(self):
        gate, looking = threading.Event(), threading.Event()

        def slow(x):
            looking.set()
            gate.wait(10)
            return Planted()(x)

        s = self.start(slow)
        first = threading.Thread(target=self.ask, args=(s,))
        first.start()
        self.assertTrue(looking.wait(10))
        self.assertEqual(self.ask(s), (429, {"error": "busy"}))
        gate.set()
        first.join(20)
        self.assertEqual(self.ask(s)[0], 200)  # free again

    def test_headers_have_one_limit_in_all(self):
        with mock.patch.object(server, "HEADER_SECONDS", 0.2):
            s = self.start()
            with socket.create_connection(("127.0.0.1", s.port), timeout=5) as c:
                c.sendall(b"GET /v1/status HTTP/1.0\r\n")  # and never the rest
                self.assertEqual(c.recv(100), b"")  # hung up on
                for _ in range(100):  # and its place is free, though the caller stays on
                    if s.server.slots._value == 16:
                        break
                    time.sleep(0.02)
                self.assertEqual(s.server.slots._value, 16)
            self.assertEqual(self.ask(s)[0], 200)

    def test_a_crowd_of_tiny_lists_is_not_parsed(self):
        with mock.patch.object(server.json, "loads", side_effect=AssertionError):
            handler = server.Handler.__new__(server.Handler)
            handler.server = types.SimpleNamespace(app=None)
            handler._read = lambda *a: bytearray(b'{"modality":"OPG","image":[' + b"[]," * 100 + b"[]]}")
            with self.assertRaises(server.Refuse) as refused:
                handler._look()
        self.assertEqual(refused.exception.status, 400)

    def test_letterbox_undo_both_ways(self):
        for width, height in ((2000, 500), (500, 1000), (1280, 640), (1451, 784)):
            box = (0.6, 0.2, 0.7, 0.45)
            seen = server.look(Planted(("caries", 0.5, on_input(box, width, height))), Image.new("L", (width, height)))
            np.testing.assert_allclose(seen[0][2], box, atol=3e-3, err_msg=f"{width}x{height}")

    def test_one_box_of_a_kind_on_one_place(self):
        net = Planted(("crown", 0.9, (0.40, 0.40, 0.50, 0.50)), ("crown", 0.6, (0.41, 0.40, 0.51, 0.50)),
                      ("rootCanal", 0.5, (0.40, 0.40, 0.50, 0.50)), ("crown", 0.4, (0.60, 0.40, 0.70, 0.50)))
        seen = server.look(net, Image.new("L", (1280, 640)))
        self.assertEqual([(KINDS[c], round(s, 1)) for c, s, _ in seen],
                         [("crown", 0.9), ("rootCanal", 0.5), ("crown", 0.4)])

    def test_a_box_only_in_the_border_is_dropped(self):
        net = Planted(("crown", 0.9, (0.0, 0.4, 0.05, 0.6)))  # left of a tall picture
        self.assertEqual(server.look(net, Image.new("L", (500, 1000))), [])

    def test_what_may_be_sent(self):
        box = on_input((0.1, 0.1, 0.2, 0.2), 1000, 800)
        other = on_input((0.5, 0.5, 0.6, 0.6), 1000, 800)
        net = Planted(("crown", 0.2, box), ("caries", 0.9, other))
        rules = {"crown": PASSES, "caries": dict(PASSES, **{"pass": False}),
                 "missing": dict(PASSES, cut=None)}
        strict = server.Findings(net, release(**rules))
        self.assertEqual(strict.read(Image.new("L", (1000, 800))), [])  # crown under its cut
        self.assertNotIn("unproven", strict.status())
        loose = server.Findings(net, release(**rules), unproven=True)
        self.assertEqual([f["kind"] for f in loose.read(Image.new("L", (1000, 800)))], ["caries"])
        self.assertTrue(loose.status()["unproven"])
        self.assertEqual(loose.status()["kinds"], ["crown", "caries"])

    def test_refusals(self):
        s = self.start()
        for modality in ("Periapical (IOPA)", "Dental X-Ray", "Cone-beam CT", "Bitewing"):
            self.assertEqual(self.ask(s, modality=modality), (422, {"error": "modality"}))
        for body in ("{", "[1]", "[" * 100000, json.dumps({"image": b64(png())}),
                     json.dumps({"image": 5, "modality": "OPG"})):
            self.assertEqual(s.call("POST", "/v1/findings", body), (400, {"error": "request"}))
        for image in ("not base64!", b64(b"hello"), b64(png(kind="JPEG")), b64(png()[:60]), b64(png(8, 8))):
            self.assertEqual(self.ask(s, image), (400, {"error": "image"}))
        head = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 60000, 60000, 8, 0, 0, 0, 0))
        bomb = head + chunk(b"IDAT", zlib.compress(bytes(100))) + chunk(b"IEND", b"")
        self.assertEqual(self.ask(s, b64(bomb))[0], 413)
        self.assertEqual(self.ask(s, b64(png(7000, 6000)))[0], 413)
        with mock.patch.object(server, "MAX_BODY", 1000):
            self.assertEqual(self.ask(s, b64(os.urandom(3000)))[0], 413)
        with mock.patch.object(server, "MAX_PICTURE", 100):
            self.assertEqual(self.ask(s)[0], 413)
        self.assertEqual(s.call("POST", "/v1/findings"), (411, {"error": "length"}))
        self.assertEqual(s.call("POST", "/v1/ceph", {"image": "", "landmarks": []}), (501, {"error": "not ready"}))
        self.assertEqual(s.call("GET", "/v1/findings")[0], 405)
        self.assertEqual(s.call("GET", "/../secret")[0], 404)
        self.assertEqual(s.call("PUT", "/v1/status")[0], 501)
        self.assertEqual(self.serve().call("POST", "/v1/findings", {"image": "", "modality": "OPG"}),
                         (501, {"error": "not ready"}))

    def test_a_crash_tells_nothing(self):
        def broken(x):
            raise RuntimeError("secret detail")
        self.assertEqual(self.ask(self.start(broken)), (500, {"error": "server"}))

    def test_sixteen_bit_grey_is_not_clipped(self):
        out = io.BytesIO()
        Image.fromarray(np.full((64, 64), 40000, np.uint16)).save(out, "PNG")
        self.assertEqual(server.open_png(b64(out.getvalue())).getpixel((5, 5)), 40000 >> 8)

    def test_rate_limit_is_per_user(self):
        s = self.start()
        with mock.patch.dict(server.RATES, {"findings": 2}):
            self.assertEqual([self.ask(s)[0] for _ in range(3)], [200, 200, 429])
            self.assertEqual(self.ask(s, token="bob")[0], 200)

    def test_log_has_only_time_path_status_ms(self):
        app = server.App(verify, server.Findings(Planted(), release(crown=PASSES)))
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            s = Running(app, quiet=False)
            self.ask(s)
            s.call("GET", "/v1/patient/Some%20Name?token=alice", token="secret-token")
            s.call("BREW", "/Some-Name")
            time.sleep(0.2)
            s.close()
        lines = out.getvalue().splitlines()
        self.assertEqual(len(lines), 3)
        for line in lines:
            self.assertRegex(line, r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d (/v1/findings|\?) \d{3} \d+ms$")


def chunk(name, data):
    return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))


class SignInTest(Base):
    def test_token_rules(self):
        s = self.serve()
        ceph = lambda **kw: s.call("POST", "/v1/ceph", "{}", **kw)[0]
        self.assertEqual(ceph(token=None), 401)
        self.assertEqual(ceph(token="mallory"), 401)
        self.assertEqual(ceph(token=None, headers={"Authorization": "Basic alice"}), 401)
        self.assertEqual(ceph(token="alice"), 501)
        self.assertEqual(s.call("GET", "/v1/status", token=None)[0], 200)

    def test_local_mode(self):
        s = self.serve(verify=None)
        ceph = lambda **h: s.call("POST", "/v1/ceph", "{}", headers=h, token=None)[0]
        self.assertEqual(ceph(), 501)
        self.assertEqual(ceph(Host=f"localhost:{s.port}"), 501)
        self.assertEqual(ceph(Host="evil.example"), 403)
        self.assertEqual(ceph(Origin="http://127.0.0.1"), 403)
        self.assertEqual(s.call("GET", "/v1/status", headers={"Origin": "null"})[0], 403)

    def test_firebase_claims(self):
        claims = {"iss": "https://securetoken.google.com/proj", "aud": "proj", "sub": "u1"}
        asked = []
        id_token = types.SimpleNamespace(
            verify_firebase_token=lambda t, request, audience: asked.append(audience) or dict(claims))
        transport = types.SimpleNamespace(Request=lambda: None)
        fakes = {"google": types.SimpleNamespace(), "google.auth": types.SimpleNamespace(),
                 "google.auth.transport": types.SimpleNamespace(requests=transport),
                 "google.auth.transport.requests": transport,
                 "google.oauth2": types.SimpleNamespace(id_token=id_token), "google.oauth2.id_token": id_token}
        with mock.patch.dict(sys.modules, fakes):
            check = server.firebase_verifier("proj")
        self.assertEqual(check("t"), "u1")
        self.assertEqual(asked, ["proj"])
        for key, bad in (("iss", "https://securetoken.google.com/other"), ("aud", "other"), ("sub", "")):
            claims[key], good = bad, claims[key]
            with self.assertRaises(ValueError):
                check("t")
            claims[key] = good

    def test_refuses_to_start_without_sign_in(self):
        with mock.patch.object(sys, "argv", ["server.py"]):
            with mock.patch.dict(os.environ, {"XRAY_AI_FIREBASE_PROJECT": ""}):
                with self.assertRaisesRegex(SystemExit, "XRAY_AI_FIREBASE_PROJECT"):
                    server.main()
            with mock.patch.dict(os.environ, {"XRAY_AI_FIREBASE_PROJECT": "proj"}), \
                    mock.patch.object(server, "firebase_verifier", side_effect=ImportError):
                with self.assertRaisesRegex(SystemExit, "google-auth"):
                    server.main()


class JobsTest(Base):
    GEO = {"dims": [24, 20, 16], "spacing": [0.5, 0.5, 0.5], "origin": [1, 2, 3],
           "direction": [1, 0, 0, 0, 1, 0, 0, 0, 1]}

    def setUp(self):
        self.gate, self.seen = threading.Event(), []
        self.gate.set()

        def runner(voxels, geo, check):
            self.gate.wait(10)
            check()
            self.seen.append(voxels.shape)
            if voxels[0, 0, 0] == -5:
                raise RuntimeError("model fell over")
            labels = np.zeros(voxels.shape, np.uint8)
            labels[4:12, 4:12, 4:12] = 2
            return labels, np.full(voxels.shape, 80, np.uint8)

        self.runner = mock.Mock(side_effect=runner)
        self.runner.status.return_value = {"model": "DentalSegmentator", "unproven": True}
        self.runner.refuse.return_value = ""
        self.jobs = server.Jobs(self.runner)
        self.addCleanup(self.jobs.close)
        self.s = self.serve(jobs=self.jobs)

    def post(self, voxels=None, geo=None, token="alice", raw=None):
        if raw is None:
            raw = gzip.compress((np.zeros(24 * 20 * 16, "<i2") if voxels is None else voxels).tobytes(), 1)
        return self.s.call("POST", "/v1/parts", raw, {"X-Geometry": json.dumps(geo or self.GEO)}, token)

    def wait(self, job, token="alice"):
        for _ in range(200):
            body = self.s.call("GET", f"/v1/parts/{job}", token=token)[1]
            if body["state"] in ("done", "failed"):
                return body
            time.sleep(0.05)
        self.fail("job did not finish")

    def test_job_belongs_to_its_maker_and_is_removed(self):
        self.assertEqual(self.s.call("GET", "/v1/status")[1]["parts"],
                         {"model": "DentalSegmentator", "unproven": True})
        status, body = self.post()
        self.assertEqual(status, 202)
        job = body["job"]
        done = self.wait(job)
        self.assertEqual(done, {"state": "done", "parts": [
            {"id": "lower_jaw", "name": "Lower jaw", "group": "jaw", "file": "part_lower_jaw.stl"}],
            "missing": ["Upper jaw and skull", "Upper teeth", "Lower teeth", "Nerve canals", "Pulp spaces"]})
        self.assertEqual(self.seen, [(16, 20, 24)])  # z, y, x
        status, stl = self.s.call("GET", f"/v1/parts/{job}/part_lower_jaw.stl")
        self.assertEqual((status, len(stl)), (200, 84 + 50 * struct.unpack_from("<I", stl, 80)[0]))
        for method, path in (("GET", job), ("GET", f"{job}/part_lower_jaw.stl"), ("DELETE", job)):
            self.assertEqual(self.s.call(method, f"/v1/parts/{path}", token="bob")[0], 404)
        self.assertEqual(self.s.call("GET", f"/v1/parts/{job}/part_nerve.stl")[0], 404)
        folder = os.path.join(self.jobs.root, job)
        self.assertTrue(os.path.isdir(folder))
        self.assertEqual(self.s.call("DELETE", f"/v1/parts/{job}")[0], 200)
        self.assertFalse(os.path.exists(folder))
        self.assertEqual(self.s.call("GET", f"/v1/parts/{job}")[0], 404)

    def test_finished_jobs_expire(self):
        job = self.post()[1]["job"]
        self.wait(job)
        self.jobs.sweep(time.time() + server.KEEP - 60)
        self.assertIn(job, self.jobs.jobs)
        self.jobs.sweep(time.time() + server.KEEP + 60)
        self.assertNotIn(job, self.jobs.jobs)
        self.assertFalse(os.path.exists(os.path.join(self.jobs.root, job)))

    def test_queue_limits(self):
        self.gate.clear()
        first = [self.post()[0], self.post()[0], self.post()[0]]
        self.assertEqual(first, [202, 202, 429])  # two each
        self.assertEqual(self.post(token="bob")[0], 202)
        self.assertEqual(self.post(token="bob")[0], 429)  # three in all
        time.sleep(0.1)
        self.assertEqual(sorted(j["state"] for j in self.jobs.jobs.values()), ["waiting", "waiting", "working"])
        self.gate.set()

    def test_deleted_while_waiting(self):
        self.gate.clear()
        first, second = self.post()[1]["job"], self.post()[1]["job"]
        self.assertEqual(self.s.call("DELETE", f"/v1/parts/{second}")[0], 200)
        self.gate.set()
        self.wait(first)
        self.assertEqual(self.wait(self.post()[1]["job"])["state"], "done")  # the worker is still alive
        self.assertEqual(len(self.seen), 2)

    def test_deleted_while_working(self):
        """The model is told to stop, and the next scan gets its turn."""
        self.gate.clear()
        job = self.post()[1]["job"]
        for _ in range(100):
            if self.runner.called:
                break
            time.sleep(0.02)
        self.assertEqual(self.s.call("DELETE", f"/v1/parts/{job}")[0], 200)
        self.gate.set()
        self.assertEqual(self.wait(self.post()[1]["job"])["state"], "done")
        self.assertEqual(len(self.seen), 1)
        self.assertFalse(os.path.exists(os.path.join(self.jobs.root, job)))

    def test_a_scan_that_takes_too_long_is_stopped(self):
        with mock.patch.object(server, "WORK_SECONDS", -1):
            self.assertEqual(self.wait(self.post()[1]["job"])["state"], "failed")
        self.assertEqual(self.seen, [])

    def test_a_scan_the_model_cannot_read_is_refused_first(self):
        for why, status in (("tilted", 422), ("too large", 413)):
            self.runner.refuse.return_value = why
            self.assertEqual(self.post(), (status, {"error": why}))
        self.assertEqual(self.jobs.jobs, {})

    def test_failed_job(self):
        voxels = np.zeros(24 * 20 * 16, "<i2")
        voxels[0] = -5
        self.assertEqual(self.wait(self.post(voxels)[1]["job"]), {"state": "failed", "parts": [], "missing": []})

    def test_a_waiting_job_nobody_asks_about_is_dropped(self):
        self.gate.clear()
        working, waiting = self.post()[1]["job"], self.post()[1]["job"]
        time.sleep(0.1)
        self.jobs.sweep(time.time() + server.UNASKED - 5)
        self.assertIn(waiting, self.jobs.jobs)
        self.jobs.sweep(time.time() + server.UNASKED + 5)
        self.assertNotIn(waiting, self.jobs.jobs)
        self.assertIn(working, self.jobs.jobs)  # the one at work goes on
        self.gate.set()

    @mock.patch.dict(server.RATES, {"parts": 100})
    def test_bad_scans(self):
        size = 24 * 20 * 16 * 2
        good = gzip.compress(bytes(size))
        for raw, status in ((b"plain", 400), (good[:-8], 400), (good + b"x", 400),
                            (gzip.compress(bytes(size - 2)), 400), (gzip.compress(bytes(size + 2)), 413),
                            (gzip.compress(bytes(50_000_000), 1), 413)):
            self.assertEqual(self.post(raw=raw)[0], status)
        for change in ({"dims": [24, 20]}, {"dims": [24, 20, 16.5]}, {"spacing": [0, 1, 1]},
                       {"origin": [float("nan"), 0, 0]}, {"direction": [1, 0, 0, 1, 0, 0, 0, 0, 1]}):
            self.assertEqual(self.post(geo=dict(self.GEO, **change))[0], 400, change)
        self.assertEqual(self.s.call("POST", "/v1/parts", good)[0], 400)  # no geometry
        self.assertEqual(self.post(geo=dict(self.GEO, dims=[1024, 1024, 1024]))[0], 413)
        with mock.patch.object(server, "MAX_SCAN_BODY", 10):
            self.assertEqual(self.post()[0], 413)
        self.assertEqual(self.jobs.jobs, {})  # nothing left behind

    def test_value_offset_is_kept_for_the_model(self):
        geo = server.geometry(json.dumps(dict(self.GEO, valueOffset=-1024)))
        self.assertEqual(geo["valueOffset"], -1024)
        self.assertEqual(server.geometry(json.dumps(self.GEO))["valueOffset"], 0)
        self.assertEqual(self.post(geo=dict(self.GEO, valueOffset="x"))[0], 400)

    def test_an_answer_leaves_in_pieces(self):
        """Each piece gets the socket timeout to itself, not the whole file."""
        sent = []
        handler = server.Handler.__new__(server.Handler)
        handler.wfile = types.SimpleNamespace(write=sent.append)
        handler.request_version, handler.requestline = "HTTP/1.0", ""
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "part_big.stl")
            data = os.urandom(server.PIECE * 3 + 5)
            with open(path, "wb") as f:
                f.write(data)
            handler._send(200, server.pathlib.Path(path))
        body = sent[1:]  # the headers go first
        self.assertEqual(b"".join(body), data)
        self.assertLessEqual(max(map(len, body)), server.PIECE)
        with mock.patch.object(server.time, "monotonic", side_effect=[0, 10_000]):
            with self.assertRaises(TimeoutError):  # a limit in all, too
                handler._send(200, {})

    def test_a_slow_scan_upload_gets_the_app_s_time(self):
        self.assertGreaterEqual(server.SCAN_SECONDS, 600)

    def test_no_3d_model(self):
        s = self.serve()
        self.assertEqual(s.call("POST", "/v1/parts", b"x"), (501, {"error": "not ready"}))
        self.assertIsNone(s.call("GET", "/v1/status")[1]["parts"])
        with tempfile.TemporaryDirectory() as d, contextlib.redirect_stdout(io.StringIO()):
            self.assertIsNone(server.open_parts(d, True))
            open(os.path.join(d, "parts.pt"), "wb").close()
            self.assertIsNone(server.open_parts(d, False))  # only when testing
            self.assertIsNone(server.open_parts(d, True))  # not a model


class CalibrateTest(unittest.TestCase):
    def test_curve_rises_with_enough_in_each_step(self):
        # 40 low scores right 1 in 10, 40 in the middle 3 in 4, then fewer right, 5 at the top all right.
        pairs = ([(0.10 + i / 1000, i % 10 == 0) for i in range(40)]
                 + [(0.40 + i / 1000, i % 4 != 0) for i in range(40)]
                 + [(0.60 + i / 1000, i % 2 == 0) for i in range(40)]
                 + [(0.90 + i / 1000, True) for i in range(5)])
        points = calibrate.curve(pairs)
        rates = [r for _, r in points]
        self.assertEqual(rates, sorted(rates))
        self.assertEqual([s for s, _ in points], sorted(s for s, _ in points))
        for (start, rate), (end, _) in zip(points, points[1:] + [[9, 0]]):
            inside = [ok for s, ok in pairs if start <= s < end]
            self.assertGreaterEqual(len(inside), calibrate.STEP)
            self.assertAlmostEqual(rate, sum(inside) / len(inside))
        self.assertEqual(server.rate_at(points, 0.05), 0.0)
        self.assertEqual(server.rate_at(points, 0.99), rates[-1])
        self.assertEqual(calibrate.curve(pairs[:19]), [])  # too few to say anything

    def test_cut_and_pass_marks(self):
        pairs = [(0.05, False)] * 100 + [(0.8, True)] * 396 + [(0.8, False)] * 4
        same = (pairs, 400, 100)
        r = calibrate.release("crown", same, same)
        self.assertEqual((r["cut"], r["pass"], r["found"], r["false_alarms"]), (0.8, True, 0.99, 0.04))
        self.assertEqual((r["found_count"], r["truths"], r["alarm_count"], r["pictures"]), (396, 400, 4, 100))
        self.assertFalse(calibrate.release("crown", same, (pairs, 420, 100))["pass"])  # found too few
        self.assertFalse(calibrate.release("crown", same, (pairs, 400, 10))["pass"])  # too many alarms
        self.assertFalse(calibrate.release("fractured", same, same)["pass"])  # no mark
        never = ([(0.5, False)] * 30, 5, 10)
        r = calibrate.release("crown", never, never)
        self.assertEqual((r["cut"], r["pass"]), (None, False))

    def test_a_pass_is_not_luck(self):
        # 96 of 100 is over the 95% mark, but too few to say the model is.
        few = ([(0.8, True)] * 96, 100, 100)
        self.assertFalse(calibrate.release("crown", few, few)["pass"])
        self.assertAlmostEqual(calibrate.at_least(96, 100), 0.9016, places=3)
        self.assertEqual(calibrate.at_least(0, 0), 0.0)

    def test_the_test_pictures_decide_at_the_cut_already_chosen(self):
        val = ([(0.8, True)] * 400, 400, 100)
        lower = ([(0.5, True)] * 400, 400, 100)  # all under the cut
        r = calibrate.release("crown", val, lower)
        self.assertEqual((r["cut"], r["pass"], r["found"]), (0.8, False, 0.0))

    def test_a_higher_cut_that_meets_both_marks_is_taken(self):
        pairs = [(0.35, i < 8) for i in range(20)] + [(0.7, True)] * 96
        val = (pairs, 101, 192)
        self.assertEqual(calibrate.curve(pairs)[0][0], 0.35)
        self.assertEqual(calibrate.release("impacted", val, val)["cut"], 0.7)  # 0.35 has too many alarms
        self.assertEqual(calibrate.release("fractured", val, val)["cut"], 0.35)  # no mark: the lowest

    def test_matching_uses_each_tooth_once(self):
        box = [0.1, 0.1, 0.2, 0.2]
        self.assertEqual(calibrate.match([(0.4, box), (0.9, box)], [box]), [(0.9, True), (0.4, False)])
        self.assertEqual(calibrate.match([(0.9, box)], []), [(0.9, False)])


class MeshTest(unittest.TestCase):
    def closed(self, tris):
        """Every edge in exactly two triangles, once each way."""
        e = np.concatenate([tris[:, [0, 1]], tris[:, [1, 2]], tris[:, [2, 0]]])
        ways = {tuple(x) for x in e.tolist()}
        self.assertEqual(len(ways), len(e))
        self.assertTrue(all((b, a) in ways for a, b in ways))

    def volume(self, points, tris):
        p = points[tris] - points.mean(0)
        return np.einsum("ij,ij->i", p[:, 0], np.cross(p[:, 1], p[:, 2])).sum() / 6

    def test_sphere_in_a_rotated_scan(self):
        spacing, centre, radius = np.array([0.4, 0.5, 0.6]), np.array([30, 25, 20]), 7.0
        grid = np.indices((64, 56, 48)).transpose(1, 2, 3, 0)
        mask = np.linalg.norm((grid - centre) * spacing, axis=3) <= radius
        a, b = 0.5, 0.3
        turn = np.array([[np.cos(a), np.sin(a), 0], [-np.sin(a), np.cos(a), 0], [0, 0, 1]])
        tilt = np.array([[1, 0, 0], [0, np.cos(b), np.sin(b)], [0, -np.sin(b), np.cos(b)]])
        for axes in (turn @ tilt, np.diag([1, 1, -1]) @ turn):  # the second is mirrored
            origin = np.array([-10.0, 40, 7])
            points, tris = parts.mesh(mask, spacing, origin, axes.ravel())
            self.closed(tris)
            volume = self.volume(points, tris)  # positive means wound outwards
            self.assertAlmostEqual(volume / (4 / 3 * np.pi * radius**3), 1, delta=0.03)
            want = origin + sum(axes[i] * centre[i] * spacing[i] for i in range(3))
            np.testing.assert_allclose(points.mean(0), want, atol=0.15)
            np.testing.assert_allclose(np.linalg.norm(points - want, axis=1), radius, atol=0.5)

    def test_voxels_touching_by_an_edge_or_corner_stay_closed(self):
        rng = np.random.default_rng(3)
        for mask in (np.eye(3, dtype=bool)[:, :, None], rng.random((14, 12, 10)) < 0.5,
                     rng.random((9, 9, 9)) < 0.15):
            points, tris = parts.mesh(mask, (1, 1, 1), (0, 0, 0), np.eye(3).ravel())
            self.closed(tris)
            self.assertGreater(self.volume(points, tris), 0)

    def test_a_very_fine_part_is_thinned(self):
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(parts, "MAX_TRIANGLES", 300):
            labels = np.zeros((16, 20, 24), np.uint8)
            labels[2:14, 2:18, 2:22] = 1
            parts.write_parts(labels, JobsTest.GEO, folder)
            with open(os.path.join(folder, "part_upper_jaw.stl"), "rb") as f:
                raw = f.read()
            self.assertLessEqual(struct.unpack_from("<I", raw, 80)[0], 300)
            v = np.frombuffer(raw, np.dtype([("n", "<f4", 3), ("p", "<f4", (3, 3)), ("a", "<u2")]), offset=84)
            self.assertAlmostEqual(float(v["p"][..., 0].min()), 1 + 2 * 0.5, delta=1.0)

    def test_stl_and_empty(self):
        self.assertEqual(len(parts.mesh(np.zeros((8, 8, 8), bool), (1, 1, 1), (0, 0, 0), np.eye(3).ravel())[1]), 0)
        with tempfile.TemporaryDirectory() as folder:
            labels = np.zeros((16, 20, 24), np.uint8)
            labels[2:6, 3:7, 10:20] = 5
            made = parts.write_parts(labels, JobsTest.GEO, folder)
            self.assertEqual([m["id"] for m in made], ["nerve"])
            with open(os.path.join(folder, "part_nerve.stl"), "rb") as f:
                raw = f.read()
            v = np.frombuffer(raw, np.dtype([("n", "<f4", 3), ("p", "<f4", (3, 3)), ("a", "<u2")]), offset=84)
            # x voxels 10..19 at 0.5 mm from 1 mm: the surface lies half a voxel outside their centres.
            self.assertAlmostEqual(float(v["p"][..., 0].min()), 1 + 9.5 * 0.5, delta=0.25)
            self.assertAlmostEqual(float(v["p"][..., 0].max()), 1 + 19.5 * 0.5, delta=0.25)
            with self.assertRaises(ValueError):
                parts.write_parts(labels[:8], JobsTest.GEO, folder)


class ScanModelTest(unittest.TestCase):
    PLAN = {"axes": [0, 1, 2], "patch": [16, 16, 16], "spacing": [0.4, 0.4, 0.4],
            "clip": [-1000, 3000], "mean": 0.0, "std": 1000.0}

    def model(self, net=None, **plan):
        return dentalseg.Segmenter(net or dentalseg.SegNet([4, 8], [[1, 1, 1], [2, 2, 2]], 6).eval(), {**self.PLAN, **plan})

    class Bright(torch.nn.Module):
        """Calls everything bright upper jaw."""
        def __init__(self):
            super().__init__()
            self.out = torch.nn.Conv3d(1, 6, 1)
        def forward(self, x):
            y = torch.zeros(1, 6, *x.shape[2:])
            y[:, 1] = (x[:, 0] - 1) * 5
            return y

    def test_the_model_sees_every_scan_the_usual_way_round(self):
        voxels = np.random.default_rng(1).integers(0, 3000, (8, 10, 12)).astype("<i2")  # [k, j, i]
        spacing = [0.3, 0.4, 0.5]  # i, j, k
        model, seen = self.model(), []

        def read(image, told, offset, check):
            seen.append((image.copy(), told))
            return (image > 1500).astype(np.uint8), (image // 16).astype(np.uint8)

        for direction in ([1, 0, 0, 0, 1, 0, 0, 0, 1],    # as the model learned
                          [1, 0, 0, 0, -1, 0, 0, 0, -1],  # turned half round: slices from the head down
                          [0, 1, 0, 0, 0, -1, 1, 0, 0]):  # a sagittal stack
            geo = {"spacing": spacing, "direction": direction, "origin": [0, 0, 0]}
            with mock.patch.object(model, "read", read):
                labels, sure = model(voxels, geo)
            np.testing.assert_array_equal(labels, voxels > 1500)  # back the scan's own way
            np.testing.assert_array_equal(sure, voxels // 16)
            image, told = seen[-1]
            axes = np.array(direction).reshape(3, 3)
            # Every voxel sits where its place in the patient says: x, y, z rising.
            ijk = np.indices((12, 10, 8)).reshape(3, -1).T
            world = ijk @ (axes * np.array(spacing)[:, None])
            world -= world.min(0)
            zyx = np.rint(world[:, ::-1] / told).astype(int)
            np.testing.assert_array_equal(image[tuple(zyx.T)], voxels[ijk[:, 2], ijk[:, 1], ijk[:, 0]])

    def test_a_ball_comes_back_where_it_was(self):
        """Through the whole way: cut out, resized to the model's spacing, read in
        blocks, and back to the scan's own voxels, which are not cubes."""
        spacing, centre = np.array([0.6, 0.3, 0.3]), np.array([15, 40, 36])
        grid = np.indices((32, 80, 70)).transpose(1, 2, 3, 0)
        ball = np.linalg.norm((grid - centre) * spacing, axis=3) <= 6
        scan = np.where(ball, 2000, 0).astype("<i2")
        scan[:3] = -1024  # nothing was scanned here
        for axes in ([0, 1, 2], [1, 2, 0]):
            labels, sure = self.model(self.Bright(), axes=axes).read(scan, list(spacing), offset=1024 - 1024)
            self.assertEqual(labels.shape, scan.shape)
            both = 2 * ((labels == 1) & ball).sum() / ((labels == 1).sum() + ball.sum())
            self.assertGreater(both, 0.95)
            self.assertGreater(sure[tuple(centre)], 40)
            self.assertEqual(labels[:3].max(), 0)

    def test_an_empty_scan_has_no_parts(self):
        labels, _ = self.model(self.Bright()).read(np.full((20, 20, 20), -1024, "<i2"), [0.4] * 3, offset=1024)
        self.assertEqual(labels.max(), 0)

    def test_blocks_cover_the_scan(self):
        for size in (16, 17, 24, 41, 100):
            at = dentalseg.starts(size, 16)
            self.assertEqual((at[0], at[-1]), (0, size - 16))
            self.assertLessEqual(max(np.diff(at), default=0), 8)

    def test_what_it_refuses(self):
        geo = dict(JobsTest.GEO)
        self.assertEqual(self.model().refuse(geo), "")
        self.assertEqual(self.model().refuse(dict(geo, dims=[900, 900, 900], spacing=[0.4] * 3)), "too large")
        half = 0.5 ** 0.5
        self.assertEqual(self.model().refuse(dict(geo, direction=[half, half, 0, -half, half, 0, 0, 0, 1])), "tilted")

    def test_it_stops_when_told(self):
        def check():
            raise dentalseg.Stopped
        with self.assertRaises(dentalseg.Stopped):
            self.model().read(np.ones((20, 20, 20), "<i2"), [0.4] * 3, check=check)

    def test_kept_weights_load_and_every_one_has_its_place(self):
        net = self.model().net
        kept = {"shape": {"features": [4, 8], "strides": [[1, 1, 1], [2, 2, 2]], "classes": 6}, "plan": self.PLAN}
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(torch.cuda, "is_available", return_value=False):
            path = os.path.join(folder, "parts.pt")
            torch.save({**kept, "net": net.state_dict()}, path)
            x = torch.rand(1, 1, 16, 16, 16)
            with torch.inference_mode():
                torch.testing.assert_close(dentalseg.load(folder).net(x), net(x))
            short = net.state_dict()
            short.popitem()
            torch.save({**kept, "net": short}, path)
            with self.assertRaises(RuntimeError):
                dentalseg.load(folder)

    def test_only_the_hollow_inside_a_tooth_is_a_pulp(self):
        labels, scan = np.zeros((6, 60, 90), np.uint8), np.zeros((6, 60, 90), "<i2")
        y, x = np.indices((60, 90))
        for cx in (25, 58):  # two round teeth, 3 voxels apart
            away = np.hypot(y - 30, x - cx)
            labels[:, away < 15] = 3
            scan[:, away < 15] = 1800
            labels[:, away < 4] = 0  # the wide part the model leaves out
            scan[:, away < 4] = 300
        scan[:, 20:22, 25] = 400  # a thin canal it does not
        scan[:, 38:40, 58] = 3000  # a filled one
        parts.mark_pulps(labels, scan, [0.25] * 3)
        self.assertTrue((labels[:, 30, [25, 58]] == 6).all())
        self.assertTrue((labels[:, 20:22, 25] == 6).all())
        self.assertTrue((labels[:, 38:40, 58] == 3).all())
        self.assertFalse((labels[:, 30, 40:43] == 6).any())  # the gap between the teeth
        self.assertFalse((labels[:, :14] == 6).any())


class WeightsTest(unittest.TestCase):
    def test_load_an_untrained_model_and_refuse_stale_calibration(self):
        folder = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, folder, True)
        torch.manual_seed(0)
        torch.save({"net": Finder().state_dict(), "epoch": 4, "val": {}}, os.path.join(folder, "opg.pt"))
        quiet = contextlib.redirect_stdout(io.StringIO())
        with quiet:
            self.assertIsNone(server.open_findings(folder, False))  # not calibrated
        net, epoch, sha = server.load_net(folder)
        self.assertEqual(epoch, 4)
        rules = dict(release(crown=PASSES), weights_sha256=sha)
        path = os.path.join(folder, "release.json")
        with open(path, "w") as f:
            json.dump(rules, f)
        with contextlib.redirect_stdout(io.StringIO()):
            found = server.open_findings(folder, False)
        self.assertEqual(found.read(Image.new("L", (900, 450))), [])  # untrained: nothing above the cut
        with open(path, "w") as f:
            json.dump(dict(rules, weights_sha256="old"), f)
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertIsNone(server.open_findings(folder, False))


if __name__ == "__main__":
    unittest.main()
