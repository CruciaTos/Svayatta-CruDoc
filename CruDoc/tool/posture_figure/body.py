"""Builds the posed figure from MakeHuman's CC0 data: base mesh + shape targets + arm pose. numpy only."""
import numpy as np, json, gzip, os
from scipy import sparse
ROOT = os.environ.get('FIG_SRC', '/home/claude/fig/src')
MH = ROOT + '/makehuman/makehuman/data/'
AR = ROOT + '/npm_ara3d-data/package/assets/'

def load_obj(path):
    v, vt, groups, g = [], [], {}, None
    for l in open(path):
        p = l.split()
        if not p: continue
        if p[0] == 'v': v.append([float(x) for x in p[1:4]])
        elif p[0] == 'vt': vt.append([float(x) for x in p[1:3]])
        elif p[0] == 'g': g = p[1]
        elif p[0] == 'f':
            groups.setdefault(g, []).append([tuple(int(x) - 1 for x in c.split('/')[:2]) for c in p[1:]])
    return np.array(v), np.array(vt), groups

def target(name):
    a = []
    for l in open(MH + 'targets/' + name + '.target'):
        if l[0] == '#': continue
        p = l.split()
        if len(p) == 4: a.append([float(x) for x in p])
    return np.array(a)

def add(V, name, w):
    if abs(w) < 1e-6: return
    a = target(name)
    if len(a): V[a[:, 0].astype(int)] += w * a[:, 1:]

def shape(V, c):
    """c = character settings (see figure.conf)."""
    for r, w in c['ethnic'].items(): add(V, f'macrodetails/{r}-male-young', w)
    def split(x, lo, hi):           # 0..1 slider -> min / average / max weights
        return {lo: max(0, 1 - 2 * x), 'average': 1 - abs(2 * x - 1), hi: max(0, 2 * x - 1)}
    for m, wm in split(c['muscle'], 'min', 'max').items():
        for f, wf in split(c['weight'], 'min', 'max').items():
            s = f'{m}muscle-{f}weight'; w = wm * wf
            add(V, f'macrodetails/universal-male-young-{s}', w)
            h = c['height']; add(V, f'macrodetails/height/male-young-{s}-{"max" if h > .5 else "min"}height', w * abs(2 * h - 1))
            p = c['proportions']; add(V, f'macrodetails/proportions/male-young-{s}-{"ideal" if p > .5 else "uncommon"}proportions', w * abs(2 * p - 1))
    for n, w in c['targets'].items(): add(V, n, w)
    return V

def pack(path):
    b = gzip.decompress(open(AR + path, 'rb').read()); n = int.from_bytes(b[4:8], 'little')
    j = json.loads(b[8:8 + n]); o = 8 + n
    return j['meta'], {a['name']: np.frombuffer(b, np.dtype(a['type'][:-5].lower()), a['length'], o + a['offset']) for a in j['arrays']}

def proxy(path, V):
    """Fit a MakeHuman proxy (eyes, brows, lashes) to the shaped body."""
    m, a = pack(path)
    s = np.array([1.0 if x is None else abs(V[x[0]][i] - V[x[1]][i]) / x[2] for i, x in enumerate(m['scale'])])
    P = (V[a['refs'].reshape(-1, 3)] * a['weights'].reshape(-1, 3, 1)).sum(1) + a['offsets'].reshape(-1, 3) * s
    fv = a['faceVerts'].reshape(-1, 4); fu = a['faceUVs'].reshape(-1, 4)
    return P, fv, fu, a['uvs'].reshape(-1, 2)

def rot(axis, deg):
    a = np.array(axis, float); a /= np.linalg.norm(a); t = np.radians(deg)
    K = np.array([[0, -a[2], a[1]], [a[2], 0, -a[0]], [-a[1], a[0], 0]])
    return np.eye(3) + np.sin(t) * K + (1 - np.cos(t)) * K @ K

def between(a, b):
    c = np.cross(a, b); s = np.linalg.norm(c)
    return np.eye(3) if s < 1e-9 else rot(c, np.degrees(np.arctan2(s, a @ b)))

def q_from(R):
    w = np.sqrt(max(0, 1 + np.trace(R))) / 2
    return np.array([w, (R[2, 1] - R[1, 2]) / (4 * w), (R[0, 2] - R[2, 0]) / (4 * w), (R[1, 0] - R[0, 1]) / (4 * w)])
def qmul(a, b):
    w, x, y, z = np.moveaxis(a, -1, 0); W, X, Y, Z = np.moveaxis(b, -1, 0)
    return np.stack([w*W-x*X-y*Y-z*Z, w*X+x*W+y*Z-z*Y, w*Y-x*Z+y*W+z*X, w*Z+x*Y-y*X+z*W], -1)

def pose(V, cfg, t=1.0):
    """Dual-quaternion skinning with MakeHuman's rig and weights.
    cfg: {bone-without-side: [[axis, degrees], ...]}, angles given for the left side (x>0) and mirrored."""
    rig = json.load(open(MH + 'rigs/default.mhskel')); W = json.load(open(MH + 'rigs/default_weights.mhw'))['weights']
    J = {k: V[v].mean(0) for k, v in rig['joints'].items()}
    names = list(rig['bones']); ix = {b: i for i, b in enumerate(names)}; done = {}
    aims = {}
    for side, m in (('L', 1), ('R', -1)) if 'aim' in cfg else ():
        h = lambda b: J[f'{b}.{side}____head']; u = lambda x: np.array(x, float) / np.linalg.norm(x); M = np.array([m, 1, 1])
        sh, el, wr, kn = h('upperarm01'), h('lowerarm01'), h('wrist'), h('finger3-1')
        a, f_, hd = (u(np.array(cfg['aim'][k]) * M) for k in ('upperarm', 'forearm', 'hand'))
        pn0 = u(np.cross(kn - wr, h('finger5-1') - h('finger2-1'))) * m; pn = np.array(cfg['aim']['palm']) * M; pn = u(pn - (pn @ hd) * hd)
        fa = between(u(el - sh), a); ff = between(u(fa @ (wr - el)), f_) @ fa
        h0 = u(kn - wr); p0 = u(pn0 - (pn0 @ h0) * h0)
        hand = np.c_[hd, pn, np.cross(hd, pn)] @ np.c_[h0, p0, np.cross(h0, p0)].T
        q = ff @ p0; q = u(q - (q @ f_) * f_); r = u(pn - (pn @ f_) * f_); tw = np.degrees(np.arctan2(np.cross(q, r) @ f_, q @ r)); print('forearm twist', side, round(tw))
        aims.update({'upperarm01.' + side: fa, 'lowerarm01.' + side: rot(f_, .3 * tw) @ ff, 'lowerarm02.' + side: rot(f_, .8 * tw) @ ff, 'wrist.' + side: hand})
    def world(b):
        if b is None: return np.eye(3), np.zeros(3)
        if b in done: return done[b]
        Rp, tp = world(rig['bones'][b]['parent']); h = J[rig['bones'][b]['head']]; R = np.eye(3)
        base, side = (b[:-2], b[-1]) if b[-2:] in ('.L', '.R') else (b, '')
        for ax, d in cfg.get(base, []):
            if ax == 'bone':
                ax = J[rig['bones'][b]['tail']] - h; ax = ax / np.linalg.norm(ax)
                if side == 'R': d = -d
            elif ax in ('knuckle', 'palm'):      # hinge line of the fingers / line through the palm
                k = J[f'finger5-1.{side}____head'] - J[f'finger2-1.{side}____head']
                if ax == 'palm': k = np.cross(k, J[f'finger3-1.{side}____head'] - J[f'wrist.{side}____head'])
                elif side == 'R': d = -d
                ax = k / np.linalg.norm(k)
            elif side == 'R': ax = [ax[0], -ax[1], -ax[2]]
            R = rot(ax, d * t) @ R
        if b in aims: R = Rp.T @ aims[b]
        done[b] = (Rp @ R, Rp @ (h - R @ h) + tp); return done[b]
    w = np.zeros((len(V), len(names)))
    for b, l in W.items():
        if b in ix: a = np.array(l); w[a[:, 0].astype(int), ix[b]] += a[:, 1]
    lost = w.sum(1) < 1e-6; w[lost, ix['root']] = 1; w /= w.sum(1, keepdims=True)
    Q = np.zeros((len(names), 4)); D = np.zeros((len(names), 4))
    for b, i in ix.items():
        R, tr = world(b); q = q_from(R); q = q if q[0] >= 0 else -q
        Q[i] = q; D[i] = .5 * qmul(np.array([0, *tr]), q)
    q = w @ Q; d = w @ D; n = np.linalg.norm(q, axis=1, keepdims=True); q /= n; d /= n
    c = q * [1, -1, -1, -1]
    global ARM; ARM = w[:, [i for b, i in ix.items() if b.startswith(('upperarm', 'lowerarm', 'wrist', 'finger', 'metacarpal'))]].sum(1)
    return qmul(qmul(q, np.c_[np.zeros(len(V)), V]), c)[:, 1:] + 2 * qmul(d, c)[:, 1:]

def normals(V, f):
    n = np.cross(V[f[:, 2]] - V[f[:, 0]], V[f[:, 3]] - V[f[:, 1]]); N = np.zeros_like(V)
    for i in range(4): np.add.at(N, f[:, i], n)
    return N / (np.linalg.norm(N, axis=1, keepdims=True) + 1e-12)

def adjacency(n, faces):
    e = np.concatenate([faces[:, [0, 1]], faces[:, [1, 2]], faces[:, [2, 3]], faces[:, [3, 0]]]); e = np.r_[e, e[:, ::-1]]
    A = sparse.coo_matrix((np.ones(len(e)), (e[:, 0], e[:, 1])), (n, n)).tocsr(); A.data[:] = 1
    deg = np.asarray(A.sum(1)).ravel(); has = deg > 0; deg[deg == 0] = 1
    return sparse.diags(1 / deg) @ A, has, e

def mush(V, P, faces, keep, it=8):
    """delta mush: smooth the posed mesh, then put back the rest-pose detail in local frames."""
    L, has, e = adjacency(len(V), faces)
    def S(X):
        for _ in range(it): X = np.where(has[:, None], .5 * X + .5 * (L @ X), X)
        return X
    nb = np.zeros(len(V), int); nb[e[:, 0]] = e[:, 1]
    def fr(X):
        N = normals(X, faces); T = X[nb] - X; T -= (T * N).sum(1, keepdims=True) * N; T /= np.linalg.norm(T, axis=1, keepdims=True) + 1e-12
        return np.stack([N, T, np.cross(N, T)], 1)
    SV, SP = S(V), S(P); d = np.einsum('nij,nj->ni', fr(SV), V - SV); M = SP + np.einsum('nji,nj->ni', fr(SP), d)
    return np.where(has[:, None], P + keep[:, None] * (M - P), P)

def build(c, t=1.0):
    V, vt, g = load_obj(MH + '3dobjs/base.obj'); V = shape(V, c)
    f = np.array([[x[0] for x in q] for q in g['body']]); fu = np.array([[x[1] for x in q] for q in g['body']])
    tights = np.array([[x[0] for x in q] for q in g['helper-tights']])
    P = pose(V, c['pose'], t)
    k = np.clip((np.abs(V[:, 0]) - 0.9) / 0.5, 0, 1)     # only shoulders / arms, never the face
    P = mush(V, P, np.r_[f, tights], k, c.get('mush', 8))
    u = np.unique(f); s = c['metres'] / np.ptp(V[u, 1])
    return dict(rest=V, posed=P, f=f, fu=fu, vt=vt, tights=tights, scale=s, y0=P[u, 1].min(), arm=ARM)
