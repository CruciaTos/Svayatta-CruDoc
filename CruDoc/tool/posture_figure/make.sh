#!/bin/bash
# Makes front.webp, back.webp, side.webp and check.png again. About 10 minutes on 2 CPU cores.
# usage: make.sh WORKDIR      (needs git, npm and python3.11)
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"; W="${1:-/home/claude/fig}"; mkdir -p "$W/src" "$W/tmp" "$W/out"; cd "$W/src"
export FIG_SRC="$W/src" FIG_TMP="$W/tmp"
[ -d makehuman ] || { GIT_LFS_SKIP_SMUDGE=1 git clone https://github.com/makehumancommunity/makehuman; git -C makehuman checkout -q a8bc2d54ff0ac92e78ff71431b1023eda42bf482; }
[ -d npm_ara3d-data/package ] || { mkdir -p npm_ara3d-data; cd npm_ara3d-data; npm pack ara3d-data@1.4.0; tar xzf ara3d-data-1.4.0.tgz; cd ..; }
[ -x "$W/env/bin/python" ] || { python3.11 -m venv "$W/env"; "$W/env/bin/python" -m pip install bpy==4.5.18 pillow scipy opencv-python-headless; }
P="$W/env/bin/python"
"$P" "$HERE/skin.py"
"$P" "$HERE/render.py" front back side --res 1920 --spp 96 --out "$W/tmp/big"
"$P" "$HERE/finish.py" "$W/tmp/big" "$W/out"
