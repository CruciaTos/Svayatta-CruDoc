"""On Kaggle: reads the X-rays again with the second round's models, this time keeping their second
answers, and joins those in (best/both.py). Teaches nothing: about half an hour on the cards.

Inputs: the outputs of "CruDoc X-ray best model" and "CruDoc X-ray second round", and PanoraDent.
Never bring a clinic's or patient's X-ray to Kaggle."""
import argparse, importlib.util, pathlib, subprocess, sys, threading, time

CODE = pathlib.Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("kaggle_more", CODE / "kaggle" / "more.py")
more = importlib.util.module_from_spec(spec)
spec.loader.exec_module(more)
first, base, say, python = more.first, more.base, more.say, more.python


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--inputs", type=pathlib.Path, default="/kaggle/input")
    p.add_argument("--out", type=pathlib.Path, default="/kaggle/working/heads")
    p.add_argument("--tmp", type=pathlib.Path, default="/tmp/xray")
    p.add_argument("--blank", action="store_true", help="rehearsal without downloads")
    a = p.parse_args()
    began, own = time.time(), a.out / "own"
    [f.mkdir(parents=True, exist_ok=True) for f in (own, a.tmp)]
    second = next((f.parent for f in a.inputs.rglob("system.json") if (f.parent / "answers_other").exists()), None)
    if not second:
        raise SystemExit("Press Add Input, Your Work, and pick the output of 'CruDoc X-ray second round'.")
    if not a.blank:
        done = subprocess.run([sys.executable, "-m", "pip", "install", "-q", first.PACKAGE], capture_output=True, text=True)
        if done.returncode:
            raise SystemExit("Could not install RF-DETR:\n" + done.stderr[-2000:])
    cards = int(subprocess.run([sys.executable, "-c", "import torch; print(torch.cuda.device_count())"], capture_output=True, text=True).stdout)
    say(f"{cards} graphics card(s), second round from {second}")
    places = {"home": base.findings_data(a.inputs, a.tmp), "other": more.other(a.inputs, a.tmp)}
    sizes = {"wide": (256, 128), "large": (320, 160)} if a.blank else first.SIZES if cards else {"wide": (640, 320), "large": (704, 352)}
    few, cpu = ([], []) if cards else (["--few", 8], ["--device", "cpu"])

    def work(size, card):
        for n in (f"{size}2", f"{size}_both"):
            if (second / f"{n}.pth").exists():
                for w, d in places.items():
                    python(["best.detr", "predict", "--more", "--data", d, "--size", *sizes[size], "--weights", second / f"{n}.pth", "--to", own,
                            "--name", f"{w}_{n}", *few, *cpu], a.out / "logs" / f"{size}.log", card)

    both = [threading.Thread(target=work, args=(n, c if cards else None)) for c, n in enumerate(sizes)]
    for t in both:
        t.start()
        if cards < 2:
            t.join()
    [t.join() for t in both]
    code = subprocess.run([sys.executable, "-m", "best.both", "--data", str(places["home"]), "--sets", str(second / "answers"), "--other", str(places["other"]),
                           "--others", str(second / "answers_other"), "--own", str(own), "--system", str(second / "system.json"), "--to", str(a.out),
                           *map(str, few)], cwd=CODE).returncode
    say(f"\n{'RUN' if cards else 'REHEARSAL'} {'HAD PROBLEMS' if code else 'finished'}, {(time.time() - began) / 3600:.2f} h")
    sys.exit(code)


if __name__ == "__main__":
    main()
