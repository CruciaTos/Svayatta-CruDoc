"""6. The top and the shorts, hung by Blender's cloth solver -> cloth.npz"""
from paths import *
import bpy, numpy as np, json, sys; from scipy import sparse; from scipy.interpolate import PchipInterpolator; from scipy.spatial import cKDTree
import body
D=np.load('sub.npz'); V,Q,N,R,A_,T,E,W=(D[k] for k in('V','Q','N','R','A','T','E','w')); d=np.load('fit2.npz',allow_pickle=True)
C=json.load(open(CONF))['cloth']; RIG=json.load(open(body.MH+'rigs/default.mhskel'))['joints']; sh=d['V'][RIG['upperarm01.L____head']].mean(0)
sm=lambda a,b,x:(lambda t:t*t*(3-2*t))(np.clip((x-a)/(b-a),0,1)); x,y,z=V.T; nk=C['neck']; ah=np.array(C['armhole'])
bpy.ops.wm.read_factory_settings(use_empty=True); sc=bpy.context.scene; sc.gravity=(0,-9.81,0)
dx=np.abs(R[:,0])-sh[0]; dy=-(R[:,2]-sh[2])
hole=PchipInterpolator(*ah.T)(np.clip(dy,ah[0,0],ah[-1,0]))-dx-.002
f_neck=(nk['front']-.004+(.088-R[:,2])*nk['slope']+nk['side']*R[:,0]**2-R[:,1])*.85; f_neck=np.where(R[:,1]<1.30,.2,f_neck)
TOPH,WAIST,HEM=.925,1.02,.60; arm=A_>.35
smax=lambda a,b,k:.5*(a+b+np.sqrt((a-b)**2+k*k))
AX=1.262; under=(AX-R[:,1])*.8; cover=np.minimum(smax(hole,under,.035)-.006,(.42-A_)*.16); cover=np.where((A_<.01)&(np.abs(R[:,0])<.11),.2,cover)
f_top=np.minimum.reduce([f_neck,cover,y-TOPH]); e_top=np.minimum(f_neck,cover); 
f_sho=np.where(arm,-.5,np.minimum(y-HEM,WAIST-y))
def taut(mask,gap,it):
    idx=np.where(mask)[0]; m=np.full(len(V),-1); m[idx]=np.arange(len(idx)); e=m[E]; e=e[(e>=0).all(1)]; e=np.r_[e,e[:,::-1]]
    Ad=sparse.coo_matrix((np.ones(len(e)),(e[:,0],e[:,1])),(len(idx),)*2).tocsr(); dg=np.maximum(np.asarray(Ad.sum(1)).ravel(),1); L=sparse.diags(1/dg)@Ad
    B,n,g=V[idx],N[idx],gap[idx]; P=B+n*g[:,None]; full=np.bincount(E.ravel(),minlength=len(V))[idx]; edge=dg<full
    for _ in range(it):
        q=.35*P+.65*(L@P); q[edge]=P[edge]; dd=((q-B)*n).sum(1); P=q+n*np.clip(g-dd,0,None)[:,None]
    for _ in range(4): q=.5*P+.5*(L@P); q[edge]=P[edge]; P=q
    return idx,m,P,L
def drape(P,F4,pin,grow,frames,bend=.08,dist=.0025):
    me=bpy.data.meshes.new('c'); me.from_pydata(P.tolist(),[],F4.tolist()); o=bpy.data.objects.new('c',me); sc.collection.objects.link(o)
    bm=bpy.data.meshes.new('b'); bm.from_pydata(V.tolist(),[],Q.tolist()); b=bpy.data.objects.new('b',bm); sc.collection.objects.link(b); b.modifiers.new('hit','COLLISION'); b.collision.thickness_outer=.002; b.collision.thickness_inner=.02; b.collision.cloth_friction=12; b.collision.damping=.6
    m=o.modifiers.new('cloth','CLOTH'); s=m.settings; s.quality=6; s.mass=.18; s.air_damping=2; s.time_scale=.8; s.tension_stiffness=s.compression_stiffness=14; s.shear_stiffness=5; s.bending_stiffness=bend; s.tension_damping=s.compression_damping=8; s.shear_damping=5; s.bending_damping=.6; s.shrink_min=-grow
    k=m.collision_settings; k.use_collision=True; k.distance_min=dist; k.collision_quality=4; k.use_self_collision=False; g=o.vertex_groups.new(name='pin'); g.add(np.where(pin)[0].tolist(),1,'REPLACE'); s.vertex_group_mass='pin'; m.point_cache.frame_start=1; m.point_cache.frame_end=frames
    for f in range(1,frames+1): sc.frame_set(f)
    e=o.evaluated_get(bpy.context.evaluated_depsgraph_get()).to_mesh(); r=np.empty(len(P)*3); e.vertices.foreach_get('co',r); bpy.data.objects.remove(o); bpy.data.objects.remove(b); return r.reshape(-1,3)
def clip(X,F,T):
    """cut along F=0; X carries all columns"""
    F=F.copy(); X=X.copy(); E_=np.unique(np.sort(np.r_[T[:,:2],T[:,1:],T[:,[0,2]]],1),axis=0); best=np.full(len(F),.45); X0,F0=X.copy(),F.copy()
    for a,b in E_[(F0[E_[:,0]]>0)!=(F0[E_[:,1]]>0)]:
        t=F0[a]/(F0[a]-F0[b]); i,j,t=(a,b,t) if t<.5 else (b,a,1-t)
        if t<best[i]: best[i]=t; X[i]=X0[i]+t*(X0[j]-X0[i]); F[i]=0
    pts=list(X); tri=[]; cache={}; s=F>0; T=T[s[T].any(1)]; ok=F>=0
    def cut(a,b):
        k=(min(a,b),max(a,b))
        if k not in cache: t=F[a]/(F[a]-F[b]); cache[k]=len(pts); pts.append(X[a]+t*(X[b]-X[a]))
        return cache[k]
    for t in T:
        if ok[t].all(): tri.append(list(t)); continue
        poly=[]
        for i in range(3):
            a,b=t[i],t[(i+1)%3]
            if ok[a]: poly.append(a)
            if F[a]*F[b]<0: poly.append(cut(a,b))
        for i in range(1,len(poly)-1): tri.append([poly[0],poly[i],poly[i+1]])
    return np.array(pts),np.array(tri)
out={}; ARMB=[i for i,b in enumerate(json.load(open('names.json'))) if b[:-1] in('hum','ulna','rad')]
def garment(name,F,gap,it,sim,over=None,edge=None):
    mask=F>-.04; idx,m,P,L=taut(mask,gap,it); F4=m[Q]; F4=F4[(F4>=0).all(1)]; P0=P
    if sim: P=sim(idx,P,F4)
    off=((P-V[idx])*N[idx]).sum(1); assert off.mean()<.012,('the cloth flew off, run again',name,off.mean())
    for _ in range(2): P=.5*P+.5*(L@P)
    off=((P-V[idx])*N[idx]).sum(1); P=P+N[idx]*np.clip(.0022-off,0,None)[:,None]
    if edge is not None:            # the neck and the armholes lie on the skin
        off=((P-V[idx])*N[idx]).sum(1); mx=.0024+.28*np.clip(edge[idx],0,None); P=P-N[idx]*np.clip(off-mx,0,None)[:,None]; P=P-((P-V[idx])-((P-V[idx])*N[idx]).sum(1)[:,None]*N[idx])*(1-sm(0,.03,edge[idx]))[:,None]
    if over is not None:            # hangs outside the other garment
        o=over[idx]; off=((P-V[idx])*N[idx]).sum(1); need=np.nan_to_num(o,nan=-1)+.0035; P=P+N[idx]*np.clip(need-off,0,None)[:,None]*(~np.isnan(o))[:,None]
    o=np.full(len(V),np.nan); o[idx]=((P-V[idx])*N[idx]).sum(1)
    Wc=W[idx].copy()
    Wc/=Wc.sum(1,keepdims=True)
    if name=='top':            # cloth does not creep into the armpit: it follows the arm less, and smoothly
        Wc[:,ARMB]*=.55; Wc/=Wc.sum(1,keepdims=True)
        lo_=sm(.98,1.06,y[idx])[:,None]
        for _ in range(10): Wc=Wc+lo_*.6*((L@Wc)-Wc)
        up=sm(1.06,1.16,y[idx])[:,None]
        for _ in range(90): Wc=Wc+up*.7*((L@Wc)-Wc)
        Wc/=Wc.sum(1,keepdims=True)
    t=m[T]; t=t[(t>=0).all(1)]; X,tt=clip(np.c_[P,V[idx],N[idx],F[idx],Wc],F[idx],t); u=np.unique(tt); k=np.full(len(X),-1); k[u]=np.arange(len(u)); X=X[u]; tt=k[tt]
    out[name]=(X,tt); print(name,len(X),len(tt),'sits mm mean %.1f max %.1f'%(np.nanmean(o)*1e3,np.nanmax(o)*1e3)); return o
# shorts: fitted at the waist, looser to the hem
loose=sm(.95,.62,y); inner=sm(.05,.0,np.abs(x))
g=.003+.012*loose*(1-.6*inner)
def s_sim(idx,P,F4):
    p=drape(P,F4,y[idx]>.93,.03,26,.12); k=sm(.95,.86,y[idx]); return P+k[:,None]*(p-P)
os_=garment('shorts',f_sho,g,14,s_sim)
def t_sim(idx,P,F4):
    p=drape(P,F4,(R[idx,1]>1.33)|(y[idx]>1.36),.035,30,.08); k=sm(1.36,1.24,y[idx]); return P+k[:,None]*(p-P)
garment('top',f_top,np.full(len(V),.0035),30,t_sim,os_,e_top)
np.savez('cloth.npz',**{f'{k}_{a}':v for k,(X,t) in out.items() for a,v in(('X',X),('t',t))},f_top=f_top,f_sho=f_sho)
