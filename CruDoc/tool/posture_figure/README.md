# Posture guide figure (front, back, right side)

`front.webp`, `back.webp`, `side.webp`: 720x960, transparent, same person, pose, light, scale and foot line (y = 904).
`check.png`: the three on #EEF2F7 and #1B1D20. Licences: `assets/images/posture/LICENSE.txt`.

Make them again: `tool/posture_figure/make.sh WORKDIR` (gets the two CC0 sources, installs Blender as a Python module, renders on the CPU).

| file | what it does |
|---|---|
| `figure.conf` | all settings: build, face, pose, hair, clothes, colours |
| `body.py` | MakeHuman base mesh + shape targets, arms lowered with MakeHuman's rig |
| `skin.py` | writes `skin.png`, the re-toned skin texture |
| `hair.py` | grows the short hair strand by strand |
| `cloth.py` | cuts the top and shorts from the body surface; Blender's cloth solver adds the folds |
| `render.py` | scene, light, camera: `render.py front side --res 1400 --spp 16 --out tmp/p` for a quick look |
| `finish.py` | lines the three up, makes them smaller, writes the webp files and `check.png` |

Changes people may want, all in `figure.conf`: `muscle`, `weight` (0 to 1), `top_colour`, `shorts_colour`, `shorts_hem` (metres above the floor).
Skin tone: `tone` (Lab) in `skin.py`, then run `skin.py` again.

