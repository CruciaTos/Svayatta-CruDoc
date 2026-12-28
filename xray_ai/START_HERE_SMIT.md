# Dental X-ray AI: start here

Branch: `feature/dental-xray-ai`. Snapshot of 27 December 2026.

**Do not merge this branch into `main`.** Every push to `main` goes to users, this code is not reviewed, and the data does not belong there. Move finished code over in its own pull request.

**The repo is public.** Never add clinic or patient X-rays, passwords or keys here.

## 1. Get the code and only the data you need

GitHub limits large-file downloads each month, so nothing big comes down by itself (`.lfsconfig`). The first set is enough for training.

    git clone -b feature/dental-xray-ai --single-branch https://github.com/CruciaTos/Svayatta-CruDoc.git
    cd Svayatta-CruDoc
    git lfs pull --include "dental_ai_data/mopg7/*,xray_ai/weights/*" --exclude ""

Unpack `dental_ai_data/mopg7/MOPG-7.zip` into `dental_ai_data/mopg7/data` (it then holds `images`, `annotations` and `labels_yolo`).

## 2. Carry on training

### On Kaggle (no graphics card needed)

Import `xray_ai/kaggle/train.ipynb` at kaggle.com (Create, Notebook, File, Import), keep it **private**, and follow the notes at its top. It trains two models side by side:

- **Findings:** from zero, 150 rounds. It does not use the weights in `weights/`.
- **Tooth numbers:** 400 rounds, starting from our new findings model after its 15th round. It marks each tooth with its number, so missing teeth can be worked out from the gaps. It learns from 228 of the 250 pictures in `aku_250`; `prepare_teeth.py` lists the other 22, whose numbers a dentist should correct.

Only public X-rays go there. Never bring a clinic's X-ray to Kaggle.

### On your own PC

Use Python 3.11, an NVIDIA card, and the packages in `requirements.txt`. From `xray_ai/`:

    python train.py --data ../dental_ai_data/mopg7/data --epochs 90 --batch 8 >> runs/log.txt

For tooth numbers, unpack `aku_250/Dataset-v1.zip` **outside this repo**, because it shows patients' names, then:

    python prepare_teeth.py --from <the unpacked folder> --to cache/teeth
    python train.py --find teeth --data cache/teeth --epochs 400 --check 10 --batch 8 --start weights/opg.pt

It carries on from `weights/last.pt`. Training was stopped after round 11 of 90. Use a smaller `--batch` if the card runs out of memory. `heat.py` pauses the work at 80 C; the limit is 84 C.

Score on the checking pictures after round 11 (AP50, higher is better, 1 is perfect):

| Finding | Score |
|---|---|
| Wisdom teeth | 0.911 |
| Crowns | 0.901 |
| Broken-down teeth | 0.629 |
| Root canals | 0.568 |
| Decay | 0.536 |
| Missing teeth | 0.259 |
| Average | 0.634 |

Look at missing teeth first.

When training ends, run these once, in this order. Do not tune anything to the test pictures.

    python train.py --data ../dental_ai_data/mopg7/data --test
    python calibrate.py --data ../dental_ai_data/mopg7/data

Then `python -m unittest test_server test_train test_kaggle`, and `python server.py --local` to try it. `README.md` explains the server and how to connect the app.

## 3. The data

| Folder | What it is | Size | Licence |
|---|---|---|---|
| `mopg7` | 1,941 marked OPGs, used now | 1.6 GB | CC0, [source](https://doi.org/10.17632/24wytrvtcz.1) |
| `asuncion_598` | 598 OPGs, for tooth numbers. The outlines are a [separate set](https://humansintheloop.org/resources/datasets/teeth-segmentation-dataset/), not here | 482 MB | CC BY 4.0, [source](https://zenodo.org/records/4457648) |
| `aku_250` | 250 OPGs with numbered teeth. **About 90 show the patient's name and date.** `prepare_teeth.py` blanks them; never share the originals | 532 MB | CC BY 4.0, [source](https://zenodo.org/records/10538750) |
| `rct_pearl` | Small X-rays of root canal fillings | 180 MB | CC BY 4.0, [source](https://zenodo.org/records/24033967) |
| `dental_segmentator` | Ready model: jaws, teeth and nerve in 3D scans | 230 MB | CC BY 4.0, [source](https://zenodo.org/records/10829675) |
| `cephvit` | Ready model: 29 ceph points | 977 MB | OpenMDW 1.1, [source](https://huggingface.co/nlm-dir/CephViT). Its patients agreed to education and research, so ask a lawyer before paid use |

CC BY sets need their makers credited wherever we use them. The files are unchanged copies; `asuncion_598/opgs_598.zip` was only renamed. `mopg7` trains the findings and `aku_250` the tooth numbers; the rest is not used yet.

## 4. What is not finished

- `dentalseg.py` (3D scan model) is half written and switched off in `server.py`.
- `ceph.py` loads its model but has not been checked on real ceph films. Make its weights file with `unpack_ceph.mjs` and then `ceph.py`; the key is in `dental_ai_data/cephvit/README.md`.
- The app's new report filters, bone loss grades, visit report, implant list, implant warnings and airway tools are unfinished and not reviewed. The app code compiles.
- Nothing here has been tried with Indian X-rays or in a clinic. The plan and pass marks are in `CruDoc/docs/xray_ai_plan.md`.
