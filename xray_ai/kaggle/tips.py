"""Third round, on Kaggle: teaches RF-DETR Large to find infection at the root tip (best/tips.py),
at two picture sizes, one on each card. The test pictures are scored once, at the end.

Inputs: the private datasets with the Hanoi set and with PanoraDent. Without a graphics card it
rehearses on a few pictures. Never bring a clinic's or patient's X-ray to Kaggle."""
import argparse, importlib.util, json, pathlib, shutil, subprocess, sys, threading, time

CODE = pathlib.Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("kaggle_best", CODE / "kaggle" / "best.py")
first = importlib.util.module_from_spec(spec)
spec.loader.exec_module(first)
say, python = first.say, first.python
MOST, SPLITS = 16, ["val", "test", "far_val", "far"]


def sources(inputs):
    """(the folder of the Hanoi set, the folder of PanoraDent)"""
    pd = next((f.parent for f in inputs.rglob("data.yaml") if (f.parent / "splits" / "train.txt").exists()), None)
    marks = next(inputs.rglob("*.xml"), None)
    if not pd or not marks:
        raise SystemExit("Press Add Input, Your Work, Datasets, and pick " + ("PanoraDent." if not pd else "the Hanoi set."))
    top = marks.parent  # the highest folder with the marks in it that does not hold PanoraDent too
    while top.parent != inputs and top.parent not in pd.parents:
        top = top.parent
    return top, pd


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--hours", type=float, default=6, help="for the training")
    p.add_argument("--inputs", type=pathlib.Path, default="/kaggle/input")
    p.add_argument("--out", type=pathlib.Path, default="/kaggle/working/tips")
    p.add_argument("--tmp", type=pathlib.Path, default="/tmp/xray_tips")
    p.add_argument("--blank", action="store_true", help="rehearsal without downloads")
    a = p.parse_args()
    began, logs, sets, data = time.time(), a.out / "logs", a.out / "answers", a.tmp / "data"
    [f.mkdir(parents=True, exist_ok=True) for f in (sets, a.tmp)]
    home, away = sources(a.inputs)
    if not a.blank:
        done = subprocess.run([sys.executable, "-m", "pip", "install", "-q", first.PACKAGE], capture_output=True, text=True)
        if done.returncode:
            raise SystemExit("Could not install RF-DETR:\n" + done.stderr[-2000:])
    cards = int(subprocess.run([sys.executable, "-c", "import torch; print(torch.cuda.device_count())"], capture_output=True, text=True).stdout)
    say(f"{cards} graphics card(s); Hanoi from {home}, PanoraDent from {away}")
    if not data.exists():
        subprocess.run([sys.executable, "-m", "best.tips", "make", "--hanoi", str(home), "--panoradent", str(away), "--to", str(data)], cwd=CODE, check=True)
    count = len(json.loads((data / "annotations" / "instances_train.json").read_text())["images"])
    sizes = first.SIZES if cards else {"wide": (256, 128), "large": (320, 160)}
    few, cpu = ([], []) if cards else (["--few", 8], ["--device", "cpu"])

    def work(name, card):
        log, folder = logs / f"{name}.log", a.tmp / f"set_{name}"
        if python(["best.detr", "make", "--data", data, "--to", folder, "--size", *sizes[name], *few], log):
            return
        batch, thrifty, rounds = first.plan(name, sizes[name], folder, a.tmp, logs, card, a.hours, count, MOST) or (0, 0, 0) if cards else (2, False, 1)
        while batch:
            code = python(["best.detr", "train", "--set", folder, "--size", *sizes[name], "--out", a.tmp / name, "--batch", batch, "--epochs", rounds,
                           "--hours", a.hours, *(["--thrifty"] if thrifty else []), *(["--workers", 0] if not cards else []), *cpu,
                           *(["--blank"] if a.blank else [])], log, card)
            if code != 3 or batch == 1:
                break
            batch, rounds = batch // 2, max(4, int(rounds * 0.75))
        best = a.tmp / name / "checkpoint_best_total.pth"
        if not best.exists():
            return say(f"{name}: no weights came out")
        shutil.copy(best, a.out / f"tips_{name}.pth")
        python(["best.detr", "predict", "--data", data, "--size", *sizes[name], "--weights", best, "--to", sets, "--name", name,
                "--splits", *SPLITS, *few, *cpu], log, card)

    if cards > 1:
        both = [threading.Thread(target=work, args=(n, c)) for c, n in enumerate(sizes)]
        [t.start() for t in both]
        [t.join() for t in both]
    else:
        [work(n, 0 if cards else None) for n in sizes]
    trained = [n for n in sizes if (sets / f"{n}_mirror_far.npz").exists()]
    if trained:
        subprocess.run([sys.executable, "-m", "best.tips", "score", "--data", str(data), "--sets", str(sets), "--names", *trained, "--to", str(a.out)], cwd=CODE, check=True)
    say(f"\n{'RUN' if cards else 'REHEARSAL'} {'finished' if len(trained) == len(sizes) else 'HAD PROBLEMS'}: trained {trained}, {(time.time() - began) / 3600:.2f} h")


if __name__ == "__main__":
    main()
