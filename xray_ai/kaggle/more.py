"""Second round, on Kaggle: teaches RF-DETR Large with MOPG-7 and PanoraDent together, finishes it
off on MOPG-7, joins it with the first round, and tests before and after, at home and on
X-rays from other hospitals.

Inputs: the outputs of "CruDoc X-ray training from zero" and "CruDoc X-ray best model", and the
private dataset with PanoraDent. Without a graphics card it rehearses on a few pictures.
Never bring a clinic's or patient's X-ray to Kaggle."""
import argparse, importlib.util, json, pathlib, shutil, subprocess, sys, threading, time, zipfile

CODE = pathlib.Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("kaggle_best", CODE / "kaggle" / "best.py")
first = importlib.util.module_from_spec(spec)
spec.loader.exec_module(first)
base, say, python = first.base, first.say, first.python
MOST, FINISH = 24, 8  # rounds with both sets, then with MOPG-7 alone


def earlier(inputs):
    """The first round's folder: its models, its answers and how it joined them."""
    for f in sorted(inputs.rglob("system.json")):
        if (f.parent / "gaps.pt").exists() and (f.parent / "answers" / "own_test.npz").exists():
            return f.parent
    raise SystemExit("The first round is not here. Press Add Input, Your Work, and pick the output of 'CruDoc X-ray best model'.")


def other(inputs, tmp):
    """PanoraDent, put in the folders of MOPG-7."""
    made = tmp / "other"
    if (made / "annotations" / "instances_test.json").exists():
        return made
    src = next((f.parent.parent for f in inputs.rglob("split_train_valid_test.csv")), None)
    if not src:
        z = next(inputs.rglob("PanoraDent*.zip"), None)
        if not z:
            raise SystemExit("PanoraDent is not here. Press Add Input, Your Work, Datasets, and pick it.")
        src = tmp / "panoradent"
        with zipfile.ZipFile(z) as f:
            f.extractall(src)
    subprocess.run([sys.executable, "-m", "best.other", "--from", str(src), "--to", str(made)], cwd=CODE, check=True)
    return made


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--hours", type=float, default=5, help="for the training with both sets")
    p.add_argument("--inputs", type=pathlib.Path, default="/kaggle/input")
    p.add_argument("--out", type=pathlib.Path, default="/kaggle/working/more")
    p.add_argument("--tmp", type=pathlib.Path, default="/tmp/xray")
    p.add_argument("--blank", action="store_true", help="rehearsal without downloads")
    a = p.parse_args()
    a.out.mkdir(parents=True, exist_ok=True)
    a.tmp.mkdir(parents=True, exist_ok=True)
    began, logs, sets, there = time.time(), a.out / "logs", a.out / "answers", a.out / "answers_other"
    before = earlier(a.inputs)
    if not a.blank:
        mine = first.ours(a.inputs)
        done = subprocess.run([sys.executable, "-m", "pip", "install", "-q", first.PACKAGE], capture_output=True, text=True)
        if done.returncode:
            raise SystemExit("Could not install RF-DETR:\n" + done.stderr[-2000:])
    else:
        mine = next(a.inputs.rglob("teeth.pt")).parent
    look = subprocess.run([sys.executable, "-c", "import torch; print(torch.cuda.device_count(), torch.__version__)"],
                          capture_output=True, text=True).stdout.split()
    cards = int(look[0])
    say(f"{cards} graphics card(s), torch {look[1]}, first round from {before}")
    new = other(a.inputs, a.tmp)
    data = base.findings_data(a.inputs, a.tmp)
    count = lambda d, s: len(json.loads((d / "annotations" / f"instances_{s}.json").read_text())["images"])
    say(f"to learn from: {count(data, 'train')} + {count(new, 'train')} pictures")
    shutil.copytree(before / "answers", sets, dirs_exist_ok=True)
    few, cpu = ([], []) if cards else (["--few", 8], ["--device", "cpu"])
    if python(["best.outside", "--data", new, "--weights", mine, "--gaps", before / "gaps.pt", "--to", there, *few], logs / "ours.log",
              0 if cards else None):
        raise SystemExit("Our own models could not be read. The reason is above.")
    sizes = first.SIZES if cards else {"wide": (640, 320), "large": (704, 352)}
    if a.blank:
        sizes = {"wide": (256, 128), "large": (320, 160)}

    def answer(name, weights, card, log):
        for folder, to in ((data, sets), (new, there)):
            if name in sizes and to == sets and cards:
                continue  # the first round's answers at home are already here
            python(["best.detr", "predict", "--data", folder, "--size", *sizes[name.rstrip("2")], "--weights", weights, "--to", to,
                    "--name", name, *few, *cpu], log, card)

    def teach(name, folder, to, rounds, batch, thrifty, log, card, *more):
        while True:
            code = python(["best.detr", "train", "--set", folder, "--size", *sizes[name], "--out", to, "--batch", batch, "--epochs", rounds,
                           *(["--thrifty"] if thrifty else []), *more, *([] if cards else ["--device", "cpu", "--workers", 0])], log, card)
            if code == 3 and batch > 1:
                batch, rounds = batch // 2, max(4, int(rounds * 0.75))
                say(f"{name}: again with batch {batch}, {rounds} rounds")
                continue
            best = to / "checkpoint_best_total.pth"
            return best if best.exists() else None

    def work(name, card):
        log, both, alone = logs / f"{name}.log", a.tmp / f"both_{name}", a.tmp / f"alone_{name}"
        answer(name, before / f"{name}.pth", card, log)
        for to, more in ((both, ["--also", new]), (alone, ["--more"])):
            if python(["best.detr", "make", "--data", data, "--to", to, "--size", *sizes[name], *more, *few], log):
                return
        batch, thrifty, rounds, finish = 2, False, 1, 1
        if cards:
            got = first.plan(name, sizes[name], both, a.tmp, logs, card, a.hours, count(data, "train") + count(new, "train"), MOST)
            if not got:
                return say(f"{name}: could not be trained")
            (batch, thrifty, rounds), finish = got, FINISH
        blank = ["--blank"] if a.blank else []
        best = teach(name, both, a.tmp / name, rounds, batch, thrifty, log, card, "--hours", a.hours, *blank)
        if not best:
            return say(f"{name}: no weights came out")
        shutil.copy(best, a.out / f"{name}_both.pth")
        say(f"{name}: finishing off on MOPG-7")
        end = teach(name, alone, a.tmp / f"{name}_end", finish, batch, thrifty, log, card, "--hours", 2, "--start", best, "--speed", 0.3) or best
        shutil.copy(end, a.out / f"{name}2.pth")
        answer(f"{name}2", end, card, log)

    if cards > 1:
        both = [threading.Thread(target=work, args=(n, c)) for c, n in enumerate(sizes)]
        [t.start() for t in both]
        [t.join() for t in both]
    else:
        [work(n, 0 if cards else None) for n in sizes]
    code = subprocess.run([sys.executable, "-m", "best.final2", "--data", str(data), "--sets", str(sets), "--other", str(new), "--others", str(there),
                           "--before", str(before / "system.json"), "--to", str(a.out), *map(str, few)], cwd=CODE).returncode
    shutil.copy(before / "gaps.pt", a.out / "gaps.pt")
    trained = [n for n in sizes if (a.out / f"{n}2.pth").exists()]
    say(f"\n{'REHEARSAL' if not cards else 'RUN'} {'finished' if not code and len(trained) == len(sizes) else 'HAD PROBLEMS'}: "
        f"trained {trained}, {(time.time() - began) / 3600:.2f} h")


if __name__ == "__main__":
    main()
