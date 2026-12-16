"""Builds the partial-transcript streams the act-early test replays.

1. Writes the corpus lines, speaks them (make_audio.ps1: Heera and Ravi,
   Indian English, plus Zira; normal and fast speed).
2. Runs each clip through the phone's own fast-lane model (sherpa-onnx
   streaming zipformer 20M int8, same decoder, hotwords and 100 ms feed as
   lib/features/voice/services/fast_lane.dart), clean and with background
   noise, and records every partial with the time it appeared.
3. Writes test/voice_eval/fast_partials.json.

Usage (from CruDoc/): python -I tool/voice_eval/run_eval.py <workDir>
"""
import json
import os
import subprocess
import sys
import wave

import numpy as np
import sherpa_onnx

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, HERE)
from corpus import CASES, PATIENTS, SCREENS  # noqa: E402

work = sys.argv[1]
# Optional: another model folder (encoder/decoder/joiner/tokens/bpe.vocab)
# and a name for the output file.
model = sys.argv[2] if len(sys.argv) > 2 else os.path.join(ROOT, "assets", "voice", "fast_en")
tag = sys.argv[3] if len(sys.argv) > 3 else "fast"
os.makedirs(work, exist_ok=True)

lines = os.path.join(work, "lines.tsv")
with open(lines, "w", encoding="utf-8") as f:
    for i, c in enumerate(CASES):
        f.write(f"c{i:03d}\t{c['text']}\n")
audio = os.path.join(work, "wav")
if not os.path.isdir(audio) or not os.listdir(audio):
    subprocess.run(["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass",
                    "-File", os.path.join(HERE, "make_audio.ps1"), lines, audio],
                   check=True)


def clean(s):
    return " ".join("".join(ch if ch.isalpha() or ch == " " else " "
                            for ch in s.upper()).split())


# As voiceHotwords(): verbs and screens, plus patient names (the new part).
hot = {"GO TO", "OPEN", "SHOW ME", "TAKE ME TO", "GO BACK", "ADD PATIENT",
       "NEW PATIENT", "BOOK APPOINTMENT", "NEW APPOINTMENT", "RESCHEDULE",
       "START CONSULTATION", "CALL NEXT PATIENT", "MARK DONE",
       "RECORD PAYMENT", "HELP"}
hot |= {clean(s) for s in SCREENS}
hot |= {clean(p) for p in PATIENTS}
hotwords = "/".join(sorted(h for h in hot if len(h) >= 3))

def pick(kind):
    names = sorted(f for f in os.listdir(model) if f.startswith(kind) and f.endswith(".onnx"))
    # int8 encoder/joiner, float decoder (small, and int8 hurts it).
    want = [f for f in names if (".int8." in f) == (kind != "decoder")]
    return os.path.join(model, (want or names)[0])


rec = sherpa_onnx.OnlineRecognizer.from_transducer(
    encoder=pick("encoder"),
    decoder=pick("decoder"),
    joiner=pick("joiner"),
    tokens=os.path.join(model, "tokens.txt"),
    num_threads=2,
    decoding_method="modified_beam_search",
    max_active_paths=4,
    enable_endpoint_detection=False,
    hotwords_score=2.0,
    modeling_unit="bpe",
    bpe_vocab=os.path.join(model, "bpe.vocab"),
)


def read(path):
    with wave.open(path) as w:
        data = np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16)
    return data.astype(np.float32) / 32768.0


def stream_partials(samples):
    s = rec.create_stream(hotwords=hotwords)
    out, last = [], ""
    for i in range(0, len(samples), 1600):
        s.accept_waveform(16000, samples[i:i + 1600])
        while rec.is_ready(s):
            rec.decode_stream(s)
        t = rec.get_result(s).strip()
        if t != last:
            last = t
            out.append([round((i + 1600) / 16), t])
    s.accept_waveform(16000, np.zeros(6400, dtype=np.float32))
    s.input_finished()
    while rec.is_ready(s):
        rec.decode_stream(s)
    return out, rec.get_result(s).strip()


rng = np.random.default_rng(7)
clips = []
for name in sorted(os.listdir(audio)):
    cid, variant = name[:-4].split("__")
    case = CASES[int(cid[1:])]
    x = read(os.path.join(audio, name))
    # Half a second of room before the words, as a real hold.
    x = np.concatenate([np.zeros(4800, np.float32), x])
    for noise in ("clean", "noisy"):
        y = x
        if noise == "noisy":
            # Clinic hum: about 15 dB below the speech.
            p = np.mean(x[x != 0] ** 2) if np.any(x) else 1e-6
            y = x + rng.normal(0, np.sqrt(p / 31.6), len(x)).astype(np.float32)
        partials, final = stream_partials(y)
        clips.append({"case": int(cid[1:]), "voice": variant, "noise": noise,
                      "ms": round(len(y) / 16), "partials": partials,
                      "final": final})
    print(name, "->", final, flush=True)

dest = os.path.join(ROOT, "test", "voice_eval")
os.makedirs(dest, exist_ok=True)
with open(os.path.join(dest, f"{tag}_partials.json"), "w", encoding="utf-8") as f:
    json.dump({"patients": PATIENTS, "cases": CASES, "clips": clips}, f)
print(len(clips), "clips")
