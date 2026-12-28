"""Makes a review page for dentists: every spot where the joined system and the set's own marks
disagree, mixed with spots where they agree. The page never says who marked what.

  python -m best.review --data <mopg7> --sets <answers> --system <system.json> --to <folder>

Gives review.html (send this to each dentist, one at a time, and not key.json), and key.json, which
best/settle.py needs to count again with their answers. Public X-rays only."""
import argparse, base64, io, json, pathlib

import numpy as np
from PIL import Image, ImageDraw

from .common import KINDS, RULES, hits, letterbox, load, truth
from .join import again

NAMES = {"missing": "a missing tooth", "crown": "a crown or bridge", "rootCanal": "a root canal filling", "caries": "decay",
         "fractured": "a broken tooth or a root left behind", "impacted": "a wisdom tooth"}
# How a finding is judged, and how many false alarms an X-ray may have (docs/xray_ai_plan.md, section 5; broken teeth: no mark there yet).
JUDGE = {"missing": ("gap", 0.2), "crown": ("point", 0.2), "rootCanal": ("point", 0.2), "caries": ("point", 0.5),
         "fractured": ("point", 0.2), "impacted": ("point", 0.05)}


def cut_at(pairs, room):
    """The lowest score that keeps false alarms within [room]."""
    wrong, cut = 0, 1.0
    for s, right in sorted(pairs, reverse=True):
        wrong += not right
        if wrong > room:
            break
        cut = s
    return cut


def spots(answer, marks, rule, cut):
    """[(picture, box, what)] for one finding: "both", "model" (only it says so) or "marks" (only they do)."""
    out = []
    for i, ((b, s), t) in enumerate(zip(answer, marks)):
        used, order = set(), [r for r in np.argsort(-s, kind="stable") if s[r] >= cut]
        ov = RULES[rule](b, t) if len(b) and len(t) else np.zeros((len(b), len(t)))
        for r in order:
            free = [q for q in range(len(t)) if q not in used and ov[r, q] >= 0.5]
            if free:
                q = max(free, key=lambda q: ov[r, q])
                used.add(q)
                out.append((i, t[q], "both"))
            elif not (rule == "point" and len(t) and ov[r].max() > 0):
                out.append((i, b[r], "model"))
        out += [(i, t[q], "marks") for q in range(len(t)) if q not in used]
    return out


def crop(im, box, side=420):
    """The spot in its surroundings, and the same without the box."""
    w, h = im.size
    x, y = (box[0] + box[2]) / 2 * w, (box[1] + box[3]) / 2 * h
    left, top = int(np.clip(x - side / 2, 0, w - side)), int(np.clip(y - side / 2, 0, h - side))
    part = im.crop((left, top, left + side, top + side)).convert("RGB")
    ImageDraw.Draw(part).rectangle([box[0] * w - left - 4, box[1] * h - top - 4, box[2] * w - left + 4, box[3] * h - top + 4],
                                   outline=(255, 210, 0), width=2)
    f = io.BytesIO()
    part.save(f, "JPEG", quality=80)
    return base64.b64encode(f.getvalue()).decode()


PAGE = """<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>X-ray review</title><style>
:root{color-scheme:dark;accent-color:#ffd200}body{margin:0;background:#14171a;color:#eceff1;font:17px/1.5 system-ui,sans-serif}main{max-width:560px;margin:auto;padding:20px}
h1{font-size:20px;margin:0 0 4px}img{width:100%;border-radius:8px;display:block;background:#000}.q{font-size:21px;margin:14px 0 10px}
.b{display:grid;grid-template-columns:1fr 1fr 1fr;gap:10px}button,input{font:inherit;border-radius:8px;border:1px solid #55606a;padding:12px;background:#222a30;color:inherit}
button:hover,button:focus-visible{background:#33404a;outline:2px solid #ffd200}.on{background:#ffd200;color:#14171a}.row{display:flex;gap:10px;margin-top:12px;flex-wrap:wrap}
progress{width:100%;margin:12px 0 4px}small{color:#aeb8bf}input{width:100%;box-sizing:border-box;margin:8px 0 14px}</style><main id="m"></main><script>
const T=__SPOTS__,K="xray-review-__ID__";let a={},who="",n=0;
try{const s=JSON.parse(localStorage.getItem(K)||"{}");a=s.a||{};who=s.who||""}catch(e){}
const keep=()=>{try{localStorage.setItem(K,JSON.stringify({a,who}))}catch(e){}},m=document.getElementById("m"),done=()=>Object.keys(a).length;
function start(){m.innerHTML=`<h1>X-ray review</h1><p>${T.length} small pictures, about ${Math.max(5,Math.round(T.length*6/60))} minutes. Each has one yellow box and one question. Answer from the picture alone. "Can't tell" is a good answer.</p><p>Please don't talk the pictures over with the other dentists before all of you have finished.</p><label>Your name<input id="w"></label><button id="g">${done()?"Carry on":"Start"}</button>`;
w.value=who;g.onclick=()=>{who=w.value.trim();if(!who){w.focus();return}keep();n=T.findIndex(t=>!(t.id in a));if(n<0)n=T.length;show()}}
function say(v){a[T[n].id]=v;keep();n++;show()}
function show(){if(n>=T.length)return end();const t=T[n],c=a[t.id];m.innerHTML=`<progress max="${T.length}" value="${done()}"></progress><small>${n+1} of ${T.length}</small><img alt="Part of an X-ray with a yellow box" src="data:image/jpeg;base64,${t.im}"><p class="q">Is there <b>${t.q}</b> in the yellow box?</p><div class="b">${[["yes","Yes"],["no","No"],["unsure","Can't tell"]].map(([v,l],i)=>`<button data-v="${v}" class="${c===v?"on":""}">${l} <small>${i+1}</small></button>`).join("")}</div><div class="row"><button id="k">Back</button><button id="e">Save my answers</button></div>`;
m.querySelectorAll("[data-v]").forEach(b=>b.onclick=()=>say(b.dataset.v));k.disabled=!n;k.onclick=()=>{n--;show()};e.onclick=end}
function end(){const left=T.length-done();m.innerHTML=`<h1>${left?left+" left to answer":"All done, thank you"}</h1><p>Press the button and send the file back.${left?" You can carry on later in this browser.":""}</p><div class="row"><button id="d">Download my answers</button><button id="r">Back to the pictures</button></div>`;
r.onclick=()=>{n=Math.min(n,T.length-1);show()};d.onclick=()=>{const l=document.createElement("a");l.href=URL.createObjectURL(new Blob([JSON.stringify({review:"__ID__",who,answers:a},null,1)],{type:"application/json"}));l.download="answers "+who.replace(/[^\\p{L}\\p{N} ]/gu,"")+".json";l.click()}}
addEventListener("keydown",e=>{if(e.target.tagName=="INPUT"||!m.querySelector("[data-v]"))return;const v={1:"yes",2:"no",3:"unsure"}[e.key];if(v)say(v);else if(e.key=="ArrowLeft"&&n){n--;show()}});start()</script></html>"""


def main():
    p = argparse.ArgumentParser()
    for w in ("data", "sets", "system", "to"):
        p.add_argument("--" + w, required=True, type=pathlib.Path)
    p.add_argument("--split", default="test")
    p.add_argument("--same", type=float, default=0.2, help="how many agreed spots to mix in, for each disputed one")
    p.add_argument("--few", type=int, default=0)
    a = p.parse_args()
    s, r = again(json.loads(a.system.read_text())), np.random.default_rng(7)
    tags = [t for ts, _ in s.members.values() for t in ts]
    rows = {x: truth(a.data, x)[:a.few or None] for x in ("val", a.split)}
    sets = {x: {t: load(a.sets / f"{t}_{x}.npz")[:a.few or None] for t in tags} for x in rows}
    key, asked = dict(id=f"{a.split}-1", split=a.split, pictures=len(rows[a.split]), kinds={}, spots={}), []
    for c, kind in enumerate(KINDS):
        rule, room = JUDGE[kind]
        marks = {x: [b[k == c] for _, b, k in rows[x]] for x in rows}
        cut = cut_at(hits(s.answer(sets["val"], s.pick[c], c), marks["val"], rule), room * len(rows["val"]))
        got = spots(s.answer(sets[a.split], s.pick[c], c), marks[a.split], rule, cut)
        apart, both = [g for g in got if g[2] != "both"], [g for g in got if g[2] == "both"]
        mixed = [both[i] for i in r.permutation(len(both))[:round(a.same * len(apart)) + 3]]
        key["kinds"][kind] = dict(cut=cut, **{w: sum(g[2] == w for g in got) for w in ("both", "model", "marks")})
        asked += [(kind, *g) for g in apart + mixed]
    ims, page = {}, []
    for n, at in enumerate(r.permutation(len(asked))):
        kind, i, box, what = asked[at]
        if i not in ims:
            with Image.open(rows[a.split][i][0]) as im:
                ims[i] = letterbox(im, (2400, 1200))
        key["spots"][str(n)] = dict(kind=kind, picture=rows[a.split][i][0].name, box=[round(float(v), 4) for v in box], what=what)
        page.append(dict(id=str(n), q=NAMES[kind], im=crop(ims[i], box)))
    a.to.mkdir(parents=True, exist_ok=True)
    (a.to / "review.html").write_text(PAGE.replace("__SPOTS__", json.dumps(page)).replace("__ID__", key["id"]), encoding="utf-8")
    (a.to / "key.json").write_text(json.dumps(key, indent=1))
    print(f"{len(page)} spots to review;", {k: (v["both"], v["model"], v["marks"]) for k, v in key["kinds"].items()}, "(both, only the model, only the marks)")


if __name__ == "__main__":
    main()
