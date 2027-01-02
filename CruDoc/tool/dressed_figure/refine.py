"""5. A finer skin, with the hair on it -> sub.npz, skin.npz"""
from paths import *
import bpy, numpy as np, json, sys, runpy, os
import body
G=runpy.run_path(HERE+'/picture.py'); height=G['height']; sm=G['sm']; noise=G['noise']; em=G['em']
from scipy import sparse; from scipy.spatial import cKDTree; from scipy.interpolate import PchipInterpolator
from mathutils.bvhtree import BVHTree; from mathutils import Vector
d=np.load('fit2.npz',allow_pickle=True); wt=np.load('wt.npz'); used=d['used']; X,F,W91=wt['X'],wt['F'],wt['W']; n=len(X); V=d['V'][used]; fu=d['fu']; vt=d['vt']
mn=list(d['names']); W=d['w'][used]; arm0=np.clip(W[:,[i for i,b in enumerate(mn) if b.startswith(('upperarm','lowerarm','wrist','finger','metacarpal'))]].sum(1),0,1)
bpy.ops.wm.read_factory_settings(use_empty=True); sc=bpy.context.scene; sc.gravity=(0,-9.81,0)
def sub(cols,uv=False):
    me=bpy.data.meshes.new('b'); me.from_pydata(cols.tolist(),[],F.tolist())
    if uv: me.uv_layers.new(name='uv').data.foreach_set('uv',vt[fu].ravel())
    o=bpy.data.objects.new('b',me); sc.collection.objects.link(o); s=o.modifiers.new('s','SUBSURF'); s.levels=1; s.subdivision_type='CATMULL_CLARK'; s.uv_smooth='PRESERVE_BOUNDARIES'; s.use_limit_surface=False
    bpy.context.view_layer.update(); e=o.evaluated_get(bpy.context.evaluated_depsgraph_get()).to_mesh(); k=len(e.vertices); v=np.empty(k*3); e.vertices.foreach_get('co',v); r=v.reshape(-1,3).astype(float)
    if uv:
        q=np.empty(len(e.loops),int); e.loops.foreach_get('vertex_index',q); u=np.empty(len(e.loops)*2); e.uv_layers[0].data.foreach_get('uv',u); r=(r,q.reshape(-1,4),u.reshape(-1,4,2))
    bpy.data.objects.remove(o); return r
bV,Q,quv=sub(X,True); nv=len(bV)
ext=np.c_[W91,V,arm0,em[used],d['soft']]; 
if ext.shape[1]%3: ext=np.c_[ext,np.zeros((n,3-ext.shape[1]%3))]
E=np.concatenate([sub(ext[:,i:i+3]) for i in range(0,ext.shape[1],3)],1); w91=np.clip(E[:,:91],0,None); w91/=w91.sum(1,keepdims=True); bR=E[:,91:94]; bA=E[:,94]
bN=body.normals(bV,Q); bT=np.r_[Q[:,[0,1,2]],Q[:,[0,2,3]]]; tuv=np.r_[quv[:,[0,1,2]],quv[:,[0,2,3]]]
bE=np.unique(np.sort(np.r_[Q[:,:2],Q[:,1:3],Q[:,2:4],Q[:,[3,0]]],1),axis=0)
np.savez('sub.npz',V=bV,Q=Q,uv=quv,w=w91,R=bR,A=bA,N=bN,T=bT,tuv=tuv,E=bE)
# hair volume
hd=np.where(bV[:,1]>1.47)[0]; h=height(bV[hd],bN[hd]); skinV=bV.copy(); skinV[hd]+=bN[hd]*h[:,None]; print('hair up to mm',h.max()*1e3, 'verts',nv)
np.savez('skin.npz',V=skinV)
