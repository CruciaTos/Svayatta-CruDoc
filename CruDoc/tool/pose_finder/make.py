"""Puts assets/pose_finder/pose.task together from Google's own packages.

    pip install mediapipe==0.10.21        (Python 3.9 to 3.12)
    python tool/pose_finder/make.py

Both models are in that package as they are (Apache 2.0). The finder on the page also wants to know how to
scale a picture for each of them, which only its ready-made download says, so that is added here.

vision_bundle.js and vision_wasm_internal.* are from @mediapipe/tasks-vision 0.10.21 on npm (vision_bundle.mjs
renamed, its source map line taken out). Stay on that version: 1.5.0 reports usage to Google.
"""

import zipfile
from pathlib import Path

import mediapipe
from mediapipe.tasks.python.metadata.metadata_writers import metadata_writer

MODULES = Path(mediapipe.__file__).parent / "modules"
OUT = Path(__file__).resolve().parents[2] / "assets" / "pose_finder" / "pose.task"


def with_scaling(path, name, mean, std):
    writer = metadata_writer.MetadataWriter.create(bytearray(path.read_bytes()))
    writer.add_general_info(name, "Google MediaPipe, Apache 2.0. Input scaling added.")
    writer.add_image_input([mean], [std])
    return bytes(writer.populate()[0])


parts = {
    # Pixels as -1 to 1.
    "pose_detector.tflite": with_scaling(
        MODULES / "pose_detection/pose_detection.tflite", "Pose detector", 127.5, 127.5
    ),
    # Pixels as 0 to 1.
    "pose_landmarks_detector.tflite": with_scaling(
        MODULES / "pose_landmark/pose_landmark_full.tflite", "Pose landmarks", 0.0, 255.0
    ),
}
with zipfile.ZipFile(OUT, "w", zipfile.ZIP_STORED) as task:
    for name, data in parts.items():
        task.writestr(zipfile.ZipInfo(name, (2026, 1, 1, 0, 0, 0)), data)
print(OUT, OUT.stat().st_size)
