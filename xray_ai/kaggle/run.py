"""Everything the Kaggle notebook does: gets the X-rays, carries on training both
finders, and stops cleanly before Kaggle's time limit.

Only public data comes here. Never bring a clinic's or patient's X-ray to Kaggle.
The X-rays stay in the temporary folder; only weights and scores are saved."""
import argparse, hashlib, json, os, pathlib, shutil, subprocess, sys, threading, time, urllib.request, zipfile

CODE = pathlib.Path(__file__).resolve().parent.parent  # xray_ai/
REPO = "https://github.com/CruciaTos/Svayatta-CruDoc.git"
MOPG = ("https://data.mendeley.com/public-files/datasets/24wytrvtcz/files/"
        "76f4d130-4d38-4e46-b250-40d7cadff7e6/file_downloaded",
        "014a803cc256ae00efd0314c4eb6691d9d4fa58f42d85cf42d140420e7d36daa")
NUMBERED = ("https://github.com/Niihhaa/Dataset.git", "4ac91db17fa21c9e823d3c144c68723cfb382238")
EPOCHS = {"findings": 90, "teeth": 400}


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


def stored(pointer, to):
    """A big file of our own repo (Git LFS), from its small pointer file."""
    lines = dict(l.split(" ", 1) for l in pointer.read_text().splitlines() if " " in l)
    sha, size = lines["oid"].removeprefix("sha256:"), int(lines["size"])
    ask = urllib.request.Request(REPO + "/info/lfs/objects/batch", method="POST", headers={
        "Accept": "application/vnd.git-lfs+json", "Content-Type": "application/vnd.git-lfs+json"},
        data=json.dumps(dict(operation="download", transfers=["basic"], objects=[dict(oid=sha, size=size)])).encode())
    try:
        with urllib.request.urlopen(ask, timeout=60) as r:
            got = json.load(r)["objects"][0]["actions"]["download"]
    except (OSError, KeyError) as e:
        raise SystemExit(f"GitHub did not hand over {to.name} ({e}). Its monthly limit for big files may be "
                         "used up. Upload last.pt and opg.pt as a private Kaggle dataset, add it as an input "
                         "and run again.")
    return fetch(urllib.request.Request(got["href"], headers=got.get("header", {})), to, sha)


def round_of(file):
    import torch
    return torch.load(file, map_location="cpu", weights_only=True)["epoch"]


def weights(inputs, out):
    """The furthest weights we have: from an earlier run added as an input, or from the repo."""
    out.mkdir(parents=True, exist_ok=True)
    for last, others in (("last.pt", ("opg.pt", "scores.json", "release.json")), ("teeth_last.pt", ("teeth.pt", "teeth_scores.json"))):
        found = sorted(((round_of(f), str(f)) for f in [out / last, *inputs.rglob(last)] if f.exists()), reverse=True)
        if found:
            at = pathlib.Path(found[0][1])
            say(f"{last}: carrying on after round {found[0][0] + 1}, from {at.parent}")
            if at.parent != out:
                for name in (last, *others):
                    if (at.parent / name).exists():
                        shutil.copy(at.parent / name, out / name)
        elif last == "last.pt":
            for name in (last, "opg.pt"):
                say(f"{name}: from our GitHub repo")
                stored(CODE / "weights" / name, out / name)
    if not (out / "opg.pt").exists():
        raise SystemExit("last.pt is here but opg.pt is not. Put both in the input and run again.")


def findings_data(inputs, tmp):
    """The folder with MOPG-7's images and annotations."""
    for root in (inputs, tmp / "mopg7"):
        for f in root.rglob("instances_train.json"):
            if (f.parent.parent / "images" / "train").exists():
                return f.parent.parent
    say("MOPG-7: downloading 1.6 GB")
    z = fetch(MOPG[0], tmp / "mopg7.zip", MOPG[1])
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
    return w if find == "findings" else [*w, "--check", 10, "--start", out / "opg.pt"]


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
    if not cards:
        raise SystemExit("No graphics card. In the notebook: Settings, Accelerator, GPU T4 x2. Then run again.")
    say(f"{cards} graphics card(s): {torch.cuda.get_device_name(0)}")
    weights(a.inputs, a.out)
    data = {"findings": findings_data(a.inputs, a.tmp), "teeth": teeth_data(a.tmp)}
    epochs = dict(zip(("findings", "teeth"), a.rounds))

    def work(find, card, hours):
        python(train_words(find, data[find], a.out, hours, epochs[find]), a.out / f"{find}.log", card)

    if cards > 1:  # one finder on each card, together
        both = [threading.Thread(target=work, args=(f, n, left())) for n, f in enumerate(epochs)]
        [t.start() for t in both]
        [t.join() for t in both]
    else:
        work("findings", 0, left() * 0.7)
        work("teeth", 0, left())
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
