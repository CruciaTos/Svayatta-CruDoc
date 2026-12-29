# CruDoc X-ray AI

Our own server for reading X-rays, placing ceph points and splitting 3D scans.

**This is a test model. It is not cleared for diagnosing patients.** It only
marks places for a dentist to check, and it misses things. Software that finds
disease on X-rays needs a licence in India before sale
(`../CruDoc/docs/xray_ai_plan.md`, section 10).

## What it can do today

| Part | State |
|---|---|
| Findings on an OPG | missing teeth, crowns, root canals, caries, broken-down teeth, wisdom teeth. No tooth numbers. |
| Ceph points | CephViT (someone else's model). Works, but we have not measured it on our own films. **Only with `--unproven`.** |
| 3D parts | DentalSegmentator (someone else's model): two jaws, upper teeth, lower teeth and nerve canals. We add the pulp spaces, found from the scan itself. No single teeth, sinuses or airway. Looked at on one real scan, never measured. **Only with `--unproven`.** |

Two of MOPG-7's classes are wider than the app's names, so they are sent under
their own words. "Wisdom Teeth" also holds wisdom teeth that are not stuck: it
goes as kind `other` with the label "Wisdom tooth" (`wisdomTooth` in the status
list), and the dentist decides. "Broken Down Teeth" also holds left-over roots:
it goes as `fractured` with the label "Broken-down tooth".

## Run it

The findings model `weights/opg.pt` and the training checkpoint `weights/last.pt`
are in Git LFS and come down only when asked for:

    git lfs pull --include "xray_ai/weights/*" --exclude ""

All commands are run inside `xray_ai/`, with Python 3.11.

Train (needs the graphics card; runs again from the last epoch):

    python train.py --data ../../dental_ai_data/mopg7/data --epochs 90

No graphics card? `kaggle/train.ipynb` does the same on Kaggle, and trains the
tooth number finder too (`START_HERE_SMIT.md` on the branch `feature/dental-xray-ai`, section 2). The server does not
use tooth numbers yet.

`kaggle/best.ipynb` goes further (`best/`): RF-DETR Large at two sizes, missing
teeth from tooth numbers, and all of it joined with our own finders. The server
does not use it yet.

`kaggle/more.ipynb` is the second round (`best/other.py`, `best/final2.py`): both
public sets are taught together. They draw their boxes differently, so what they
do not share is taught under two names, and what a set does not mark (crowns in
PanoraDent) is never taught from it. PanoraDent's checking and test pictures
teach nothing: they show how the models do on X-rays from other hospitals.

`kaggle/heads.ipynb` (`best/both.py`) teaches nothing: it reads the X-rays again and also uses
the answers the second round gives in the other hospitals' way, with one cut-off that keeps the
false alarms within the limit in both places. `kaggle/tips.ipynb` (`best/tips.py`) teaches a
finder of infection at the root tip, from the Hanoi set and PanoraDent.

### The best models in the app (test mode)

`kaggle/release.ipynb` (`best/release.py`) packs the best models as `xray_best.zip`: RF-DETR Large at
two sizes for the six findings, and two more for infection at the root tip, with a cut-off and a verdict
for each finding. `best/same.py` checks that the packed models say what was scored.

On Windows: put the zip in this folder and start `start_test_server.bat`. By hand: unpack it as
`weights/xray_best`, then

    pip install -r requirements-best.txt
    python server.py --local --unproven

When `weights/xray_best` is there, the server uses it instead of `opg.pt`. A finding passes only if it
meets its mark on the test pictures of two places, so without `--unproven` the server sends nothing until
one does. That is on purpose: **no patient's treatment may rest on these answers yet** (plan, sections 5 and 10).

`best/review.py` makes a page for dentists with every spot where the models and
the set's own marks disagree, because the marks have gaps too. `best/settle.py`
counts again with their answers. Send them `review.html`, never `key.json`.

Test once, on the test pictures, for the final numbers:

    python train.py --data ../../dental_ai_data/mopg7/data --test

Calibrate (writes `weights/release.json`). The cut-offs and the confidence come
from the validation pictures; whether a kind passes is then counted on the test
pictures. Do this again after every training run, or the server will not send
findings:

    python calibrate.py --data ../../dental_ai_data/mopg7/data

Run on this PC only, with no sign-in:

    python server.py --local

To also see kinds that have not passed their mark (testing only; the app is
told they are unproven):

    python server.py --local --unproven

This also turns on ceph and 3D parts, if their weights are there:

- **3D parts:** download DentalSegmentator from zenodo.org/records/10829675,
  unpack it, and run `python dentalseg.py <the folder with plans.json and
  fold_0>`. That writes `weights/parts.pt`. nnU-Net is not needed.
- **Ceph:** `python ceph.py <the unpacked CephViT .pt>` writes `weights/ceph.pt`.

A scan of 640 x 640 x 517 voxels took about a minute and a half to split on an
RTX 4050, then about half a minute to turn into surfaces. Without a graphics
card it will most likely run past the server's 15 minutes and fail.

Connect the Windows app (from `CruDoc/`):

    flutter run -d windows --dart-define-from-file=google_desktop_oauth.json --dart-define=XRAY_AI_URL=http://127.0.0.1:8601

With `XRAY_AI_URL` set, the app stops using Gemini for X-rays **and ceph**. If
this server runs without `--unproven`, ceph auto-place says "not ready".

While training is running, set `CUDA_VISIBLE_DEVICES=-1` before calibrating or
serving so they stay off the graphics card.

Checks (CPU, no network):

    python -m unittest test_server test_slots test_train test_kaggle test_best test_together

## What is sent, and when nothing is

`calibrate.py` turns each score into how often it was right on the validation
pictures. That rate is the `confidence` the app gets, never above 0.99, and it
is likely a little high, because those pictures also picked the best epoch.
Below the score where it is right 30% of the time, nothing is sent. Where a
higher cut meets both marks and that one does not, the higher cut is used.

A kind is sent only if it passes its mark from section 5 of the plan on the test
pictures: the low end of the 95% range of the share found must reach the mark,
and the false alarms per X-ray must be within it. Broken teeth have no mark
there, so
they are sent only with `--unproven`. If no kind passes, the server says
findings are not ready; it never answers "0 findings" for a model that is not
looking.

A pass here is a first gate, not the plan's test. The test pictures come from
Bangladesh and are far fewer than the plan asks for. The plan wants a locked set
of Indian X-rays. Do not change anything in the model because of a test result:
the test pictures then stop being a fair test.

## The calls

| Call | Answer |
|---|---|
| `GET /v1/status` | what is ready; no sign-in |
| `POST /v1/findings` `{image, modality}` | `{model, findings}`; OPG only, else 422 |
| `POST /v1/ceph` `{image, landmarks}` | `{model, landmarks}`, or 501 |
| `POST /v1/parts` gzip int16 voxels, `X-Geometry` header | 202 `{job}`, or 501; 413 or 422 for a scan too large or too tilted |
| `GET /v1/parts/<job>` | `{state, parts, missing}`; `missing` names what was looked for and not found |
| `GET /v1/parts/<job>/<file>` | the STL |
| `DELETE /v1/parts/<job>` | removes it |
| `POST /v1/teeth` `{image, modality}` | `{model, teeth}`: outlines and numbers of the teeth. 501 today |
| `POST /v1/films` `{images}` (up to 24) | `{model, films}`: findings on each small X-ray. 501 today |
| `POST /v1/scan-report` `{job}` | `{model, teeth}`: tooth by tooth from a finished 3D job. 501 today |
| `POST /v1/talk` `{text}` | `{model, points}`: what was explained in the visit. 501 today |

Pictures are read in memory and never written to disk. A scan stays in memory
until it is split; the STL files are kept in a private temp folder until the app
deletes them, or for an hour. A job still waiting that nobody has asked about for
2 minutes is dropped. The log holds time, path, status and milliseconds only.

## Slots

The last four calls have no model yet: which one is chosen later. `slots.py`
holds the exact answer of each. To put a model in, give it `.model`,
`.modalities`, `.unproven` and `__call__`, and set it in `server.py`'s `main()`:

    slots["teeth"].model = MyTeeth(...)

It is called with the grey picture (`teeth`), a list of them (`films`), the text
(`talk`), or `{scan, labels, geo}` of a finished 3D job (`scan-report`). Its
answer is checked before it leaves: a bad item is dropped, and an answer of the
wrong shape, or one that skips a film, is refused as a whole. The text for `talk`
must have the patient's name taken out by the app before it is sent. The scan of
a 3D job is kept on disk, for as long as its STL files, only when `scan-report`
has a model.

Before anyone relies on the 3D parts, measure them on scans marked by a dentist.

## Deploying later (not done)

Nothing is deployed, and no Docker image has been written or built.

- A server in Mumbai (`asia-south1`), behind HTTPS.
- The server takes 16 connections at once and gives the headers 10 seconds, but
  it does not limit connections per caller. Put it behind a proxy that does.
- `pip install -r requirements.txt`. These versions have not been installed
  together on a clean machine; `google-auth` has never been installed here at
  all. Check them for security updates first.
- `XRAY_AI_FIREBASE_PROJECT` set to the Firebase project id. Without it, or
  without `google-auth`, the server refuses to start.
- `PORT` if the host sets one (default 8601).
- `weights/opg.pt` (in git, below) and `weights/release.json` (not in git) copied up.
- One instance per model in memory. Jobs live in one instance, so 3D parts need
  a single instance or sticky routing.
- Build the app with `--dart-define=XRAY_AI_URL=https://…`.

## Licence position

- **Data:** MOPG-7, released under CC0 1.0 (public domain). Citation:
  Feroz F., Hasan Md. T., Samapti E. T., Hasan Md. T., Partho S. S.,
  Talukder J., Parvin C. A., Hasan Md Z., Bijoy Md H. I., Samad Md A. (2026).
  *MOPG-7: A Multi-Clinic Dental Panoramic Radiograph Dataset with Expert YOLO
  Labels*, version 1. Mendeley Data. https://doi.org/10.17632/24wytrvtcz.1
- **PanoraDent** (`best/other.py`): Kohinoor, Mohsin, Rahman, Hossain and Sayem
  (2026), CC BY 4.0, doi.org/10.17632/2w8ppb94s4.1. We join neighbouring missing
  teeth into gaps and leave out three pictures. Credit it wherever we use it.
- **RF-DETR Large** (`best/`): Roboflow, Apache 2.0, code and weights,
  github.com/roboflow/rf-detr. Only the Nano to Large sizes: XL and 2XL have
  another licence. Keep its notice with the app.
- **Tooth number data:** Adnan N., 250 OPGs with numbered teeth, CC BY 4.0,
  zenodo.org/records/10538750: the app must name it if that finder is used.
- **Weights:** our own, trained from scratch on that data. No one else's
  weights go into them.
- **Code:** ours, on PyTorch and torchvision (BSD), NumPy (BSD), Pillow
  (MIT-CMU) and google-auth (Apache 2.0).
- **3D:** DentalSegmentator (Dot G. et al., 2024, zenodo.org/records/10829675),
  CC BY 4.0: it may be used commercially with credit, so the app must name it.
- **Ceph:** CephViT (Hou et al., 2026), OpenMDW 1.1. It learned from films whose
  patients agreed to "educational and research" use: ask a lawyer before selling
  with it.

This is our reading, not legal advice.
