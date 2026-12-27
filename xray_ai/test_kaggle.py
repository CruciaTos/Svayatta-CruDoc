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

    def pointer(self, sha=SHA):
        (self.at / "p").write_text(f"version https://git-lfs.github.com/spec/v1\noid sha256:{sha}\nsize {len(FILE)}\n")
        return self.at / "p"

    def test_a_big_file_comes_from_its_pointer(self):
        run.stored(self.pointer(), self.at / "last.pt")
        self.assertEqual((self.at / "last.pt").read_bytes(), FILE)

    def test_a_used_up_limit_says_what_to_do(self):
        with mock.patch.object(Pretend, "refuse", True), self.assertRaisesRegex(SystemExit, "private Kaggle dataset"):
            run.stored(self.pointer(), self.at / "last.pt")

    def test_a_wrong_file_is_never_kept(self):
        import urllib.request
        ask = urllib.request.Request(run.REPO + "/file", headers={"X-Key": "k"})
        with self.assertRaises(SystemExit):
            run.fetch(ask, self.at / "x.zip", "0" * 64)
        self.assertFalse((self.at / "x.zip").exists())

    def test_the_repo_has_the_pointers_we_ask_for(self):
        for name in ("last.pt", "opg.pt"):
            f = run.CODE / "weights" / name
            if f.exists() and f.stat().st_size < 1000:
                self.assertIn("oid sha256:", f.read_text())


if __name__ == "__main__":
    unittest.main()
