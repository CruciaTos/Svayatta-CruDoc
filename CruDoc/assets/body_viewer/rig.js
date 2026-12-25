/* Movement skeleton. Rest space = body.bin coordinates: +Y up, +Z front, the body's RIGHT side is -X. Units: metres, degrees.
   See POSE.md for the pose format. */
import * as THREE from 'three';
const V=(x=0,y=0,z=0)=>new THREE.Vector3(x,y,z), Q=()=>new THREE.Quaternion(), D=Math.PI/180, X=V(1,0,0),Y=V(0,1,0),Z=V(0,0,1);
const rot=(a,deg)=>Q().setFromAxisAngle(a,deg*D), clamp=(x,a,b)=>Math.max(a,Math.min(b,x)), sm=x=>{x=clamp(x,0,1);return x*x*(3-2*x)};
const basis=(a,b)=>{const u=a.clone().normalize(),w=V().crossVectors(u,b).normalize(),v=V().crossVectors(w,u);return Q().setFromRotationMatrix(new THREE.Matrix4().makeBasis(u,v,w))};
const mapB=(a0,b0,a1,b1)=>basis(a1,b1).multiply(basis(a0,b0).invert());
export const LIMITS={el:[-5,150],pro:[-90,90],kn:[-3,150],shElev:[-60,180],shRot:[-95,100],wrE:[-85,90],wrR:[-35,25],hipF:[-30,135],hipA:[-30,60],hipR:[-50,60],anD:[-58,38],anI:[-25,40],lumF:[-30,62],lumS:[-28,28],lumR:[-15,15],thoF:[-28,42],thoS:[-28,28],thoR:[-38,38],cerF:[-62,52],cerS:[-46,46],cerR:[-82,82],headF:[-22,18]};
export const SPINE={L:['L5','L4','L3','L2','L1'],T:['T12','T11','T10','T9','T8','T7','T6','T5','T4','T3','T2','T1'],C:['C7','C6','C5','C4','C3','C2']};
/* neutral pose: every key a pose may use. Keys ending in R / L are per side; leave the letter off to set both sides. */
export const REST={root:{x:0,y:0,z:0,pitch:0,roll:0,yaw:0},lum:[0,0,0],tho:[0,0,0],cer:[0,0,0],head:[0,0,0],jaw:0,chest:0,ribs:0,belly:0,puff:0,eff:0,
 gir:[0,0],sh:[0,6,0],el:12,pro:0,wr:[0,0],fin:.18,spr:0,th:[.15,.1,0],hand:null,hip:[0,0,0],kn:0,an:[0,0],toe:0,hal:0,foot:null};
const SIDE=['eff','gir','sh','el','pro','wr','fin','spr','th','hand','hip','kn','an','toe','hal','foot'];
const mir=o=>o&&typeof o==='object'?{...o,...(o.p?{p:[-o.p[0],o.p[1],o.p[2]]}:{}),...(o.f?{f:[-o.f[0],o.f[1],o.f[2]]}:{}),...(o.n?{n:[-o.n[0],o.n[1],o.n[2]]}:{}),...(o.pole?{pole:[-o.pole[0],o.pole[1],o.pole[2]]}:{})}:o;
/* merge partial poses, later ones win; "sh" fills shR and shL, hand/foot targets written for the right side are mirrored for the left */
export function merge(...ps){const o={};for(const p of[REST,...ps]){if(!p)continue;for(const k in p){if(k==='root')o.root={...(o.root||REST.root),...p.root};else if(SIDE.includes(k)){o[k+'R']=p[k];o[k+'L']=k==='hand'||k==='foot'?mir(p[k]):p[k]}else o[k]=p[k]}}return o}
const swap=s=>typeof s==='string'?s.replace(/(R|L)$/,m=>m==='R'?'L':'R'):s;
/* the same pose on the other side of the body */
export function mirror(p){if(!p)return p;const o={};for(const k in p){const v=p[k];if(k==='root')o.root={...v,...('x'in v?{x:-v.x}:{}),...('roll'in v?{roll:-v.roll}:{}),...('yaw'in v?{yaw:-v.yaw}:{})};else if(['lum','tho','cer','head'].includes(k))o[k]=[v[0],-v[1],-v[2]];else if(k==='obj'){o.obj={};for(const n in v){const a=v[n];o.obj[n]=[-a[0],a[1],a[2],a[3]||0,-(a[4]||0),-(a[5]||0)]}}else if(SIDE.includes(k)){if((k==='hand'||k==='foot')&&v){o[k+'R']=v;o[k+'L']=k==='hand'?mir(v):v}else o[k]=v}else if(/[RL]$/.test(k)&&SIDE.includes(k.slice(0,-1)))o[swap(k)]=k.startsWith('hand')?mir(v):v;else o[k]=v}return o}
export function mirrorProps(l){return(l||[]).map(([k,o={}])=>{const q={...o};if(q.hand)q.hand=swap(q.hand);if(q.side&&k!=='wall')q.side=swap(q.side);if(q.at)q.at=[-q.at[0],q.at[1],q.at[2]];if(q.ry)q.ry=-q.ry;if(q.rz)q.rz=-q.rz;if(q.pts)q.pts=q.pts.map(a=>Array.isArray(a)?[-a[0],a[1],a[2]]:swap(a));return[k,q]})}
/* a knee or elbow comes to straight softly: over the last few millimetres of reach it slows down, else it would snap out and in */
const ease=(d,L,a)=>d<L-a?d:L-a*Math.exp(-(d-L+a)/a);
/* smooth curve through four poses, for circles and walking */
export function curve(a,b,c,d,t){if(b===c&&typeof b!=='number')return b;if(typeof b==='number'&&typeof c==='number'){const p=typeof a==='number'?a:b,n=typeof d==='number'?d:c;return .5*(2*b+(c-p)*t+(2*p-5*b+4*c-n)*t*t+(3*b-p-3*c+n)*t*t*t)}if(Array.isArray(b)&&Array.isArray(c))return b.map((v,i)=>curve(Array.isArray(a)?a[i]:v,v,c[i]??v,Array.isArray(d)?d[i]:c[i],t));if(b&&c&&typeof b==='object'&&typeof c==='object'&&!Array.isArray(b)&&!Array.isArray(c)){const o={};for(const k of new Set([...Object.keys(b),...Object.keys(c)]))o[k]=k in b&&k in c?curve(a?.[k],b[k],c[k],d?.[k],t):b[k]??c[k];return o}return lerp(b,c,t)}
/* one value on its way from b to c, a and d being the poses before and after, h0 h1 h2 the seconds between them. It passes through a pose that lies on the way without stopping, comes to rest only where it turns round or is held, and never overshoots; loose = circles and walking, where it may swing past. */
const G1=(t,b,c,m,n)=>{const q=t*t*t,H=q*(10+t*(6*t-15));return b+(c-b)*H+m*(t+q*(-6+t*(8-3*t)))+n*q*(-4+t*(7-3*t))};
const slope=(d,e,h,k,loose)=>loose?(k*d+h*e)/(h+k):d*e<=0?0:Math.sign(d)*Math.min(3*(h+k)/((2*k+h)/Math.abs(d)+(k+2*h)/Math.abs(e)),2*Math.abs(d),2*Math.abs(e));
/* a planted hand turns the shortest way round from one position to the next, so it never flips over in passing */
const face=h=>h&&h.f&&h.n?basis(V(...h.f),V(...h.n)):null;
const turnOf=(p,q)=>{const r=q.clone().multiply(p.clone().invert());if(r.w<0)r.set(-r.x,-r.y,-r.z,-r.w);const l=Math.hypot(r.x,r.y,r.z);return l<1e-6?V():V(r.x,r.y,r.z).multiplyScalar(2*Math.atan2(l,r.w)/l)};
function turnHand(o,a,b,c,d,h0,h1,h2,t){const B=face(b),C=face(c);if(!B||!C)return o;const w=turnOf(B,C),g=w.length();if(g<.02)return o;const u=w.clone().divideScalar(g),A=face(a)||B,E=face(d)||C,k=glide(-turnOf(A,B).dot(u),0,g,g+turnOf(C,E).dot(u),h0,h1,h2,t),q=Q().setFromAxisAngle(u,k).multiply(B);return{...o,f:V(1,0,0).applyQuaternion(q).toArray(),n:V(0,1,0).applyQuaternion(q).toArray()}}
export function glide(a,b,c,d,h0,h1,h2,t,loose){
 if(typeof b==='number'&&typeof c==='number'){const e=(c-b)/h1,l=typeof a==='number'?(b-a)/h0:0,r=typeof d==='number'?(d-c)/h2:0,m=slope(l,e,h0,h1,loose)*h1,n=slope(e,r,h1,h2,loose)*h1;if(loose){const u=t*t,v=u*t;return b*(2*v-3*u+1)+m*(v-2*u+t)+c*(3*u-2*v)+n*(v-u)}return G1(t,b,c,m,n)}
 if(Array.isArray(b)&&Array.isArray(c))return b.map((v,i)=>glide(Array.isArray(a)?a[i]:v,v,c[i]??v,Array.isArray(d)?d[i]:c[i]??v,h0,h1,h2,t,loose));
 if(b&&c&&typeof b==='object'&&typeof c==='object'&&!Array.isArray(b)&&!Array.isArray(c)){const o={};for(const k of new Set([...Object.keys(b),...Object.keys(c)])){const x=k in b?b[k]:c[k],y=k in c?c[k]:b[k];o[k]=glide(a?.[k]??x,x,y,d?.[k]??y,h0,h1,h2,t,loose)}return b.f&&c.f&&b.n&&c.n?turnHand(o,a,b,c,d,h0,h1,h2,t):o}
 const k=t*t*t*(10+t*(6*t-15));if(b===null&&c&&typeof c==='object')return{...c,w:k};if(c===null&&b&&typeof b==='object')return{...b,w:1-k};
 return lerp(b,c,k)}
export function lerp(a,b,t){if(t<=0||a===b)return a;if(typeof a==='number'&&typeof b==='number')return a+(b-a)*t;if(typeof a==='number'&&Array.isArray(b))return lerp(b.map(()=>a),b,t);if(typeof b==='number'&&Array.isArray(a))return lerp(a,a.map(()=>b),t);if(Array.isArray(a)&&Array.isArray(b))return b.map((v,i)=>lerp(a[i]??v,v,t));if(a&&b&&typeof a==='object'&&typeof b==='object'){const o={};for(const k of new Set([...Object.keys(a),...Object.keys(b)]))o[k]=lerp(a[k]??b[k],b[k]??a[k],t);return o}return t<.5?a:b}

export class Rig{
 constructor(j){this.b=j.bones;this.n=j.bones.length;this.ix={};j.bones.forEach((b,i)=>{this.ix[b.n]=i;b.J=V(...b.j);b.q=Q();b.t=V();b.r=Q();b.tr=V()});this.samples=j.samples;this.data=new Float32Array(this.n*8);this.warn=new Set();
  const A={};for(const k in j.ax)A[k]=V(...j.ax[k]);this.A=A;const J=n=>this.b[this.ix[n]].J;this.J=J;this.S={};
  for(const s of'RL'){const sx=s==='R'?-1:1,lat=V(sx,0,0),o=this.S[s]={sx,lat};
   o.u0=J('ulna'+s).clone().sub(J('hum'+s)).normalize();o.a0=A['elbow'+s].clone();o.zero=mapB(o.u0,o.a0,V(0,-1,0),lat);
   const fz=A['fore'+s].clone().applyQuaternion(o.zero);o.e0=Math.atan2(fz.z,-fz.y)/D;
   const ax=A['fore'+s],l=o.a0.clone().addScaledVector(ax,-o.a0.dot(ax)).normalize(),fr=V().crossVectors(l,ax).multiplyScalar(sx);const rd=A['radial'+s];o.p0=-90+Math.atan2(rd.dot(fr),rd.dot(l))/D;
   o.fd=A['finger'+s];o.pal=A['palm'+s];o.acr=A['across'+s];o.wrE=V().crossVectors(o.fd,o.pal.clone().negate()).normalize();o.wrR=V().crossVectors(o.fd,o.acr).normalize();
   o.palmC=J('hand'+s).clone().addScaledVector(o.fd,.075).addScaledVector(o.pal,.024);o.gripC=J('hand'+s).clone().addScaledVector(o.fd,.082).addScaledVector(o.pal,.036);
   o.fin={};for(const f of'2345'){const d=J('f'+f+'2'+s).clone().sub(J('f'+f+'1'+s)).normalize();o.fin[f]={fl:V().crossVectors(d,o.pal).normalize(),sp:V().crossVectors(d,o.acr).normalize()}}
   const t=J('th2'+s).clone().sub(J('th1'+s)).normalize();o.t=t;o.thA=V().crossVectors(t,o.acr.clone().negate()).normalize();o.thP=V().crossVectors(t,o.pal).normalize();const tw=o.acr.clone().multiplyScalar(-.75).addScaledVector(o.pal,.65).normalize();o.thF=V().crossVectors(t,tw).normalize();
   o.kn=A['knee'+s];o.ank=V(sx,-.14,-.12).normalize();o.sub=A['subtalar'+s];o.toe=V(sx,-.05,-.18).normalize();
   o.ball=J('hal1'+s).clone().add(J('toe1'+s)).multiplyScalar(.5).setY(0);o.heel=A['heel'+s].clone().setY(0).add(V(0,0,.015));
   o.v0=J('tib'+s).clone().sub(J('fem'+s)).normalize()}
 }
 set(n,q,tr){const b=this.b[this.ix[n]];b.r.copy(q);tr?b.tr.copy(tr):b.tr.set(0,0,0);this.up(n)}
 up(n){const b=this.b[this.ix[n]],p=b.p<0?null:this.b[b.p];const o=b.J.clone().applyQuaternion(b.r).negate().add(b.J).add(b.tr);if(p){b.q.copy(p.q).multiply(b.r);b.t.copy(o.applyQuaternion(p.q)).add(p.t)}else{b.q.copy(b.r);b.t.copy(o)}}
 /* world position of a rest-space point carried by a segment */
 at(n,rest){const b=this.b[this.ix[n]];return rest.clone().applyQuaternion(b.q).add(b.t)}
 joint(n){return this.at(n,this.b[this.ix[n]].J)}
 lim(k,x,name){const l=LIMITS[k];if(x<l[0]-1||x>l[1]+1)this.warn.add(`${name||k} ${Math.round(x)}° is outside ${l[0]}..${l[1]}`);return clamp(x,l[0],l[1])}
 solve(p){this.warn.clear();const r=p.root,w=this.warn;
  this.set('pelvis',rot(Y,r.yaw).multiply(rot(X,r.pitch)).multiply(rot(Z,r.roll)),V(r.x,r.y,r.z));
  const seg=(L,a,wf,ws,wr,kf,ks,kr)=>{const f=this.lim(kf,a[0]),s=this.lim(ks,a[1]),t=this.lim(kr,a[2]);L.forEach((n,i)=>this.set(n,rot(X,f*wf[i]).multiply(rot(Z,s*ws[i])).multiply(rot(Y,-t*wr[i]))))};
  seg(SPINE.L,p.lum,[.24,.23,.2,.18,.15],[.12,.2,.24,.23,.21],[.2,.2,.2,.2,.2],'lumF','lumS','lumR');const e=Array(12).fill(1/12);seg(SPINE.T,p.tho,e,e,e,'thoF','thoS','thoR');
  this.lim('cerR',p.cer[2]);seg(SPINE.C,p.cer,[.2,.2,.19,.17,.14,.1],[.2,.2,.2,.2,.15,.05],[.1,.1,.1,.1,.1,0],'cerF','cerS','cerR');this.set('C1',rot(Y,-p.cer[2]*.5));this.set('head',rot(X,this.lim('headF',p.head[0])).multiply(rot(Z,p.head[1])).multiply(rot(Y,-p.head[2])));this.set('jaw',rot(X,p.jaw));
  this.set('chest',Q(),V(0,.007*p.chest,.012*p.chest));this.set('ribR',Q(),V(-.011*p.ribs,.004*p.ribs,.002*p.ribs));this.set('ribL',Q(),V(.011*p.ribs,.004*p.ribs,.002*p.ribs));this.set('belly',Q(),V(0,0,.024*p.belly));
  for(const s of'RL'){this.arm(s,p);this.leg(s,p)}
  /* a joint glide: the shin and foot slide without bending */
  if(this.slide)for(const b of this.b)if(/^(tib|fib|tal|foot|toe\d|hal\d)[RL]$/.test(b.n)&&b.n.endsWith(this.slide.s))b.t.add(this.slide.v);
  for(let i=0;i<this.n;i++){const b=this.b[i],q=b.q,t=b.t,k=i*4,m=(this.n+i)*4,o=this.data;o[k]=q.x;o[k+1]=q.y;o[k+2]=q.z;o[k+3]=q.w;o[m]=.5*(t.x*q.w+t.y*q.z-t.z*q.y);o[m+1]=.5*(-t.x*q.z+t.y*q.w+t.z*q.x);o[m+2]=.5*(t.x*q.y-t.y*q.x+t.z*q.w);o[m+3]=.5*(-t.x*q.x-t.y*q.y-t.z*q.z)}
  if(this.mus)this.mus.solve(false);return this}
 girdle(s,g,elev,fwd){const{sx}=this.S[s],e=Math.max(0,elev),c=.14*e+g[0]*.8,u=Math.max(0,e-25)*.36,pr=g[1]+fwd*sm(e/90)*9;
  this.set('clav'+s,rot(Z,sx*c).multiply(rot(Y,-sx*(pr*.7-Math.max(0,e-60)*.13))));
  /* the blade turns in its own plane (about 35 degrees forward of the frontal plane), then is laid back on the ribs */
  const n=V(-sx*.574,0,.819),put=(y,t)=>this.set('scap'+s,rot(Y,-sx*(pr*.45+y)).multiply(rot(n,sx*(u-c*.9))).multiply(rot(X,-.05*e+t)));put(0,0);
  const P=this.scapPts&&this.scapPts[s];if(P&&this.mus){const ch=this.mus.sh[0],cb=this.b[this.ix.chest],err=(y,t,o)=>{put(y,t);const k=cb.q.clone().invert();P.forEach((p,i)=>{const w=this.at('scap'+s,p.p).sub(cb.t).applyQuaternion(k);if(p.d===undefined)p.d=0;o[i]=(this.mus.depth(ch,w.x,Math.min(ch.prof[13][0],Math.max(ch.prof[0][0],w.y)),w.z,null)-p.d)});return o};
   let y=0,t=0;const A=[],B=[],C_=[];for(let k=0;k<5;k++){err(y,t,A);err(y+1,t,B);err(y,t+1,C_);let aa=2e-9,bb=2e-9,ab=0,ga=0,gb=0;for(let i=0;i<P.length;i++){const m=A[i]<0?2.5:1,p=(B[i]-A[i])*m,r=(C_[i]-A[i])*m,z=A[i]*m;aa+=p*p;bb+=r*r;ab+=p*r;ga+=p*z;gb+=r*z}aa*=1.05;bb*=1.05;const D=aa*bb-ab*ab;y=clamp(y-(bb*ga-ab*gb)/D,-45,45);t=clamp(t-(aa*gb-ab*ga)/D,-28,28)}put(y,t)}}
 fkArm(s,plane,elev,rt){const{sx,zero}=this.S[s];elev=this.lim('shElev',elev,'shoulder'+s);{/* an arm raised forward turns in further: there 0 is the hand up by the head, and level with the floor is already -90 */const m=65*Math.max(0,Math.sin(plane*D))*Math.max(0,Math.sin(elev*D));rt=this.lim('shRot',rt+(rt<0?Math.min(m,-rt):0),'shoulder turn '+s)-(rt<0?Math.min(m,-rt):0)}const f=plane*D,e=elev*D,d=V(sx*Math.cos(f)*Math.sin(e),-Math.cos(e),Math.sin(f)*Math.sin(e));const sw=Q().setFromUnitVectors(V(0,-1,0),d);if(e>3.1)sw.copy(rot(V(-Math.sin(f)*1,0,sx*Math.cos(f)).normalize(),elev));return sw.multiply(rot(Y,sx*rt)).multiply(zero)}
 elbow(s,fl){const o=this.S[s];this.set('ulna'+s,rot(o.a0,-o.sx*(fl-o.e0)))}
 fore(s,pro){const o=this.S[s];this.set('rad'+s,rot(this.A['fore'+s],o.sx*(pro-o.p0)))}
/* a hand or foot that lets go, or comes to rest, passes from one way of moving to the other joint by joint */
 pass(L,s,p,key,go){const h=p[key+s],k=h.w,at=()=>L.map(n=>{const b=this.b[this.ix[n+s]];return[b.r.clone(),b.tr.clone()]});go({...p,[key+s]:null});const A=at(),W=new Set(this.warn);go({...p,[key+s]:{...h,w:1}});const B=at();if(k<.97){this.warn.clear();W.forEach(x=>this.warn.add(x))}L.forEach((n,i)=>this.set(n+s,A[i][0].slerp(B[i][0],k),A[i][1].lerp(B[i][1],k)))}
 arm(s,p){if(p['hand'+s]?.w<1)return this.pass(['clav','scap','hum','ulna','rad','hand'],s,p,'hand',q=>this.arm(s,q)),this.fingers(s,p);const o=this.S[s],{sx}=o,T=this.b[this.ix.chest].q,h=p['hand'+s],gir=p['gir'+s];const put=q=>{const sc=this.b[this.ix['scap'+s]].q;this.set('hum'+s,sc.clone().invert().multiply(q))};
  const [pl,el,rt]=p['sh'+s];
  if(!h){this.girdle(s,gir,Math.abs(el)<181?el:180,Math.sin(pl*D));put(T.clone().multiply(this.fkArm(s,pl,el,rt)));this.elbow(s,this.lim('el',p['el'+s],'elbow '+s));this.fore(s,this.lim('pro',p['pro'+s],'forearm turn '+s));const wr=p['wr'+s];this.set('hand'+s,rot(o.wrE,this.lim('wrE',wr[0],'wrist '+s)).multiply(rot(o.wrR,this.lim('wrR',wr[1],'wrist side '+s))))}
  else{let Rh=null;const tgt=V(...h.p);if(h.f){Rh=mapB(o.fd,o.pal,V(...h.f),V(...h.n))}
   this.fingers(s,p);let pro=p['pro'+s],elev=60,fwd=.7;const P=V(...(h.pole||[sx*.4,-1,-.4])).normalize(),sh=this.b[this.ix['hum'+s]];
   for(let k=0;k<4;k++){this.girdle(s,gir,elev,fwd);const sc=this.b[this.ix['scap'+s]],S=sh.J.clone().applyQuaternion(sc.q).add(sc.t);let W;
    if(Rh){let c=o.palmC;if(h.tip){const f=h.tip==='thumb'?'th3':h.tip===3?'f33':'f23',b=this.b[this.ix[f+s]],hd=this.b[this.ix['hand'+s]];const w=this.A[(h.tip==='thumb'?'tip1':h.tip===3?'tip3':'tip2')+s].clone().applyQuaternion(b.q).add(b.t);c=w.sub(hd.t).applyQuaternion(hd.q.clone().invert())}W=tgt.clone().sub(c.clone().sub(this.J('hand'+s)).applyQuaternion(Rh))}else W=tgt;
    const HJ=this.J('hand'+s),EJ=this.J('ulna'+s),SJ=sh.J,dist=f=>HJ.clone().sub(EJ).applyQuaternion(rot(o.a0,-sx*(f-o.e0))).add(EJ).distanceTo(SJ),far=W.distanceTo(S),want=ease(far,dist(0),.004);let a=0,b=150;if(k===3&&far>dist(0)+.004)w_(this,`hand ${s} cannot reach by ${((far-dist(0))*100).toFixed(1)} cm`);for(let i=0;i<22;i++){const m=(a+b)/2;dist(m)>want?a=m:b=m}
    const fl=(a+b)/2,hd=W.clone().sub(S).normalize(),pp=P.clone().addScaledVector(hd,-P.dot(hd)).normalize(),l1=EJ.distanceTo(SJ),l2=HJ.distanceTo(EJ),ca=clamp((l1*l1+want*want-l2*l2)/(2*l1*Math.max(want,.01)),-1,1),al=Math.acos(ca),u1=hd.clone().multiplyScalar(ca).addScaledVector(pp,Math.sin(al)),a1=V().crossVectors(pp,u1).multiplyScalar(-sx);
    const q=mapB(o.u0,o.a0,u1,a1);put(q);this.elbow(s,fl);this.fore(s,pro);
    const got=this.at('ulna'+s,HJ).sub(S).normalize(),fix=Q().setFromUnitVectors(got,hd);put(fix.multiply(this.b[this.ix['hum'+s]].q.clone()));this.up('ulna'+s);
    const ul=this.b[this.ix['ulna'+s]];if(Rh){const rel=ul.q.clone().invert().multiply(Rh),ax=this.A['fore'+s],d=rel.x*ax.x+rel.y*ax.y+rel.z*ax.z;let tw=2*Math.atan2(d,rel.w)/D;tw=((tw+540)%360)-180;let v=((sx*tw+o.p0+540)%360+360)%360-180;if(v<-140)v+=360;pro=v>150?90-180*Math.min(1,(v-150)/65):clamp(v,-90,90)}/* past what the forearm can do it swings back gradually, never in one jump */this.fore(s,pro);
    if(Rh){this.set('hand'+s,this.b[this.ix['rad'+s]].q.clone().invert().multiply(Rh))}else{const wr=p['wr'+s];this.set('hand'+s,rot(o.wrE,wr[0]).multiply(rot(o.wrR,wr[1])))}this.fingers(s,p);
    const ud=this.joint('ulna'+s).sub(S).normalize().applyQuaternion(T.clone().invert());elev=Math.acos(clamp(-ud.y,-1,1))/D;fwd=clamp(ud.z/Math.max(.2,Math.hypot(ud.x,ud.z)),-1,1);{const e=(x,a,b)=>{const t=clamp((x-a)/(b-a),0,1);return t*t*(3-2*t)},w=e(-ud.z,0,.45)*(1-e(Math.abs(ud.x),.3,.7));elev+=(Math.min(elev,40)-elev)*w}/* an arm that goes behind the back does not lift the blade; it comes on gradually */
    if(k===3){const wq=this.b[this.ix['hand'+s]].r,ang=2*Math.acos(clamp(Math.abs(wq.w),0,1))/D;if(ang>96)w_(this,`wrist ${s} bent ${Math.round(ang)}°`)}}}
  this.fingers(s,p)}
 fingers(s,p){const o=this.S[s],F=p['fin'+s],sp=p['spr'+s];'2345'.split('').forEach((f,i)=>{let c=Array.isArray(F)?F[i]??0:F;const a=Array.isArray(c)?c:[85*c,102*c,60*c],x=o.fin[f];this.set('f'+f+'1'+s,rot(x.fl,a[0]).multiply(rot(x.sp,sp*[1,.15,-.65,-1.3][i])));this.set('f'+f+'2'+s,rot(x.fl,a[1]));this.set('f'+f+'3'+s,rot(x.fl,a[2]))});
  const[op,fl,ab]=p['th'+s];this.set('th1'+s,rot(o.thA,24*op-32*ab).multiply(rot(o.thP,38*op)).multiply(rot(o.t,-o.sx*-42*op)));this.set('th2'+s,rot(o.thF,50*fl));this.set('th3'+s,rot(o.thF,68*fl))}
 knee(s,f){const o=this.S[s];this.set('tib'+s,rot(o.kn,o.sx*f));this.set('pat'+s,rot(o.kn,o.sx*f*.82))}
 leg(s,p){if(p['foot'+s]?.w<1)return this.pass(['fem','tib','pat','tal','foot','toe1','toe2','hal1','hal2'],s,p,'foot',q=>this.leg(s,q));const o=this.S[s],{sx}=o,f=p['foot'+s],H=p['hip'+s];
  if(!f){this.set('fem'+s,rot(X,-this.lim('hipF',H[0],'hip '+s)).multiply(rot(Z,sx*this.lim('hipA',H[1],'hip out '+s))).multiply(rot(Y,sx*this.lim('hipR',H[2],'hip turn '+s))));this.knee(s,this.lim('kn',p['kn'+s],'knee '+s));const a=p['an'+s];this.set('tal'+s,rot(o.ank,-sx*this.lim('anD',a[0],'ankle '+s)));this.set('foot'+s,rot(o.sub,-sx*this.lim('anI',a[1],'ankle tilt '+s)));this.toes(s,p['toe'+s],p['hal'+s])}
  else{const F=this.footFrame(s,f),A=this.J('tal'+s).clone().applyQuaternion(F.q).add(F.t),pel=this.b[0],Hj=this.J('fem'+s).clone().applyQuaternion(pel.q).add(pel.t),KJ=this.J('tib'+s),FJ=this.J('fem'+s),AJ=this.J('tal'+s);
   const dist=k=>AJ.clone().sub(KJ).applyQuaternion(rot(o.kn,sx*k)).add(KJ).distanceTo(FJ),far=A.distanceTo(Hj),want=ease(far,dist(0),.005);let a=0,b=152;if(far>dist(0)+.004)w_(this,`foot ${s} cannot reach by ${((far-dist(0))*100).toFixed(1)} cm`);for(let i=0;i<22;i++){const m=(a+b)/2;dist(m)>want?a=m:b=m}
   const kf=(a+b)/2,yw=(f.yaw||0)*sx*D,P=f.pole?V(...f.pole).normalize():V(Math.sin(yw+sx*.1),0,Math.cos(yw+sx*.1)),hd=A.clone().sub(Hj).normalize(),pp=P.clone().addScaledVector(hd,-P.dot(hd)).normalize(),l1=KJ.distanceTo(FJ),l2=AJ.distanceTo(KJ),ca=clamp((l1*l1+want*want-l2*l2)/(2*l1*want),-1,1),u1=hd.clone().multiplyScalar(ca).addScaledVector(pp,Math.sin(Math.acos(ca))),a1=V().crossVectors(pp,u1).multiplyScalar(sx),pi=pel.q.clone().invert();
   this.set('fem'+s,pi.clone().multiply(mapB(o.v0,o.kn,u1,a1)));this.knee(s,kf);const got=this.at('tib'+s,AJ).sub(Hj).normalize(),fx=Q().setFromUnitVectors(got,hd);this.set('fem'+s,pi.multiply(fx.multiply(this.b[this.ix['fem'+s]].q.clone())));this.knee(s,kf);
   this.set('tal'+s,this.b[this.ix['tib'+s]].q.clone().invert().multiply(F.q));const an=2*Math.acos(clamp(Math.abs(this.b[this.ix['tal'+s]].r.w),0,1))/D;if(an>62)w_(this,`ankle ${s} bent ${Math.round(an)}°`);this.set('foot'+s,Q());const hl=Math.max(0,f.heel||0);this.toes(s,(p['toe'+s]||0)+hl,(p['hal'+s]||0)+hl);this.lastKnee=kf}}
 toes(s,t,h){const o=this.S[s];this.set('toe1'+s,rot(o.toe,-o.sx*t));this.set('toe2'+s,rot(o.toe,t<0?-o.sx*t:0));this.set('hal1'+s,rot(o.lat,-o.sx*h));this.set('hal2'+s,rot(o.lat,h<0?-o.sx*h*.8:0))}
 /* foot target: x out, y up, z forward from the standing spot; yaw toes out; heel>0 heel lifted, <0 toes lifted; roll>0 sole faces in */
 footFrame(s,f){const o=this.S[s],h=f.heel||0,pv=h>=0?o.ball:o.heel,q=Q(),t=V();const ap=(r,c)=>{q.premultiply(r);t.sub(c).applyQuaternion(r).add(c)};ap(rot(X,h),pv);if(f.pitch)ap(rot(X,f.pitch),this.J('tal'+s));if(f.roll)ap(rot(Z,-o.sx*f.roll),V(this.J('tal'+s).x,0,0));if(f.yaw)ap(rot(Y,o.sx*f.yaw),this.J('tal'+s));if(f.turn)ap(rot(Y,f.turn),V());t.add(V(o.sx*(f.x||0),f.y||0,f.z||0));return{q,t}}
 /* where a held object sits: position, bar direction (little finger to index), palm direction, finger direction */
 grip(s){const o=this.S[s],b=this.b[this.ix['hand'+s]];return{p:this.at('hand'+s,o.gripC),palm:this.at('hand'+s,o.palmC),bar:o.acr.clone().applyQuaternion(b.q),n:o.pal.clone().applyQuaternion(b.q),f:o.fd.clone().applyQuaternion(b.q),q:b.q.clone()}}
 tip(s,f){const n=f===1?'th3':f===3?'f33':'f23';return this.at(n+s,this.A['tip'+f+s])}
 sole(s){return this.at('foot'+s,V(this.J('tal'+s).x,0,.03))}
}
const w_=(r,m)=>r.warn.add(m);
/* dual-quaternion skin on the CPU, for contact checks and picking */
export function skinPoint(rig,skin,i,rest,out){const k=i*12,I=j=>skin[k+j*2]|skin[k+j*2+1]<<8;if(I(0)>255&&rig.mus)return rig.mus.point(I,skin,k+8,rest,out);const d=rig.data,n=rig.n;let a=[0,0,0,0],b=[0,0,0,0],r=I(0)*4;if(I(0)>255)return out.copy(rest);for(let j=0;j<4;j++){const w=skin[k+8+j]/255;if(!w)continue;const x=I(j)*4,y=x+n*4,s=(d[x]*d[r]+d[x+1]*d[r+1]+d[x+2]*d[r+2]+d[x+3]*d[r+3]<0?-1:1)*w;for(let c=0;c<4;c++){a[c]+=d[x+c]*s;b[c]+=d[y+c]*s}}
 const l=1/Math.hypot(...a);a=a.map(v=>v*l);b=b.map(v=>v*l);const q=new THREE.Quaternion(...a);out.copy(rest).applyQuaternion(q);out.x+=2*(a[3]*b[0]-b[3]*a[0]+a[1]*b[2]-a[2]*b[1]);out.y+=2*(a[3]*b[1]-b[3]*a[1]+a[2]*b[0]-a[0]*b[2]);out.z+=2*(a[3]*b[2]-b[3]*a[2]+a[0]*b[1]-a[1]*b[0]);return out}
