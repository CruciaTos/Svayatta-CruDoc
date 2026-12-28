"""Counts again with the dentists' answers to best/review.py.

  python -m best.settle --key key.json answers1.json answers2.json answers3.json

A spot is real when more dentists say yes than no. A tie, or "can't tell" from most, stays open and is
counted both ways, so the result is a range. Spots both sides agreed on are only a sample: they show
how often even agreed spots are doubted, and are not changed."""
import argparse, collections, json, pathlib


def verdict(votes):
    yes, no, unsure = (votes.count(v) for v in ("yes", "no", "unsure"))
    return "open" if yes == no or unsure > yes + no else "yes" if yes > no else "no"


def settle(key, sheets):
    """{finding: found and false alarms, before and after (worst, best)}."""
    said = {n: verdict([s["answers"][n] for s in sheets if n in s["answers"]]) for n in key["spots"]}
    out = {}
    for kind, k in key["kinds"].items():
        n = collections.Counter((v["what"], said[i]) for i, v in key["spots"].items() if v["kind"] == kind)
        ends = []
        for good in (False, True):  # the open ones all against the model, then all for it
            real = n["model", "yes"] + good * n["model", "open"]
            gone = n["marks", "no"] + good * n["marks", "open"]
            found, missed, wrong = k["both"] + real, k["marks"] - gone, k["model"] - real
            ends.append((round(found / max(found + missed, 1), 3), round(wrong / key["pictures"], 3)))
        out[kind] = dict(before=(round(k["both"] / max(k["both"] + k["marks"], 1), 3), round(k["model"] / key["pictures"], 3)),
                         worst=ends[0], best=ends[1], doubted=(n["both", "no"], sum(n["both", v] for v in ("yes", "no", "open"))))
    return out


def alike(sheets):
    """How often two dentists gave the same answer, over all pairs."""
    pairs = [(x["answers"][n], y["answers"][n]) for i, x in enumerate(sheets) for y in sheets[:i] for n in x["answers"] if n in y["answers"]]
    return round(sum(p == q for p, q in pairs) / len(pairs), 3) if pairs else None


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--key", required=True, type=pathlib.Path)
    p.add_argument("answers", nargs="+", type=pathlib.Path)
    a = p.parse_args()
    key = json.loads(a.key.read_text())
    sheets = [json.loads(f.read_text(encoding="utf-8")) for f in a.answers]
    if any(s["review"] != key["id"] for s in sheets):
        raise SystemExit("These answers belong to another review.")
    for s in sheets:
        print(f"{s['who']}: {len(s['answers'])} of {len(key['spots'])} answered")
    print("two dentists agree:", alike(sheets))
    for kind, r in settle(key, sheets).items():
        print(f"{kind:10s} found, false alarms: before {r['before']}  after {r['worst']} to {r['best']}  agreed spots doubted {r['doubted'][0]} of {r['doubted'][1]}")


if __name__ == "__main__":
    main()
