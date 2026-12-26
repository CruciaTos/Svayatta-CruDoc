# Plan: build what Diagnocat has and we don't

Date: 26 December 2026. Status: proposal. Nothing here is built or deployed. Background: `diagnocat_comparison.md`.

## 1. The plan in short

1. **Replace Gemini with our own dental models**, only for reading X-rays and placing ceph points. The chatbot and everything else stay on Gemini.
2. **Build the tooth-by-tooth report first.** It needs no AI. Every problem a dentist marks in it can become training data, if the patient agrees.
3. **Then teach the AI in order of difficulty:** existing dental work, then jaws and nerve in 3D scans, then disease.
4. **Nothing is shown to dentists until it passes a test on Indian X-rays** (section 5).

**What decides the accuracy is the number of X-rays that dentists have marked well**, more than which model we pick. That is the slow part, so it should start first.

## 2. What replaces Gemini

| Option | Verdict | Why |
|---|---|---|
| Claude, GPT, Qwen, MedGemma | **No** | Not accurate enough. On the one dental test we found, Claude and Qwen scored well below Gemini. OpenAI says its service is not meant for diagnosis. |
| Free dental models from the internet | **No** | Most were trained on pictures that ban paid use, or need a paid licence. |
| **Our own model** | **Yes, main route** | We own it, it can run in India, and it improves with our own X-rays. |
| **Buying: Better Diagnostics** | **Ask for a quote** | US-cleared for decay, root infection and bone level on small X-rays and bitewings, and made to plug into clinic software. Not cleared for OPG. We found no India price or licence, and its website was down when we checked. |
| Buying: Medecro (India) | Second quote only | Covers OPG and RVG. Its terms take permanent rights over uploaded pictures; that must be removed first. |

**Why ask about buying:** we found no free bitewing set we may use in a paid product. Buying could cover small X-rays while we build our own.

(Claude wrote this plan, and Claude is one of the options above, so have someone else check that comparison.)

## 3. Everything we are missing

Sizes compare the parts with each other: S, M, L, XL.

### X-rays and report

| Diagnocat feature | How we build it | Needs AI? | Size | Stage |
|---|---|---|---|---|
| Colour chart and one card per tooth | New report screen on top of our chart | No | L | 1 |
| Signed PDF with marked pictures; simple patient picture | Extend our report PDF | No | M | 1 |
| Finds missing teeth, crowns, root canals, impacted and broken teeth | Our OPG model | Yes | L | 3 |
| Finds fillings and implants | Same model, more marked pictures | Yes | M | 3 |
| Tooth numbers | Same model. We found no free set with hand-checked numbers, so we mark our own | Yes | L | 3 |
| Fills the whole chart from one X-ray | One review screen, saved once | Uses the above | M | 3 |
| Root infection, decay | Second model that looks closely at each tooth | Yes | XL | 5 |
| Bone loss in mm | Stage 1: dentist clicks two points, the app measures. Stage 5: AI places the points | Later | L | 1, 5 |
| Root canal quality | Measure from the filling's end to the root tip | Yes | L | 5 |
| Gaps in fillings, tartar, overhangs and other small findings | Added one by one, once we have enough marked examples | Yes | L | 6 |

### 3D scans

| Diagnocat feature | How we build it | Needs AI? | Size | Stage |
|---|---|---|---|---|
| Separates jaws and teeth, traces the nerve | DentalSegmentator, a free model we may use. Tested on 123 scans from Indian clinics | Yes, ready-made | M | 4 |
| STL export | From the separated parts | No | S | 4 |
| Joins a mouth scan to the CBCT | Dentist picks 3 matching points, the app lines them up | No | M | 4 |
| Jaw joint views | Dentist marks both joints, the app cuts the slices | No | S | 4 |
| Each tooth separate, with its number | Train on our own marked scans | Yes | L | 6 |
| Root infection in 3D | Train on our own marked scans | Yes | XL | 6 |
| Missed canals | First a guided view with a checklist. AI later, since the evidence is weak | Later | M | 4, 6 |
| Sinus, airway | Measuring is simple once the area is marked | Partly | M | 6 |
| Ortho report | Our ceph analysis, with our own model for the points | Partly | L | 6 |
| Crown shape for implant planning | Copy the matching tooth from the other side | No | M | 6 |
| Surgical guide | Built from the implant plan, tested on printed models | No | XL | 6, last |
| Gum depth from CBCT | Bone level only. We found no proof that the depth reading works | Partly | XL | 6 |

### Added 27 December 2026

A second check of their website found more that we had missed. The full list and the build order are in `diagnocat_comparison.md`, section 4a. Eight of its groups need no trained AI and can start before the models are ready.

## 4. How we get good accuracy

1. **Test set first, locked away.** Indian X-rays from several clinics and at least 3 makes of machine. Never used for training.
2. **Three dentists mark each test picture** without seeing the AI or each other. An oral radiologist settles differences.
3. **Use a stronger check where possible.** If the same patient has a CBCT, use it to check root infection on the OPG.
4. **Two steps, not one.** Find and number the teeth, then look at each tooth up close. We compare this with a single step and keep the better one.
5. **Learn from Indian X-rays.** In one study, a model trained in Berlin scored 54 at home and only 33 in Lucknow. Adding Lucknow pictures raised it to 46.
6. **A separate cut-off for each problem,** never one 50% rule. Unsure findings show in yellow as "suspicious".
7. **Unlabelled Indian X-rays help too.** The model can study them before it learns from the marked ones.
8. **Dentists' corrections train the next version.** A quick "accept" doesn't count as proof; a sample is checked again.
9. **Every new version repeats the locked test.** If any finding gets clearly worse, it is not released.
10. **Then test it with dentists:** the same X-rays with and without AI, counting false alarms too. In one study AI helped dentists find more early decay, but false alarms rose from about 4% to 15%.

### How many pictures

| For | Our planning guess |
|---|---|
| Training, each X-ray type | 3,000 to 5,000 marked pictures, free sets included |
| Training, CBCT | 300 to 600 marked scans |
| Test, each X-ray type | About 500 pictures, with 300 to 400 examples of each problem |
| Test, jaws and nerve | About 50 scans |

The training numbers are estimates. We add pictures until accuracy stops improving.

**The 200 X-ray test we planned earlier is a good first look, but it can't prove these marks.**

## 5. Pass marks

These are our proposals. **The dentists and the regulatory consultant should confirm them.** "Found" is the share of real problems the AI must catch.

### X-rays

| Finding | Picture | Found, at least | False alarms per X-ray, at most | US-cleared products reach |
|---|---|---|---|---|
| Tooth number right | OPG | 97% | n/a | Not compared |
| Missing, filling, crown, implant, root canal | OPG | 95% each | 0.2 each | Diagnocat: 99% for fillings and crowns |
| Impacted wisdom tooth | OPG | 95% | 0.05 | 99% |
| Bone loss | OPG | 85% | Set with dentists | 92% |
| Root infection | OPG | 75% | 0.3 | 82% |
| Decay | OPG | 70% | 0.5 | 77% |
| Root infection | Small X-ray | 77% | 0.3 | 77% to 88% |
| Decay | Small X-ray | 75% | 0.2 | 79% |
| Decay | Bitewing | 75% | 0.3 | 77% |
| Bone level | Bitewing / small X-ray | Within 0.55 / 0.6 mm on average | n/a | 0.51 / 0.57 mm |

**To pass safely, aim about 5 points higher.** A model that only just reaches 75% can easily fail the test by chance.

**Two honest limits:**

- Even cleared products miss about 1 in 4 cases of decay. Nobody can promise 95% for disease.
- On an OPG, dentists themselves found only 46% of the root infections that a CBCT showed. We should not promise more than the picture can show.

### 3D scans

| Part | Pass mark |
|---|---|
| Lower jaw / upper jaw | 95% / 90% overlap with the dentist's outline |
| Nerve | Typical error 0.5 mm or less, and any part over 2 mm off must be flagged |
| Separate teeth | 93% overlap, 95% of numbers right (close to the best published research) |
| Root infection | 80% found, 90% right on healthy teeth |
| Joining a mouth scan | 0.3 mm average on the crowns, 0.5 mm at separate check points |
| STL | 0.25 mm average |
| Ceph points | 1.5 mm average, 85% within 2 mm |
| Root canal filling length | Within 0.5 mm |
| Airway | Volume within 10%, narrowest area within 15% |
| Surgical guide, on printed models | 3 degrees, 1 mm at entry, 1.5 mm at the tip |

The dentist always confirms the nerve before planning an implant.

## 6. Stages

| Stage | We build | Done when |
|---|---|---|
| **1. Foundation, no AI** | Take Gemini out of X-ray and ceph reading. Tooth-by-tooth report, hand marking, bone ruler, patient picture. Separate consent for training. Fix the edit, reject and report faults listed in the comparison. | Dentists use it with real patients |
| **2. Collect and mark** (starts with stage 1) | Marking guide, marking tool, locked test set | Test set finished, and dentists agree well enough with each other |
| **3. Fill the chart** | First OPG model, in this order: crowns, impacted, root canals, broken teeth, then missing, fillings, implants, tooth numbers | Each finding passes section 5. Any that fails stays hidden |
| **4. 3D scans** | Jaws, nerve, STL, mouth scan joining, jaw joint views, missed canal checklist | Passes on real dental scans |
| **5. Disease** | Root infection, decay, bone loss, root canal quality | Passes section 5 and the test with dentists; licence settled |
| **6. The rest** | Separate teeth in 3D, 3D disease, sinus, airway, ortho report, crown shape, small findings, surgical guide last | Each passes its own mark |

Stage 4 does not depend on stage 3, so two people could work on them together.

### What to expect from the first OPG model

The makers of our main free set published these results with a similar model, on their own pictures:

| Finding | Score out of 1 |
|---|---|
| Crowns | About 0.95 |
| Wisdom teeth | 0.74 to 0.97 |
| Root canals | 0.65 to 0.75 |
| Broken teeth | 0.60 to 0.78 |
| Decay | About 0.55, and it missed about half |

Scores will be lower on other clinics' X-rays until we add Indian ones. **So the first model alone will not pass section 5, except perhaps for crowns.**

## 7. Data and models we may use

| Use | Name | Licence and warning |
|---|---|---|
| OPG, main set | MOPG-7: 1,941 X-rays | Public domain, ethics approval stated |
| OPG, extra | PanoraDent (1,295), DentalOPG-1550 (1,525) | Paid use allowed. No consent statement seen. A dentist must recheck a sample |
| OPG root infection | Hanoi set (3,926) | Paid use allowed. Use the originals only |
| Small X-rays | Mexican set (916), DenPAR (1,000, bone level) | Paid use allowed. DenPAR patients agreed to research and education only, so ask a lawyer |
| Detector | D-FINE, compared with RF-DETR | Free for paid use. A lawyer should check the data both were first trained on |
| 3D | DentalSegmentator | Paid use allowed, with credit |

**Do not use without written permission:** DENTEX, ToothFairy, TotalSegmentator "teeth", ToothSeg, the Chattogram decay set, Ultralytics YOLO. Aariz (ceph points) is now confirmed as CC BY 4.0, but its patients agreed to "educational and research purposes", so ask a lawyer.

**Nothing usable found for:** bitewings, Indian X-rays with marked disease, CBCT root infection. We must collect these.

### Online models and data for our weak spots (searched 26 December 2026)

Each licence was read on the original page by two separate checkers, and the main ones by a third. This is not legal advice. Nothing here has been downloaded or tried on our X-rays yet.

| Weak spot | Best find | Licence | Catch |
|---|---|---|---|
| Ceph points | [CephViT](https://huggingface.co/nlm-dir/CephViT), 29 points, 977 MB | OpenMDW 1.1, paid use allowed | 1.28 mm average error, 82% within 2 mm, on its makers' own test only. Our mark is 1.5 mm and 85%. Its training patients agreed to "educational and research purposes" |
| 3D jaws and nerve | [DentalSegmentator](https://zenodo.org/records/10829675), 230 MB | CC BY 4.0, credit needed | Overlap score 94 out of 100 on outside scans. Teeth come out as two blocks, not one by one. Needs the nnU-Net package |
| Root infection, small X-rays | [PAI-meets-AI](https://huggingface.co/geraldOslo/PAI-meets-AI), 43 to 111 MB | MIT, but the card also says "research only" | At another clinic only 39% of healthy teeth were read as healthy. Retrain before use, and get the author's written yes |
| Tooth numbers, OPG | No clean model. Data: [598 OPGs](https://zenodo.org/records/4457648) (482 MB) with [numbered tooth outlines](https://humansintheloop.org/resources/datasets/teeth-segmentation-dataset/), and [250 more](https://zenodo.org/records/10538750) (532 MB) | X-rays CC BY 4.0, outlines CC0 | The 598 were marked by trainees, so a dentist checks a sample |
| Root canal quality, small X-rays | Data: [RCT-PEARL](https://zenodo.org/records/24033967) (180 MB) | CC BY 4.0 | Too few missed canals (7) and broken instruments (39) to learn those |
| Decay, broken teeth, fillings, implants, bone loss, OPG | Data: [Cluj-Napoca set](https://zenodo.org/records/15487430), 1,628 OPGs plus 180 from other clinics, 14 findings (1.4 GB) | Page says CC BY 4.0 | A public catalogue says an extra agreement limits it to non-commercial use. **Ask the authors first** |
| Nerve, 3D | Data: [236 marked scans](https://www.kaggle.com/datasets/linchundan/a-cbct-mandibular-canal-segmentation-dataset-v1) (47.5 GB) | Apache 2.0 | Only if DentalSegmentator's nerve is not good enough |
| Numbered teeth, 3D | Data: [DentVoxel](https://doi.org/10.6084/m9.figshare.31239889), 100 scans (8.8 GB) | CC BY 4.0 | One centre in China |

**Nothing usable found for:** bitewings, tartar, overhangs, and a ready decay model of any kind. One free decay model scored only 2 to 5% on other clinics' X-rays, so ours must be tested on Indian ones.

**Worth an email:** the Cluj-Napoca authors; [GDEE](https://github.com/rafaelagarciaramirez/gdee-cephalometric-landmarks) (ceph, 1.17 mm and 87% on an outside set, but no licence on the model); [OralGPT Teeth Visual Experts](https://huggingface.co/Bryceee/Teeth_Visual_Experts_Models) (covers most of our gaps, non-commercial).

**For the lawyer:** nearly every ready-made starting model, D-FINE and RF-DETR included, first learned from ImageNet or Objects365 photos, which are for research only. Our own model now training starts from nothing, so it avoids this.

## 8. How it fits our app

- **Keep:** patient consent, covering names, boxes on the picture, accept and reject, saving to the chart, the test tool. The tooth chart already has missing, crown, filling, implant and root canal.
- **Swap:** one new class behind `RadAiProvider` in `rad_ai.dart` calls our model instead of Gemini. Its answer goes through `findingsInReply` in `xray_reply.dart`, which never shows a failed read as "0 findings".
- **Change:**
  - More finding types, and the model's own name and version saved with each result.
  - New consent words, because the X-ray no longer goes to Google.
  - The test tool must send pictures the way the app does, and use section 5 instead of one mark for everything.
- **Where it runs later:** a small service of our own in Mumbai. On-device can follow if clinics need it offline.
- **3D:** DentalSegmentator took about 3 minutes a scan on a laptop graphics card in its authors' test. Run it on a clinic PC with a graphics card, or on a Google graphics server in Delhi. We have not tried either.

### What is already built in the app (26 December 2026)

The screens are ready and work by hand; the AI fills the same places once it is connected.

- **X-ray viewer, Teeth tab:** a strip of all 32 teeth, one card per tooth, "Mark a finding" (S), "Bone level" (G), accept / reject / edit, add to chart.
- **Report:** "Add findings from the images", the tooth chart drawn from the words, a close-up picture per tooth in the PDF, and a page for the patient in simple words.
- **3D scan viewer, 3D models:** save the surface as STL now; separate parts when the 3D AI sends them.

To connect our AI, build the app with `--dart-define=XRAY_AI_URL=https://...`. Without it, X-rays and ceph points still go to Gemini, as before.

| Call | Sent | Expected back |
|---|---|---|
| `POST /v1/findings` | `image`, `modality` | `model`, `findings`: `kind`, `tooth` (FDI), `box` (parts of the image, 0 to 1), `confidence` |
| `POST /v1/ceph` | `image`, `landmarks` | `landmarks`, in the shape the ceph screen reads today |

Both carry the dentist's Firebase sign-in token. The kinds are in `lib/features/radiology/ai/finding_kinds.dart`.

3D parts are files beside the scan: `parts.json` with `{"parts": [{"id", "name", "group", "file"}]}` and one `part_<id>.stl` each, in millimetres. Groups: `jaw`, `tooth`, `nerve`, `sinus`, `airway`. What fetches them from the server is not written yet.

## 9. Cost

| Item | Rough cost |
|---|---|
| Training one OPG model on a rented computer | Rs 240 to 600 a run (estimate) |
| Reading OPGs later | About $0.23 per 1,000 (estimate) |
| Keeping one server always ready | About $78 a month (estimate) |
| Dentists' marking time, the consultant, the licence | **Not priced. Likely the biggest cost** |

This PC may be able to train small models, but its disk has only about 4 GB free. The OPG sets alone need about 6 GB, plus tools.

## 10. Law

- Software that finds disease on X-rays needs a licence in India before sale. **Ask for the class in writing before stage 5, and before any clinic pilot.** A pilot may need a test licence.
- Our wording matters. "Marks areas for the dentist to check" points to class B. "Detects" or "diagnoses" may mean class C.
- Ask whether chart filling (stage 3) and nerve tracing (stage 4) also need a licence. We are not sure.
- Ortho planning and surgical guides may add more licence work.

This is our reading, not legal advice.

## 11. When to stop

- **Dentists disagree with each other often:** fix the marking guide before training.
- **A finding fails twice, even with more pictures:** hide it and buy it, or leave it out.
- **The licence answer is no or too slow:** keep stages 1 and 2, which need no AI.
- **The nerve is off by more than 2 mm without a warning:** keep manual tracing.

## 12. Decisions needed

| # | Decision | Our advice |
|---|---|---|
| 1 | Which 3 dentists and which oral radiologist will mark pictures? | Decide first |
| 2 | Which clinics will share X-rays, with consent? | At least 3, with different machines |
| 3 | Who is the regulatory consultant? | Hire before stage 3 goes to clinics |
| 4 | Buy or build for bitewings? | Ask Better Diagnostics, then decide |
| 5 | Are the pass marks right? | Dentists confirm before the test starts |

## 13. What we could not confirm

- DentalSegmentator's accuracy on the nerve alone, and its exact results on the Indian scans.
- Sinus and airway accuracy for any free model.
- Speed on clinic PCs and phones.
- Better Diagnostics' price, terms and Indian status.
- Several study figures come from the paper's summary only.

## 14. Main sources

**US-cleared results:** [Overjet decay](https://www.accessdata.fda.gov/cdrh_docs/pdf22/K222746.pdf), [Pearl small X-rays](https://www.accessdata.fda.gov/cdrh_docs/pdf24/K242600.pdf), [Pearl OPG](https://www.accessdata.fda.gov/cdrh_docs/pdf25/K250525.pdf), [Denti.AI bone level](https://www.accessdata.fda.gov/cdrh_docs/pdf23/K230144.pdf), [Diagnocat 2D charting](https://www.accessdata.fda.gov/cdrh_docs/pdf26/K262189.pdf), [Diagnocat CBCT](https://www.accessdata.fda.gov/cdrh_docs/pdf25/K252934.pdf), [Better Diagnostics](https://www.accessdata.fda.gov/cdrh_docs/pdf26/K260851.pdf)

**Studies:** [Berlin and Lucknow](https://www.nature.com/articles/s41598-021-85454-5), [OPG against CBCT](https://epub.ub.uni-muenchen.de/128094/1/1-s2.0-S0300571225003124-main.pdf), [early decay with AI](https://pmc.ncbi.nlm.nih.gov/articles/PMC8536492/), [nerve tracing](https://pmc.ncbi.nlm.nih.gov/articles/PMC9633839/), [dental test of general AI](https://arxiv.org/html/2612.00768v1)

**Data and models:** [MOPG-7](https://data.mendeley.com/datasets/24wytrvtcz) and [its results](https://github.com/Faiza27/mopg7-object-detection), [PanoraDent](https://data.mendeley.com/datasets/2w8ppb94s4), [DentalOPG-1550](https://data.mendeley.com/datasets/rtt726b26d), [Hanoi set](https://data.mendeley.com/datasets/kx52tk2ddj), [Mexican set](https://data.mendeley.com/datasets/znby8r7bvc), [DenPAR](https://zenodo.org/records/16645076), [D-FINE](https://github.com/Peterande/D-FINE), [RF-DETR](https://github.com/roboflow/rf-detr), [DentalSegmentator](https://zenodo.org/records/10829675) and [its test](https://www.medrxiv.org/content/10.1101/2024.03.18.24304458v2)

**Terms and law:** [Gemini API](https://ai.google.dev/gemini-api/terms), [Google Cloud](https://cloud.google.com/terms/service-terms), [OpenAI](https://openai.com/policies/service-terms/), [Medecro](https://medecro.ai/terms-of-service), [CDSCO guidance](https://cdsco.gov.in/opencms/export/sites/CDSCO_WEB/Pdf-documents/Guidance-document-on-Medical-Device-Software-under-MDR-2017.pdf), [Cloud Run prices](https://cloud.google.com/run/pricing)
