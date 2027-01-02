# The dressed person of the 3D body

Exercises and treatments can be seen on the anatomy or on a dressed person. This folder makes the person:
`assets/body_viewer/dress.bin` (shape and movement), `dress.json`, `dress.webp` (skin). `dress.js` in the viewer draws him.

Make him again: `tool/dressed_figure/make.sh WORKDIR` (gets the CC0 sources, installs Blender as a Python module). The same input gives the same file, byte for byte.

| step | what it does |
|---|---|
| `prep.py` | reads our joints and skin from the 3D body |
| `pose.py` | puts the MakeHuman body (shape from `tool/posture_figure/figure.conf`) in the same pose and joints |
| `mould.py` | lays his skin on the skin the treatment tools stand on, to about a millimetre; face, hands and feet keep their own shape |
| `follow.py` | says which joints each point follows |
| `picture.py` | the skin picture: brows, stubble, hair, eyes |
| `refine.py`, `cloth.py` | finer skin with hair; top and shorts |
| `pack.py` | fewer triangles, soft shade, one small file |

After a change, or after an exercise or treatment changes, make the small pictures again: `node tool/body_art.mjs --person`.
Look at every exercise once: arms over the head, sitting and crossed legs are the hard ones.
