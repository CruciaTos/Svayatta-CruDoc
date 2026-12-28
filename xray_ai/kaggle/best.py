"""Builds the best finder we can from public X-rays, on Kaggle:

1. our own two finders (trained by run.py; its output is added as an input),
2. missing teeth from the tooth numbers,
3. RF-DETR Large, fine-tuned at two picture sizes, one on each card,
4. all of it joined. Choices are made on val; the test pictures are scored once.

Without a graphics card it rehearses every step on a few pictures.
Never bring a clinic's or patient's X-ray to Kaggle."""
import argparse, importlib.util, json, os, pathlib, shutil, subprocess, sys, threading, time

CODE = pathlib.Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("kaggle_run", CODE / "kaggle" / "run.py")
base = importlib.util.module_from_spec(spec)
spec.loader.exec_module(base)
say = base.say
PACKAGE = "rfdetr[train,augment]==1.14.1"
SIZES = {"wide": (1280, 640), "large": (1664, 832)}
MOST, LEAST = 40, 12  # rounds


def python(words, log, card=None):
    env = dict(os.environ, PYTHONUNBUFFERED="1", PYTORCH_CUDA_ALLOC_CONF="expandable_segments:True")
    if card is not None:
        env["CUDA_VISIBLE_DEVICES"] = str(card)
    p = subprocess.Popen([sys.executable, "-m", *map(str, words)], cwd=CODE, env=env, text=True, errors="replace",
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    log.parent.mkdir(parents=True, exist_ok=True)
    tail = []
    with open(log, "a") as f:
        for line in p.stdout:
            f.write(line)
            tail = [*tail[-25:], line.rstrip()]
            if line.startswith(("round ", "stopped", "out of memory", "train:", "valid:", "our ", "missing", "wide", "large", "val:", "test:")):
                say(f"[{log.stem}] {line.rstrip()}")
    code = p.wait()
    if code not in (0, 3):
        say(f"[{log.stem}] FAILED ({code}):", *tail, sep="\n  ")
    return code


def ours(inputs):
    for f in sorted(inputs.rglob("teeth.pt")):
        if (f.parent / "opg.pt").exists() and (f.parent / base.MARK).exists():
            return f.parent
    raise SystemExit("Our own trained models are not here. Press Add Input, Your Work, and pick the output of "
                     "'CruDoc X-ray training from zero' (version 2). Then run again.")


def plan(name, size, sets, tmp, logs, card, hours, pictures, most=MOST):
    """Finds a batch that fits the card, times it, and says how many rounds fit in the hours."""
    for batch, thrifty in ((4, False), (2, False), (2, True), (1, True)):
        note = tmp / f"probe_{name}.json"
        note.unlink(missing_ok=True)
        words = ["best.detr", "train", "--set", sets, "--size", *size, "--out", tmp / f"probe_{name}", "--batch", batch,
                 "--epochs", 1, "--probe", note]
        code = python([*words, "--thrifty"] if thrifty else words, logs / f"{name}.log", card)
        shutil.rmtree(tmp / f"probe_{name}", ignore_errors=True)
        if code == 0 and note.exists():
            p = json.loads(note.read_text())
            if p["memory"] > 14.2:  # of about 15: a crowded X-ray would tip it over
                continue
            a_round = pictures / batch * p["step"] + 192 / 6 / batch * p["check"] + 25
            rounds = max(LEAST, min(most, int(hours * 3600 / a_round)))
            say(f"{name}: batch {batch}{' (thrifty)' if thrifty else ''}, {p['step']:.2f}s a step, {p['memory']:.1f} GB, "
                f"{a_round / 60:.1f} min a round, so {rounds} rounds, about {rounds * a_round / 3600:.1f} h")
            return batch, thrifty, rounds
        if code not in (0, 3):
            return None
    return None


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--hours", type=float, default=7, help="for the training of RF-DETR")
    p.add_argument("--inputs", type=pathlib.Path, default="/kaggle/input")
    p.add_argument("--out", type=pathlib.Path, default="/kaggle/working/best")
    p.add_argument("--tmp", type=pathlib.Path, default="/tmp/xray")
    p.add_argument("--blank", action="store_true", help="rehearsal without downloads")
    a = p.parse_args()
    a.out.mkdir(parents=True, exist_ok=True)
    a.tmp.mkdir(parents=True, exist_ok=True)
    began, logs, sets = time.time(), a.out / "logs", a.out / "answers"
    if not a.blank:
        mine = ours(a.inputs)
        done = subprocess.run([sys.executable, "-m", "pip", "install", "-q", PACKAGE], capture_output=True, text=True)
        if done.returncode:
            raise SystemExit("Could not install RF-DETR:\n" + done.stderr[-2000:])
    else:
        mine = next(a.inputs.rglob("teeth.pt")).parent
    look = subprocess.run([sys.executable, "-c", "import torch; print(torch.cuda.device_count(), torch.__version__)"],
                          capture_output=True, text=True).stdout.split()
    cards = int(look[0])
    say(f"{cards} graphics card(s), torch {look[1]}, our own models from {mine}")
    data, teeth = base.findings_data(a.inputs, a.tmp), base.teeth_data(a.tmp)
    if not a.blank:
        base.check({"findings": data, "teeth": teeth})
    few = [] if cards else ["--few", 8]
    if python(["best.ours", "--data", data, "--teeth", teeth, "--weights", mine, "--to", sets, *few], logs / "ours.log", 0 if cards else None):
        raise SystemExit("Our own models could not be read. The reason is above.")
    for f in ("gaps.pt", "by_number.json"):
        shutil.copy(sets / f, a.out / f)

    sizes = SIZES if cards else {"wide": (640, 320), "large": (704, 352)}
    if a.blank:
        sizes = {"wide": (256, 128), "large": (320, 160)}

    def work(name, card):
        size, folder, log = sizes[name], a.tmp / f"set_{name}", logs / f"{name}.log"
        if python(["best.detr", "make", "--data", data, "--to", folder, "--size", *size, *few], log):
            return
        if cards:
            got = plan(name, size, folder, a.tmp, logs, card, a.hours, base.PICTURES["train"])
            if not got:
                return say(f"{name}: could not be trained")
            batch, thrifty, rounds = got
        else:
            batch, thrifty, rounds = 2, False, 1
        while True:
            words = ["best.detr", "train", "--set", folder, "--size", *size, "--out", a.tmp / name, "--batch", batch,
                     "--epochs", rounds, "--hours", a.hours, *(["--thrifty"] if thrifty else []),
                     *([] if cards else ["--device", "cpu", "--workers", 0]), *(["--blank"] if a.blank else [])]
            code = python(words, log, card)
            if code == 3 and batch > 1:  # tipped over on a crowded picture: smaller steps, fewer rounds
                batch, rounds = batch // 2, max(LEAST, int(rounds * 0.75))
                say(f"{name}: again with batch {batch}, {rounds} rounds")
                continue
            break
        best = a.tmp / name / "checkpoint_best_total.pth"
        if not best.exists():
            return say(f"{name}: no weights came out")
        shutil.copy(best, a.out / f"{name}.pth")
        for f in ("metrics.csv", "training_config.json"):
            if (a.tmp / name / f).exists():
                shutil.copy(a.tmp / name / f, logs / f"{name}_{f}")
        python(["best.detr", "predict", "--data", data, "--size", *size, "--weights", best, "--to", sets, "--name", name, *few,
                *([] if cards else ["--device", "cpu"])], log, card)

    if cards > 1:
        both = [threading.Thread(target=work, args=(n, c)) for c, n in enumerate(sizes)]
        [t.start() for t in both]
        [t.join() for t in both]
    else:
        [work(n, 0 if cards else None) for n in sizes]
    code = subprocess.run([sys.executable, "-m", "best.final", "--data", str(data), "--sets", str(sets), "--to", str(a.out),
                           *map(str, few)], cwd=CODE).returncode
    trained = [n for n in sizes if (a.out / f"{n}.pth").exists()]
    say(f"\n{'REHEARSAL' if not cards else 'RUN'} {'finished' if not code and len(trained) == len(sizes) else 'HAD PROBLEMS'}: "
        f"trained {trained}, {(time.time() - began) / 3600:.2f} h")


if __name__ == "__main__":
    main()
