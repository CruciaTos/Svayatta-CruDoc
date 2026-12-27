"""3D parts: a label volume to one STL per part, in the scan's millimetres, and
which way round a scan lies. The model that makes the labels is dentalseg.py."""
import os

import numpy as np

# DentalSegmentator's labels (its dataset.json): id, name, group (cbct_viewer/src/parts.js).
LABELS = {
    1: ("upper_jaw", "Upper jaw and skull", "jaw"),
    2: ("lower_jaw", "Lower jaw", "jaw"),
    3: ("upper_teeth", "Upper teeth", "tooth"),
    4: ("lower_teeth", "Lower teeth", "tooth"),
    5: ("nerve", "Nerve canals", "nerve"),
    6: ("pulp", "Pulp spaces", "pulp"),  # ours, not the model's: see mark_pulps
}
TEETH = (3, 4)
PULP_MM = 3.0  # a pulp has tooth around it at least this near on every side

MAX_TRIANGLES = 1_500_000  # 75 MB of STL; the app takes 150 MB a part, 400 MB in all
TILT = 0.8  # each scan axis stays within about 37 degrees of a patient direction


# ---------------------------------------------------------------- the mesh

CORNERS = [(i, j, k) for i in (0, 1) for j in (0, 1) for k in (0, 1)]  # of a cube of 8 voxels


def _mended():
    """For each of the 256 ways to fill a cube's corners (corner n is bit n): the
    corners to add so that no two filled ones, and no two empty ones, touch only
    by an edge or a corner. Then every edge of the surface belongs to exactly two
    triangles."""
    faces = [[n for n, c in enumerate(CORNERS) if c[a] == side] for a in range(3) for side in (0, 1)]
    add = np.zeros(256, np.uint8)
    for start in range(256):
        code, before = start, -1
        while code != before:
            before = code
            for p, q, r, t in faces:  # p and t are across from each other, so are q and r
                on = [code >> n & 1 for n in (p, q, r, t)]
                if on == [1, 0, 0, 1]:
                    code |= 1 << q
                elif on == [0, 1, 1, 0]:
                    code |= 1 << p
            for n in range(4):  # opposite corners of the cube: n and 7 - n
                pair = 1 << n | 1 << 7 - n
                if code == pair:
                    code |= 1 << (1 if n in (0, 2, 3) else 0)
                elif code == 255 - pair:
                    code |= 1 << n
        add[start] = code & ~start
    return add


ADD = _mended()


def _codes(m, cells=None):
    """The code of each cube of 8 voxels in [m], or only of [cells]."""
    if cells is not None:
        return sum(m[tuple((cells + c).T)].astype(np.uint8) << n for n, c in enumerate(CORNERS))
    x, y, z = (n - 1 for n in m.shape)
    code = np.zeros((x, y, z), np.uint8)
    for n, (i, j, k) in enumerate(CORNERS):
        code |= m[i:i + x, j:j + y, k:k + z].view(np.uint8) << n
    return code


def _mend(m):
    """Fills voxels in [m] until no cube needs any. Gives [m] and the cubes' codes."""
    code = _codes(m)
    cells = np.argwhere(ADD[code] > 0)
    while len(cells):
        add = ADD[code[tuple(cells.T)]]
        new = np.concatenate([cells[add >> n & 1 > 0] + c for n, c in enumerate(CORNERS)])
        m[tuple(new.T)] = True
        # Only the cubes around the voxels just filled can have changed.
        cells = np.unique(np.concatenate([new - c for c in CORNERS]), axis=0)
        cells = cells[((cells >= 0) & (cells < code.shape)).all(1)]
        code[tuple(cells.T)] = _codes(m, cells)
        cells = cells[ADD[code[tuple(cells.T)]] > 0]
    return m, code


def surface(field):
    """Surface nets on a volume indexed [i, j, k], over 0 inside the part. Points
    in voxel index space (voxel centres at integers) and quads wound outwards.
    The surface runs where [field] passes 0 between two voxels."""
    f = np.pad(field, 1, constant_values=-1)
    m, code = _mend(f > 0)
    f[m & (f < 0)] = 0  # put in by _mend: barely inside
    cells = np.argwhere((code > 0) & (code < 255))
    number = np.full(code.shape, -1, np.int32)
    del code
    number[tuple(cells.T)] = np.arange(len(cells))

    # One point per cell: the middle of the places its edges cross the surface.
    inside = np.stack([m[tuple((cells + c).T)] for c in CORNERS], 1)
    far = np.maximum(np.abs(np.stack([f[tuple((cells + c).T)] for c in CORNERS], 1).astype(np.float32)), 0.01)
    del f
    total, hits = np.zeros((len(cells), 3)), np.zeros(len(cells))
    for u, a in enumerate(CORNERS):
        for v, b in enumerate(CORNERS):
            if u < v and sum(x != y for x, y in zip(a, b)) == 1:
                cross = inside[:, u] != inside[:, v]
                part = far[:, u] / (far[:, u] + far[:, v])
                total += cross[:, None] * (np.array(a) + part[:, None] * np.subtract(b, a))
                hits += cross
    points = cells + total / np.maximum(hits, 1)[:, None] - 1  # -1 undoes the padding

    quads = []
    for a in range(3):
        b, c = (a + 1) % 3, (a + 2) % 3
        low = [slice(None)] * 3
        high = [slice(None)] * 3
        low[a], high[a] = slice(None, -1), slice(1, None)
        edges = np.argwhere(m[tuple(low)] != m[tuple(high)])
        around = []
        for db, dc in ((-1, -1), (0, -1), (0, 0), (-1, 0)):  # anticlockwise seen from +a
            at = edges.copy()
            at[:, b] += db
            at[:, c] += dc
            around.append(number[tuple(at.T)])
        q = np.stack(around, 1)
        q[~m[tuple(edges.T)]] = q[~m[tuple(edges.T)], ::-1]  # inside is on the far side
        quads.append(q)
    return points, np.concatenate(quads)


def smooth(points, quads, rounds=8):
    """Taubin smoothing: takes the voxel steps off without shrinking the part."""
    u, v = quads.ravel(), np.roll(quads, -1, 1).ravel()
    n = np.maximum(np.bincount(u, minlength=len(points)), 1)[:, None]
    for _ in range(rounds):
        for pull in (0.5, -0.53):
            mean = np.stack([np.bincount(u, points[v, a], len(points)) for a in range(3)], 1) / n
            points = points + pull * (mean - points)
    return points


def pooled(field, step):
    """[field] with each step x step x step voxels made one, their mean."""
    if step == 1:
        return field
    field = np.pad(field, [(0, -n % step) for n in field.shape], constant_values=-1)
    a, b, c = (n // step for n in field.shape)
    return field.reshape(a, step, b, step, c, step).mean((1, 3, 5))


def mesh(mask, spacing, origin, direction, sure=None, step=1):
    """(points in scan millimetres, triangles) for a mask indexed [i, j, k], and
    how sure each voxel is if known. step: work on every so many voxels as one.
    As core.js indexToWorld: origin + the sum of axis * index * spacing."""
    used = [np.flatnonzero(mask.any(axis=tuple(b for b in range(3) if b != a))) for a in range(3)]
    if not len(used[0]):
        return np.zeros((0, 3)), np.zeros((0, 3), np.int64)
    first = np.array([max(u[0] - 1, 0) for u in used])  # with the voxels just outside
    box = tuple(slice(f, u[-1] + 2) for f, u in zip(first, used))
    field = np.maximum(sure[box], 1).astype(np.int16) if sure is not None else np.ones(mask[box].shape, np.int16)
    np.negative(field, out=field, where=~mask[box])
    ijk, quads = surface(pooled(field, step))
    axes = np.asarray(direction, float).reshape(3, 3)  # one axis in each row
    points = smooth(np.asarray(origin, float) + ((ijk * step + (step - 1) / 2 + first) * spacing) @ axes, quads)
    tris = np.concatenate([quads[:, [0, 1, 2]], quads[:, [0, 2, 3]]])
    if np.linalg.det(axes) < 0:  # a mirrored scan turns the winding inside out
        tris = tris[:, ::-1]
    return points, tris


def write_stl(path, points, tris):
    p = points[tris].astype("<f4")
    normal = np.cross(p[:, 1] - p[:, 0], p[:, 2] - p[:, 0])
    length = np.linalg.norm(normal, axis=1, keepdims=True)
    out = np.zeros(len(p), np.dtype([("n", "<f4", 3), ("p", "<f4", (3, 3)), ("a", "<u2")]))
    out["n"], out["p"] = normal / np.where(length == 0, 1, length), p
    with open(path, "wb") as f:
        f.write(bytes(80) + np.uint32(len(p)).astype("<u4").tobytes())
        f.write(out.tobytes())


def write_parts(labels, geo, folder, sure=None, names=LABELS):
    """One STL for each label found in [labels] (indexed [k, j, i], x fastest);
    sure as dentalseg gives it. Returns the list the viewer reads."""
    d = geo["dims"]
    if labels.shape != (d[2], d[1], d[0]):
        raise ValueError("the labels are not the size of the scan")
    made = []
    for number, (pid, name, group) in names.items():
        mask, step = (labels == number).transpose(2, 1, 0), 1
        while True:  # a very large part is meshed on 2 (3...) voxels as one
            points, tris = mesh(mask, geo["spacing"], geo["origin"], geo["direction"],
                                None if sure is None else sure.transpose(2, 1, 0), step)
            if len(tris) <= MAX_TRIANGLES:
                break
            step += 1
        if not len(tris):
            continue
        file = f"part_{pid}.stl"
        write_stl(os.path.join(folder, file), points, tris)
        made.append({"id": pid, "name": name, "group": group, "file": file})
    return made


def mark_pulps(labels, scan, spacing):
    """Gives the hollows inside the teeth (pulp chambers and root canals) their own
    label, in place. [labels] and [scan] are z, y, x the usual way round. A hollow
    has tooth on all eight sides within its slice: the gap between two teeth, or
    between two roots, is open on some side. The model leaves only the wide ones
    out of the tooth, so those say how dark a pulp is in this scan, and the thin
    canals are found by that. A filled canal is bright and is not marked."""
    tooth = np.isin(labels, TEETH)
    used = [np.flatnonzero(tooth.any(axis=tuple(b for b in range(3) if b != a))) for a in range(3)]
    if not len(used[0]):
        return
    box = tuple(slice(u[0], u[-1] + 1) for u in used)
    tooth, inside = tooth[box], None
    for dy, dx in ((0, 1), (0, -1), (1, 0), (-1, 0), (1, 1), (1, -1), (-1, 1), (-1, -1)):
        step = np.hypot(dy * spacing[1], dx * spacing[2])
        hit, near = np.zeros_like(tooth), tooth
        for _ in range(int(PULP_MM / step)):
            moved = np.zeros_like(tooth)
            ys, yt = (slice(dy, None), slice(None, -dy)) if dy > 0 else (slice(None, dy or None), slice(-dy, None))
            xs, xt = (slice(dx, None), slice(None, -dx)) if dx > 0 else (slice(None, dx or None), slice(-dx, None))
            moved[:, yt if dy else slice(None), xt if dx else slice(None)] = near[:, ys if dy else slice(None), xs if dx else slice(None)]
            near = moved
            hit |= near
        inside = hit if inside is None else inside & hit
    part, values = labels[box], scan[box]
    wide = inside & (part == 0)
    if wide.any():
        pulp, dentine = np.median(values[wide]), np.median(values[tooth])
        half = (dentine - pulp) / 2
        part[inside & (np.abs(values - pulp) < half)] = 6


# ---------------------------------------------------------------- which way round

def way_round(direction):
    """(the index axis that runs along z, y and x of the patient, which of those
    three run backwards). Throws for a scan too tilted to say."""
    axes = np.asarray(direction, float).reshape(3, 3)  # the i, j, k axes, one in each row
    world = np.abs(axes).argmax(1).tolist()  # the patient direction (x, y, z) each mostly runs along
    if sorted(world) != [0, 1, 2] or np.abs(axes).max(1).min() < TILT:
        raise ValueError("the scan is tilted too far")
    index = [world.index(w) for w in (2, 1, 0)]
    return index, tuple(n for n, a in enumerate(index) if axes[a, world[a]] < 0)


def standard(voxels, geo):
    """The scan [k, j, i] turned the usual way round for the model: an array
    [z, y, x] rising towards the head, the back and the patient's left (DICOM).
    Gives (array, spacing z y x, back), where back(labels) turns labels back."""
    index, flips = way_round(geo["direction"])
    order = [2 - a for a in index]  # index axis a is array axis 2 - a
    turned = np.flip(voxels.transpose(order), flips)
    back = lambda labels: np.flip(labels, flips).transpose(np.argsort(order))
    return turned, [geo["spacing"][a] for a in index], back
