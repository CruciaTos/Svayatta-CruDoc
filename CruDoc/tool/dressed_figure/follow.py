"""3. Which of the 91 joints each point of the skin follows -> wt.npz"""
from paths import *
import numpy as np, json
from scipy import sparse; from scipy.sparse.linalg import splu
from mathutils.bvhtree import BVHTree; from mathutils import Vector
from mathutils.geometry import barycentric_transform
import body
d=np.load('fit2.npz',allow_pickle=True); used=d['used']; f=d['f']; m=np.full(len(d['P']),-1); m[used]=np.arange(len(used)); F=m[f]; X=d['P'][used]; n=len(X); W=d['w'][used]; mn=list(d['names'])
S=np.load('shell.npz'); R=json.load(open('names.json')); ri={b:i for i,b in enumerate(R)}
T=S['ix'].reshape(-1,3).astype(int); sP=S['P']; sw=np.zeros((len(sP),91)); 
for j in range(4): np.add.at(sw,(np.arange(len(sP)),S['bi'][:,j].astype(int)),S['bw'][:,j])
sw/=sw.sum(1,keepdims=True)
tree=BVHTree.FromPolygons(sP.tolist(),T.tolist()); N=body.normals(X,F)
g=lambda *p:np.clip(W[:,[i for i,b in enumerate(mn) if b.startswith(p)]].sum(1),0,1)
xs=d['V'][used][:,0]
O=np.zeros((n,91)); conf=np.zeros(n)
for i in range(n):
    c,q,t,r=tree.find_nearest(Vector(X[i]))
    if np.dot(q,N[i])<.35 or r>.012:
        h=[x for x in (tree.ray_cast(Vector(X[i]-N[i]*.001*s),Vector(N[i]*s),.03) for s in(1,-1)) if x[0] is not None and np.dot(x[1],N[i])>.35]
        if not h: continue
        c,q,t,r=min(h,key=lambda x:x[3])
    a,b,e=sP[T[t]]; M=np.c_[b-a,e-a]; uv=np.linalg.lstsq(M,np.array(c)-a,rcond=None)[0]; bc=np.clip([1-uv.sum(),*uv],0,1); O[i]=(bc/bc.sum())@sw[T[t]]; conf[i]=1
# a leg never follows the other leg, an arm never the other arm
L=[i for i,b in enumerate(R) if b.endswith('L')]; Rr=[i for i,b in enumerate(R) if b.endswith('R')]
legb=('fem','pat','tib','tal','foot','hal','toe'); 
O[np.ix_(xs<-.002,L)]=0; O[np.ix_(xs>.002,Rr)]=0
s=O.sum(1); bad=(s<.5); conf[bad]=0; O[~bad]/=s[~bad][:,None]
# arm skin touching the trunk: must be held by the side it belongs to
arm=g('upperarm','lowerarm','wrist','metacarpal','finger'); armb=[i for i,b in enumerate(R) if b[:-1] in('hum','ulna','rad','hand') or b[:2] in('th','f2','f3','f4','f5') and b[-1] in 'LR']
have=O[:,armb].sum(1); conf[(arm>.9)&(have<.5)]=0; conf[(arm<.05)&(have>.3)]=0
A,_,_=body.adjacency(n,F); Lp=sparse.eye(n)-A
K=sparse.diags(conf*30)+Lp.T@Lp*1+1e-9*sparse.eye(n); sv=splu(K.tocsc()); O2=np.clip(np.stack([sv.solve(conf*30*O[:,k]) for k in range(91)],1),0,None); O2/=O2.sum(1,keepdims=True)
# the upper arm and the side of the chest touch at rest: how much a point follows the arm comes from the person, where along the arm or trunk from our own skin
aw=np.clip(arm+.45*g('shoulder01'),0,1); ai=np.array(armb); ti=np.setdiff1d(np.arange(91),ai); zone=(X[:,1]>.95)&(X[:,1]<1.50)&(np.abs(X[:,0])>.07)
def part(ix_,ok):
    w_=O2[:,ix_]; q=w_.sum(1); good=(q>.25)&ok; K_=sparse.diags(good*30.)+Lp.T@Lp+1e-9*sparse.eye(n); sv=splu(K_.tocsc()); Y=np.zeros((n,len(ix_))); Y[good]=w_[good]/q[good][:,None]; r=np.clip(np.stack([sv.solve(good*30.*Y[:,k]) for k in range(len(ix_))],1),0,None); return r/np.maximum(r.sum(1,keepdims=True),1e-9)
Ga=part(ai,aw>.3); Gt=part(ti,aw<.9); M_=np.zeros((n,91)); M_[:,ai]=Ga*aw[:,None]; M_[:,ti]=Gt*(1-aw)[:,None]; near_=zone*np.clip((np.abs(X[:,0])-.07)/.05,0,1); inner=np.clip((1.33-X[:,1])/.06,0,1); k_=(near_*np.maximum(inner,.35))[:,None]; O2=O2*(1-k_)+M_*k_; O2/=O2.sum(1,keepdims=True)
lw=np.clip(g('upperleg','lowerleg','foot','toe'),0,1); legi=np.array([i for i,b in enumerate(R) if b[:-1] in('fem','pat','tib','tal','foot','hal1','hal2','toe1','toe2')]); ot=np.setdiff1d(np.arange(91),legi)
Gl=part(legi,lw>.3); Gp=part(ot,lw<.9); M_=np.zeros((n,91)); M_[:,legi]=Gl*lw[:,None]; M_[:,ot]=Gp*(1-lw)[:,None]
Gl[np.ix_(xs<-.002,[list(legi).index(i) for i in legi if i in set(L)])]=0
NX=N[:,0]*np.sign(X[:,0]); k_=(np.clip((.93-X[:,1])/.05,0,1)*np.clip((X[:,1]-.52)/.05,0,1)*np.clip((.35-NX)/.5,0,1)*np.clip((.10-np.abs(X[:,0]))/.04,0,1))[:,None]; O2=O2*(1-k_)+M_*k_; O2[np.ix_(xs<-.004,L)]=0; O2[np.ix_(xs>.004,Rr)]=0; O2/=O2.sum(1,keepdims=True)
# hands, toes, face: from the person's own joints
def put(mask,cols):
    """mask 0..1, cols {rig bone: weight column}"""
    G=np.zeros((n,91)); 
    for b,c in cols.items(): G[:,ri[b]]+=c
    s=G.sum(1); ok=s>1e-4; G[ok]/=s[ok][:,None]; k=(mask*ok)[:,None]; return O2*(1-k)+G*k
c=lambda b:W[:,mn.index(b)]
for S_ in 'LR':
    hx=c(f'wrist.{S_}')+sum(c(f'metacarpal{j}.{S_}') for j in range(1,5)); col={'hand'+S_:hx}
    for i in range(1,6):
        for j in(1,2,3): col[(f'th{j}' if i==1 else f'f{i}{j}')+S_]=c(f'finger{i}-{j}.{S_}')
    k=sum(col.values()); O2=put(np.clip(k*1.0,0,1),col)
    tc={'hal1'+S_:c(f'toe1-1.{S_}'),'hal2'+S_:c(f'toe1-2.{S_}'),'toe1'+S_:sum(c(f'toe{i}-1.{S_}') for i in range(2,6)),'toe2'+S_:sum(c(f'toe{i}-{j}.{S_}') for i in range(2,6) for j in(2,3)),'foot'+S_:c(f'foot.{S_}')}
    t=sum(v for b,v in tc.items() if b[:4]!='foot'); O2=put(np.clip(t,0,1),tc)
jaw=np.clip(g('jaw','special04','oris02','oris01','oris06.','oris07','tongue'),0,1); hd=g('head','eye','orbic','oculi','levator','special','temporalis','risorius','oris')+jaw
fz=np.clip((X[:,2]-.0)/.02,0,1)*(X[:,1]>1.47); q=np.clip(hd*fz,0,1); O2=put(q,{'jaw':jaw,'head':np.clip(1-jaw,0,1)})
for _ in range(2): O2=.6*O2+.4*(A@O2)
o=np.argsort(-O2,1)[:,:4]; V4=np.take_along_axis(O2,o,1); lost=1-V4.sum(1); print('conf %.3f'%conf.mean(),'lost by keeping 4: mean %.3f max %.2f'%(lost.mean(),lost.max()))
np.savez('wt.npz',W=O2,conf=conf,X=X,F=F)
