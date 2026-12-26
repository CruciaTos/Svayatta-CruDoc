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
}

MAX_TRIANGLES = 1_500_000  # 75 MB of STL; the app takes 150 MB a part, 400 MB in all
TILT = 0.8  # each scan axis stays within about 37 degrees of a patient direction


# ---------------------------------------------------------------- the mesh

def _mend(m):
    """Fill voxels that touch only by an edge or a corner, so that every edge
    of the surface belongs to exactly two triangles."""
    while True:
        added = 0
        for a, b in ((0, 1), (0, 2), (1, 2)):
            v = np.moveaxis(m, (a, b), (0, 1))
            p, q, r, s = v[:-1, :-1], v[1:, :-1], v[:-1, 1:], v[1:, 1:]
            one = p & s & ~q & ~r
            added += one.sum()
            q |= one
            two = q & r & ~p & ~s
            added += two.sum()
            p |= two
        # Two opposite corners of a cube alone (or alone left out).
        for flip in ((), (0,), (1,), (0, 1)):
            v = np.flip(m, flip) if flip else m
            c = [v[i:i + v.shape[0] - 1, j:j + v.shape[1] - 1, k:k + v.shape[2] - 1]
                 for i in (0, 1) for j in (0, 1) for k in (0, 1)]
            n = sum(x.astype(np.uint8) for x in c)
            lone = (n == 2) & c[0] & c[7]
            added += lone.sum()
            c[1] |= lone
            hole = (n == 6) & ~c[0] & ~c[7]
            added += hole.sum()
            c[0] |= hole
        if not added:
            return m


def surface(mask):
    """Surface nets on a boolean volume indexed [i, j, k]. Points in voxel
    index space (voxel centres at integers) and quads wound outwards."""
    m = _mend(np.pad(mask.astype(bool), 1))
    cx, cy, cz = (n - 1 for n in m.shape)
    count = np.zeros((cx, cy, cz), np.uint8)
    corners = [(i, j, k) for i in (0, 1) for j in (0, 1) for k in (0, 1)]
    for i, j, k in corners:
        count += m[i:i + cx, j:j + cy, k:k + cz]
    cells = np.argwhere((count > 0) & (count < 8))
    number = np.full(count.shape, -1, np.int64)
    number[tuple(cells.T)] = np.arange(len(cells))

    # One point per cell: the middle of the places its edges cross the surface.
    inside = np.stack([m[tuple((cells + c).T)] for c in corners], 1)
    total, hits = np.zeros((len(cells), 3)), np.zeros(len(cells))
    for u, a in enumerate(corners):
        for v, b in enumerate(corners):
            if u < v and sum(x != y for x, y in zip(a, b)) == 1:
                cross = inside[:, u] != inside[:, v]
                total += cross[:, None] * ((np.array(a) + b) / 2)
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


def mesh(mask, spacing, origin, direction):
    """(points in scan millimetres, triangles) for a mask indexed [i, j, k].
    As core.js indexToWorld: origin + the sum of axis * index * spacing."""
    used = [np.flatnonzero(mask.any(axis=tuple(b for b in range(3) if b != a))) for a in range(3)]
    if not len(used[0]):
        return np.zeros((0, 3)), np.zeros((0, 3), np.int64)
    first = np.array([u[0] for u in used])
    ijk, quads = surface(mask[tuple(slice(u[0], u[-1] + 1) for u in used)])
    axes = np.asarray(direction, float).reshape(3, 3)  # one axis in each row
    points = smooth(np.asarray(origin, float) + ((ijk + first) * spacing) @ axes, quads)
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


def write_parts(labels, geo, folder, names=LABELS):
    """One STL for each label found in [labels] (indexed [k, j, i], x fastest).
    Returns the list the viewer reads."""
    d = geo["dims"]
    if labels.shape != (d[2], d[1], d[0]):
        raise ValueError("the labels are not the size of the scan")
    made = []
    for number, (pid, name, group) in names.items():
        mask, step = (labels == number).transpose(2, 1, 0), 1
        while True:  # a very fine scan is meshed on every 2nd (3rd...) voxel
            points, tris = mesh(mask[::step, ::step, ::step], np.multiply(geo["spacing"], step),
                                geo["origin"], geo["direction"])
            if len(tris) <= MAX_TRIANGLES:
                break
            step += 1
        if not len(tris):
            continue
        file = f"part_{pid}.stl"
        write_stl(os.path.join(folder, file), points, tris)
        made.append({"id": pid, "name": name, "group": group, "file": file})
    return made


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
