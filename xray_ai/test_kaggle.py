"""python -m unittest test_kaggle    (a pretend GitHub on this computer, no real downloads)"""
import hashlib, http.server, importlib.util, json, pathlib, tempfile, threading, unittest
from unittest import mock

spec = importlib.util.spec_from_file_location("kaggle_run", pathlib.Path(__file__).parent / "kaggle" / "run.py")
run = importlib.util.module_from_spec(spec)
spec.loader.exec_module(run)
FILE = b"weights " * 1000
SHA = hashlib.sha256(FILE).hexdigest()


class Pretend(http.server.BaseHTTPRequestHandler):
    refuse = False

    def do_POST(self):
        ask = json.loads(self.rfile.read(int(self.headers["Content-Length"])))["objects"][0]
        ok = not self.refuse and ask == dict(oid=SHA, size=len(FILE))
        at = f"http://127.0.0.1:{self.server.server_port}/file"
        self.answer(200, json.dumps(dict(objects=[dict(actions=dict(download=dict(href=at, header={"X-Key": "k"})))
                                                  if ok else dict(error=dict(code=403))])).encode())

    def do_GET(self):
        self.answer(200, FILE) if self.path == "/file" and self.headers["X-Key"] == "k" else self.answer(404, b"")

    def answer(self, code, body):
        self.send_response(code)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


class Downloads(unittest.TestCase):
    def setUp(self):
        self.web = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Pretend)
        threading.Thread(target=self.web.serve_forever, daemon=True).start()
        self.addCleanup(self.web.server_close)
        self.addCleanup(self.web.shutdown)
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.at = pathlib.Path(folder.name)
        for p in (mock.patch.object(run, "REPO", f"http://127.0.0.1:{self.web.server_port}"),
                  mock.patch.object(run.time, "sleep"), mock.patch.object(run, "say")):
            p.start()
            self.addCleanup(p.stop)

    def test_a_big_file_comes_over(self):
        run.stored(SHA, len(FILE), self.at / "x.zip")
        self.assertEqual((self.at / "x.zip").read_bytes(), FILE)

    def test_a_used_up_limit_says_what_to_do(self):
        with mock.patch.object(Pretend, "refuse", True), self.assertRaisesRegex(SystemExit, "private Kaggle dataset"):
            run.stored(SHA, len(FILE), self.at / "x.zip")

    def test_a_wrong_file_is_never_kept(self):
        import urllib.request
        ask = urllib.request.Request(run.REPO + "/file", headers={"X-Key": "k"})
        with self.assertRaises(SystemExit):
            run.fetch(ask, self.at / "x.zip", "0" * 64)
        self.assertFalse((self.at / "x.zip").exists())

    def test_our_repo_holds_the_x_rays_we_ask_for(self):
        pointer = run.CODE.parent / "dental_ai_data" / "mopg7" / "MOPG-7.zip"
        if pointer.exists() and pointer.stat().st_size < 1000:
            self.assertIn(f"oid sha256:{run.MOPG[0]}\nsize {run.MOPG[1]}", pointer.read_text())


class FromZero(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.at, self.out = pathlib.Path(folder.name), pathlib.Path(folder.name) / "out"
        quiet = mock.patch.object(run, "say")
        quiet.start()
        self.addCleanup(quiet.stop)

    def saved(self, name, rounds, mark=True):
        import torch
        d = self.at / "in" / name
        d.mkdir(parents=True)
        torch.save(dict(epoch=rounds - 1), d / "last.pt")
        torch.save(dict(epoch=rounds - 1), d / "opg.pt")
        if mark:
            (d / run.MARK).write_text("x")

    def test_someone_elses_weights_are_never_picked_up(self):
        self.saved("old", 12, mark=False)
        run.weights(self.at / "in", self.out)
        self.assertEqual([f.name for f in self.out.iterdir()], [run.MARK])

    def test_our_own_furthest_run_is_carried_on(self):
        self.saved("old", 90, mark=False)
        self.saved("a", 30)
        self.saved("b", 60)
        run.weights(self.at / "in", self.out)
        self.assertEqual(run.round_of(self.out / "last.pt"), 59)

    def test_the_tooth_finder_waits_for_ours(self):
        import torch
        self.out.mkdir()
        naps = []

        def nap(_):
            naps.append(1)
            torch.save(dict(epoch=len(naps) * 3 - 1), self.out / "opg.pt")
        with mock.patch.object(run.time, "sleep", nap):
            got = run.head_start(self.out, self.at, lambda: True, 15)
        self.assertEqual((len(naps), run.round_of(got)), (5, 14))

    def test_the_tooth_finder_does_not_wait_for_ever(self):
        self.out.mkdir()
        self.assertIsNone(run.head_start(self.out, self.at, lambda: False, 15))
        (self.out / "opg.pt").write_bytes(b"half a file")
        self.assertIsNone(run.head_start(self.out, self.at, lambda: False, 15))


if __name__ == "__main__":
    unittest.main()
