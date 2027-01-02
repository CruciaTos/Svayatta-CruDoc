"""2. His skin laid onto the skin our treatment tools stand on; face, hands and feet keep their own shape -> fit2.npz"""
from paths import *
import numpy as np, json
from scipy.spatial import cKDTree
from scipy import sparse; from scipy.sparse.linalg import splu
from mathutils.bvhtree import BVHTree; from mathutils import Vector
import body
d=np.load('fit1.npz',allow_pickle=True); P0=d['P']; f=d['f']; V=d['V']; w=d['w']; names=list(d['names']); S=np.load('shell.npz')
used=np.unique(f); m=np.full(len(P0),-1); m[used]=np.arange(len(used)); F=m[f]; X=P0[used]; n=len(X); W=w[used]
Z={k:np.array(v) for k,v in json.load(open('joints.json')).items()}
tree=BVHTree.FromPolygons(S['P'].tolist(),S['ix'].reshape(-1,3).tolist()); sP=S['P']; sN=S['N']; sT=S['ix'].reshape(-1,3)
A,_,_=body.adjacency(n,F); L=sparse.eye(n)-A
g=lambda *p:W[:,[i for i,b in enumerate(names) if b.startswith(p)]].sum(1)
hand=np.clip(g('wrist','metacarpal','finger'),0,1); foot=np.clip(g('foot','toe'),0,1)
y=X[:,1]; zf=X[:,2]
sm=lambda a,b,x:(lambda t:t*t*(3-2*t))(np.clip((x-a)/(b-a),0,1))
headw=np.clip(g('head','jaw','eye','oculi','oris','orbic','special','levator','temporalis','risorius','tongue'),0,1)
jaw=np.clip(g('jaw','oris','risorius'),0,1)
face=np.maximum(headw*sm(-.045,-.005,zf)*sm(1.70,1.66,y),jaw)        # the face keeps its own detail
ear=(np.abs(X[:,0])>.066)&(y>1.535)&(y<1.64)&(zf>-.05)&(zf<.03)
soft=np.maximum.reduce([hand,foot*.8,g('toe')*1.,face,ear*1.]); 
s0=soft.copy()
for _ in range(14): soft=np.maximum(s0*(headw+hand+g('toe')>.5),.5*soft+.5*(A@soft))
RN=json.load(open('names.json')); ab={i for i,b in enumerate(RN) if b[:-1] in('hum','ulna','rad','hand') or (b[-1] in 'LR' and b[:2] in('th','f2','f3','f4','f5'))}
sa=(S['bw']*np.isin(S['bi'].astype(int),list(ab))).sum(1)[sT].mean(1)       # how much a shell triangle belongs to an arm
armw=g('upperarm','lowerarm','wrist','metacarpal','finger')
legw=g('upperleg','lowerleg'); sd=np.sign(V[used][:,0]); medial=None
def fits(i,t):
    if legw[i]>.35 and .55<X[i,1]<.86 and medial[i]: return False
    return fits_(i,t)
def fits_(i,t): return not((armw[i]<.25 and sa[t]>.5) or (armw[i]>.9 and sa[t]<.4) or (armw[i]<.62 and sa[t]>.9))
def near(P,N,ang=.3,mx=.038):
    T=P.copy(); ok=np.zeros(len(P)); 
    for i,(p,q) in enumerate(zip(P,N)):
        best=None
        for s_ in(1,-1):
            r=tree.ray_cast(Vector(p-q*s_*.0005),Vector(q*s_),mx)
            if r[0] is not None and np.dot(r[1],q)>ang and fits(i,r[2]) and(best is None or r[3]<best[1]): best=(np.array(r[0]),r[3])
        r=tree.find_nearest(Vector(p))
        if r[0] is not None and np.dot(r[1],q)>ang and r[3]<mx and fits(i,r[2]):
            c=np.array(r[0]); best=(c if best is None else .5*(c+best[0]),0) if best is None or best[1]<2.5*r[3] else (c,0)
        if best: T[i]=best[0]; ok[i]=1
    return T,ok
D=np.zeros_like(X); LL=(L.T@L)
for it,(lam,ls) in enumerate([(400,3000),(120,3000),(40,2500),(12,2000),(4,1500),(1.2,1500),(.5,1500)]):
    P=X+D; N=body.normals(P,F); medial=(N[:,0]*sd<-.45)&(np.abs(P[:,0])<.07); T,ok=near(P,N); cross=(legw>.3)&(np.abs(V[used][:,0])>.004)&(sd*T[:,0]<.0035); T[cross,0]=sd[cross]*.0035
    cw=ok*(1-.985*np.clip(soft*1.15,0,1)); stiff=lam+(ls-lam)*np.clip(soft,0,1)**2
    K=sparse.diags(cw)+L.T@sparse.diags(stiff)@L+sparse.diags(np.where(ok>0,1e-5,.004))
    s=splu(K.tocsc()); D=np.stack([s.solve(cw*(T-X)[:,k]) for k in range(3)],1)
    P=X+D; 
    dd=np.array([tree.find_nearest(Vector(p))[3] for p in P]); body_=soft<.05; print(it,'hit %.2f'%ok.mean(),'trunk+limbs gap mm mean %.1f p95 %.1f max %.1f | soft mean %.1f'%(dd[body_].mean()*1e3,np.percentile(dd[body_],95)*1e3,dd[body_].max()*1e3,dd[soft>.5].mean()*1e3))
from scipy.interpolate import RBFInterpolator
N=body.normals(X,F); rng=np.random.default_rng(1); T,ok=near(X+D,body.normals(X+D,F),.5,.03)
head=(y>1.44)&(headw+g('neck')>.5); fm=np.clip(sm(.0,.45,np.maximum(face,0)),0,1)
for _ in range(10): fm=.5*fm+.5*(A@fm)
fm=np.clip(fm*1.3,0,1)*head; fm=np.maximum(fm,sm(.3,.8,np.clip(g('jaw','oris','eye','oculi','orbic','levator','special','temporalis','risorius'),0,1)))
outer=np.abs(X[:,0])+np.abs(zf-.02)>.045          # not the inside of the mouth
rim=np.where(head&(fm<.1)&outer)[0]; rim=rng.choice(rim,min(500,len(rim)),False)
cand=np.where((fm>.9)&(ok>0)&(N[:,2]>.3)&(zf>.02)&(np.linalg.norm(T-X,axis=1)<.03)&((y>1.62)|(np.abs(X[:,0])>.025)))[0]; cand=rng.choice(cand,min(250,len(cand)),False)
C_=np.r_[rim,cand]; V_=np.r_[D[rim],(T-X)[cand]*[.5,0,1]]; sg=np.r_[np.full(len(rim),.3),np.full(len(cand),30.)]
r=RBFInterpolator(X[C_]*10,V_,kernel='thin_plate_spline',smoothing=sg); print('face shift mm',np.linalg.norm(r(X[cand]*10),axis=1).mean()*1e3)
D2=D.copy(); q=fm>1e-3; D2[q]=(1-fm[q])[:,None]*D[q]+fm[q][:,None]*r(X[q]*10); P=X+D2
lm=(legw>.25)&(np.abs(V[used][:,0])>.004)&(P[:,1]<.87)
for _ in range(12):
    q_=lm&(sd*P[:,0]<.004); mv=np.zeros(n); mv[q_]=sd[q_]*.004-P[q_,0]; print('over the middle',int(q_.sum())) if _ in(0,11) else None
    P[:,0]+=mv; 
    for _k in range(2): mv=.5*mv+.5*(A@mv)
    P[:,0]+=.5*mv
q_=lm&(sd*P[:,0]<.003); P[q_,0]=sd[q_]*.003
# the arm must not go into the side of the chest: both give way until there is a small gap
for S_ in(1,-1):
    for _ in range(25):
        Nn=body.normals(P,F); tk=np.where((armw<.3)&(S_*P[:,0]>.08)&(P[:,1]>1.0)&(P[:,1]<1.33))[0]; am=np.where((armw>.6)&(S_*P[:,0]>.08)&(P[:,1]>1.0)&(P[:,1]<1.30))[0]
        K_=cKDTree(P[tk]); dd,j=K_.query(P[am]); v=P[am]-P[tk[j]]; into=(v*Nn[tk[j]]).sum(1); inner=(Nn[am]*Nn[tk[j]]).sum(1)<-.2; q_=inner&(into<.004)&(dd<.05)
        mv=np.zeros((n,3)); ct=np.zeros(n); push=(.004-into[q_])[:,None]*Nn[tk[j[q_]]]; np.add.at(mv,am[q_],.5*push); np.add.at(ct,am[q_],1); np.add.at(mv,tk[j[q_]],-.5*push); np.add.at(ct,tk[j[q_]],1)
        if not q_.any(): break
        mv/=np.maximum(ct,1)[:,None]; P=P+mv
        for _k in range(2): mv=.5*mv+.5*(A@mv)
        P=P+.5*mv
    print('side',S_,'arm in chest: points left',int(q_.sum()),'deepest mm %.1f'%(max(0,-(into[q_].min() if q_.any() else 0))*1e3))
out=P0.copy(); rest=np.setdiff1d(np.arange(len(P0)),used); h=rest[P0[rest,1]>1.5]; out[h]=P0[h]+r(P0[h]*10); out[used]=P
np.savez('fit2.npz',P=out,f=f,fu=d['fu'],vt=d['vt'],w=w,soft=soft,used=used,names=names,V=V)
