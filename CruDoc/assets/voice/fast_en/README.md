# Fast lane model (phones)

`sherpa-onnx-streaming-zipformer-en-20M-2023-02-17`, int8, from the official
release https://github.com/k2-fsa/sherpa-onnx/releases/tag/asr-models
(Apache-2.0). Used by `lib/features/voice/services/fast_lane.dart`.

Files (renamed from `*-epoch-99-avg-1.int8.onnx`):

- `encoder.int8.onnx` (42.8 MB), `decoder.int8.onnx`, `joiner.int8.onnx`
- `tokens.txt`
- `bpe.vocab`: the release has none, but hotwords need it to turn text into
  tokens. Made from the `bpe.model` the model was trained with
  (huggingface.co/desh2608/icefall-asr-librispeech-pruned-transducer-stateless7-streaming-small,
  `data/lang_bpe_500/bpe.model`) with `tool/voice_kws/export_bpe_vocab.py`.

Total about 43.7 MB, bundled in every build.
