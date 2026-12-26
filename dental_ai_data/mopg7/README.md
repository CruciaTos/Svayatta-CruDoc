# MOPG-7 Dataset

**MOPG-7** is a multi-clinic dataset of **1,941 de-identified dental panoramic radiographs (orthopantomograms, OPGs)** with bounding-box annotations in YOLO (`.txt`) and COCO JSON formats for seven dental classes.

- **DOI:** https://doi.org/10.17632/24wytrvtcz.1
- **Licence:** CC0 1.0 Universal (see `LICENSE`)
- **Code and training notebooks:** https://github.com/Faiza27/mopg7-object-detection

---

## Overview

The radiographs were retrospectively collected from routine clinical care at four dental centres in Bangladesh. They were captured with different panoramic X-ray systems and acquisition software, so the dataset reflects real-world variation in equipment, patient positioning, exposure and image quality.

| Filename pattern | Dental centre | Location | Radiographs |
| :--- | :--- | :--- | ---: |
| 0000XXXX format Numeric (`00001.jpg` to `00001538.jpg`, 5 to 8 digits) | Sonia Nursing Home | Tangail | 1,338 |
| `ibnXXX.jpg` | Ibn Sina D. Lab & Consultation Center | Dhaka | 486 |
| `nirXXX.jpg` | Niramoy Diagnostic Center | Tangail | 104 |
| `hXXX.jpg` | Health City Diagnostic Center | Gaibandha | 13 |
| **Total** | | | **1,941** |

The centre of each image can be identified from its filename pattern.

**Age screening.** Patient age was not available in the exported images. A dentist screened all 2,095 collected radiographs for dental developmental features indicating patients younger than 18 years. Radiographs showing such features, and those in which adult status could not be judged with confidence, were excluded (154 radiographs). The released dataset contains 1,941 radiographs judged to be from patients aged 18 years or older. Because age was estimated rather than recorded, a small number of radiographs from younger patients may remain.

---

## Ethics and privacy

The study was approved by the Research Ethics Committee (Institutional Review Board), Faculty of Science and Information Technology, Daffodil International University (Ref. No. REC-FSIT-2025/No: 12566, 02 December 2025; amendment REC-FSIT-2025/No: 12566-A, 15 November 2026). Individual consent for research use was waived by the participating centres, and the Committee approved public release of the de-identified radiographs of adult patients.

Names, ages, patient and registration numbers, and acquisition timestamps were removed before annotation. Dental anatomy and restorations are individually distinctive, so panoramic radiographs should be treated as potentially identifying. **Users must not attempt to re-identify any individual.**

---

## File structure

```
MOPG-7/
├── annotations/
│   ├── instances_train.json
│   ├── instances_val.json
│   └── instances_test.json
├── images/
│   ├── train/        # 1,551 images
│   ├── val/          #   192 images
│   └── test/         #   198 images
├── labels_yolo/
│   ├── train/        # 1,551 YOLO .txt files
│   ├── val/          #   192 YOLO .txt files
│   └── test/         #   198 YOLO .txt files
├── metadata/
│   ├── class_definitions.csv
│   ├── image_metadata.csv
│   └── split_assignments.csv
├── data.yaml
├── dataset_description.yaml
├── LICENSE
└── README.md
```

Each image in `images/{split}/` has a YOLO label file with the same base filename in `labels_yolo/{split}/`. All images are JPEG (`.jpg`) at their original resolution (width 454 to 2,876 pixels, height 224 to 1,646 pixels); no resizing was applied.

| File | Contents |
| :--- | :--- |
| `annotations/instances_{split}.json` | COCO-format annotations for each split |
| `metadata/class_definitions.csv` | Class ID, class name, box count and definition |
| `metadata/image_metadata.csv` | `image_id`, `split`, `file_name`, `width`, `height`, `annotation_count` for each image |
| `metadata/split_assignments.csv` | Split assignment for each image |
| `data.yaml` | Ultralytics YOLO dataset configuration |
| `dataset_description.yaml` | Machine-readable dataset summary |

---

## Splits

The 1,941 radiographs were divided into training (80%), validation (10%) and test (10%) subsets using centre-stratified random sampling with a fixed seed (42). Each patient contributed one radiograph, so no patient appears in more than one subset.

| Split | Images | Bounding boxes |
| :--- | ---: | ---: |
| Train | 1,551 | 7,583 |
| Validation | 192 | 975 |
| Test | 198 | 1,065 |
| **Total** | **1,941** | **9,623** |

| Centre | Train | Validation | Test | Total |
| :--- | ---: | ---: | ---: | ---: |
| Sonia Nursing Home | 1,070 | 133 | 135 | 1,338 |
| Ibn Sina D. Lab & Consultation Center | 388 | 48 | 50 | 486 |
| Niramoy Diagnostic Center | 83 | 10 | 11 | 104 |
| Health City Diagnostic Center | 10 | 1 | 2 | 13 |
| **Total** | **1,551** | **192** | **198** | **1,941** |

---

## Classes

| ID | Class | Boxes | % | Definition |
| :---: | :--- | ---: | ---: | :--- |
| 0 | Missing Teeth | 2,596 | 26.98 | Expected permanent tooth position judged unoccupied because of congenital absence, extraction or tooth loss; one box per edentulous site. |
| 1 | Dental Crown | 1,988 | 20.66 | Radiopaque extracoronal restoration judged to be an artificial crown covering the coronal portion of a tooth. |
| 2 | Root Canal | 1,947 | 20.23 | Radiopaque material within the root-canal space indicating endodontic treatment; one box per treated tooth. |
| 3 | Caries | 1,305 | 13.56 | Radiolucency judged by the annotating clinician to represent dental caries. |
| 4 | Broken Down Teeth | 790 | 8.21 | Tooth with severe structural loss, fracture, crown destruction, or a residual tooth or root remnant. |
| 5 | Wisdom Teeth | 844 | 8.77 | Third molar judged to constitute a target finding, including unerupted, impacted or partially erupted third molars. |
| 6 | No Target Findings | 153 | 1.59 | Image-level negative label: none of the six target findings identified after clinical review. |
| | **Total** | **9,623** | **100.00** | |

**No Target Findings** is not a localized finding and not a statement of full oral health. It is stored as one box over the visible dentition so that it fits detection formats. It appears only in images with no other box, and each such image has exactly one box. Because this box is far larger than the condition boxes (median 22% of the image area, against 0.12% for the other classes), we recommend reporting mAP over the six condition classes separately and treating No Target Findings as an image-level label.

---

## Annotation

- Annotations were drawn in LabelImg from the panoramic radiographs alone; no clinical records or intraoral radiographs were available to the annotators.
- Each box encloses only the region of the tooth affected by the finding. A Dental Crown box encloses the coronal restoration and excludes the roots, a Root Canal box encloses the intracanal filling and treated root region, and a Caries box encloses only the carious region. A tooth with more than one condition therefore receives a separate box for each finding.
- A dentist (Dr. Jinia Talukder) annotated all 1,941 images. A second clinician (Dr. Chowdhury Afrina Parvin) independently annotated a random 20.1% subset (390 images: 310 training, 38 validation, 42 test) to measure inter-annotator agreement. Disagreements in that subset were resolved by consensus before release; the remaining images carry single-annotator labels.
- During cleaning, 127 annotations whose class identifiers fell outside the seven-class scheme were removed. No retained annotation was relabelled or edited, and no image was left without a valid annotation.

Full annotation rules and agreement results are reported in the accompanying Data Descriptor.

---

## Annotation formats

### YOLO (`labels_yolo/`)

One `.txt` file per image, one box per line:

```text
<class_id> <x_center> <y_center> <width> <height>
```

All coordinates are normalized to [0, 1] relative to the image width and height.

### COCO (`annotations/`)

Standard COCO format. `bbox` is `[x_min, y_min, width, height]` in pixels, clipped to the image, and `area` is `round(width * height, 2)`. Category IDs 0 to 6 match the YOLO class IDs.

---

## Using the dataset with Ultralytics YOLO

Ultralytics looks for label files in a folder named `labels` next to `images`. Before training, rename (or copy) `labels_yolo/` to `labels/`:

```bash
cd MOPG-7
cp -r labels_yolo labels
```

Then open the included `data.yaml` and set `path` to the absolute location of the `MOPG-7` folder on your machine. The class names and split folders are already configured.

Train, for example:

```bash
yolo detect train model=yolo11m.pt data=MOPG-7/data.yaml epochs=100 batch=8 imgsz=640
```

Evaluate on the test split:

```bash
yolo detect val model=runs/detect/train/weights/best.pt data=MOPG-7/data.yaml split=test
```

Images are resized to the model input size at load time; no preprocessing is needed. Baseline notebooks are in the GitHub repository linked above.

---

## Authors

Faiza Feroz (corresponding author, Daffodil International University, faiferoz12@gmail.com), Md. Taufiq Hasan, Eyevi Talukder Samapti, Md. Tanvir Hasan, Shuvo Singh Partho, Dr. Jinia Talukder, Dr. Chowdhury Afrina Parvin, Md Zahid Hasan, Md Hasan Imam Bijoy, Md Abdus Samad.

---

## Citation

If you use MOPG-7, please cite the dataset:

```bibtex
@dataset{mopg7_2026,
  author    = {Feroz, Faiza and Hasan, Md. Taufiq and Samapti, Eyevi Talukder and Hasan, Md. Tanvir and Partho, Shuvo Singh and Talukder, Jinia and Parvin, Chowdhury Afrina and Hasan, Md Zahid and Bijoy, Md Hasan Imam and Samad, Md Abdus},
  title     = {{MOPG-7: A Multi-Clinic Dental Panoramic Radiograph Dataset with Expert YOLO Labels}},
  year      = {2026},
  publisher = {Mendeley Data},
  version   = {1},
  doi       = {10.17632/24wytrvtcz.1},
  url       = {https://doi.org/10.17632/24wytrvtcz.1}
}
```

The accompanying Data Descriptor citation will be added on publication.

---

## Licence

Released under the **Creative Commons Zero v1.0 Universal (CC0 1.0)** public domain dedication. See `LICENSE`.
