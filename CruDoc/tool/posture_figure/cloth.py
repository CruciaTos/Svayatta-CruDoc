# Plain fitted tee and mid-thigh shorts, cut from the figure's own surface (runs inside render.py). Own work, no outside asset.
from scipy import sparse
from scipy.spatial import cKDTree as cKDTree_
CC = C['cloth']
if 'rest' not in bod.data.attributes:
    bod.data.attributes.new('rest', 'FLOAT_VECTOR', 'POINT').data.foreach_set('vector', B['rest'][used].astype(np.float32).ravel())
    bod.data.attributes.new('armw', 'FLOAT', 'POINT').data.foreach_set('value', B['arm'][used])
def evaluated2(o):
    e = o.evaluated_get(bpy.context.evaluated_depsgraph_get()); me = e.to_mesh(); me.calc_loop_triangles(); k = len(me.vertices)
    v, n, r = (np.empty(k * 3) for _ in range(3)); me.vertices.foreach_get('co', v); me.vertices.foreach_get('normal', n); me.attributes['rest'].data.foreach_get('vector', r)
    t = np.empty(len(me.loop_triangles) * 3, int); me.loop_triangles.foreach_get('vertices', t); ed = np.empty(len(me.edges) * 2, int); me.edges.foreach_get('vertices', ed)
    global bA, bQ; bQ = np.empty(len(me.loops), int); me.loops.foreach_get('vertex_index', bQ); bQ = bQ.reshape(-1, 4)
    bA = np.empty(k); me.attributes['armw'].data.foreach_get('value', bA)
    return v.reshape(-1, 3), n.reshape(-1, 3), r.reshape(-1, 3), t.reshape(-1, 3), ed.reshape(-1, 2)
def sm(a, b, x): t = np.clip((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t)
from scipy.interpolate import PchipInterpolator
Jr = {k: B['rest'][v].mean(0) for k, v in RIG.items()}; sh = Jr['upperarm01.L____head']
nk, ah = CC['neck'], np.array(CC['armhole'])
def cuts(P, R, A_):
    """signed distance (m) inside the top and the shorts; P posed, R rest pose, A_ how much a point belongs to the arm"""
    x, y, z = P.T; arm = A_ > .35
    dx, dy = (np.abs(R[:, 0]) - sh[0]) * B['scale'], (R[:, 1] - sh[1]) * B['scale']                 # armhole drawn on the rest pose
    hole = PchipInterpolator(*ah.T)(np.clip(dy, ah[0, 0], ah[-1, 0])) - dx
    f_neck = (nk['front'] + (y + .088) * nk['slope'] + nk['side'] * x ** 2 - z) * .85; f_neck = np.where(z < 1.30, .2, f_neck)   # crew neck
    top = np.minimum.reduce([f_neck, hole, z - CC['top_hem']])
    sho = np.where(arm, -.5, np.minimum(z - CC['shorts_hem'], CC['waist'] - z)); return top, sho, f_neck, hole
bV, bN, bR, bT, bE = evaluated2(bod); bx, by, bz = bV.T
f_top, f_shorts, f_neck, f_sleeve = cuts(bV, bR, bA)
mid = sm(.085, .035, np.abs(bx)) * sm(.84, .885, bz) * sm(1.04, .98, bz)            # between the legs the cloth hangs straight across

def taut(mask, gap, it):
    """surface held off the skin by `gap` and pulled tight like cloth, so it bridges hollows instead of sinking in"""
    idx = np.where(mask)[0]; m = np.full(len(bV), -1); m[idx] = np.arange(len(idx)); e = m[bE]; e = e[(e >= 0).all(1)]; e = np.r_[e, e[:, ::-1]]
    Ad = sparse.coo_matrix((np.ones(len(e)), (e[:, 0], e[:, 1])), (len(idx),) * 2).tocsr(); dg = np.maximum(np.asarray(Ad.sum(1)).ravel(), 1); L = sparse.diags(1 / dg) @ Ad
    Bp, N, g = bV[idx], bN[idx], gap[idx]; P = Bp + N * g[:, None]; edge = np.zeros(len(idx), bool)
    full = np.bincount(bE.ravel(), minlength=len(bV))[idx]; edge = dg < full
    for _ in range(it):
        Q = .35 * P + .65 * (L @ P); Q[edge] = P[edge]; d = ((Q - Bp) * N).sum(1); P = Q + N * (np.clip(g - d, 0, None) * (1 - mid[idx]))[:, None]
    for _ in range(4): Q = .5 * P + .5 * (L @ P); Q[edge] = P[edge]; P = Q
    return idx, m, P
def drape(name, P, Q, pin, grow_, frames):
    """let Blender's cloth solver hang the garment on the body, so it gets real folds"""
    me_ = bpy.data.meshes.new('sim'); me_.from_pydata(P.tolist(), [], Q.tolist()); me_.update(); o = bpy.data.objects.new('sim_' + name, me_); sc.collection.objects.link(o)
    c = bod.copy(); c.data = bod.data.copy(); sc.collection.objects.link(c); c.parent = None; c.modifiers['sub'].levels = 1; c.modifiers.new('hit', 'COLLISION')
    c.collision.thickness_outer = .0025; c.collision.thickness_inner = .02; c.collision.cloth_friction = 12; c.collision.damping = .6
    m_ = o.modifiers.new('cloth', 'CLOTH'); st = m_.settings; st.quality = 6; st.mass = .18; st.air_damping = 2; st.time_scale = .8
    st.tension_stiffness = st.compression_stiffness = 14; st.shear_stiffness = 5; st.bending_stiffness = CC['bend']; st.tension_damping = st.compression_damping = 8; st.shear_damping = 5; st.bending_damping = .6
    st.shrink_min = -grow_; cs = m_.collision_settings; cs.use_collision = True; cs.distance_min = .0025; cs.collision_quality = 4; cs.use_self_collision = False
    if pin.any(): g = o.vertex_groups.new(name='pin'); g.add(np.where(pin)[0].tolist(), 1, 'REPLACE'); st.vertex_group_mass = 'pin'
    m_.point_cache.frame_start = 1; m_.point_cache.frame_end = frames
    for f_ in range(1, frames + 1): sc.frame_set(f_)
    e = o.evaluated_get(bpy.context.evaluated_depsgraph_get()).to_mesh(); r = np.empty(len(P) * 3); e.vertices.foreach_get('co', r); r = r.reshape(-1, 3)
    bpy.data.objects.remove(o); bpy.data.objects.remove(c); return r
def clip(P, F, T, ex):
    """cut a triangle mesh along F = 0 for a clean hem; ex = extra per-vertex columns carried along"""
    F = F.copy(); X = np.c_[P, ex]; E_ = np.unique(np.sort(np.r_[T[:, :2], T[:, 1:], T[:, [0, 2]]], 1), axis=0); best = np.full(len(F), .5); X0, F0 = X.copy(), F.copy()
    for a, b in E_[(F0[E_[:, 0]] > 0) != (F0[E_[:, 1]] > 0)]:
        t_ = F0[a] / (F0[a] - F0[b]); i, j, t_ = (a, b, t_) if t_ < .5 else (b, a, 1 - t_)
        if t_ < best[i]: best[i] = t_; X[i] = X0[i] + t_ * (X0[j] - X0[i]); F[i] = 0
    pts, tri, cache = list(X), [], {}; s = F > 0; T = T[s[T].any(1)]; ok_ = F >= 0; keep = np.where(ok_[T].all(1), 3, s[T].sum(1)); T, keep = T, keep
    tri += T[keep == 3].tolist()
    def cut(a, b):
        k = (min(a, b), max(a, b))
        if k not in cache: t_ = F[a] / (F[a] - F[b]); cache[k] = len(pts); pts.append(X[a] + t_ * (X[b] - X[a]))
        return cache[k]
    for t_ in T[keep < 3]:                      # some corner is outside
        poly = []
        for i in range(3):
            a, b = t_[i], t_[(i + 1) % 3]
            if ok_[a]: poly.append(a)
            if (F[a] > 0 and F[b] < 0) or (F[a] < 0 and F[b] > 0): poly.append(cut(a, b))
        for i in range(1, len(poly) - 1): tri.append([poly[0], poly[i], poly[i + 1]])
    return np.array(pts), np.array(tri)
done = {}
def garment(name, F, gap, it, mat, thick, hem, pin=None, grow_=.04, under=None):
    mask = F > -.045; idx, m, P = taut(mask, gap, it); T = m[bT]; T = T[(T >= 0).all(1)]
    if CC['sim'] and name == 'top':
        d0 = P; import hashlib; key = hashlib.md5(P.tobytes() + repr((grow_, CC['bend'], CC['frames'])).encode()).hexdigest()[:12]; cache = os.path.join(os.environ.get('FIG_TMP', '/home/claude/fig/tmp'), f'sim_{name}_{key}.npy')
        if os.path.exists(cache): P = np.load(cache)
        else:
            Q = m[bQ]; Q = Q[(Q >= 0).all(1)]; P = drape(name, P, Q, (pin[idx] if pin is not None else np.zeros(len(P), bool)), grow_, CC['frames']); np.save(cache, P)
            print(name, 'moved (mm): mean %.1f max %.1f' % (np.linalg.norm(P - d0, axis=1).mean() * 1e3, np.linalg.norm(P - d0, axis=1).max() * 1e3))
    if CC['sim'] and name == 'top':               # real folds on the trunk only; shoulders and hips keep the clean fitted surface
        k_ = sm(1.34, 1.22, bV[idx, 2]) * sm(.99, 1.05, bV[idx, 2]); P = d0 + k_[:, None] * (P - d0)
    off = np.full(len(bV), np.nan); off[idx] = ((P - bV[idx]) * bN[idx]).sum(1); done[name] = off; F = F[idx]
    if name == 'top' and 'shorts' in done:                     # the top hangs outside the shorts
        u = np.nan_to_num(done['shorts'][idx], nan=-1); P = P + bN[idx] * (np.clip(u + .004 - off[idx], 0, .02) * (u > -.5) * sm(CC['top_hem'] + .07, CC['top_hem'] + .02, bV[idx, 2]))[:, None]
    if name == 'top': F = np.minimum.reduce([f_neck[idx], f_sleeve[idx], P[:, 2] - CC['top_hem']])          # level hems, measured on the draped cloth
    if name == 'shorts': F = np.minimum(np.where(bA[idx] > .35, -.5, P[:, 2] - CC['shorts_hem']), CC['top_hem'] + .012 - P[:, 2])      # nothing of the shorts higher up under the top
    X, T = clip(P, F, T, np.c_[F if name == 'top' else P[:, 2] - CC['shorts_hem']])
    o, uu = mesh(name, X[:, :3], T)
    o.data.attributes.new('hem', 'FLOAT', 'POINT').data.foreach_set('value', X[uu, 3])
    # a sewn hem: cloth a touch thicker in the last 2 cm, and a stitch line in the material
    g_ = o.vertex_groups.new(name='th')
    w_ = np.round(1 - .5 * sm(hem * .8, hem * 1.1, X[uu, 3]), 2)
    for lev in np.unique(w_): g_.add(np.where(w_ == lev)[0].tolist(), float(lev), 'REPLACE')
    sd = o.modifiers.new('thick', 'SOLIDIFY'); sd.thickness = thick; sd.offset = 1; sd.vertex_group = 'th'; sd.use_rim = True
    o.data.materials.append(mat); return o
def fabric(name, col, hem):
    m, t, p = nodes(name); p.inputs['Base Color'].default_value = (*col, 1); p.inputs['Roughness'].default_value = .85; p.inputs['Specular IOR Level'].default_value = .2
    p.inputs['Sheen Weight'].default_value = .15; p.inputs['Sheen Roughness'].default_value = .5
    a = t.nodes.new('ShaderNodeAttribute'); a.attribute_name = 'hem'
    r = t.nodes.new('ShaderNodeValToRGB'); r.color_ramp.elements[0].position = 0; r.color_ramp.elements[0].color = (1, 1, 1, 1)
    e = r.color_ramp.elements; e[1].position = 1; e[1].color = (1, 1, 1, 1)
    for d_, c_ in ((hem * .93, 1), (hem, .72), (hem * 1.08, 1)): x = e.new(d_ * 10); x.color = (c_, c_, c_, 1)
    k = t.nodes.new('ShaderNodeMath'); k.operation = 'MULTIPLY'; k.inputs[1].default_value = 10; link(t, a.outputs['Fac'], k.inputs[0]); link(t, k.outputs[0], r.inputs[0])
    x = t.nodes.new('ShaderNodeMix'); x.data_type = 'RGBA'; x.blend_type = 'MULTIPLY'; x.inputs[0].default_value = 1; x.inputs[6].default_value = (*col, 1); link(t, r.outputs[0], x.inputs[7]); link(t, x.outputs[2], p.inputs['Base Color'])
    return m
srgb = lambda h: tuple(((int(h[i:i + 2], 16) / 255 + .055) / 1.055) ** 2.4 for i in (1, 3, 5))
# how far the cloth stands off the skin (metres)
torso = sm(1.30, 1.12, bz); gt_ = CC['gap'] + CC['ease'][0] * torso; gt_ = .0008 + (gt_ - .0008) * sm(0, .03, np.minimum(f_neck, f_sleeve))
gs_ = CC['gap'] + CC['ease'][1] * sm(.85, CC['shorts_hem'], bz)
garment('shorts', f_shorts, gs_, 250, fabric('shorts', srgb(CC['shorts_colour']), .022), .0022, .022, pin=bz > CC['waist'] - .03, grow_=CC['grow'][1])
garment('top', f_top, gt_, 250, fabric('top', srgb(CC['top_colour']), .018), .0016, .018, pin=(f_neck < .03) & (bz > 1.36) | (f_sleeve < .03) & (bz > 1.36), grow_=CC['grow'][0])

# the skin under the clothes is not drawn
ft, fs, _, _ = cuts(W[used], B['rest'][used], B['arm'][used]); hg = bod.vertex_groups.new(name='under'); hg.add(np.where((ft > .05) | (fs > .04))[0].tolist(), 1, 'REPLACE')
mk = bod.modifiers.new('under', 'MASK'); mk.vertex_group = 'under'; mk.invert_vertex_group = True
