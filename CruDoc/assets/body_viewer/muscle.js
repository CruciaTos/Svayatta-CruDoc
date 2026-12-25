/* Muscle paths. Each strand is a taut line held at both bones; it slides over the bones and rib cage, and the belly
   takes all of the length change: shorter = thicker, longer = thinner. Tendons keep their length. */
import {skinPoint} from './rig.js';
/* length of a vector; Math.hypot gives the same but several times slower, and this runs for every strand in every frame */
const len=(a,b,c=0,d=0)=>Math.sqrt(a*a+b*b+c*c+d*d);
const cl=(x,a,b)=>x<a?a:x>b?b:x;
export class Muscles{
 constructor(rig,j,skinner){this.rig=rig;this.m=j.m;this.sh=j.sh;this.n=j.n;this.W=2048;this.H=Math.ceil(j.n/2048)*4;this.data=new Float32Array(this.W*this.H*4);this.len=new Map();this.tailPt=skinner;
  for(const s of this.sh)s.b_=rig.ix[s.s]??rig.ix.pelvis;
  for(const M of j.m){let k=M.b;const side=M.id.slice(-1).toUpperCase();M.st=[];
   for(const s of M.s){const n=s.p.length,P=new Float64Array(n*3);s.p.forEach((p,i)=>P.set(p,i*3));const d=new Float64Array(n*3),T=new Float64Array(n*3),seg=new Float64Array(n),arc=new Float64Array(n),bell=new Float64Array(n),slack=new Float64Array(n);
    for(let i=0;i<n;i++){const a=Math.max(0,i-1),b=Math.min(n-1,i+1);let l=0;for(let c=0;c<3;c++){T[i*3+c]=P[b*3+c]-P[a*3+c];l+=T[i*3+c]**2;d[i*3+c]=i&&i<n-1?P[i*3+c]-(P[a*3+c]+P[b*3+c])/2:0}l=Math.sqrt(l)||1;for(let c=0;c<3;c++)T[i*3+c]/=l;if(i){arc[i]=arc[i-1]+len(P[i*3]-P[i*3-3],P[i*3+1]-P[i*3-2],P[i*3+2]-P[i*3-1])}
     const mw=Math.max(...s.w[i].map(w=>w[1]));slack[i]=M.free?1:/iliotibial/.test(M.id)&&i>1?.002+(1-mw)*(1-mw)*.12:.005+(1-mw)*(1-mw)*.5}
    /* share of each step that is red muscle, not tendon */
    const red=new Float64Array(n);let R=0;for(let i=1;i<n;i++){const q=1-cl(((s.t[i]+s.t[i-1])/2-.15)/.6,0,.97);red[i]=q*(arc[i]-arc[i-1]);R+=red[i]}{const mn=(s.p.length>9||/triceps|brevis|minor/.test(M.id)?.45:.6)*arc[n-1];if(R<mn){const f=(mn-R)/Math.max(1e-6,arc[n-1]-R);R=0;for(let i=1;i<n;i++){const l=arc[i]-arc[i-1];red[i]+=(l-red[i])*f;R+=red[i]}}}
    for(let i=0;i<n;i++){const u=arc[i]/arc[n-1];bell[i]=Math.sin(Math.PI*cl(u,0,1))**.7*(1-cl((s.t[i]-.2)/.6,0,1)*.9)}
    const shapes=this.sh.filter(z=>(!z.side||z.side===side)&&this.near(z,M,P,n)).map(z=>{let m=9;for(let i=1;i<n-1;i++)m=Math.min(m,this.depth(z,P[i*3],P[i*3+1],P[i*3+2],null));return{z,min:Math.min(z.k==="chest"?.028:.018,Math.max(.001,m*.92))}});
    M.st.push({n,P,d,T,arc,red,R,bell,slack,w:s.w,k,shapes,x:new Float64Array(n*3),h:new Float64Array(n*3),g:new Float64Array(n*4),y:new Float64Array(n*3)});k+=n}
   if(M.tail){M.tail=M.tail.slice(1);M.tail0=0}}
  this.rest=new Map();this.inv={};this.solve(true)}
 near(z,M,P,n){if(z.k==='chest')return M.free||/subscap|m_teres|infrasp|triceps_brachii_r|long_head_of_tri/.test(M.id);const g=new Set(M.s.flatMap(s=>s.w.flatMap(w=>w.map(q=>this.rig.b[q[0]].n.slice(0,3)))));const has=k=>g.has(k);const nm=z.n;
  return nm==='head'?has('hum')&&(has('sca')||has('cla')||has('che')):nm==='hum'?has('hum')&&(has('uln')||has('rad')||M.free):nm==='elb'?has('hum')&&(has('uln')||has('rad')):nm==='fore'?has('uln')||has('rad'):nm==='hip'?has('pel')&&has('fem'):nm==='fem'?has('fem')&&(has('pel')||has('tib')||has('pat')):nm==='knee'?has('fem')&&(has('tib')||has('pat')):has('tib')&&has('fem')}
 /* depth of a rest-space point outside a shape (negative = inside); out gets the push direction */
 depth(z,x,y,w,out){if(z.k==='chest'){const p=z.prof,n=p.length;if(y<p[0][0]-.01||y>p[n-1][0]+.01)return 9;let i=0;while(i<n-2&&p[i+1][0]<y)i++;const t=cl((y-p[i][0])/(p[i+1][0]-p[i][0]),0,1),c=p[i][1]*(1-t)+p[i+1][1]*t,a=p[i][2]*(1-t)+p[i+1][2]*t,b=p[i][3]*(1-t)+p[i+1][3]*t;const u=x/a,v=(w-c)/b,r=len(u,v)||1e-6,l=len(x,w-c)||1e-6;if(out){out[0]=x/l;out[1]=0;out[2]=(w-c)/l}return l*(1-1/r)}
  let qx=z.a[0],qy=z.a[1],qz=z.a[2];if(z.b){const ax=z.b[0]-qx,ay=z.b[1]-qy,az=z.b[2]-qz,t=cl(((x-qx)*ax+(y-qy)*ay+(w-qz)*az)/(ax*ax+ay*ay+az*az),0,1);qx+=ax*t;qy+=ay*t;qz+=az*t}const dx=x-qx,dy=y-qy,dz=w-qz,l=len(dx,dy,dz)||1e-6;if(out){out[0]=dx/l;out[1]=dy/l;out[2]=dz/l}return l-z.r}
 out(x,y,w,o){const p=this.sh[0].prof,n=p.length;y=cl(y,p[0][0],p[n-1][0]);let i=0;while(i<n-2&&p[i+1][0]<y)i++;const t=cl((y-p[i][0])/(p[i+1][0]-p[i][0]),0,1),c=p[i][1]*(1-t)+p[i+1][1]*t,a=p[i][2]*(1-t)+p[i+1][2]*t,b=p[i][3]*(1-t)+p[i+1][3]*t,u=x/(a*a),v=(w-c)/(b*b),l=1/(len(u,v)||1);o[0]=u*l;o[1]=0;o[2]=v*l}
 solve(first){const B=this.rig.b,o=[0,0,0],cb=B[this.rig.ix.chest],cq=cb.q,ct=cb.t;
  for(const M of this.m){if(this.lite&&this.skip?.(M.id))continue;const sheet=!first&&M.free&&!/deltoid|teres|sternocl|levator/.test(M.id);let Ls=0,L0=0,tl=0;if(M.tail){let p=null;for(const v of M.tail){const q=this.tailPt(v);if(p)tl+=q.distanceTo(p);p=q}if(first)M.tail0=tl}
   for(const s of M.st){const{n,P,x,h,g,d,T,y}=s;let rx=0,ry=0,rz=0,rw=0;
    for(let i=0;i<n;i++){let X=0,Y=0,Z=0,a=0,b=0,c=0,e=0;const px=P[i*3],py=P[i*3+1],pz=P[i*3+2];let r=null;for(const[k,w]of s.w[i]){const q=B[k].q,t=B[k].t;const ux=2*(q.y*pz-q.z*py),uy=2*(q.z*px-q.x*pz),uz=2*(q.x*py-q.y*px);X+=w*(px+q.w*ux+q.y*uz-q.z*uy+t.x);Y+=w*(py+q.w*uy+q.z*ux-q.x*uz+t.y);Z+=w*(pz+q.w*uz+q.x*uy-q.y*ux+t.z);r=r||q;const f=q.x*r.x+q.y*r.y+q.z*r.z+q.w*r.w<0?-w:w;a+=q.x*f;b+=q.y*f;c+=q.z*f;e+=q.w*f}
     if(i&&a*g[i*4-4]+b*g[i*4-3]+c*g[i*4-2]+e*g[i*4-1]<0){a=-a;b=-b;c=-c;e=-e}const l=1/len(a,b,c,e);g[i*4]=a*l;g[i*4+1]=b*l;g[i*4+2]=c*l;g[i*4+3]=e*l;h[i*3]=x[i*3]=X;h[i*3+1]=x[i*3+1]=Y;h[i*3+2]=x[i*3+2]=Z}
    for(let it=0;it<3;it++)for(let i=1;i<n-1;i++){let l=0;for(let c=0;c<4;c++){g[i*4+c]=g[i*4+c]*.5+(g[i*4-4+c]+g[i*4+4+c])*.25;l+=g[i*4+c]**2}l=1/Math.sqrt(l);for(let c=0;c<4;c++)g[i*4+c]*=l}
    if(!first){const D=s.D||(s.D=new Float64Array(n*3));if(M.free){const e=(n-1)*3,cq=s.cq||(s.cq=new Float64Array(4));let ax=P[e]-P[0],ay=P[e+1]-P[1],az=P[e+2]-P[2],bx=x[e]-x[0],by=x[e+1]-x[1],bz=x[e+2]-x[2];const la=len(ax,ay,az),lb=len(bx,by,bz)||1e-6;ax/=la;ay/=la;az/=la;bx/=lb;by/=lb;bz/=lb;let a=ay*bz-az*by,b=az*bx-ax*bz,c=ax*by-ay*bx,w=1+ax*bx+ay*by+az*bz;w=Math.max(w,.02);const l=1/len(a,b,c,w);cq[0]=a*l;cq[1]=b*l;cq[2]=c*l;cq[3]=w*l;for(let i=1;i<n-1;i++)rotv(cq,0,d,i*3,D,i*3)}else for(let i=1;i<n-1;i++)rotv(g,i*4,d,i*3,D,i*3);
     {const e=(n-1)*3,a=len(P[e]-P[0],P[e+1]-P[1],P[e+2]-P[2]),b=len(x[e]-x[0],x[e+1]-x[1],x[e+2]-x[2]),f=b<a?b/a:cl(1-(b/a-1)*2.2,.12,1);if(f<1)for(let i=0;i<n*3;i++)D[i]*=f}
     for(let it=0;it<18;it++)for(let q=1;q<n-1;q++){const i=it&1?n-1-q:q,k=i*3;for(let c=0;c<3;c++)x[k+c]+=.95*((x[k-3+c]+x[k+3+c])/2+D[k+c]-x[k+c]);
      /* fascia: stay beside the bone the muscle lies on, but slide freely along it */
      if(s.slack[i]<.5){let tx=x[k+3]-x[k-3],ty=x[k+4]-x[k-2],tz=x[k+5]-x[k-1];const l=len(tx,ty,tz)||1;tx/=l;ty/=l;tz/=l;let ax=x[k]-h[k],ay=x[k+1]-h[k+1],az=x[k+2]-h[k+2];const t=ax*tx+ay*ty+az*tz;ax-=t*tx;ay-=t*ty;az-=t*tz;const r=len(ax,ay,az),mx=s.slack[i];if(r>mx){const f=(mx-r)/r;x[k]+=ax*f;x[k+1]+=ay*f;x[k+2]+=az*f}}
      for(const{z,min}of s.shapes){const b=B[z.b_],q=b.q,X=x[k]-b.t.x,Y=x[k+1]-b.t.y,Z=x[k+2]-b.t.z;const ux=2*(-q.y*Z+q.z*Y),uy=2*(-q.z*X+q.x*Z),uz=2*(-q.x*Y+q.y*X);const lx=X+q.w*ux-q.y*uz+q.z*uy,ly=Y+q.w*uy-q.z*ux+q.x*uz,lz=Z+q.w*uz-q.x*uy+q.y*ux;const dp=this.depth(z,lx,ly,lz,o);if(dp<min){const f=min-dp,vx=o[0]*f,vy=o[1]*f,vz=o[2]*f,ax=2*(q.y*vz-q.z*vy),ay=2*(q.z*vx-q.x*vz),az=2*(q.x*vy-q.y*vx);x[k]+=vx+q.w*ax+q.y*az-q.z*ay;x[k+1]+=vy+q.w*ay+q.z*ax-q.x*az;x[k+2]+=vz+q.w*az+q.x*ay-q.y*ax}}}}
    /* length now, and the belly's share of the change */
    const A=s.A||(s.A=new Float64Array(n));A[0]=0;for(let i=1;i<n;i++)A[i]=A[i-1]+len(x[i*3]-x[i*3-3],x[i*3+1]-x[i*3-2],x[i*3+2]-x[i*3-1]);const L=A[n-1],l0=s.arc[n-1];let lam=cl((s.R+(L-l0)+(M.tail?tl-M.tail0:0))/s.R,.45,1.9);Ls+=lam*s.R;L0+=s.R;const lv=Math.max(.3,(s.R+(L-l0))/s.R),tot=l0+s.R*(lv-1),fit=L/tot;s.lam=lam;
    let at=0,j=0;for(let i=0;i<n;i++){if(i)at+=s.arc[i]-s.arc[i-1]+s.red[i]*(lv-1);const t=i===n-1?L:cl(at*fit,0,L);while(j<n-2&&A[j+1]<t)j++;const f=i===0?0:cl((t-A[j])/Math.max(1e-6,A[j+1]-A[j]),0,1);for(let c=0;c<3;c++)y[i*3+c]=x[j*3+c]+(x[j*3+3+c]-x[j*3+c])*f}
    const S=cl(Math.pow(lam,-.5),.76,1.38);
    for(let i=0;i<n;i++){const a=Math.max(0,i-1)*3,b=Math.min(n-1,i+1)*3;let tx=y[b]-y[a],ty=y[b+1]-y[a+1],tz=y[b+2]-y[a+2];const l=len(tx,ty,tz)||1;tx/=l;ty/=l;tz/=l;rotv(g,i*4,T,i*3,o,0);
     /* turn the bone's frame so it points along the muscle */
     let cx=o[1]*tz-o[2]*ty,cy=o[2]*tx-o[0]*tz,cz=o[0]*ty-o[1]*tx,cw=1+o[0]*tx+o[1]*ty+o[2]*tz;if(cw<.02){cw=.02}const e=i===0||i===n-1?.35:1;let q=1/len(cx,cy,cz,cw);cx*=q*e;cy*=q*e;cz*=q*e;cw=cw*q*e+(1-e);q=1/len(cx,cy,cz,cw);cx*=q;cy*=q;cz*=q;cw*=q;
     const gx=g[i*4],gy=g[i*4+1],gz=g[i*4+2],gw=g[i*4+3];let qx=cw*gx+cx*gw+cy*gz-cz*gy,qy=cw*gy-cx*gz+cy*gw+cz*gx,qz=cw*gz+cx*gy-cy*gx+cz*gw,qw=cw*gw-cx*gx-cy*gy-cz*gz;
     /* flat sheets keep their face against the rib cage instead of turning with the arm */
     if(sheet&&i&&i<n-1){this.out(P[i*3],P[i*3+1],P[i*3+2],o);const NX=o[0],NZ=o[2];const X=y[i*3]-ct.x,Y=y[i*3+1]-ct.y,Z=y[i*3+2]-ct.z,ux=2*(-cq.y*Z+cq.z*Y),uy=2*(-cq.z*X+cq.x*Z),uz=2*(-cq.x*Y+cq.y*X);this.out(X+cq.w*ux-cq.y*uz+cq.z*uy,Y+cq.w*uy-cq.z*ux+cq.x*uz,Z+cq.w*uz-cq.x*uy+cq.y*ux,o);const vx=o[0],vz=o[2],ax=2*cq.y*vz,ay=2*(cq.z*vx-cq.x*vz),az=-2*cq.y*vx;const nx=vx+cq.w*ax+cq.y*az-cq.z*ay,ny=cq.w*ay+cq.z*ax-cq.x*az,nz=vz+cq.w*az+cq.x*ay-cq.y*ax;
      const f=frameQ(T[i*3],T[i*3+1],T[i*3+2],NX,0,NZ,tx,ty,tz,nx,ny,nz);if(f){const e=(i/(n-1))**5;let d=f[0]*qx+f[1]*qy+f[2]*qz+f[3]*qw;const h=d<0?-1:1;qx=f[0]*h*(1-e)+qx*e;qy=f[1]*h*(1-e)+qy*e;qz=f[2]*h*(1-e)+qz*e;qw=f[3]*h*(1-e)+qw*e;const l=1/len(qx,qy,qz,qw);qx*=l;qy*=l;qz*=l;qw*=l}}
     const sc=1+(S-1)*s.bell[i],u=T[i*3],v=T[i*3+1],w=T[i*3+2],k=1-sc;const m=[1-2*(qy*qy+qz*qz),2*(qx*qy-qz*qw),2*(qx*qz+qy*qw),2*(qx*qy+qz*qw),1-2*(qx*qx+qz*qz),2*(qy*qz-qx*qw),2*(qx*qz-qy*qw),2*(qy*qz+qx*qw),1-2*(qx*qx+qy*qy)];
     const id=s.k+i,col=id&2047,row=(id>>11)*4,O=this.data;for(let r=0;r<3;r++){const a=m[r*3],b=m[r*3+1],c=m[r*3+2],dt=(a*u+b*v+c*w)*k,A0=a*sc+dt*u,A1=b*sc+dt*v,A2=c*sc+dt*w,z=((row+r)*2048+col)*4;O[z]=A0;O[z+1]=A1;O[z+2]=A2;O[z+3]=y[i*3+r]-(A0*P[i*3]+A1*P[i*3+1]+A2*P[i*3+2])}
     const z=((row+3)*2048+col)*4;let sg=1;if(i){const pz=(((s.k+i-1)>>11)*4+3)*2048*4+((s.k+i-1)&2047)*4;if(O[pz]*qx+O[pz+1]*qy+O[pz+2]*qz+O[pz+3]*qw<0)sg=-1}O[z]=qx*sg;O[z+1]=qy*sg;O[z+2]=qz*sg;O[z+3]=qw*sg}}
   this.len.set(M.i,L0?Ls/L0:1)}}
 point(ids,w,at,rest,out){let X=0,Y=0,Z=0;const O=this.data;for(let j=0;j<4;j++){const f=w[at+j]/255;if(!f)continue;const id=ids(j)-256,c=id&2047,r=(id>>11)*4;const g=k=>{const z=((r+k)*2048+c)*4;return O[z]*rest.x+O[z+1]*rest.y+O[z+2]*rest.z+O[z+3]};X+=f*g(0);Y+=f*g(1);Z+=f*g(2)}return out.set(X,Y,Z)}
}
function rotv(g,q,v,k,o,m){const a=g[q],b=g[q+1],c=g[q+2],w=g[q+3],x=v[k],y=v[k+1],z=v[k+2],ux=2*(b*z-c*y),uy=2*(c*x-a*z),uz=2*(a*y-b*x);o[m]=x+w*ux+b*uz-c*uy;o[m+1]=y+w*uy+c*ux-a*uz;o[m+2]=z+w*uz+a*uy-b*ux}

/* turn that takes direction a with face n onto direction b with face m */
function frameQ(ax,ay,az,nx,ny,nz,bx,by,bz,mx,my,mz){let d=nx*ax+ny*ay+nz*az;nx-=d*ax;ny-=d*ay;nz-=d*az;let l=len(nx,ny,nz);d=mx*bx+my*by+mz*bz;mx-=d*bx;my-=d*by;mz-=d*bz;const k=len(mx,my,mz);if(l<.15||k<.15)return null;nx/=l;ny/=l;nz/=l;mx/=k;my/=k;mz/=k;const px=ay*nz-az*ny,py=az*nx-ax*nz,pz=ax*ny-ay*nx,qx=by*mz-bz*my,qy=bz*mx-bx*mz,qz=bx*my-by*mx;
 const m00=bx*ax+mx*nx+qx*px,m01=bx*ay+mx*ny+qx*py,m02=bx*az+mx*nz+qx*pz,m10=by*ax+my*nx+qy*px,m11=by*ay+my*ny+qy*py,m12=by*az+my*nz+qy*pz,m20=bz*ax+mz*nx+qz*px,m21=bz*ay+mz*ny+qz*py,m22=bz*az+mz*nz+qz*pz,t=m00+m11+m22;let s;
 if(t>0){s=.5/Math.sqrt(t+1);return[(m21-m12)*s,(m02-m20)*s,(m10-m01)*s,.25/s]}if(m00>m11&&m00>m22){s=2*Math.sqrt(1+m00-m11-m22);return[.25*s,(m01+m10)/s,(m02+m20)/s,(m21-m12)/s]}if(m11>m22){s=2*Math.sqrt(1+m11-m00-m22);return[(m01+m10)/s,.25*s,(m12+m21)/s,(m02-m20)/s]}s=2*Math.sqrt(1+m22-m00-m11);return[(m02+m20)/s,(m12+m21)/s,.25*s,(m10-m01)/s]}
