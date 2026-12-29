"""On Kaggle: packs the best models for the app's server (best/release.py) as one zip.

Inputs: the output of "CruDoc X-ray second round", the output with the root-tip models (the
folder tips), PanoraDent and the Hanoi set. Teaches nothing: about an hour.
Never bring a clinic's or patient's X-ray to Kaggle."""
import argparse, importlib.util, json, pathlib, subprocess, sys, threading, time, zipfile

CODE = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(CODE))


def part(name):
    spec = importlib.util.spec_from_file_location(f"kaggle_{name}", CODE / "kaggle" / f"{name}.py")
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


more, tips = part("more"), part("tips")
first, base, say, python = more.first, more.base, more.say, more.python


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--inputs", type=pathlib.Path, default="/kaggle/input")
    p.add_argument("--out", type=pathlib.Path, default="/kaggle/working")
    p.add_argument("--tmp", type=pathlib.Path, default="/tmp/xray")
    p.add_argument("--blank", action="store_true", help="rehearsal without downloads")
    a = p.parse_args()
    began, own, pack = time.time(), a.tmp / "own", a.tmp / "xray_best"
    [f.mkdir(parents=True, exist_ok=True) for f in (own, a.out)]
    second = next((f.parent for f in a.inputs.rglob("wide2.pth")), None)
    tip = next((f.parent for f in a.inputs.rglob("tips_wide.pth")), None)
    if not second or not tip:
        raise SystemExit("Press Add Input, Your Work, and pick the output with " + ("the second round." if not second else "the root-tip models."))
    if not a.blank:
        done = subprocess.run([sys.executable, "-m", "pip", "install", "-q", first.PACKAGE], capture_output=True, text=True)
        if done.returncode:
            raise SystemExit("Could not install RF-DETR:\n" + done.stderr[-2000:])
    cards = int(subprocess.run([sys.executable, "-c", "import torch; print(torch.cuda.device_count())"], capture_output=True, text=True).stdout)
    say(f"{cards} graphics card(s), second round from {second}, root tips from {tip}")
    home, away = tips.sources(a.inputs)
    data, places = a.tmp / "tipdata", {"home": base.findings_data(a.inputs, a.tmp), "other": more.other(a.inputs, a.tmp)}
    if not data.exists():
        subprocess.run([sys.executable, "-m", "best.tips", "make", "--hanoi", str(home), "--panoradent", str(away), "--to", str(data)], cwd=CODE, check=True)
    sizes = {"wide": (256, 128), "large": (320, 160)} if a.blank else first.SIZES
    few, cpu = ([], []) if cards else (["--few", 8], ["--device", "cpu"])

    def work(size, card):
        for w, d in places.items():
            python(["best.detr", "predict", "--more", "--data", d, "--size", *sizes[size], "--weights", second / f"{size}2.pth",
                    "--to", own, "--name", f"{w}_{size}2", *few, *cpu], a.out / "logs" / f"{size}.log", card)

    both = [threading.Thread(target=work, args=(n, c if cards else None)) for c, n in enumerate(sizes)]
    for t in both:
        t.start()
        if cards < 2:
            t.join()
    [t.join() for t in both]
    weights = [f"{n}={f}" for n, f in (("wide2", second / "wide2.pth"), ("large2", second / "large2.pth"),
                                       ("tips_wide", tip / "tips_wide.pth"), ("tips_large", tip / "tips_large.pth"))]
    subprocess.run([sys.executable, "-m", "best.release", "--data", str(places["home"]), "--other", str(places["other"]), "--sets", str(own),
                    "--tips", str(data), "--tipsets", str(tip / "answers"), "--weights", *weights, "--to", str(pack), *map(str, few)], cwd=CODE, check=True)
    if a.blank:  # the small sizes of the rehearsal
        j = json.loads((pack / "release_best.json").read_text())
        for n, w in j["nets"].items():
            w["size"] = list(sizes["wide" if "wide" in n else "large"])
        (pack / "release_best.json").write_text(json.dumps(j))
    subprocess.run([sys.executable, "-m", "best.same", "--release", str(pack), "--data", str(places["home"]), "--sets", str(own),
                    "--tips", str(data), "--tipsets", str(tip / "answers")], cwd=CODE, check=True)
    with zipfile.ZipFile(a.out / "xray_best.zip", "w", zipfile.ZIP_STORED) as z:
        for f in sorted(pack.iterdir()):
            z.write(f, f"xray_best/{f.name}")
    say(f"\nRelease finished: xray_best.zip, {(a.out / 'xray_best.zip').stat().st_size / 1e6:.0f} MB, {(time.time() - began) / 3600:.2f} h")


if __name__ == "__main__":
    main()
