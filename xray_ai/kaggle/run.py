"""Everything the Kaggle notebook does: gets the X-rays, trains both finders from
zero, and stops cleanly before Kaggle's time limit. Run again with its saved output
as an input, it carries on. No one's earlier weights are used, ours in weights/ included.

Without a graphics card it only checks the X-rays, to find problems before the queue.

Only public data comes here. Never bring a clinic's or patient's X-ray to Kaggle.
The X-rays stay in the temporary folder; only weights and scores are saved."""
import argparse, hashlib, json, os, pathlib, shutil, subprocess, sys, threading, time, urllib.request, zipfile

CODE = pathlib.Path(__file__).resolve().parent.parent  # xray_ai/
REPO = "https://github.com/CruciaTos/Svayatta-CruDoc.git"
# MOPG-7 (CC0), from our own copy: its first home, data.mendeley.com, refuses Kaggle.
MOPG = ("014a803cc256ae00efd0314c4eb6691d9d4fa58f42d85cf42d140420e7d36daa", 1595370013)
PICTURES = {"train": 1551, "val": 192, "test": 198}
NUMBERED = ("https://github.com/Niihhaa/Dataset.git", "4ac91db17fa21c9e823d3c144c68723cfb382238")
EPOCHS = {"findings": 150, "teeth": 400}
HEAD_START = 15  # the tooth finder begins from the findings finder after this many rounds
MARK = "from_zero.txt"  # in the weights folder: these weights began here, from nothing


def say(*words):
    print(*words, flush=True)


def fetch(request, to, sha):
    """Downloads one file and checks that it is exactly the one we expect."""
    to.parent.mkdir(parents=True, exist_ok=True)
    for attempt in range(3):
        try:
            mark, part = hashlib.sha256(), to.with_suffix(".part")
            with urllib.request.urlopen(request, timeout=120) as r, open(part, "wb") as f:
                while block := r.read(1 << 22):
                    mark.update(block)
                    f.write(block)
            if mark.hexdigest() != sha:
                raise OSError("the file is not the one we expect")
            part.replace(to)
            return to
        except OSError as e:
            say(f"  download failed ({e}), try {attempt + 1} of 3")
            time.sleep(5 * (attempt + 1))
    raise SystemExit(f"Could not download {to.name}. Is Internet switched on in the notebook's settings?")


def stored(sha, size, to):
    """A big file of our own repo (Git LFS)."""
    ask = urllib.request.Request(REPO + "/info/lfs/objects/batch", method="POST", headers={
        "Accept": "application/vnd.git-lfs+json", "Content-Type": "application/vnd.git-lfs+json"},
        data=json.dumps(dict(operation="download", transfers=["basic"], objects=[dict(oid=sha, size=size)])).encode())
    try:
        with urllib.request.urlopen(ask, timeout=60) as r:
            got = json.load(r)["objects"][0]["actions"]["download"]
    except (OSError, KeyError) as e:
        raise SystemExit(f"GitHub did not hand over {to.name} ({e}). Its monthly limit for big files may be "
                         "used up. Upload MOPG-7.zip as a private Kaggle dataset, add it as an input "
                         "and run again.")
    return fetch(urllib.request.Request(got["href"], headers=got.get("header", {})), to, sha)


def round_of(file):
    import torch
    return torch.load(file, map_location="cpu", weights_only=True)["epoch"]


def weights(inputs, out):
    """Brings over the furthest weights of an earlier run of this notebook, if one was
    added as an input. Only weights that carry our mark: anything else is left alone."""
    out.mkdir(parents=True, exist_ok=True)
    ours = [f.parent for f in inputs.rglob(MARK)]
    for last, others in (("last.pt", ("opg.pt", "scores.json", "release.json", "findings.log")),
                         ("teeth_last.pt", ("teeth.pt", "teeth_scores.json", "teeth.log"))):
        found = sorted((round_of(d / last), str(d)) for d in ours if (d / last).exists())
        if found:
            at, d = found[-1]
            say(f"{last}: carrying on after round {at + 1}")
            for name in (last, *others):
                if (pathlib.Path(d) / name).exists():
                    shutil.copy(pathlib.Path(d) / name, out / name)
        else:
            say(f"{last}: starting from zero")
    (out / MARK).write_text("Trained from zero by xray_ai/kaggle/run.py\n")


def findings_data(inputs, tmp):
    """The folder with MOPG-7's images and annotations."""
    for root in (inputs, tmp / "mopg7"):
        for f in root.rglob("instances_train.json"):
            if (f.parent.parent / "images" / "train").exists():
                return f.parent.parent
    say("MOPG-7: downloading 1.6 GB")
    z = stored(*MOPG, tmp / "mopg7.zip")
    with zipfile.ZipFile(z) as f:
        f.extractall(tmp / "mopg7")
    z.unlink()
    return next((tmp / "mopg7").rglob("instances_train.json")).parent.parent


def teeth_data(tmp):
    made, raw = tmp / "teeth", tmp / "numbered"
    if not (made / "annotations" / "instances_train.json").exists():
        say("Numbered teeth: downloading 0.6 GB")
        subprocess.run(["git", "init", "-q", str(raw)], check=True)
        subprocess.run(["git", "-C", str(raw), "fetch", "-q", "--depth", "1", *NUMBERED], check=True)
        subprocess.run(["git", "-C", str(raw), "checkout", "-q", "FETCH_HEAD"], check=True)
        subprocess.run([sys.executable, "prepare_teeth.py", "--from", str(raw), "--to", str(made)], cwd=CODE, check=True)
        shutil.rmtree(raw)  # these still show patients' names
    return made


def python(words, log, card=None):
    """Runs one of our scripts, showing and keeping what it prints. True if it went well."""
    env = dict(os.environ, PYTHONUNBUFFERED="1")
    if card is not None:
        env["CUDA_VISIBLE_DEVICES"] = str(card)
    p = subprocess.Popen([sys.executable, *map(str, words)], cwd=CODE, env=env, text=True,
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    with open(log, "a") as f:
        for line in p.stdout:
            say(f"[{log.stem}] {line.rstrip()}")
            f.write(line)
            f.flush()
    return p.wait() == 0


def train_words(find, data, out, hours, epochs):
    w = ["train.py", "--find", find, "--data", data, "--epochs", epochs, "--batch", 8, "--out", out,
         "--hours", round(hours, 3), "--no-cooling"]
    return w if find == "findings" else [*w, "--check", 10]


def head_start(out, tmp, busy, rounds=HEAD_START, nap=20):
    """Waits for our own findings finder to know X-rays a little, and takes a copy to
    begin the tooth finder from: 184 pictures are few to learn from nothing. [busy]
    says whether the findings are still in training. None if there is nothing to take."""
    copy = tmp / "begin.pt"
    while True:
        over = not busy()
        try:
            shutil.copy(out / "opg.pt", copy)
            if round_of(copy) + 1 >= rounds or over:
                return copy
        except Exception:  # not there yet, or being written this moment
            if over:
                return None
        time.sleep(nap)


def check(data):
    """Counts the X-rays and their marks, and opens one of each set."""
    from PIL import Image
    for find, folder in data.items():
        for split in ("train", "val", "test"):
            j = json.loads((folder / "annotations" / f"instances_{split}.json").read_text(encoding="utf-8"))
            files = [folder / "images" / split / pathlib.Path(i["file_name"]).name for i in j["images"]]
            gone = [f.name for f in files if not f.exists()]
            if gone or not files or (find == "findings" and len(files) != PICTURES[split]):
                raise SystemExit(f"{find} {split}: {len(files)} pictures listed, {len(gone)} of them not there")
            with Image.open(files[0]) as im:
                im.load()
            say(f"{find} {split}: {len(files)} pictures, {len(j['annotations'])} marks")


def finish(find, data, out, epochs):
    """The test pictures, once, when all rounds are done. True if done."""
    last, scores = (("last.pt", "scores.json") if find == "findings" else ("teeth_last.pt", "teeth_scores.json"))
    if not (out / last).exists() or round_of(out / last) < epochs - 1:
        return False
    if (out / scores).exists():
        return True
    log = out / f"{find}.log"
    ok = python(["train.py", "--find", find, "--data", data, "--out", out, "--test", "--no-cooling"], log)
    if ok and find == "findings":
        ok = python(["calibrate.py", "--data", data, "--weights", out], log)
    return ok


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--hours", type=float, default=11, help="Kaggle stops a run at 12")
    p.add_argument("--inputs", type=pathlib.Path, default="/kaggle/input")
    p.add_argument("--out", type=pathlib.Path, default="/kaggle/working/weights")
    p.add_argument("--tmp", type=pathlib.Path, default="/tmp/xray")
    p.add_argument("--rounds", type=int, nargs=2, default=[EPOCHS["findings"], EPOCHS["teeth"]])
    a = p.parse_args()
    began = time.time()
    left = lambda: a.hours - (time.time() - began) / 3600 - 0.25  # a quarter hour for the tests
    import torch
    cards = torch.cuda.device_count()
    say(f"{cards} graphics card(s)" + (f": {torch.cuda.get_device_name(0)}" if cards else ""))
    data = {"findings": findings_data(a.inputs, a.tmp), "teeth": teeth_data(a.tmp)}
    check(data)
    if not cards:
        say("\nThe X-rays are fine. No graphics card, so no training: choose Settings, Accelerator, "
            "GPU T4 x2, and run again.")
        return
    weights(a.inputs, a.out)
    epochs = dict(zip(("findings", "teeth"), a.rounds))

    def work(find, card, hours, start=None):
        words = train_words(find, data[find], a.out, hours, epochs[find])
        python([*words, "--start", start] if start else words, a.out / f"{find}.log", card)

    def teeth(card, busy):
        fresh = not (a.out / "teeth_last.pt").exists()
        start = head_start(a.out, a.tmp, busy, min(HEAD_START, epochs["findings"])) if fresh else None
        work("teeth", card, left(), start)

    if cards > 1:  # one finder on each card
        first = threading.Thread(target=work, args=("findings", 0, left()))
        second = threading.Thread(target=teeth, args=(1, first.is_alive))
        first.start()
        second.start()
        first.join()
        second.join()
    else:
        work("findings", 0, left() * 0.7)
        teeth(0, lambda: False)
    done = {f: finish(f, data[f], a.out, epochs[f]) for f in epochs}

    say("\n" + "=" * 60)
    for f, ok in done.items():
        last = a.out / ("last.pt" if f == "findings" else "teeth_last.pt")
        at = round_of(last) + 1 if last.exists() else 0
        say(f"{f}: {'finished' if ok else 'NOT finished'}, round {at} of {epochs[f]}")
    if not all(done.values()):
        say("To go on: add this notebook's saved output as an input (Add Input, Your Work), then Save Version again.")
        say("If a log above ends in an error, send it instead.")
    scores(a.out)


def scores(out):
    if (out / "scores.json").exists():
        t = json.loads((out / "scores.json").read_text())["test"]
        say("\nFindings, on the test pictures")
        for k, v in t.items():
            say(f"  {k:10s} score {v['ap50']:.2f}   found {v['found']:.0%}   right {v['right']:.0%}")
    if (out / "teeth_scores.json").exists():
        s = json.loads((out / "teeth_scores.json").read_text())
        t = [v for v in s["test"].values() if v["n"]]
        say(f"\nTooth numbers, on the test pictures\n  score {sum(v['ap50'] for v in t) / len(t):.2f}")
        g = s["gaps"]
        say(f"  missing teeth worked out from them: found {g['found']:.0%} of {g['missing']}, "
            f"{g['false_alarms']:.1f} false alarms per X-ray")


if __name__ == "__main__":
    main()
