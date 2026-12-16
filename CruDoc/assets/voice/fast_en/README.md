# Fast lane model (phones)

`sherpa-onnx-streaming-zipformer-en-2023-06-26` (chunk-16, left-128), from the
official release https://github.com/k2-fsa/sherpa-onnx/releases/tag/asr-models
(Apache-2.0). Used by `lib/features/voice/services/fast_lane.dart`.

Why this one: the earlier 20M model (2023-02-17) lost the first second of
every utterance (the official test wav too, also on sherpa 1.13.8), so "go to
tasks" came out as "S" and "add patient" as "T". This model keeps the first
words.

Files (renamed from `*-epoch-99-avg-1-chunk-16-left-128*.onnx`):

- `encoder.int8.onnx` (70.1 MB), `joiner.int8.onnx` (0.26 MB)
- `decoder.onnx`: the float decoder (2.1 MB); the int8 one is not used
- `tokens.txt`
- `bpe.vocab`: the release has none, but hotwords need it to turn text into
  tokens. Made from the `bpe.model` the model was trained with, with
  `tool/voice_kws/export_bpe_vocab.py` (500 pieces, identical to the old
  model's).

Total about 72.5 MB, bundled in every build. The folder is git-ignored except
this README.
