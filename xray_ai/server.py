"""CruDoc's X-ray AI server. See README.md.

  python server.py --local          (this PC only, no sign-in)
  XRAY_AI_FIREBASE_PROJECT=... python server.py
"""
import argparse, atexit, base64, collections, glob, hashlib, io, json, math, os, pathlib, queue, re
import secrets, shutil, signal, sys, tempfile, threading, time, warnings, zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import numpy as np
import torch
from PIL import Image

import ceph as ceph_points
import dentalseg
import parts as scans
import slots as later
from model import Finder, KINDS, W, H, decode, letterbox, normal

HERE = os.path.dirname(os.path.abspath(__file__))

MB = 1 << 20
MAX_BODY = 32 * MB          # /v1/findings, the JSON
MAX_PICTURE = 24 * MB       # the PNG inside it
MAX_PIXELS = 40_000_000
MAX_SCAN_BODY = 400 * MB    # gzip
MAX_VOXELS = 256_000_000    # 512 MB unpacked
MAX_JOBS = 3                # one working, the rest waiting
MAX_USER_JOBS = 2
KEEP = 3600                 # seconds a finished job stays
UNASKED = 120               # seconds a waiting job stays with nobody asking (the app asks every 12)
HEADER_SECONDS = 10         # for the request line and headers together
WORK_SECONDS = 900          # to split one scan; the app stops asking at 15 minutes
SCAN_SECONDS = 660          # for a scan upload; the app gives up at 10 minutes
PIECE = 1 << 18             # an answer leaves in pieces; Handler.timeout is for each one
SLOWEST = 100_000           # bytes a second a download may average, after the first minute
RATES = {"all": 240, "findings": 30, "ceph": 30, "parts": 10,  # per user; parts per hour, the rest per minute
         "teeth": 30, "films": 10, "scan-report": 30, "talk": 10}
FLOOR = 0.02                # same floor as train.measure

Image.MAX_IMAGE_PIXELS = MAX_PIXELS
warnings.simplefilter("error", Image.DecompressionBombWarning)


# MOPG-7's classes are wider than two of our names. Its wisdom teeth are not all
# stuck, so the dentist decides; its broken teeth include left-over roots.
# Kind and label as the app gets them.
SENT_AS = {"impacted": ("other", "Wisdom tooth"), "fractured": ("fractured", "Broken-down tooth")}
# The same in the status list of what is looked for: the app says those in words,
# and "impacted teeth" would claim more than the model does.
LISTED_AS = {"impacted": "wisdomTooth"}


# ---------------------------------------------------------------- the model

def overlap(a, b):
    """Shared area over joined area of two boxes."""
    w, h = min(a[2], b[2]) - max(a[0], b[0]), min(a[3], b[3]) - max(a[1], b[1])
    both = max(w, 0) * max(h, 0)
    return both / ((a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - both + 1e-9)


@torch.no_grad()
def look(net, pil):
    """What the model sees: (kind index, score, box in parts of the picture)."""
    grey, (k, left, top) = letterbox(pil)
    at = getattr(net, "device", "cpu")
    x = normal(torch.from_numpy(np.array(grey))[None, None]).to(at)
    # The picture and its mirror, heat averaged: the same as train.measure.
    with torch.autocast("cuda", enabled=at == "cuda"):
        heat, size, shift = net(torch.cat([x, x.flip(3)]))
    heat = (heat[:1].float() + heat[1:].float().flip(3)) / 2
    boxes, score, cls = (t[0].cpu().tolist() for t in decode(heat, size[:1].float(), shift[:1].float()))
    nw, nh = max(1, round(pil.width * k)), max(1, round(pil.height * k))
    part = lambda v, full, pad, n: min(1.0, max(0.0, (v * full - pad) / n))
    out = []
    for (x0, y0, x1, y1), s, c in zip(boxes, score, cls):  # best score first
        b = [part(x0, W, left, nw), part(y0, H, top, nh), part(x1, W, left, nw), part(y1, H, top, nh)]
        # Two peaks on one tooth give two boxes of one kind: the better one stays.
        if s > FLOOR and b[2] > b[0] and b[3] > b[1] and not any(k == c and overlap(b, o) > 0.5 for k, _, o in out):
            out.append((c, s, b))
    return out


def load_net(folder):
    """(net, epoch, sha256 of the file) from folder/opg.pt, on the graphics card if free to use."""
    with open(os.path.join(folder, "opg.pt"), "rb") as f:
        raw = f.read()
    device = "cuda" if torch.cuda.is_available() else "cpu"
    saved = torch.load(io.BytesIO(raw), map_location=device, weights_only=True)
    net = Finder()
    net.load_state_dict(saved["net"])
    net.device = device
    return net.to(device).eval(), saved["epoch"], hashlib.sha256(raw).hexdigest()


def rate_at(points, score):
    """How often a score is right, from calibrate.py's steps [[score from, rate]]."""
    rate = 0.0
    for start, r in points:
        if score >= start:
            rate = r
    return rate


class Findings:
    """The model plus what calibrate.py allows it to say."""

    def __init__(self, net, release, unproven=False):
        self.net, self.model, self.lock = net, release["model"], threading.Lock()
        allowed = {n: r for n, r in release["kinds"].items()
                   if n in KINDS and r.get("cut") is not None and (r.get("pass") or unproven)}
        self.kinds = allowed
        self.unproven = any(not r.get("pass") for r in allowed.values())

    def status(self):
        s = {"model": self.model, "modalities": ["OPG"],
             "kinds": [LISTED_AS.get(k, k) for k in KINDS if k in self.kinds]}
        if self.unproven:
            s["unproven"] = True
        return s

    def read(self, pil):
        if not self.lock.acquire(timeout=40):  # the app gives up at 60 s
            raise Refuse(503, "busy")
        try:
            seen = look(self.net, pil)
        finally:
            self.lock.release()
        out = []
        for c, score, box in seen:
            rule = self.kinds.get(KINDS[c])
            if rule and score >= rule["cut"]:
                # Never "certain", whatever a small step of the curve says.
                sure = min(0.99, rate_at(rule["points"], score))
                kind, label = SENT_AS.get(KINDS[c], (KINDS[c], ""))
                out.append({"kind": kind, "box": [round(v, 4) for v in box],
                            "confidence": round(sure, 3), "label": label, "tooth": ""})
        return sorted(out, key=lambda f: -f["confidence"])


def open_best(folder, unproven):
    """The best models (best/reader.py), or None with the reason printed."""
    try:
        from best.reader import open_reader
        found = open_reader(folder, unproven, sent_as=SENT_AS, listed_as=LISTED_AS)
    except ImportError as e:
        print(f"Findings off: {e.name} is not installed. Run: pip install -r requirements-best.txt")
        return None
    except Exception as e:
        print(f"Findings off: the best models could not be loaded ({type(e).__name__}).")
        return None
    if not found.kinds:
        print("Findings off: no kind passed its mark. --unproven sends them anyway, marked unproven.")
        return None
    print(f"Findings on: {found.model}: {', '.join(found.status()['kinds'])}" + (" (UNPROVEN)" if found.unproven else ""))
    return found


def open_findings(folder, unproven):
    """Findings, or None with the reason printed."""
    best = os.path.join(folder, "xray_best")
    if os.path.exists(os.path.join(best, "release_best.json")):
        return open_best(best, unproven)
    try:
        net, epoch, sha = load_net(folder)
        with open(os.path.join(folder, "release.json"), encoding="utf-8") as f:
            release = json.load(f)
        if release.get("weights_sha256") != sha:
            print("Findings off: release.json was made for other weights. Run calibrate.py again.")
            return None
        found = Findings(net, release, unproven)
    except FileNotFoundError as e:
        print(f"Findings off: {os.path.basename(e.filename)} is missing.")
        return None
    except Exception as e:
        print(f"Findings off: the model could not be loaded ({type(e).__name__}).")
        return None
    if not found.kinds:
        print("Findings off: no kind passed its mark. --unproven sends them anyway, marked unproven.")
        return None
    print(f"Findings on: {found.model}, epoch {epoch}: {', '.join(found.status()['kinds'])}"
          + (" (UNPROVEN)" if found.unproven else ""))
    return found


def open_ceph(folder, unproven):
    """Ceph points, or None with the reason printed. We have not measured them on
    our own ceph films, so only in test mode."""
    if not os.path.exists(os.path.join(folder, "ceph.pt")):
        print("Ceph off: ceph.pt is missing.")
    elif not unproven:
        print("Ceph off: not measured on our own films. --unproven turns it on, marked unproven.")
    else:
        try:
            found = ceph_points.load(folder)
            print("Ceph on: CephViT (UNPROVEN)")
            return found
        except Exception as e:
            print(f"Ceph off: the model could not be loaded ({type(e).__name__}).")


def open_parts(folder, unproven):
    """The 3D scan model, or None with the reason printed. As with ceph: nobody
    has measured it on our own scans, so only in test mode."""
    if not os.path.exists(os.path.join(folder, "parts.pt")):
        print("3D parts off: parts.pt is missing.")
    elif not unproven:
        print("3D parts off: not measured on our own scans. --unproven turns it on, marked unproven.")
    else:
        try:
            found = dentalseg.load(folder)
            print("3D parts on: DentalSegmentator (UNPROVEN)")
            return found
        except Exception as e:
            print(f"3D parts off: the model could not be loaded ({type(e).__name__}).")


# ---------------------------------------------------------------- 3D jobs

class Refuse(Exception):
    def __init__(self, status, error):
        self.status, self.error = status, error


def geometry(text):
    """The checked X-Geometry header: dims, spacing, origin, direction, and
    valueOffset when the stored values are not the real ones."""
    try:
        g = json.loads(text or "")
        dims, spacing, origin, direction = (g[k] for k in ("dims", "spacing", "origin", "direction"))
        offset = g.get("valueOffset", 0)
        number = lambda v, n: len(v) == n and all(type(x) in (int, float) and math.isfinite(x) for x in v)
        ok = (number(dims, 3) and all(type(d) is int and 8 <= d <= 1024 for d in dims)
              and number(spacing, 3) and all(0.02 <= s <= 5 for s in spacing)
              and number(origin, 3) and all(abs(o) < 1e6 for o in origin)
              and number(direction, 9) and number([offset], 1) and abs(offset) <= 1e5)
        if ok:
            m = np.array(direction, float).reshape(3, 3)
            ok = np.allclose(m @ m.T, np.eye(3), atol=0.01)
    except (ValueError, KeyError, TypeError, OverflowError, RecursionError):
        ok = False
    if not ok:
        raise Refuse(400, "geometry")
    if dims[0] * dims[1] * dims[2] > MAX_VOXELS:
        raise Refuse(413, "too large")
    return {"dims": dims, "spacing": spacing, "origin": origin, "direction": direction, "valueOffset": offset}


def unpack(body, size):
    """Exactly [size] bytes out of a gzip body, never more in memory."""
    out, d = bytearray(), zlib.decompressobj(16 + zlib.MAX_WBITS)
    try:
        out += d.decompress(body, size + 1)
    except zlib.error:
        raise Refuse(400, "scan")
    if len(out) > size or d.unconsumed_tail:
        raise Refuse(413, "too large")
    if len(out) != size or not d.eof or d.unused_data:
        raise Refuse(400, "scan")
    return out


def sweep_old(temp):
    """Job folders a killed server left behind."""
    for root in glob.glob(os.path.join(temp, "xray-parts-*")):
        for job in glob.glob(os.path.join(root, "*")):
            if time.time() - os.path.getmtime(job) > KEEP:
                shutil.rmtree(job, ignore_errors=True)
        try:
            if not os.listdir(root) and time.time() - os.path.getmtime(root) > KEEP:
                os.rmdir(root)
        except OSError:
            pass


class Jobs:
    """3D part jobs: one works at a time; each belongs to the user who made it."""

    def __init__(self, runner, keep=False):
        """runner: a dentalseg.Segmenter, or anything that works like one.
        keep: also leave the scan and its labels in the job's folder, for a scan report."""
        self.runner, self.keep = runner, keep
        sweep_old(tempfile.gettempdir())
        self.root = tempfile.mkdtemp(prefix="xray-parts-")
        self.jobs, self.lock, self.queue = {}, threading.Lock(), queue.Queue()
        threading.Thread(target=self._work, daemon=True).start()
        threading.Thread(target=self._sweep, daemon=True).start()

    def reserve(self, user):
        with self.lock:
            live = [j for j in self.jobs.values() if j["state"] in ("receiving", "waiting", "working")]
            if len(live) >= MAX_JOBS or sum(j["user"] == user for j in live) >= MAX_USER_JOBS:
                raise Refuse(429, "busy")
            jid = secrets.token_urlsafe(18)
            self.jobs[jid] = {"user": user, "state": "receiving", "parts": [], "missing": [], "done": 0}
            return jid

    def submit(self, jid, voxels, geo):
        self.jobs[jid].update(state="waiting", scan=(voxels, geo), asked=time.time())
        self.queue.put(jid)

    def get(self, user, jid):
        j = self.jobs.get(jid)
        if not j or j["user"] != user:  # someone else's job looks like no job
            raise Refuse(404, "not found")
        return j

    def remove(self, jid):
        with self.lock:
            j = self.jobs.pop(jid, None)
        if j:
            j.pop("scan", None)
        shutil.rmtree(os.path.join(self.root, jid), ignore_errors=True)

    def _work(self):
        while True:
            jid = self.queue.get()
            j = self.jobs.get(jid)
            voxels, geo = j.pop("scan", (None, None)) if j else (None, None)
            if voxels is None:  # deleted while waiting
                continue
            j["state"] = "working"
            folder = os.path.join(self.root, jid)
            check = self._check(jid)
            try:
                os.mkdir(folder)  # not makedirs: never bring back a removed root
                labels, sure = self.runner(voxels, geo, check)
                made = scans.write_parts(labels, geo, folder, sure)
                if self.keep:
                    np.save(os.path.join(folder, "scan.npy"), voxels)
                    np.save(os.path.join(folder, "labels.npy"), labels)
                    j["geo"] = geo
                found = {p["id"] for p in made}
                missing = [name for pid, name, _ in scans.LABELS.values() if pid not in found]
                j.update(parts=made, missing=missing, state="done")
            except Exception:
                j["state"] = "failed"
            voxels = None
            j["done"] = time.time()
            if jid not in self.jobs:  # deleted while working
                shutil.rmtree(folder, ignore_errors=True)

    def _check(self, jid):
        """What the model calls as it goes: stops a scan nobody wants any more."""
        end = time.monotonic() + WORK_SECONDS

        def check():
            if jid not in self.jobs or time.monotonic() > end:
                raise dentalseg.Stopped
        return check

    def _sweep(self):
        while True:
            time.sleep(60)
            self.sweep()

    def sweep(self, now=None):
        now = now or time.time()
        for jid, j in list(self.jobs.items()):
            gone = j["state"] == "waiting" and now - j["asked"] > UNASKED  # its app is gone
            if gone or j["done"] and now - j["done"] > KEEP:
                self.remove(jid)

    def close(self):
        shutil.rmtree(self.root, ignore_errors=True)


# ---------------------------------------------------------------- sign-in

def firebase_verifier(project):
    """token -> uid. Raises ImportError without google-auth."""
    from google.auth.transport import requests as transport
    from google.oauth2 import id_token

    send, certs = transport.Request(), {}

    def fetch(url, *args, **kwargs):  # Google's public certificates, kept an hour
        hit = certs.get(url)
        if hit and time.time() - hit[0] < 3600:
            return hit[1]
        reply = send(url, *args, **kwargs)
        if reply.status == 200:
            certs[url] = (time.time(), reply)
        return reply

    def verify(token):
        claims = id_token.verify_firebase_token(token, fetch, audience=project)
        if not claims or claims.get("iss") != f"https://securetoken.google.com/{project}" \
                or claims.get("aud") != project or not claims.get("sub"):
            raise ValueError("not our token")
        return claims["sub"]

    return verify


class App:
    def __init__(self, verify=None, findings=None, jobs=None, ceph=None, slots=None):
        """verify None means --local: no sign-in, this PC only."""
        self.verify, self.findings, self.jobs, self.ceph = verify, findings, jobs, ceph
        self.slots = slots or later.empty()
        self.used, self.lock = collections.defaultdict(collections.deque), threading.Lock()
        self.reading = set()  # users with a picture being read

    def status(self):
        return {"findings": self.findings.status() if self.findings else None,
                "ceph": self.ceph.status() if self.ceph else None,
                "parts": self.jobs.runner.status() if self.jobs else None,
                **{name: slot.status() for name, slot in self.slots.items()}}

    def limit(self, user, what):
        window, now = 3600 if what == "parts" else 60, time.monotonic()
        with self.lock:
            q = self.used[user, what]
            while q and now - q[0] > window:
                q.popleft()
            if len(q) >= RATES[what]:
                raise Refuse(429, "slow down")
            q.append(now)


# ---------------------------------------------------------------- HTTP

class Timed(io.RawIOBase):
    """A socket's bytes with one limit in all until [until] is cleared. The
    socket timeout is for each wait, so a byte now and then would pass it for ever."""

    def __init__(self, sock, until):
        self.sock, self.until = sock, until

    def readable(self):
        return True

    def readinto(self, into):
        if self.until:
            left = self.until - time.monotonic()
            if left <= 0:
                raise TimeoutError
            self.sock.settimeout(left)
        return self.sock.recv_into(into)


class Handler(BaseHTTPRequestHandler):
    timeout = 30
    server_version, sys_version = "xray-ai", ""

    def setup(self):
        super().setup()
        self.timed = Timed(self.connection, time.monotonic() + HEADER_SECONDS)  # the headers
        self.rfile = io.BufferedReader(self.timed)

    def parse_request(self):
        ok = super().parse_request()
        self.timed.until = None
        self.connection.settimeout(self.timeout)
        return ok

    def do_GET(self):
        self._serve("GET")

    def do_POST(self):
        self._serve("POST")

    def do_DELETE(self):
        self._serve("DELETE")

    def _serve(self, method):
        start, self.route = time.monotonic(), "?"
        length = self.headers.get("Content-Length", "")
        self.unread = int(length) if re.fullmatch(r"\d{1,12}", length) else 0
        self.may_drain, self.drain_for = 8 * MB, 10  # more once signed in
        try:
            status, body = self._answer(method)
        except Refuse as e:
            status, body = e.status, {"error": e.error}
        except (TimeoutError, ConnectionError):
            status, body, self.unread = 408, {"error": "timeout"}, 0
        except Exception:  # never a trace to the caller
            status, body = 500, {"error": "server"}
        try:
            self._drain()
            self._send(status, body)
        except OSError:
            pass
        self._log(status, start)

    def _answer(self, method):
        app = self.server.app
        if not app.verify:
            port = self.server.server_address[1]
            hosts = {h + p for h in ("127.0.0.1", "localhost") for p in ("", f":{port}")}
            if self.headers.get("Host", "").lower() not in hosts or "Origin" in self.headers:
                raise Refuse(403, "local only")
        path = self.path.split("?", 1)[0]
        job = re.fullmatch(r"/v1/parts/([A-Za-z0-9_-]{8,64})(?:/(part_[a-z0-9_]{1,40}\.stl))?", path)
        slot = next((s for s in app.slots.values() if s.path == path), None)
        known = {"/v1/status": "GET", "/v1/findings": "POST", "/v1/ceph": "POST", "/v1/parts": "POST",
                 **{s.path: "POST" for s in app.slots.values()}}
        if job:
            self.route = "/v1/parts/{job}" + ("/{file}" if job[2] else "")
            if method != "GET" and not (method == "DELETE" and not job[2]):
                raise Refuse(405, "method")
        elif path in known:
            self.route = path
            if method != known[path]:
                raise Refuse(405, "method")
        else:
            raise Refuse(404, "not found")
        if path == "/v1/status":
            return 200, app.status()
        user = self._user()
        self.may_drain, self.drain_for = MAX_BODY, 60
        app.limit(user, "all")
        if path == "/v1/ceph":
            return self._picture(user, "ceph", app.ceph, self._place)
        if path == "/v1/findings":
            return self._picture(user, "findings", app.findings, self._look)
        if slot:
            return self._picture(user, slot.name, slot.model, lambda: self._slot(user, slot))
        if not app.jobs:
            raise Refuse(501, "not ready")
        if path == "/v1/parts":
            return self._new_job(user)
        j = app.jobs.get(user, job[1])
        if method == "DELETE":
            app.jobs.remove(job[1])
            return 200, {}
        j["asked"] = time.time()
        if not job[2]:
            return 200, {"state": "waiting" if j["state"] == "receiving" else j["state"],
                         "parts": j["parts"], "missing": j["missing"]}
        if job[2] not in {p["file"] for p in j["parts"]}:
            raise Refuse(404, "not found")
        return 200, pathlib.Path(app.jobs.root, job[1], job[2])

    def _user(self):
        verify = self.server.app.verify
        if not verify:
            return "local"
        kind, _, token = self.headers.get("Authorization", "").partition(" ")
        if kind != "Bearer" or not token or len(token) > 8192:
            raise Refuse(401, "sign in")
        try:
            return verify(token)
        except Exception:
            raise Refuse(401, "sign in")

    def _read(self, limit, seconds):
        if "Content-Length" not in self.headers or not self.unread:
            raise Refuse(411, "length")
        if self.unread > limit:
            raise Refuse(413, "too large")
        end, out = time.monotonic() + seconds, bytearray()
        while self.unread:
            chunk = self.rfile.read1(min(MB, self.unread))
            if not chunk:
                raise Refuse(400, "cut off")
            out += chunk
            self.unread -= len(chunk)
            if time.monotonic() > end:
                raise TimeoutError
        return out

    def _drain(self):
        """Take in what was refused, so the caller gets the answer and not a reset."""
        if self.unread > self.may_drain:
            return
        end = time.monotonic() + self.drain_for
        while self.unread and time.monotonic() < end:
            chunk = self.rfile.read1(min(MB, self.unread))
            if not chunk:
                return
            self.unread -= len(chunk)

    def _picture(self, user, what, model, answer):
        app = self.server.app
        app.limit(user, what)
        if not model:
            raise Refuse(501, "not ready")
        with app.lock:  # one picture at a time for each user: they are big
            if user in app.reading:
                raise Refuse(429, "busy")
            app.reading.add(user)
        try:
            return answer()
        finally:
            app.reading.discard(user)

    def _ask(self):
        """The JSON of a request with one picture."""
        try:
            raw = self._read(MAX_BODY, 60)
            # The body is one small flat object (base64 has none of these). Millions
            # of tiny lists would take thirty times their size in memory.
            if raw.count(b"[") + raw.count(b"{") + raw.count(b",") > 50:
                raise ValueError
            ask = json.loads(raw)
            if isinstance(ask["image"], str):
                return ask
        except (ValueError, KeyError, TypeError, RecursionError):
            pass
        raise Refuse(400, "request")

    def _slot(self, user, slot):
        """A call whose model came later: what it takes, then its checked answer."""
        if slot.name == "teeth":
            ask = self._ask()
            self._modality(slot, ask)
            taken = open_png(ask["image"])
        elif slot.name == "films":
            taken = self._films()
        else:
            try:
                ask = json.loads(self._read(MB, 60))  # small: a job's name, or one visit's words
                word = ask["job" if slot.name == "scan-report" else "text"]
                if not isinstance(word, str) or not word.strip():
                    raise ValueError
            except (ValueError, KeyError, TypeError, RecursionError):
                raise Refuse(400, "request")
            if slot.name == "talk":
                if len(word) > later.MAX_TEXT:
                    raise Refuse(413, "too large")
                taken = word
            else:
                taken = self._finished(user, word)
        if not slot.lock.acquire(timeout=40):
            raise Refuse(503, "busy")
        try:
            return 200, slot.answer(taken)
        finally:
            slot.lock.release()

    def _modality(self, slot, ask):
        said = ask.get("modality")
        if not isinstance(said, str):
            raise Refuse(400, "request")
        if said.strip().lower() not in {m.lower() for m in slot.model.modalities}:
            raise Refuse(422, "modality")

    def _films(self):
        try:
            raw = self._read(MAX_BODY, 60)
            if raw.count(b"[") + raw.count(b"{") + raw.count(b",") > 50:
                raise ValueError
            films = json.loads(raw)["images"]
            if not isinstance(films, list) or not 1 <= len(films) <= later.MAX_FILMS \
                    or not all(isinstance(f, str) for f in films):
                raise ValueError
        except (ValueError, KeyError, TypeError, RecursionError):
            raise Refuse(400, "request")
        del raw
        out, size = [], 0
        for f in films:
            out.append(open_png(f))
            size += out[-1].width * out[-1].height
            if size > later.MAX_FILM_PIXELS:
                raise Refuse(413, "too large")
        return out

    def _finished(self, user, job):
        """The scan and labels of the caller's own finished 3D job."""
        jobs = self.server.app.jobs
        if not jobs:
            raise Refuse(501, "not ready")
        j = jobs.get(user, job)
        if j["state"] != "done" or "geo" not in j:
            raise Refuse(409, "not finished")
        read = lambda name: np.load(os.path.join(jobs.root, job, name))  # not mapped: Windows could not delete it
        return {"scan": read("scan.npy"), "labels": read("labels.npy"), "geo": j["geo"]}

    def _place(self):
        ask, ceph = self._ask(), self.server.app.ceph
        wanted = ask.get("landmarks")
        if not isinstance(wanted, list) or not all(isinstance(w, str) for w in wanted):
            raise Refuse(400, "request")
        picture = open_png(ask["image"])
        if not ceph.lock.acquire(timeout=40):
            raise Refuse(503, "busy")
        try:
            return 200, {"model": ceph.model, "landmarks": ceph.read(picture, wanted)}
        finally:
            ceph.lock.release()

    def _look(self):
        app, ask = self.server.app, self._ask()
        modality = ask.get("modality")
        if not isinstance(modality, str):
            raise Refuse(400, "request")
        # What the app sends for an OPG (RadModality.opg), and the short name.
        if modality.strip().lower() not in ("opg", "panoramic (opg)"):
            raise Refuse(422, "modality")
        picture = open_png(ask["image"])
        try:
            return 200, {"model": app.findings.model, "findings": app.findings.read(picture)}
        except Exception as e:
            if type(e).__name__ == "Busy":  # best/reader.py
                raise Refuse(503, "busy")
            raise

    def _new_job(self, user):
        jobs, self.may_drain = self.server.app.jobs, MAX_SCAN_BODY
        self.server.app.limit(user, "parts")
        geo = geometry(self.headers.get("X-Geometry"))
        if why := jobs.runner.refuse(geo):  # before the scan itself is taken in
            raise Refuse(413 if why == "too large" else 422, why)
        jid = jobs.reserve(user)
        try:
            d = geo["dims"]
            raw = unpack(self._read(MAX_SCAN_BODY, SCAN_SECONDS), d[0] * d[1] * d[2] * 2)
            jobs.submit(jid, np.frombuffer(raw, "<i2").reshape(d[2], d[1], d[0]), geo)
        except BaseException:
            jobs.remove(jid)
            raise
        return 202, {"job": jid}

    def _send(self, status, body):
        """[body] is JSON, or the path of an STL, which is read as it leaves."""
        stl = isinstance(body, pathlib.Path)
        with open(body, "rb") if stl else io.BytesIO(json.dumps(body).encode()) as data:
            size = data.seek(0, os.SEEK_END)
            data.seek(0)
            self.send_response(status)
            self.send_header("Content-Type", "model/stl" if stl else "application/json")
            self.send_header("Content-Length", str(size))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.end_headers()
            # One write would have to finish within the socket timeout, whatever its size.
            end = time.monotonic() + 60 + size / SLOWEST
            while piece := data.read(PIECE):
                if time.monotonic() > end:
                    raise TimeoutError
                self.wfile.write(piece)

    def _log(self, status, start):
        if self.server.quiet:
            return
        print(f"{time.strftime('%Y-%m-%dT%H:%M:%S')} {self.route} {status} "
              f"{(time.monotonic() - start) * 1000:.0f}ms", flush=True)

    # The base class would print the request line and the caller's address.
    def log_message(self, *args):
        pass

    def send_error(self, code, message=None, explain=None):
        self.route = "?"
        try:
            self._send(code, {"error": "request"})
        except OSError:
            pass
        self._log(code, time.monotonic())


class Server(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, address, app, quiet=False):
        self.app, self.quiet, self.slots = app, quiet, threading.BoundedSemaphore(16)
        super().__init__(address, Handler)

    def process_request(self, request, client_address):
        if not self.slots.acquire(blocking=False):  # full: hang up
            return self.shutdown_request(request)
        super().process_request(request, client_address)

    def process_request_thread(self, request, client_address):
        try:
            super().process_request_thread(request, client_address)
        finally:
            self.slots.release()

    def handle_error(self, request, client_address):
        pass  # no traces or addresses in the log


def open_png(text):
    """A grey picture from base64 PNG, kept in memory only."""
    try:
        raw = base64.b64decode(text, validate=True)
    except ValueError:
        raise Refuse(400, "image")
    if len(raw) > MAX_PICTURE:
        raise Refuse(413, "too large")
    try:
        im = Image.open(io.BytesIO(raw), formats=["PNG"])
        if min(im.size) < 32:
            raise Refuse(400, "image")
        if im.width * im.height > MAX_PIXELS:
            raise Refuse(413, "too large")
        im.load()
        if im.mode.startswith("I"):  # 16-bit grey: convert() alone would clip it to white
            return Image.fromarray((np.asarray(im).astype(np.uint32) >> 8).clip(0, 255).astype(np.uint8))
        return im.convert("L")
    except Refuse:
        raise
    except (Image.DecompressionBombError, Image.DecompressionBombWarning):
        raise Refuse(413, "too large")
    except Exception:
        raise Refuse(400, "image")


def main():
    p = argparse.ArgumentParser(description="CruDoc X-ray AI server")
    p.add_argument("--local", action="store_true", help="this PC only (127.0.0.1), no sign-in")
    p.add_argument("--port", type=int, default=int(os.environ.get("PORT") or 8601))
    p.add_argument("--weights", default=os.path.join(HERE, "weights"), help="folder with opg.pt, release.json, ceph.pt and parts.pt")
    p.add_argument("--unproven", action="store_true", help="testing only: also what has not passed its mark, ceph points and 3D parts")
    a = p.parse_args()

    verify = None
    if not a.local:
        project = os.environ.get("XRAY_AI_FIREBASE_PROJECT", "").strip()
        if not project:
            sys.exit("Not started: set XRAY_AI_FIREBASE_PROJECT, or use --local for this PC only.")
        try:
            verify = firebase_verifier(project)
        except ImportError:
            sys.exit("Not started: google-auth is not installed, so sign-in cannot be checked. "
                     "Install requirements.txt, or use --local for this PC only.")

    torch.set_num_threads(min(4, os.cpu_count() or 1))
    findings = open_findings(a.weights, a.unproven)
    ceph = open_ceph(a.weights, a.unproven)
    parts, jobs = open_parts(a.weights, a.unproven), None
    slots = later.empty()  # a model for one of these goes in here: slots["teeth"].model = ...
    if parts:
        jobs = Jobs(parts, keep=slots["scan-report"].model is not None)
        atexit.register(jobs.close)
        signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))

    server = Server(("127.0.0.1" if a.local else "0.0.0.0", a.port), App(verify, findings, jobs, ceph, slots))
    print(f"Listening on port {server.server_address[1]}"
          + (" (this PC only, no sign-in)." if a.local else ", sign-in required."), flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
