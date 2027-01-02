"""4. The skin picture with brows, stubble, hair and eyes in it -> tex.png; and how high the hair stands"""
from paths import *
import numpy as np, cv2, json, sys; import body
from scipy.spatial import cKDTree
from mathutils.bvhtree import BVHTree; from mathutils import Vector
RES=2048; d=np.load('fit2.npz',allow_pickle=True); P=d['P']; f=d['f']; fu=d['fu']; vt=d['vt']; N=body.normals(P,f)
img=cv2.resize(cv2.imread('skin.png'),(RES,RES),interpolation=cv2.INTER_AREA).astype(np.float32)/255
C=json.load(open(CONF)); RIG=json.load(open(body.MH+'rigs/default.mhskel'))['joints']
# raster: position, normal and mask for every texel
pos=np.zeros((RES,RES,3),np.float32); nor=pos.copy(); msk=np.zeros((RES,RES),bool)
tri=np.r_[f[:,[0,1,2]],f[:,[0,2,3]]]; tu=np.r_[fu[:,[0,1,2]],fu[:,[0,2,3]]]
head=P[tri][:,:,1].max(1)>1.44
for t,u in zip(tri[head],tu[head]):
    p=vt[u]*[RES,-RES]+[0,RES]-.5; lo=np.maximum(np.floor(p.min(0)).astype(int)-1,0); hi=np.minimum(np.ceil(p.max(0)).astype(int)+2,RES); 
    xs,ys=np.meshgrid(np.arange(lo[0],hi[0]),np.arange(lo[1],hi[1])); a,b,c=p; M=np.array([b-a,c-a]).T; dt=np.linalg.det(M)
    if abs(dt)<1e-9: continue
    q=np.linalg.inv(M)@np.stack([xs.ravel()-a[0],ys.ravel()-a[1]]); w=np.c_[1-q.sum(0),q.T]; ok=(w>-.06).all(1); yy,xx=ys.ravel()[ok],xs.ravel()[ok]; w=w[ok]
    pos[yy,xx]=w@P[t]; nn=w@N[t]; nor[yy,xx]=nn/(np.linalg.norm(nn,axis=1,keepdims=True)+1e-9); msk[yy,xx]=1
I=np.where(msk); p=pos[I].astype(float); n=nor[I].astype(float); col=img[I]
sm=lambda a,b,x:(lambda t:t*t*(3-2*t))(np.clip((x-a)/(b-a),0,1))
def noise(q,cell,seed=0):       # smooth value noise
    q=q/cell+1000; i=np.floor(q).astype(np.int64); t=q-i; t=t*t*(3-2*t); o=0
    for a in(0,1):
        for b in(0,1):
            for c in(0,1):
                h=((i[:,0]+a)*73856093^(i[:,1]+b)*19349663^(i[:,2]+c)*83492791^(seed*2654435761))&0x7fffffff; h=(h*1103515245+12345)&0x7fffffff; v=((h>>8)%10007)/10007
                o=o+v*np.where(a,t[:,0],1-t[:,0])*np.where(b,t[:,1],1-t[:,1])*np.where(c,t[:,2],1-t[:,2])
    return o
# ---- hair
HC=C['hair']; eye=P[RIG['eye.L____head']].mean(0); used=np.unique(f); top=P[used,1].max(); hz=top-eye[1]; cz=eye[2]-.077
LINE=np.array(HC['line']); LINE[-2:,1]=[-.50,-.52]
def above(q): phi=np.degrees(np.arctan2(np.abs(q[:,0]),q[:,2]-cz)); return (q[:,1]-eye[1])/hz-np.interp(phi,LINE[:,0],LINE[:,1]),phi
ears=[]
for s_ in 'lr': e_=body.target(f'ears/{s_}-ear-wing-incr'); g_=np.linalg.norm(e_[:,1:],axis=1); ears+=e_[g_>HC['earcut']*g_.max(),0].astype(int).tolist()
em=np.zeros(len(P)); em[ears]=1; et=cKDTree(P[ears]); nonear=cKDTree(P[np.setdiff1d(used,ears)])
earmask=lambda q:(et.query(q)[0]<nonear.query(q)[0]).astype(float)
U=lambda v:v/(np.linalg.norm(v,axis=1,keepdims=True)+1e-9)
def flow(q,nn):
    h=(q[:,1]-eye[1])/hz; topw=sm(.55,.95,h); part=sm(-.026,.026,q[:,0]-HC['part']+.012*sm(cz,cz-.07,q[:,2])); front=sm(0,.07,q[:,2]-cz); crown=sm(.02,.09,cz-q[:,2])
    sw=np.c_[-1+.8*crown,np.full(len(q),.10),-.25+.55*front-.9*crown]; ot=np.c_[.7-.5*crown,np.full(len(q),-.8),-.35-.6*crown]; phi=above(q)[1]; dn=np.c_[0*q[:,0],-np.ones(len(q)),-np.where(phi<120,.45,.05)]
    v=U(U(sw)*(1-part)[:,None]+U(ot)*part[:,None]); v=U(v*topw[:,None]+U(dn)*(1-topw)[:,None]); v=v-(v*nn).sum(1,keepdims=True)*nn; return U(v),topw,part
def lic(q,nn,cell,step,k,seed):
    s=0;a=q.copy();b=q.copy();s=noise(q,cell,seed)
    for i in range(k):
        va,_,_=flow(a,nn);vb,_,_=flow(b,nn);a=a+va*step;b=b-vb*step;s=s+noise(a,cell,seed)+noise(b,cell,seed)
    s/=2*k+1;return np.clip((s-.5)*np.sqrt(2*k+1)*.9+.5,0,1)
a,phi=above(p); em_=earmask(p); H=(a>-.12)&(em_<.5)&(p[:,1]>eye[1]-.1); q,nn=p[H],n[H]
fine=lic(q,nn,.0011,.0009,12,1); lock=lic(q,nn,.0060,.0035,8,2)
edge=a[H]+(fine-.5)*.10+(lock-.5)*.05; cover=sm(-.02,.07,edge); _,tw,part=flow(q,nn)
pl=np.exp(-((q[:,0]-HC['part']+.012*sm(cz,cz-.07,q[:,2]))/.0022)**2)*tw*sm(.0,.03,q[:,2]-cz+.03)     # the parting
v=.045+.085*fine*(.55+.45*lock)+.035*(lock-.5); hair=np.stack([v*.78,v*.84,v*1.0],1)
cover=cover*(1-.45*pl); c2=col[H]*(1-cover[:,None])+hair*cover[:,None]; col[H]=c2
# ---- beard shadow
bx=p; chin=sm(eye[1]-.055,eye[1]-.09,bx[:,1])*sm(eye[1]-.17,eye[1]-.145,bx[:,1])*sm(.0,.03,bx[:,2])*(em_<.5)
mouth=P[RIG['oris05____head']].mean(0) if 'oris05____head' in RIG else eye-[eye[0],.07,0]
lips=np.exp(-(((bx[:,0])/.027)**2+((bx[:,1]-mouth[1])/.010)**2)**2); sh=.20*chin*(1-lips)*(.7+.3*noise(bx,.0012,5)); col=col*(1-sh[:,None]*[.55,.8,1.])
# ---- brows and lashes
def stamp(kind,reach,dark,gain):
    global col
    Q,fv,fuv,uv=body.proxy(f'proxies/{kind}.pack',P); im=cv2.imread(body.AR+f'textures/{kind}.png',cv2.IMREAD_UNCHANGED).astype(np.float32)/255; im=im if im.shape[2]==4 else None
    t=np.r_[fv[:,[0,1,2]],fv[:,[0,2,3]]]; tu=np.r_[fuv[:,[0,1,2]],fuv[:,[0,2,3]]]; tr=BVHTree.FromPolygons(Q.tolist(),t.tolist()); kd=cKDTree(Q); near=np.where(kd.query(p)[0]<.02)[0]; hh,ww=im.shape[:2]; cnt=0
    for i in near:
        best=None
        for s in(1,-1):
            r=tr.ray_cast(Vector(p[i]),Vector(n[i]*s),reach)
            if r[0] is not None and(best is None or r[3]<best[3]): best=r
        if best is None: continue
        T=Q[t[best[2]]]; w=np.linalg.lstsq(np.c_[T[1]-T[0],T[2]-T[0]],np.array(best[0])-T[0],rcond=None)[0]; x=(1-w.sum())*uv[tu[best[2]][0]]+w[0]*uv[tu[best[2]][1]]+w[1]*uv[tu[best[2]][2]]
        al=min(1,im[min(hh-1,max(0,int((1-x[1])*hh))),min(ww-1,max(0,int(x[0]*ww))),3]*gain); col[i]=col[i]*(1-al)+np.array(dark)*al; cnt+=1
    print(kind,cnt); return Q
stamp('eyebrows_'+C.get('brow','eyebrow001'),.008,(.035,.045,.06),1.15)
LQ,_,_,_=body.proxy('proxies/eyelashes_eyelashes01.pack',P); lk=cKDTree(LQ).query(p)[0]; l=np.exp(-(lk/.0011)**2)*.75; col=col*(1-l[:,None])+np.array([.05,.06,.08])*l[:,None]
img[I]=col
# grow colours over the borders of every island so nothing else bleeds in
from scipy.ndimage import distance_transform_edt
def paint(qs): m_=np.zeros((RES,RES),np.uint8); [cv2.fillPoly(m_,[np.round(vt[q_]*[RES,-RES]+[0,RES]-.5).astype(np.int32)],255) for q_ in qs]; return m_
hq=(P[f][:,:,1].max(1)>1.44); rest_=cv2.erode(paint(fu[~hq]),np.ones((5,5)))>0; valid=msk|rest_
dist,ij=distance_transform_edt(~valid,return_indices=True); g8=(np.clip(img,0,1)*255).astype(np.uint8); inv=g8[ij[0],ij[1]]; inv[dist>12]=(70,98,140)
# ---- the eyes, in the free corner top right
e=cv2.imread(body.AR+'textures/eyes_darkbrown.png',cv2.IMREAD_UNCHANGED)[:,:,:3]; E=256; inv[8:8+E,RES-8-E:RES-8]=cv2.resize(e,(E,E),interpolation=cv2.INTER_AREA)
cv2.imwrite('tex.png',inv); cv2.imwrite('tex_head.png',inv[300:1800,1300:])
# ---- hair height on any point of the scalp
def height(q,nn):
    a,_=above(q); _,tw,part=flow(q,nn); fr=sm(0,.07,q[:,2]-cz); lk=lic(q,nn,.0075,.004,6,2); pl=np.exp(-((q[:,0]-HC['part']+.012*sm(cz,cz-.07,q[:,2]))/.006)**2)*tw*sm(-.03,.0,q[:,2]-cz)
    h=(.0035+.0135*tw*(1+.35*fr*(1-part)))*sm(-.03,.22,a)*(.72+.56*lk)*(1-.75*pl); return h*(1-earmask(q))*(a>-.03)
if __name__=='__main__': pass
