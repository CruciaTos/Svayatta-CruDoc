"""Blender (bpy) scene: python render.py front|back|side out.png [--res H] [--spp N] [--crop x0 y0 x1 y1]"""
import sys, os, json, math, argparse
import numpy as np, bpy
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
import body
ap = argparse.ArgumentParser()
ap.add_argument('views', nargs='+'); ap.add_argument('--out', default='/home/claude/fig/tmp/r'); ap.add_argument('--res', type=int, default=960)
ap.add_argument('--spp', type=int, default=32); ap.add_argument('--crop', type=float, nargs=4); ap.add_argument('--nohair', action='store_true'); ap.add_argument('--nocloth', action='store_true')
ap.add_argument('--yaw', type=float)
A = ap.parse_args()
C = json.load(open(os.environ.get('FIG_JSON', HERE + '/figure.conf'))); B = body.build(C)
bpy.ops.wm.read_factory_settings(use_empty=True); sc = bpy.context.scene
root = bpy.data.objects.new('root', None); sc.collection.objects.link(root)

def to_world(P):
    """MakeHuman (dm-ish, y up, z front) -> metres, z up, facing -y, soles on z=0"""
    P = (P - [0, B['y0'], 0]) * B['scale']; return np.c_[P[:, 0], -P[:, 2], P[:, 1]]

def mesh(name, P, faces, uv=None, fuv=None, sub=0):
    used = np.unique(faces); m = np.full(len(P), -1); m[used] = np.arange(len(used)); F = m[faces]
    me = bpy.data.meshes.new(name); me.from_pydata(P[used].tolist(), [], [list(dict.fromkeys(q)) for q in F.tolist()])
    if uv is not None:
        l = me.uv_layers.new(name='uv'); co = []
        for q, t in zip(F, fuv):
            seen = set()
            for a, b in zip(q, t):
                if a not in seen: seen.add(a); co.append(uv[b])
        l.data.foreach_set('uv', np.array(co).ravel())
    me.polygons.foreach_set('use_smooth', [True] * len(me.polygons)); me.update()
    o = bpy.data.objects.new(name, me); sc.collection.objects.link(o); o.parent = root
    if sub:
        s = o.modifiers.new('sub', 'SUBSURF'); s.levels = s.render_levels = sub
    return o, used

def nodes(name):
    m = bpy.data.materials.new(name); m.use_nodes = True; t = m.node_tree
    return m, t, t.nodes['Principled BSDF']
def link(t, a, b): t.links.new(a, b)
def image(t, path, cs='sRGB'):
    n = t.nodes.new('ShaderNodeTexImage'); n.image = bpy.data.images.load(path); n.image.colorspace_settings.name = cs; return n

RIG = json.load(open(body.MH + 'rigs/default.mhskel'))['joints']; body_joint = lambda n: RIG[n]
# ---------------------------------------------------------------- skin
W = to_world(B['posed'])
bod, used = mesh('body', W, B['f'], B['vt'], B['fu'], 2)
m, t, p = nodes('skin'); tex = image(t, HERE + '/skin.png' if os.path.exists(HERE + '/skin.png') else body.AR + 'textures/skin_young_caucasian_male_bare.jpg')
link(t, tex.outputs[0], p.inputs['Base Color']); p.inputs['Roughness'].default_value = .6
p.inputs['Subsurface Weight'].default_value = .18; p.inputs['Subsurface Radius'].default_value = (.010, .004, .002); p.inputs['Subsurface Scale'].default_value = 1
p.inputs['Specular IOR Level'].default_value = .28
bod.data.materials.append(m)

# ---------------------------------------------------------------- eyes
P, f, fu, uv = body.proxy('proxies/eyes_high-poly.pack', B['posed'])
keep = ~((uv[fu].mean(1)[:, 0] > .86) & (uv[fu].mean(1)[:, 1] < .14)); f, fu = f[keep], fu[keep]
eye, _ = mesh('eyes', to_world(P), f, uv, fu, 1)
m, t, p = nodes('eye'); tex = image(t, body.AR + 'textures/eyes_darkbrown.png')
link(t, tex.outputs[0], p.inputs['Base Color']); p.inputs['Roughness'].default_value = .3; p.inputs['Specular IOR Level'].default_value = .08; p.inputs['Coat Weight'].default_value = .22; p.inputs['Coat Roughness'].default_value = .05
eye.data.materials.append(m)
for kind in ('eyebrows_' + C.get('brow', 'eyebrow001'), 'eyelashes_' + C.get('lash', 'eyelashes01')):
    P, f, fu, uv = body.proxy(f'proxies/{kind}.pack', B['posed'])
    o, _ = mesh(kind, to_world(P), f, uv, fu, 1)
    m, t, p = nodes(kind); tex = image(t, body.AR + f'textures/{kind}.png')
    mul = t.nodes.new('ShaderNodeMix'); mul.data_type = 'RGBA'; mul.inputs[0].default_value = .8; mul.inputs[7].default_value = (.012, .008, .006, 1)
    link(t, tex.outputs[0], mul.inputs[6]); link(t, mul.outputs[2], p.inputs['Base Color']); link(t, tex.outputs[1], p.inputs['Alpha']); p.inputs['Roughness'].default_value = .7
    p.inputs['Specular IOR Level'].default_value = .1
    o.data.materials.append(m)
if os.path.exists(HERE + '/hair.py') and not A.nohair: exec(open(HERE + '/hair.py').read())
if os.path.exists(HERE + '/cloth.py') and not A.nocloth: exec(open(HERE + '/cloth.py').read())

# ---------------------------------------------------------------- light and camera (fixed; the figure turns)
def area(name, loc, size, power, col, at=(0, 0, 1.0)):
    l = bpy.data.lights.new(name, 'AREA'); l.shape = 'RECTANGLE'; l.size, l.size_y = size; l.energy = power; l.color = col
    o = bpy.data.objects.new(name, l); o.location = loc; sc.collection.objects.link(o)
    import mathutils; o.rotation_euler = (mathutils.Vector(at) - o.location).to_track_quat('-Z', 'Y').to_euler(); return o
area('key', (-2.0, -3.2, 2.5), (1.8, 2.2), 168, (1, .97, .93))
area('fill', (2.6, -2.8, 1.3), (2.2, 2.4), 70, (.95, .97, 1))
area('rimL', (-2.0, 2.0, 1.6), (.6, 2.4), 32, (.86, .93, 1))
area('rimR', (2.0, 2.0, 1.6), (.6, 2.4), 32, (.86, .93, 1))
w = bpy.data.worlds.new('w'); sc.world = w; w.use_nodes = True; w.node_tree.nodes['Background'].inputs[0].default_value = (.9, .95, 1, 1); w.node_tree.nodes['Background'].inputs[1].default_value = .38
cam = bpy.data.cameras.new('cam'); co = bpy.data.objects.new('cam', cam); sc.collection.objects.link(co); sc.camera = co
TALL = C['metres'] + .016          # with hair
H = TALL / .88; cam.sensor_fit = 'VERTICAL'; cam.sensor_height = 24
D = 40.0; cam.lens = 24 * D / H; co.location = (0, -D, TALL / 2); co.rotation_euler = (math.pi / 2, 0, 0)
sc.render.engine = 'CYCLES'; cy = sc.cycles; cy.device = 'CPU'; cy.samples = A.spp; cy.use_adaptive_sampling = True; cy.adaptive_threshold = .015
cy.use_denoising = True; cy.denoiser = 'OPENIMAGEDENOISE'; cy.max_bounces = 6; cy.transparent_max_bounces = 24
sc.render.film_transparent = True; sc.render.resolution_x = A.res * 3 // 4; sc.render.resolution_y = A.res
sc.view_settings.view_transform = 'Standard'; sc.render.image_settings.file_format = 'PNG'; sc.render.image_settings.color_mode = 'RGBA'
if A.crop:
    r = sc.render; r.use_border = r.use_crop_to_border = True; x0, y0, x1, y1 = A.crop; r.border_min_x, r.border_max_x, r.border_min_y, r.border_max_y = x0, x1, 1 - y1, 1 - y0
for v in A.views:
    root.rotation_euler = (0, 0, {'front': 0, 'back': math.pi, 'side': math.pi / 2, 'q': math.radians(A.yaw or 35)}[v])
    sc.render.filepath = f'{A.out}_{v}.png'; bpy.ops.render.render(write_still=True)
