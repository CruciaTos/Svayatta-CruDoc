"""1. MakeHuman body in the exact standing pose and joints of our anatomy -> fit1.npz"""
from paths import *
import sys,json,os,numpy as np
import body; from body import between,rot,q_from,qmul
C=json.load(open(CONF))
over=json.load(open('shape.json')) if os.path.exists('shape.json') else {}
C['targets'].update(over.get('targets',{})); [C.__setitem__(k,v) for k,v in over.items() if k!='targets']
V,vt,g=body.load_obj(body.MH+'3dobjs/base.obj'); V=body.shape(V,C)
f=np.array([[x[0] for x in q] for q in g['body']]); fu=np.array([[x[1] for x in q] for q in g['body']])
Z={k:np.array(v,float) for k,v in json.load(open('joints.json')).items()}; ax={k:np.array(v) for k,v in json.load(open(VIEWER+'rig.json'))['ax'].items()}
rig=json.load(open(body.MH+'rigs/default.mhskel')); W=json.load(open(body.MH+'rigs/default_weights.mhw'))['weights']
u=np.unique(f); s=1.7135/np.ptp(V[u,1]); V=(V-[0,V[u,1].min(),0])*s; V[:,2]-=0
J={k:V[v].mean(0) for k,v in rig['joints'].items()}; names=list(rig['bones']); ix={b:i for i,b in enumerate(names)}
U=lambda a:np.asarray(a,float)/np.linalg.norm(a); hd=lambda b:J[rig['bones'][b]['head']]; tl=lambda b:J[rig['bones'][b]['tail']]
aim={}
for S in 'LR':
    m=1 if S=='L' else -1; z=lambda n:Z[n+S]
    d=lambda a,b:U(z(b)-z(a))
    aim[f'upperarm01.{S}']=('dir',U(hd(f'lowerarm01.{S}')-hd(f'upperarm01.{S}')),d('hum','ulna'))
    aim[f'lowerarm01.{S}']=('dir',U(hd(f'wrist.{S}')-hd(f'lowerarm01.{S}')),d('ulna','hand'))
    w,k=hd(f'wrist.{S}'),hd(f'finger3-1.{S}'); kn=hd(f'finger5-1.{S}')-hd(f'finger2-1.{S}'); h0=U(k-w); n0=np.cross(h0,kn)*m; n0=U(n0-(n0@h0)*h0)   # towards the back of the hand or the palm, checked below
    hz=U(Z['f31'+S]-Z['hand'+S]); kz=Z['f51'+S]-Z['f21'+S]; nz=np.cross(hz,kz)*m; nz=U(nz-(nz@hz)*hz)
    aim[f'wrist.{S}']=('mat',np.c_[hz,nz,np.cross(hz,nz)]@np.c_[h0,n0,np.cross(h0,n0)].T)
    for i in range(1,6):
        q=[f'th{j}{S}' if i==1 else f'f{i}{j}{S}' for j in(1,2,3)]; tip={1:'tip1',2:'tip2',3:'tip3'}.get(i); q=[Z[a] for a in q]; q.append(ax[tip+S] if tip else q[2]+.95*(q[2]-q[1]))
        for j in(1,2,3): b=f'finger{i}-{j}.{S}'; aim[b]=('dir',U(tl(b)-hd(b)),U(q[j]-q[j-1])); Z[f'tip_{i}{S}']=q[3]
    aim[f'upperleg01.{S}']=('dir',U(hd(f'lowerleg01.{S}')-hd(f'upperleg01.{S}')),d('fem','tib')); aim[f'lowerleg01.{S}']=('dir',U(hd(f'foot.{S}')-hd(f'lowerleg01.{S}')),d('tib','tal'))
    b=f'foot.{S}'; t0=hd(f'toe2-1.{S}')-hd(b); t1=(Z['hal1'+S]+Z['toe1'+S])/2-Z['tal'+S]; aim[b]=('mat',rot([0,1,0],np.degrees(np.arctan2(t1[0],t1[2])-np.arctan2(t0[0],t0[2]))))
done={}
def world(b):
    if b is None: return np.eye(3),np.zeros(3)
    if b in done: return done[b]
    Rp,tp=world(rig['bones'][b]['parent']); h=hd(b); A=Rp
    if b in aim:
        a=aim[b]; A=a[1] if a[0]=='mat' else between(Rp@a[1],a[2])@Rp
    p=Rp@h+tp; done[b]=(A,p-A@h); return done[b]
def skin(V):
    w=np.zeros((len(V),len(names)))
    for b,l in W.items():
        if b in ix: a=np.array(l); w[a[:,0].astype(int),ix[b]]+=a[:,1]
    lost=w.sum(1)<1e-6; w[lost,ix['root']]=1; w/=w.sum(1,keepdims=True); Q=np.zeros((len(names),4)); D=Q.copy()
    for b,i in ix.items(): R,t=world(b); q=q_from(R); Q[i]=q; D[i]=.5*qmul(np.array([0,*t]),q)
    q=w@Q; d=w@D; n=np.linalg.norm(q,axis=1,keepdims=True); q/=n; d/=n; c=q*[1,-1,-1,-1]; return qmul(qmul(q,np.c_[np.zeros(len(V)),V]),c)[:,1:]+2*qmul(d,c)[:,1:],w
P,w=skin(V); P=body.mush(V,P,f,np.clip((np.abs(V[:,0])-.09)/.05,0,1),6)
at=lambda b,h=True:(lambda R,t:R@(hd(b) if h else tl(b))+t)(*world(b))
# landmarks: where the joints are now -> where they have to be
L=[]
for S in 'LR':
    for a,b in (('upperarm01','hum'),('lowerarm01','ulna'),('wrist','hand'),('upperleg01','fem'),('lowerleg01','tib'),('foot','tal'),('clavicle','clav')): L.append((at(f'{a}.{S}'),Z[b+S]))
    for i in range(1,6):
        for j in(1,2,3): L.append((at(f'finger{i}-{j}.{S}'),Z[f'th{j}{S}' if i==1 else f'f{i}{j}{S}']))
        L.append((at(f'finger{i}-3.{S}',False),Z[f'tip_{i}{S}']))
    L.append((at(f'toe1-1.{S}'),Z['hal1'+S])); L.append((at(f'toe3-1.{S}'),Z['toe1'+S]))
    L.append((at(f'eye.{S}'),np.array([.0309*(1 if S=='L' else -1),1.5915,.060])))
Sx=np.load('shell.npz'); Ps=Sx['P']
hi=lambda Q,y0,y1,a,sg:(lambda q:q[np.argmax(sg*q[:,a])])(Q[(Q[:,1]>y0)&(Q[:,1]<y1)&(np.abs(Q[:,0])<.1)])
B=P[u]; top=B[:,1].max()
L.append((np.array([0,top,at('eye.L')[2]-.09]),np.array([0,Ps[:,1].max(),-.02])))
for S in(1,-1): pass
A=np.array([a for a,_ in L]); T=np.array([b for _,b in L]); print('before, mm: mean %.0f max %.0f'%(np.linalg.norm(A-T,axis=1).mean()*1e3,np.linalg.norm(A-T,axis=1).max()*1e3))
from scipy.interpolate import RBFInterpolator
r=RBFInterpolator(A,T-A,kernel='linear',degree=1,smoothing=0); P2=P+r(P)
np.savez('fit1.npz',P=P2,f=f,fu=fu,vt=vt,w=w,V=V,names=names,s=s)
