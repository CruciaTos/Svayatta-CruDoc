# Short side-parted hair grown strand by strand on the scalp (runs inside render.py). Own work, no outside asset.
from scipy.spatial import cKDTree
def evaluated(o):
    e = o.evaluated_get(bpy.context.evaluated_depsgraph_get()); me = e.to_mesh(); me.calc_loop_triangles()
    v = np.empty(len(me.vertices) * 3); me.vertices.foreach_get('co', v); n = np.empty_like(v); me.vertices.foreach_get('normal', n)
    t = np.empty(len(me.loop_triangles) * 3, int); me.loop_triangles.foreach_get('vertices', t)
    return v.reshape(-1, 3), n.reshape(-1, 3), t.reshape(-1, 3), me
def smooth(a, b, x): t = np.clip((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t)
HC = C['hair']; rng = np.random.default_rng(7)
eyeP = W[body_joint('eye.L____head')].mean(0); top = W[np.unique(B['f']), 2].max(); hz = top - eyeP[2]
ears = []                                      # the ear itself = what MakeHuman's ear-size shape moves most
for s_ in 'lr': e_ = body.target(f'ears/{s_}-ear-wing-incr'); g_ = np.linalg.norm(e_[:, 1:], axis=1); ears += e_[g_ > HC['earcut'] * g_.max(), 0].astype(int).tolist()
cy0 = eyeP[1] + .077
LINE = np.array(HC['line'])                    # [angle from the nose, height of the hairline (0 = eyes, 1 = crown)]
def above(P):
    """> 0 inside the hair, in units of eye-to-crown height"""
    phi = np.degrees(np.arctan2(np.abs(P[:, 0]), -(P[:, 1] - cy0))); return (P[:, 2] - eyeP[2]) / hz - np.interp(phi, LINE[:, 0], LINE[:, 1]), phi
# soft dark shade on the scalp itself, so no skin shines through
earmark = np.zeros(len(W)); earmark[ears] = 1
a, _ = above(W[used]); shade = smooth(-.02, .16, a) * (1 - earmark[used]) * (W[used][:, 2] > eyeP[2] - .1)
bod.data.attributes.new('scalp', 'FLOAT', 'POINT').data.foreach_set('value', shade)
bod.data.attributes.new('ear', 'FLOAT', 'POINT').data.foreach_set('value', earmark[used])
t = bod.data.materials[0].node_tree; p = t.nodes['Principled BSDF']; src = p.inputs['Base Color'].links[0].from_socket
at = t.nodes.new('ShaderNodeAttribute'); at.attribute_name = 'scalp'; mx = t.nodes.new('ShaderNodeMix'); mx.data_type = 'RGBA'; mx.inputs[7].default_value = (.022, .015, .012, 1)
ml = t.nodes.new('ShaderNodeMath'); ml.operation = 'MULTIPLY'; ml.inputs[1].default_value = HC['shade']; link(t, at.outputs['Fac'], ml.inputs[0])
link(t, ml.outputs[0], mx.inputs[0]); link(t, src, mx.inputs[6]); link(t, mx.outputs[2], p.inputs['Base Color'])

SV, SN, ST, me = evaluated(bod)
er = np.empty(len(SV)); me.attributes['ear'].data.foreach_get('value', er)
ct = SV[ST].mean(1); ok = (ct[:, 2] > eyeP[2] - .1) & (er[ST].max(1) < .25); a, _ = above(ct); ok &= a > -.05
T = ST[ok]; ar = np.linalg.norm(np.cross(SV[T[:, 1]] - SV[T[:, 0]], SV[T[:, 2]] - SV[T[:, 0]]), axis=1); hd = SV[:, 2] > eyeP[2] - .14
tree = cKDTree(SV[hd]); tn = SN[hd]; tp = SV[hd]
def sample(n):
    i = rng.choice(len(T), n, p=ar / ar.sum()); r = np.sqrt(rng.random(n))[:, None]; s = rng.random(n)[:, None]; w = np.hstack([1 - r, r * (1 - s), r * s])[..., None]
    P = (SV[T[i]] * w).sum(1); N = (SN[T[i]] * w).sum(1); N /= np.linalg.norm(N, axis=1)[:, None]; a, phi = above(P)
    k = rng.random(n) < smooth(-.03 , .10, a + rng.normal(0, .015, n)) ; return P[k], N[k], a[k], phi[k]
U = lambda d: d / (np.linalg.norm(d, axis=1)[:, None] + 1e-9)
def style(P, N, a, phi, r):
    """flow direction, length and lift for strands at P"""
    h = (P[:, 2] - eyeP[2]) / hz; topw = smooth(.62, 1.0, h); part = smooth(-.026, .026, P[:, 0] - HC['part'] - .012 * smooth(cy0, cy0 + .07, P[:, 1]))   # parting on his left
    front = smooth(.0, .07, cy0 - P[:, 1])
    crown = smooth(.02, .09, P[:, 1] - cy0)                 # the back of the crown falls backwards, not sideways
    sweep = np.c_[-1 + .8 * crown, .25 - .55 * front + .9 * crown, .10 * np.ones(len(P))]; other = np.c_[.7 - .5 * crown, .35 + .6 * crown, -.8 * np.ones(len(P))]
    down = np.c_[.0 * P[:, 0], np.where(phi < 120, .45, .05), -np.ones(len(P))]
    d = U(sweep) * (1 - part)[:, None] + U(other) * part[:, None]; d = U(d * topw[:, None] + U(down) * (1 - topw[:, None]))
    L = HC['side'] + (HC['top'] - HC['side']) * topw ** 1.3 * (1 - .25 * part); L = L * (.35 + .65 * smooth(0, .3, a)) * (.75 + .35 * r)
    lift = .35 + .25 * topw + .45 * topw * front
    return d, L, lift, topw
def grow(P, N, a, phi, n=9):
    r = rng.random(len(P)); d, L, lift, tw = style(P, N, a, phi, r); X = [P - N * .001]; q = P; seg = (L / (n - 1))[:, None]
    wob = U(rng.normal(size=(len(P), 3)))
    for i in range(1, n):
        s = i / (n - 1); _, j = tree.query(q); Nn = tn[j]; d, _, _, _ = style(q, Nn, *above(q), r)
        fl = d - (d * Nn).sum(1)[:, None] * Nn * .9
        v = U(U(fl) + Nn * (lift * (1 - s) ** 1.2 * 1.5)[:, None] + wob * (.10 + .10 * s))
        q = q + v * seg; _, j = tree.query(q); hgt = ((q - tp[j]) * tn[j]).sum(1); mn = .0008 + (.002 + .007 * r) * tw * s
        q = q + tn[j] * np.clip(mn - hgt, 0, None)[:, None]; X.append(q)
    return np.stack(X, 1), tw
G = sample(HC['guides']); GX, _ = grow(*G); gt = cKDTree(G[0])
P, N, a, phi = sample(HC['count']); X, tw = grow(P, N, a, phi); _, j = gt.query(P)
s = np.linspace(0, 1, X.shape[1])[None, :, None]                     # strands gather into soft locks
lock = GX[j] - GX[j][:, :1] + X[:, :1]; k = HC['clump'] * s * (.25 + .75 * tw)[:, None, None]; X = X * (1 - k) + (lock * .55 + GX[j] * .45) * k
print('strands', len(X))
hc = bpy.data.hair_curves.new('hair'); hc.add_curves([X.shape[1]] * len(X)); hc.attributes['position'].data.foreach_set('vector', X.astype(np.float32).ravel())
rad = np.broadcast_to(HC['radius'] * np.linspace(1, .35, X.shape[1]), X.shape[:2]).astype(np.float32).ravel()
(hc.attributes.get('radius') or hc.attributes.new('radius', 'FLOAT', 'POINT')).data.foreach_set('value', rad)
ho = bpy.data.objects.new('hair', hc); sc.collection.objects.link(ho); ho.parent = root
m = bpy.data.materials.new('hair'); m.use_nodes = True; t = m.node_tree; t.nodes.remove(t.nodes['Principled BSDF']); hb = t.nodes.new('ShaderNodeBsdfHairPrincipled')
hb.parametrization = 'MELANIN'; hb.inputs['Melanin'].default_value = HC['melanin']; hb.inputs['Melanin Redness'].default_value = .25; hb.inputs['Roughness'].default_value = .38; hb.inputs['Radial Roughness'].default_value = .5
hb.inputs['Random Color'].default_value = .15; link(t, hb.outputs[0], t.nodes['Material Output'].inputs[0]); hc.materials.append(m)
