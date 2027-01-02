"""7. Fewer triangles, soft shade, and everything in one small file -> dress.bin, dress.json, dress.webp"""
from paths import *
import bpy, numpy as np, json, sys, cv2; from scipy.spatial import cKDTree
from mathutils.bvhtree import BVHTree; from mathutils import Vector
import body; from pk import pack,unpack
OUT=sys.argv[1] if len(sys.argv)>1 else VIEWER
s=np.load('sub.npz'); V=np.load('skin.npz')['V']; c=np.load('cloth.npz'); d=np.load('fit2.npz',allow_pickle=True); S=np.load('shell.npz')
bpy.ops.wm.read_factory_settings(use_empty=True); sc=bpy.context.scene
def cut(P,F,uv,ratio,keep=None):
    """fewer triangles, more where it is curved; keep = weight 0..1 of what should stay fine"""
    me=bpy.data.meshes.new('d'); me.from_pydata(P.tolist(),[],F.tolist()); o=bpy.data.objects.new('d',me); sc.collection.objects.link(o)
    if uv is not None: me.uv_layers.new(name='uv').data.foreach_set('uv',uv.ravel())
    if keep is not None:
        g=o.vertex_groups.new(name='k')
        for v_ in np.unique(np.round(keep,2)): g.add(np.where(np.round(keep,2)==v_)[0].tolist(),float(1-v_),'REPLACE')
    m=o.modifiers.new('d','DECIMATE'); m.ratio=ratio; m.use_collapse_triangulate=True
    if keep is not None: m.vertex_group='k'; m.vertex_group_factor=1.5
    bpy.context.view_layer.update(); e=o.evaluated_get(bpy.context.evaluated_depsgraph_get()).to_mesh(); e.calc_loop_triangles(); v=np.empty(len(e.vertices)*3); e.vertices.foreach_get('co',v); t=np.empty(len(e.loop_triangles)*3,int); e.loop_triangles.foreach_get('vertices',t); l=np.empty(len(t),int); e.loop_triangles.foreach_get('loops',l); q=None
    if uv is not None: u=np.empty(len(e.loops)*2); e.uv_layers[0].data.foreach_get('uv',u); q=u.reshape(-1,2)[l].reshape(-1,3,2)
    bpy.data.objects.remove(o); return v.reshape(-1,3).astype(float),t.reshape(-1,3),q
def tn(P,F): n=np.cross(P[F[:,1]]-P[F[:,0]],P[F[:,2]]-P[F[:,0]]); N=np.zeros_like(P); [np.add.at(N,F[:,i],n) for i in range(3)]; return N/(np.linalg.norm(N,axis=1,keepdims=True)+1e-12)
parts=[]
# skin
Vn=body.normals(V,s['Q']); det=(V[:,1]>1.44)|((np.abs(V[:,0])>.2)&(V[:,1]<.86))|(V[:,1]<.09); face=(V[:,1]>1.47)&(V[:,2]>.0); hnd=(np.abs(V[:,0])>.2)&(V[:,1]<.86); keep=np.where(det,np.where(hnd,.34,np.where(face,.30,np.where(V[:,1]<.09,.26,.2))),.85)
P,F,uv=cut(V,s['Q'],s['uv'],.44,keep); i=cKDTree(V).query(P,k=3); w=1/(i[0]+1e-5); w/=w.sum(1,keepdims=True); I=i[1]
N=(Vn[I]*w[...,None]).sum(1); N/=np.linalg.norm(N,axis=1,keepdims=True); W=(s['w'][I]*w[...,None]).sum(1); ft=(c['f_top'][I]*w).sum(1); fs=(c['f_sho'][I]*w).sum(1)
# never outside the skin the tools stand on
bt=BVHTree.FromPolygons(S['P'].tolist(),S['ix'].reshape(-1,3).tolist()); fine=(P[:,1]>1.46)|((np.abs(P[:,0])>.2)&(P[:,1]<.88)); mv=0
for k in np.where(~fine)[0]:
    q,n_,_,r=bt.find_nearest(Vector(P[k])); 
    if r<.004 and np.dot(n_,N[k])>.5:
        o=float(np.dot(P[k]-np.array(q),n_)); 
        if o>-.0004: P[k]-=np.array(n_)*(o+.0004); mv+=1
m_=P[F].mean(1); print('trunk tris',((np.abs(m_[:,0])<.1)&(m_[:,1]>1)&(m_[:,1]<1.3)).sum(),'head',(m_[:,1]>1.47).sum(),'hands',((np.abs(m_[:,0])>.2)&(m_[:,1]<.88)).sum()); print('skin',len(P),len(F),'pulled in',mv)
g=np.zeros(len(F),int); a=ft[F].min(1)>.018; b=fs[F].min(1)>.045; g[a]=1; g[b]=2
parts.append(dict(P=P,F=F,uv=uv,N=N,W=W,g=g,kind=0,e=np.full(len(P),.03),u=np.maximum(np.clip((ft+.055)/.03,0,1),.35*np.clip((fs+.05)/.03,0,1))))
# cloth
def cloth(name,ratio,kind,ga):
    X,t=c[name+'_X'],c[name+'_t']; p0=X[:,:3]; n0=tn(p0,t); edge=np.zeros(len(p0)); 
    e=np.sort(np.r_[t[:,:2],t[:,1:],t[:,[0,2]]],1); u,cn=np.unique(e,axis=0,return_counts=True); rim=np.unique(u[cn==1]); dist=cKDTree(p0[rim]).query(p0)[0]
    P,F,_=cut(p0,t,None,ratio,np.clip(.8-dist/.02,0,.6)); i=cKDTree(p0).query(P,k=3); w=1/(i[0]+1e-5); w/=w.sum(1,keepdims=True); I=i[1]; N=(n0[I]*w[...,None]).sum(1); N/=np.linalg.norm(N,axis=1,keepdims=True); W=(X[:,10:101][I]*w[...,None]).sum(1); dist=(dist[I]*w).sum(1)
    print(name,len(P),len(F)); return dict(P=P,F=F,uv=None,N=N,W=W,g=np.full(len(F),ga),kind=kind,e=dist)
sh=cloth('shorts',.75,2,3); tp=cloth('top',.75,1,5); 
tt=BVHTree.FromPolygons(tp['P'].tolist(),tp['F'].tolist()); deep=np.array([(lambda r:r[0] is not None)(tt.ray_cast(Vector(p),Vector(n),.06)) for p,n in zip(sh['P'],sh['N'])])&(sh['P'][:,1]>.945); sh['g'][deep[sh['F']].all(1)]=4
parts+=[sh,tp]
# eyes
Q,f,fu,u=body.proxy('proxies/eyes_high-poly.pack',d['P']); k=~((u[fu].mean(1)[:,0]>.86)&(u[fu].mean(1)[:,1]<.14)); f,fu=f[k],fu[k]; us=np.unique(f); m=np.full(len(Q),-1); m[us]=np.arange(len(us)); f=m[f]; Q=Q[us]; e=u[fu]; e=np.stack([(2048-8-256+e[...,0]*256)/2048,1-(8+(1-e[...,1])*256)/2048],-1)
nn=body.normals(Q,f); front=(nn[f].mean(1)[:,2]>-.1); f,e=f[front],e[front]; W=np.zeros((len(Q),91)); W[:,json.load(open('names.json')).index('head')]=1
parts.append(dict(P=Q,F=np.r_[f[:,[0,1,2]],f[:,[0,2,3]]],uv=np.r_[e[:,[0,1,2]],e[:,[0,2,3]]],N=nn,W=W,g=np.zeros(2*len(f),int),kind=3,e=np.full(len(Q),.03))); print('eyes',len(Q),2*len(f))
# soft shade where parts of the body are close to each other (only near ones, so it holds in every pose)
occ=BVHTree.FromPolygons(parts[0]['P'].tolist(),parts[0]['F'].tolist()); rng=np.random.default_rng(0); D=rng.normal(size=(40,3)); D/=np.linalg.norm(D,axis=1,keepdims=True)
def ao(p,N,R=.035):
    o=np.zeros(len(p))
    for i,(a,n) in enumerate(zip(p,N)):
        q=Vector(a+n*.0015); x=0
        for v in D:
            v=v+n*1.02; r=occ.ray_cast(q,Vector(v),R)
            if r[0] is not None: x+=1-r[3]/R
        o[i]=x/len(D)
    return np.clip(1-o*1.5,0,1)
allv=[]; idx=[]; grp=[]; base=0
for p in parts:
    A=ao(p['P'],p['N']) if p['kind']!=3 else np.full(len(p['P']),.8)
    if p['kind']==0: A[p['g'].max() if 0 else 0]+=0
    F=p['F']; 
    if p['uv'] is not None: key=np.c_[F.reshape(-1,1),np.round(p['uv'].reshape(-1,2)*65535)].astype(np.int64); U,inv=np.unique(key,axis=0,return_inverse=True); inv=inv.ravel(); v=U[:,0]; uvq=U[:,1:]; F=inv.reshape(-1,3)
    else: v=np.arange(len(p['P'])); uvq=np.zeros((len(v),2),int)
    allv.append((p['P'][v],p['N'][v],p['W'][v],uvq,A[v],np.clip(p['e'][v]/.03,0,1),np.full(len(v),p['kind']),p['u'][v] if 'u' in p else np.full(len(v),{1:0,2:.55,3:0}[p['kind']]))); idx.append(F+base); grp.append(p['g']); base+=len(v)
P,N,W,UV,A,Ed,K,Un=(np.concatenate([a[i] for a in allv]) for i in range(8)); F=np.concatenate(idx); g=np.concatenate(grp); nv=len(P)
# the upper arm turns about its own length: near the shoulder the skin turns only partly (two helper bones, 91 right and 92 left, made in dress.js)
J=json.load(open('joints.json')); nm_=json.load(open('names.json')); W=np.c_[W,np.zeros((len(W),2))]
for k,s_ in enumerate('RL'):
    a,b=np.array(J['hum'+s_]),np.array(J['ulna'+s_]); t=np.clip(((P-a)@(b-a))/((b-a)@(b-a)),0,1); t=np.clip((t-.12)/.78,0,1); t=t*t*(3-2*t); h=nm_.index('hum'+s_); W[:,91+k]=W[:,h]*(1-t); W[:,h]*=t
# order: groups one after the other, neighbours close together (packs smaller, draws faster)
o=np.lexsort((np.round(P[F].mean(1)[:,0]*40),np.round(P[F].mean(1)[:,1]*40),g)); F=F[o]; g=g[o]; _,first=np.unique(F,return_index=True); order=F.ravel()[np.sort(first)]; new=np.full(nv,-1); new[order]=np.arange(len(order)); F=new[F]; P,N,W,UV,A,Ed,K,Un=(x[order] for x in(P,N,W,UV,A,Ed,K,Un)); nv=len(P)
ranges=[[int((g<k).sum()*3),int((g==k).sum()*3)] for k in range(6)]
lo=P.min(0); sc_=float(np.ptp(P,axis=0).max()); qp=np.round((P-lo)/sc_*65535).astype(np.uint16)
top=np.argsort(-W,1)[:,:4]; bw=np.take_along_axis(W,top,1); bw/=bw.sum(1,keepdims=True); qb=np.floor(bw*255+.5).astype(int); qb[:,0]+=255-qb.sum(1)
rec=np.zeros(nv,np.dtype([('p','<u2',3),('uv','<u2',2),('n','i1',4),('bi','u1',4),('bw','u1',4),('x','u1',4)])); rec['p']=qp; rec['uv']=UV; rec['n'][:,:3]=np.round(N*127); rec['bi']=top; rec['bw']=qb; rec['x'][:,0]=np.round(A*255); rec['x'][:,1]=np.round(Ed*255); rec['x'][:,2]=K; rec['x'][:,3]=np.round(Un*255)
assert nv<65536; raw=rec.tobytes()+F.astype('<u2').tobytes(); head=[['HHHHHBBBBBBBBBBBBBBBB',nv],['H',len(F)*3]]; b=pack(head,raw); assert unpack(b)[0]==raw
open(OUT+'dress.bin','wb').write(b); json.dump(dict(nv=nv,ni=len(F)*3,lo=[round(float(x),6) for x in lo],sc=round(sc_,6),parts=ranges),open(OUT+'dress.json','w'),separators=(',',':'))
from PIL import Image
im=Image.open('tex.png').convert('RGB'); im.save(OUT+'dress.webp',quality=82,method=6)
import os; print('verts',nv,'tris',len(F),'bin KB',len(b)//1024,'picture KB',os.path.getsize(OUT+'dress.webp')//1024,ranges)
np.savez('pack.npz',P=P,N=N,F=F,g=g,UV=UV,K=K,A=A)
