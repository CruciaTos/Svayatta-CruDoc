#!/bin/bash
# Makes the dressed person of the 3D body again: assets/body_viewer/dress.bin, dress.json, dress.webp. About 5 minutes.
# usage: make.sh WORKDIR [OUTDIR]      (needs git, npm and python3.11; WORKDIR can be the one of tool/posture_figure)
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; W="$(mkdir -p "${1:-/tmp/figure}" && cd "${1:-/tmp/figure}" && pwd)"; OUT="${2:-$HERE/../../assets/body_viewer/}"; mkdir -p "$W/src" "$W/dressed" "$OUT"; cd "$W/src"
export FIG_SRC="$W/src" PYTHONPATH="$HERE" PYTHONDONTWRITEBYTECODE=1
[ -d makehuman ] || { GIT_LFS_SKIP_SMUDGE=1 git clone https://github.com/makehumancommunity/makehuman; git -C makehuman checkout -q a8bc2d54ff0ac92e78ff71431b1023eda42bf482; }
[ -d npm_ara3d-data/package ] || { mkdir -p npm_ara3d-data; cd npm_ara3d-data; npm pack ara3d-data@1.4.0; tar xzf ara3d-data-1.4.0.tgz; cd ..; }
[ -x "$W/env/bin/python" ] || { python3.11 -m venv "$W/env"; "$W/env/bin/python" -m pip install bpy==4.5.18 pillow scipy opencv-python-headless; }
P="$W/env/bin/python"; cd "$W/dressed"
"$P" "$HERE/../posture_figure/skin.py" && mv "$HERE/../posture_figure/skin.png" skin.png
"$P" "$HERE/prep.py"; "$P" "$HERE/pose.py"
for s in mould follow refine cloth; do "$P" -c "import bpy, runpy, sys; sys.argv = ['$s']; runpy.run_path('$HERE/$s.py', run_name='__main__')"; done
"$P" "$HERE/pack.py" "$OUT/"
