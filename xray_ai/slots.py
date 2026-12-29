"""The calls whose AI model is chosen later. See README.md, "Slots".

A slot knows its path and the exact answer the app gets. A model is put in with
`Slot.model`; until then the call says 501 and the status None, never "nothing found".

A model is any object with
  .model (its name), .modalities (list), .unproven (True until measured by us)
  __call__(what the slot takes) -> dict, checked here before it leaves
"""
import math, re, threading

MAX_ITEMS = 60           # teeth, or findings on one picture or tooth
MAX_LABEL = 60
MAX_OUTLINE = 400
MAX_FILMS = 24
MAX_FILM_PIXELS = 80_000_000  # all the films of one request together
MAX_TEXT = 60_000        # characters
TOPICS = ("problem", "options", "risks", "cost", "aftercare")
TEETH = {f"{q}{n}" for q in range(1, 9) for n in range(1, 9 if q < 5 else 6)}


class Bad(ValueError):
    """An item that is left out."""


def number(v):
    if type(v) not in (int, float) and not hasattr(v, "dtype"):
        raise Bad("number")
    try:
        v = float(v)
    except (TypeError, ValueError, OverflowError):
        raise Bad("number")
    if not math.isfinite(v):
        raise Bad("number")
    return v


def part(v):
    """A place in the picture, 0..1."""
    return round(min(1.0, max(0.0, number(v))), 4)


def sure(v):
    return round(min(0.99, max(0.0, number(v))), 3)  # never "certain"


def fdi(v):
    if not isinstance(v, str) or v not in TEETH:
        raise Bad("tooth")
    return v


def box(v):
    if not isinstance(v, (list, tuple)) or len(v) != 4:
        raise Bad("box")
    x, y, w, h = map(number, v)
    left, top, right, bottom = part(x), part(y), part(x + w), part(y + h)
    if w <= 0 or h <= 0 or right <= left or bottom <= top:
        raise Bad("box")
    return [left, top, round(right - left, 4), round(bottom - top, 4)]


def outline(v):
    """Points round the thing; none at all is fine, the box is always there."""
    if v is None or v == []:
        return []
    if not isinstance(v, (list, tuple)) or not 3 <= len(v) <= MAX_OUTLINE:
        raise Bad("outline")
    if any(not isinstance(p, (list, tuple)) or len(p) != 2 for p in v):
        raise Bad("outline")
    return [[part(x), part(y)] for x, y in v]


def named(f):
    """What a finding is called."""
    kind, label = f.get("kind"), f.get("label") or ""
    if not isinstance(kind, str) or not re.fullmatch(r"[A-Za-z]{2,40}", kind) or not isinstance(label, str):
        raise Bad("kind")
    return {"kind": kind, "label": " ".join(label.split())[:MAX_LABEL]}


def each(items, one):
    """[one] of every item, without the bad ones. Not a list at all is the model's fault."""
    if not isinstance(items, (list, tuple)):
        raise ValueError("not a list")
    out = []
    for item in items:
        try:
            if not isinstance(item, dict):
                raise Bad("item")
            out.append(one(item))
        except Bad:
            pass
    return out


def surest(items):
    return sorted(items, key=lambda i: -i["confidence"])[:MAX_ITEMS]


def tooth_shape(t):
    return {"tooth": fdi(t.get("tooth")), "box": box(t.get("box")),
            "outline": outline(t.get("outline")), "confidence": sure(t.get("confidence"))}


def film_finding(f):
    # A finding between two teeth, or on a film where they cannot be told, has no number.
    return {**named(f), "tooth": fdi(f["tooth"]) if f.get("tooth") else "",
            "confidence": sure(f.get("confidence")), "box": box(f.get("box")), "outline": outline(f.get("outline"))}


def scan_tooth(t):
    out = {"tooth": fdi(t.get("tooth")), "missing": t.get("missing")}
    if type(out["missing"]) is not bool:
        raise Bad("missing")

    def count(v, most):
        if v is None:
            return None
        n = number(v)
        if n != int(n) or not 1 <= n <= most:
            raise Bad("count")
        return int(n)

    if out["missing"]:  # nothing can be said about a tooth that is not there
        return {**out, "roots": None, "canals": None, "findings": [], "lesion_mm3": None}
    size = t.get("lesion_mm3")
    if size is not None:
        size = round(number(size), 1)
        if size <= 0:
            raise Bad("size")
    found = each(t.get("findings", []), lambda f: {**named(f), "confidence": sure(f.get("confidence"))})
    return {**out, "roots": count(t.get("roots"), 5), "canals": count(t.get("canals"), 8),
            "findings": surest(found), "lesion_mm3": size}


def check_teeth(answer, _):
    seen = {}
    for t in surest(each(answer["teeth"], tooth_shape)):
        seen.setdefault(t["tooth"], t)  # the surer one comes first
    return {"teeth": sorted(seen.values(), key=lambda t: t["tooth"])}


def check_films(answer, films):
    if not isinstance(answer["films"], (list, tuple)):
        raise ValueError("not a list")
    by = {}
    for f in answer["films"]:
        # Findings on the wrong film are worse than none: this must be exact.
        if not isinstance(f, dict) or type(f.get("image")) is not int or not 0 <= f["image"] < len(films) \
                or f["image"] in by:
            raise ValueError("film")
        by[f["image"]] = surest(each(f.get("findings"), film_finding))
    if len(by) != len(films):  # a film that was not read must not look clean
        raise ValueError("film left out")
    return {"films": [{"image": i, "findings": by[i]} for i in sorted(by)]}


def check_scan(answer, _):
    seen, unclear = {}, set()
    for t in each(answer["teeth"], scan_tooth):
        if seen.setdefault(t["tooth"], t) != t:  # two different answers: we do not know
            unclear.add(t["tooth"])
    return {"teeth": [seen[k] for k in sorted(seen) if k not in unclear]}


def check_talk(answer, text):
    spoken, by = " ".join(text.split()), {}

    def one(p):
        quote = " ".join(p["quote"].split()) if isinstance(p.get("quote"), str) else ""
        # Only what can be shown word for word counts as said, and one word shows nothing.
        return {"topic": p.get("topic"), "said": p.get("said") is True and " " in quote and quote in spoken,
                "quote": quote}

    for p in each(answer["points"], one):
        if p["said"] and p["topic"] in TOPICS:
            by.setdefault(p["topic"], p)
    return {"points": [by.get(t, {"topic": t, "said": False, "quote": ""}) for t in TOPICS]}


class Slot:
    def __init__(self, name, check, model=None):
        self.name, self.path, self.check, self.model = name, f"/v1/{name}", check, model
        self.lock = threading.Lock()

    def status(self):
        if not self.model:
            return None
        s = {"model": self.model.model, "modalities": list(self.model.modalities)}
        if self.model.unproven:
            s["unproven"] = True
        return s

    def answer(self, taken):
        """The model's answer to [taken], checked. ValueError when it makes no sense."""
        got = self.model(taken)
        try:
            return {"model": self.model.model, **self.check(got, taken)}
        except (KeyError, TypeError, AttributeError) as e:
            raise ValueError("answer") from e


def empty():
    """Every slot, with no model in it."""
    return {name: Slot(name, check) for name, check in (
        ("teeth", check_teeth), ("films", check_films), ("scan-report", check_scan), ("talk", check_talk))}
