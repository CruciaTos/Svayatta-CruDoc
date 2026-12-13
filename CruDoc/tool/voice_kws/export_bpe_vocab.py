"""Writes bpe.vocab ("piece<TAB>score" per line) from a SentencePiece bpe.model.

sherpa-onnx needs bpe.vocab to turn hotwords (plain text) into tokens at run
time (OnlineModelConfig.modelingUnit = 'bpe' + bpeVocab). The streaming
zipformer-en-20M release has no bpe.vocab; its training repo
(desh2608/icefall-asr-librispeech-pruned-transducer-stateless7-streaming-small,
data/lang_bpe_500/bpe.model) has the model it was trained with. This reads the
protobuf directly, so no sentencepiece install is needed.

    python -I export_bpe_vocab.py bpe.model bpe.vocab [tokens.txt]

With tokens.txt (the model's own token list) it also checks that every token
is a piece of bpe.model.
"""
import struct
import sys


def varint(b, i):
    n = shift = 0
    while True:
        c = b[i]
        i += 1
        n |= (c & 0x7F) << shift
        if c < 0x80:
            return n, i
        shift += 7


def fields(b):
    i = 0
    while i < len(b):
        key, i = varint(b, i)
        field, wire = key >> 3, key & 7
        if wire == 0:
            v, i = varint(b, i)
        elif wire == 1:
            v, i = b[i:i + 8], i + 8
        elif wire == 2:
            n, i = varint(b, i)
            v, i = b[i:i + n], i + n
        elif wire == 5:
            v, i = b[i:i + 4], i + 4
        else:
            raise ValueError("unsupported wire type")
        yield field, v


def pieces(model):
    for field, v in fields(model):
        if field != 1:  # ModelProto.pieces
            continue
        piece, score = "", 0.0
        for f, x in fields(v):
            if f == 1:
                piece = x.decode("utf-8")
            elif f == 2:
                score = struct.unpack("<f", x)[0]
        yield piece, score


def main():
    model = open(sys.argv[1], "rb").read()
    out = list(pieces(model))
    with open(sys.argv[2], "w", encoding="utf-8", newline="\n") as f:
        for piece, score in out:
            f.write(f"{piece}\t{score:g}\n")
    print(f"{len(out)} pieces")
    if len(sys.argv) > 3:
        known = {p for p, _ in out}
        toks = [l.split()[0] for l in open(sys.argv[3], encoding="utf-8") if l.strip()]
        missing = [t for t in toks if t not in known and not t.startswith("<")]
        print("tokens not in bpe.model:", missing or "none")


main()
