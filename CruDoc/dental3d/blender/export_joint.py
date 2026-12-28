# The jaw joint for the mouth view: the back of the jaw bone, the small disc and the socket in the skull,
# fitted to our hinge and lower teeth. From Z-Anatomy / BodyParts3D (CC BY-SA 4.0, see public/models/LICENSE-joint.txt).
#   blender -b <Z-Anatomy Startup.blend> --python export_joint.py -- <scene_manifest.json> <joint.glb>
import bpy, bmesh, json, sys, numpy as np
from mathutils import Matrix, Vector
man, out = sys.argv[sys.argv.index('--') + 1:]
M = json.load(open(man)); teeth = {p['fdi']: p for p in M['parts'] if p['kind'] == 'tooth'}
O = bpy.data.objects
def pts(o):
    e = o.evaluated_get(bpy.context.evaluated_depsgraph_get()); w = o.matrix_world
    return np.array([w @ v.co for v in e.data.vertices])
def crown(name):
    p = pts(O[name]); z = p[:, 2]; return p[z > z.max() - (z.max() - z.min()) * 0.35].mean(0)
mand = pts(O['Mandible'])
def condyle(side):  # the highest far-back part of each half
    p = mand[mand[:, 0] * side > 0.03]; back = p[p[:, 1] > np.quantile(p[:, 1], 0.55)]
    top = back[back[:, 2] > back[:, 2].max() - 0.006]; return top.mean(0)
sx = 1 if pts(O['Articular disc of temporomandibular joint.l'])[:, 0].mean() > 0 else -1
src, dst, w = [], [], []
h = M['jawHinge']['point']
cl, cr = condyle(sx), condyle(-sx)
src += [(cl + cr) / 2]; dst += [h]; w += [4]
for f, n in [(31, 'central incisor'), (33, 'canine'), (36, 'first molar'), (37, 'second molar')]:
    l = [crown(o.name) for o in O if o.type == 'MESH' and n in o.name.lower() and 'lower' in o.name.lower() and o.name.endswith(('.l', '.r')) and len(o.data.vertices) > 30][:2]
    if len(l) < 2: print('NO', n); continue
    q = teeth[f]['position']; src += [(l[0] + l[1]) / 2]; dst += [[0, 0, q[2]]]; w += [1]
src, dst, w = np.array(src), np.array(dst, float), np.array(w, float)
# Blender: x side, y back(+), z up -> viewer: x side, y up, z front
A = np.stack([src[:, 1] * -1, src[:, 2]], 1); B = np.stack([dst[:, 2], dst[:, 1]], 1)
a0, b0 = np.average(A, 0, w), np.average(B, 0, w); H = ((A - a0) * w[:, None]).T @ (B - b0)
th = np.arctan2(H[0, 1] - H[1, 0], H[0, 0] + H[1, 1]); R = np.array([[np.cos(th), np.sin(th)], [-np.sin(th), np.cos(th)]])
s = np.sum(((A - a0) @ R) * (B - b0) * w[:, None]) / np.sum(w[:, None] * (A - a0) ** 2)
def fit(p):
    q = (np.stack([-p[:, 1], p[:, 2]], 1) - a0) @ R * s + b0
    return np.stack([p[:, 0] * sx * s, q[:, 1], q[:, 0]], 1)
print('FIT scale %.0f turn %.1f' % (s, np.degrees(th)), 'miss', np.round(np.hypot(*(((A - a0) @ R * s + b0) - B).T), 1), 'condyles', fit(np.array([cl, cr])).round(1).tolist(), 'jaw', fit(mand).min(0).round(), fit(mand).max(0).round())
made = []
def part(name, srcs, keep, target):
    bm = bmesh.new()
    for o in srcs:
        e = o.evaluated_get(bpy.context.evaluated_depsgraph_get()); me = e.to_mesh(); base = len(bm.verts)
        P = fit(np.array([o.matrix_world @ v.co for v in me.vertices])); vs = [bm.verts.new((p[0], -p[2], p[1])) for p in P]
        for f in me.polygons:
            try: bm.faces.new([vs[i] for i in f.vertices])
            except ValueError: pass
    bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=0.02)
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not keep(v.co.x, v.co.z, -v.co.y)], context='VERTS')
    bmesh.ops.triangulate(bm, faces=bm.faces[:]); bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    me = bpy.data.meshes.new(name); bm.to_mesh(me); o = O.new(name, me); bpy.context.scene.collection.objects.link(o)
    n = len(me.polygons)
    if n < target * 0.7: m = o.modifiers.new('s', 'SUBSURF'); m.levels = 2 if n < target / 6 else 1
    elif n > target: m = o.modifiers.new('d', 'DECIMATE'); m.ratio = target / n
    me.shade_smooth(); made.append(o); print('PART', name, n, 'faces')
for side, n in ((1, 'left'), (-1, 'right')):
    e = 'l' if side == 1 else 'r'
    part(f'joint_ramus_{n}', [O['Mandible']], lambda x, y, z, k=side: x * k > 14 and z < -14, 5000)
    part(f'joint_disc_{n}', [O[f'Articular disc of temporomandibular joint.{e}']], lambda *a: True, 1200)
    part(f'joint_socket_{n}', [O[f'Temporal bone.{e}']], lambda x, y, z: y > 14 and y < 62 and z > -88 and z < -28, 5000)
for o in list(bpy.context.selected_objects): o.select_set(False)
vl = bpy.context.view_layer; vl.update()
for o in made: o.hide_viewport = False; o.select_set(True)
vl.objects.active = made[0]
bpy.ops.export_scene.gltf(filepath=out, export_format='GLB', use_selection=True, export_apply=True, export_yup=True, export_materials='NONE', export_texcoords=False, export_draco_mesh_compression_enable=True, export_draco_mesh_compression_level=6)
