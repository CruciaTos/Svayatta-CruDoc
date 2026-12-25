/* The therapist's hand: a scanned hand (Blender Studio Human Base Meshes, CC0) with its own joints. Each joint bends until the hand lies on the skin, so it touches instead of cutting in. */
import {load} from './pack.js';
import {stage3 as S,TU,TIS} from './app.js';
const {THREE}=S,V=(x=0,y=0,z=0)=>new THREE.Vector3(x,y,z),Qn=()=>new THREE.Quaternion(),D=Math.PI/180,rot=(a,d)=>Qn().setFromAxisAngle(a,d*D);
const j=await(await fetch('hand.json')).json(),bf=await load('hand.bin'),N=j.nv;let o=0;const p16=new Uint16Array(bf,o,N*4);o+=N*8;const n8=new Int8Array(bf,o,N*4);o+=N*4;const bi=new Uint16Array(bf,o,N*4);o+=N*8;const bw=new Uint8Array(bf,o,N*4);o+=N*4;const ix=new Uint32Array(bf,o,j.ni);
const P=new Float32Array(N*3),NN=new Float32Array(N*3),CV=new Float32Array(N);for(let i=0;i<N;i++){for(let k=0;k<3;k++){P[i*3+k]=p16[i*4+k]/65535*j.sc+j.lo[k];NN[i*3+k]=n8[i*4+k]/127}CV[i]=n8[i*4+3]/127}
const nm=j.bones,bx=Object.fromEntries(nm.map((n,i)=>[n,i])),J=j.J.map(q=>V(...q)),par=nm.map((n,i)=>i<2?-1:i===2?1:/1$/.test(n)?1:i-1);
/* strongest bone of each point, to test one finger at a time */
const main=new Uint8Array(N),w2=[];for(let i=0;i<N;i++){const l=[];let b=0;for(let k=0;k<4;k++){const w=bw[i*4+k];if(!w)continue;l.push([bi[i*4+k],w/255]);if(w>b){b=w;main[i]=bi[i*4+k]}}w2.push(l)}
const smp=nm.map((_,m)=>{const l=[];for(let i=0;i<N;i++)if(main[i]===m)l.push(i);const st=Math.max(1,Math.floor(l.length/(m<2?160:46)));return l.filter((_,i)=>i%st===0)}),sml=smp.map((l,m)=>l.filter((_,i)=>i%(m<2?4:5)===0));
const fd=V(...j.fd),pal=V(...j.pal),acr=V(...j.acr),ax0=V(...j.fore),wE=V().crossVectors(fd,pal.clone().negate()).normalize(),wR=V().crossVectors(fd,acr).normalize(),tipW=k=>V(...j.tip[k===1?'th':'f'+k]);
const off=(a,d)=>a.clone().addScaledVector(d,-a.dot(d)).normalize(),FN='2345'.split('').map((f,i)=>{const k=5+i*3,d=J[k+1].clone().sub(J[k]).normalize();return{d,fl:V().crossVectors(d,pal).normalize(),sp:V().crossVectors(d,acr).normalize(),b:[2,7,12,21][i]}});
const tt=J[3].clone().sub(J[2]).normalize(),tpad=off(fd.clone().multiplyScalar(.62).addScaledVector(pal,.74),tt),thP=V().crossVectors(tt,pal).normalize(),thA=V().crossVectors(tt,fd).normalize(),thF=V().crossVectors(tt,tpad).normalize();
/* point of the palm side straight in front of q */
const surf=q=>{let b=-1,e=V();for(let i=0;i<N;i++){e.fromArray(P,i*3).sub(q);const z=e.dot(pal);if(z>b&&e.lengthSq()-z*z<.00001)b=z}return q.clone().addScaledVector(pal,b)};
/* a hand in one position: q,t place it; a = angles */
class Hand{constructor(){this.q=Qn();this.t=V();this.a={ext:0,dev:0,th:[4,4,12],f:[[10,14,8],[10,14,8],[10,14,8],[12,16,8]],sp:[4,1,-2,-5]};this.M=nm.map(()=>({q:Qn(),t:V()}))}
 fk(){const a=this.a,L=nm.map(()=>null);L[0]=rot(wR,-a.dev).multiply(rot(wE,-a.ext));L[1]=Qn();L[2]=rot(thP,a.th[0]).multiply(rot(thA,a.th[2]));L[3]=rot(thF,a.th[1]);L[4]=rot(thF,a.th[1]*1.2);FN.forEach((x,i)=>{const k=5+i*3,B=rot(x.sp,x.b+a.sp[i]),fl=x.fl.clone().applyQuaternion(B);L[k]=rot(fl,a.f[i][0]).multiply(B);L[k+1]=rot(x.fl,a.f[i][1]);L[k+2]=rot(x.fl,a.f[i][2])});
  for(let i=0;i<nm.length;i++){const m=this.M[i],pr=par[i];const off=J[i].clone().sub(J[i].clone().applyQuaternion(L[i]));if(pr<0){m.q.copy(this.q).multiply(L[i]);m.t.copy(off.applyQuaternion(this.q)).add(this.t)}else{const b=this.M[pr];m.q.copy(b.q).multiply(L[i]);m.t.copy(off.applyQuaternion(b.q)).add(b.t)}}return this}
 at(p,m){return p.clone().applyQuaternion(this.M[m].q).add(this.M[m].t)}
 pt(i,out){out.set(0,0,0);for(const[m,w]of w2[i]){_.fromArray(P,i*3).applyQuaternion(this.M[m].q).add(this.M[m].t);out.addScaledVector(_,w)}return out}
 nt(i,out){out.set(0,0,0);for(const[m,w]of w2[i]){_.fromArray(NN,i*3).applyQuaternion(this.M[m].q);out.addScaledVector(_,w)}return out.normalize()}
 min(ms,sd,S_=smp){let b=1e9;for(const m of ms)for(const i of S_[m])b=Math.min(b,sd(this.pt(i,_2)));return b}
 /* put rest point c (on bone m) at world w */
 pin(c,m,w){this.fk();this.t.add(w).sub(this.at(c,m));return this.fk()}}
const _=V(),_2=V(),cl_=(x,a,b)=>Math.max(a,Math.min(b,x));
const frame=(z,x)=>{const Z=z.clone().normalize(),X=x.clone().addScaledVector(Z,-x.dot(Z)).normalize();return Qn().setFromRotationMatrix(new THREE.Matrix4().makeBasis(X,V().crossVectors(Z,X),Z))};
/* bends one finger from open until it meets the surface */
function wrap(h,i,sd,lim,open=-32){const f=h.a.f[i],k=5+i*3;f[0]=open;f[1]=4;f[2]=3;const go=(s,ms,mx,st)=>{for(let v=f[s];v<=mx;v+=st){f[s]=v;if(h.fk().min(ms,sd)<.0004){f[s]=Math.max(v-st*.5,-34);h.fk();return true}}f[s]=mx;h.fk();return false};go(0,[k,k+1,k+2],lim[0],5);go(1,[k+1,k+2],lim[1],6);go(2,[k+2],lim[2],7)}
function thumbTo(h,sd,mx=36){h.a.th=[-34,0,h.a.th[2]];for(let v=-34;v<=mx;v+=5){h.a.th[0]=v;if(h.fk().min([2,3,4],sd)<.0006){h.a.th[0]=v-3;break}}for(let v=0;v<=40;v+=6){h.a.th[1]=v;if(h.fk().min([3,4],sd)<.0004){h.a.th[1]=Math.max(0,v-3);break}}h.fk()}
/* ways to touch: c = contact point on the hand, m its bone, push = direction pressed into the body, sec = heading of the fingers */
const tip=(k,m,a)=>{const e=tipW(k),q=J[m],d=e.clone().sub(q).normalize(),pd=off(k===1?tpad:pal,d);return{c:e.clone().addScaledVector(d,-.008).addScaledVector(pd,.007),push:d.multiplyScalar(a).addScaledVector(pd,1-a).normalize()}};
const PC=surf(J[1].clone().lerp(J[8],.68)),P2=surf(J[8].clone().lerp(J[11],.4)),P3=surf(J[9].clone().lerp(J[8],.35)),P4=surf(J[5].clone().lerp(J[8],.5).addScaledVector(fd,-.012));
const KIND={palm:()=>({c:PC,cs:[[PC,0],[P2,.12],[P3,.22]],m:1,push:pal.clone(),sec:fd,lim:[62,46,26],ex:[0,20,40,60,72]}),
 web:()=>({c:P4,m:1,push:pal.clone(),sec:fd,lim:[70,60,32],ex:[0,20,40,60]}),
 thumb:()=>{const t=tip(1,4,.42);return{...t,m:4,sec:fd,lim:[34,30,16],th:[-6,2,6],ex:[0,28],tilt:[-45,-20,5,30,55,75],roll:[-35,0,35],fs:[[-8,8,5],[58,78,42]]}},
 finger:()=>{const t=tip(2,7,.55);return{...t,m:7,sec:fd,lim:[60,70,40],f0:[24,26,14],ex:[0,28],tilt:[-45,-20,5,30,55,75],roll:[-35,0,35],fs:[[52,70,38],[58,78,42]]}}};
/* sd(p): distance to the skin, negative inside; site: p,n (outwards),tan; eye: view direction, so the arm does not hide the spot */
export function pose(kind,{p,n,tan,sd,eye,fix,up}){const k=KIND[kind](),d=n.clone().negate(),q0=frame(k.push,k.sec).invert(),bt=V().crossVectors(n,tan);let best=null;const h=new Hand(),yaws=fix?[fix.y]:[...Array(12)].map((_,i)=>i*30);
 const lift=()=>{const q=h.min([k.m],sd,sml);h.t.addScaledVector(n,cl_(-.0022-q,-.004,.02));h.fk()};
 for(const y of yaws)for(const tl of fix?[fix.tl]:k.tilt||[0])for(const rl of fix?[fix.rl]:k.roll||[0])for(const fi of fix?[fix.fi]:kind==='finger'?[1]:k.fs?[0,1]:[0])for(const ex of fix?[fix.ex]:k.ex)for(const[ci,[c0,cp]]of(k.cs||[[k.c,0]]).entries()){if(fix&&ci!==fix.ci)continue;const s=tan.clone().multiplyScalar(Math.cos(y*D)).addScaledVector(bt,Math.sin(y*D)),lie=k.m===1;h.a={ext:ex,dev:0,th:k.th?[...k.th]:[-16,0,12],f:[0,1,2,3].map(i=>k.f0&&i===0?[...k.f0]:k.fs?[...k.fs[fi]]:[-8,8,5]),sp:[-6,0,3,7]};let z=d.clone();if(tl)z=d.clone().applyAxisAngle(V().crossVectors(d,s).normalize(),-tl*D);if(rl)z.applyAxisAngle(s,rl*D);if(lie)h.q.copy(frame(z,s).multiply(q0));else{h.q.identity();h.fk();const mq=h.M[k.m].q;h.q.copy(frame(z,s).multiply(frame(k.push.clone().applyQuaternion(mq),k.sec.clone()).invert()))}
  h.pin(c0,k.m,p);if(!lie)lift();const a=h.min([0],sd,sml),b=h.min([1],sd,sml),c=s.dot(eye);let e=cp+Math.max(0,.014-a)*60+Math.max(0,-.002-b)*(lie?26:70)+ex*.004+Math.abs(tl)*.004+Math.abs(rl)*.004+(fi?.06:0)+(c<0?-c*.25:c*.9);const bs=e;if(best&&e>=best.e)continue;
  for(const g of[[2,3,4],[5,6,7],[8,9,10],[11,12,13],[14,15,16]]){if(g.includes(k.m))continue;e+=Math.max(0,-.003-h.min(g,sd,sml))*(g[0]===2?30:42)}if(!lie)e+=Math.max(0,.003-h.min(k.m===4?[2,3]:[5,6],sd,sml))*90;
  /* the pressing tip has to stay in sight */
  if(!lie){let hid=0,c=0;for(const g of[1,2,5,6,7,8,9,10,11,12,13])if(g!==k.m)for(const i of sml[g]){h.pt(i,_2).sub(p);const z=_2.dot(eye);c++;if(z>.004&&_2.lengthSq()-z*z<.00055)hid++}e+=Math.min(1.2,hid*.16)}
  /* forearm should not lie across the view */
  const el=h.at(J[0].clone().addScaledVector(fd,-.2),0).sub(p).normalize();e+=Math.max(0,el.dot(eye)-.35)*1.4+(up?Math.max(0,.2-el.dot(up))*2.5:Math.max(0,-el.y)*.12);if(!best||e<best.e)best={e,a0:a,b,bs,fx:h.at(J[8],1).sub(h.at(J[1],1)).normalize().toArray().map(v=>+v.toFixed(2)),y,tl,rl,fi,ex,ci,q:h.q.clone(),a:JSON.parse(JSON.stringify(h.a))}}
 if(k.cs)k.c=k.cs[best.ci][0];
 h.a=best.a;h.q.copy(best.q);h.pin(k.c,k.m,p);if(k.m!==1)lift();h.fix={y:best.y,tl:best.tl,rl:best.rl,fi:best.fi,ex:best.ex,ci:best.ci};h.cost=best.e;h.dbg=[best.a0,best.b,best.bs].map(v=>+v.toFixed(3)).concat(best.fx,tan.toArray().map(v=>+v.toFixed(2)));
 if(k.m===1){/* settle the palm: small tilts until most of it is close */const A=[V().crossVectors(d,tan).normalize(),tan.clone()];let cost=()=>{h.pin(k.c,1,p);let s=0,c=0;for(const i of smp[1]){_2.fromArray(NN,i*3);if(_2.dot(pal)<.5)continue;const v=sd(h.pt(i,_2));s+=v<0?-v*3:v;c++}return s/c},b=cost();for(const st of[12,6,3])for(let r=0;r<3;r++)for(const x of A)for(const g of[-st,st]){const s=h.q.clone();h.q.premultiply(rot(x,g));const c=cost();if(c<b-1e-6)b=c;else h.q.copy(s)}h.pin(k.c,1,p);
  const mn=h.min([1],sd);if(mn<-.003)h.t.addScaledVector(n,-mn-.003);h.fk();for(const e of[...k.ex,75]){h.a.ext=e;if(h.fk().min([0],sd)>.006)break}}
 else{const mn=h.min([1,2,3,4].filter(m=>m!==k.m),sd);if(mn<.001){h.t.addScaledVector(n,0)}}
 if(kind!=='thumb')thumbTo(h,sd);if(!best.fi)for(let i=kind==='finger'?1:0;i<4;i++)wrap(h,i,sd,kind==='palm'||kind==='web'?k.lim:k.lim.map((v,q)=>v+i*[4,5,2][q]));
 h.fk();return h}
/* fist round a handle: p = middle of the handle, n = its axis pointing out of the body, r = its radius */
const _c=V();
/* final shape: any point still under the skin is lifted onto it, as soft flesh flattens */
export function skinned(h,sd,gr){const pos=new Float32Array(N*3),nor=new Float32Array(N*3);let deep=0,num=0;const by={};for(let i=0;i<N;i++){h.pt(i,_2);h.nt(i,_n);if(main[i]!==0||1){const s=sd(_2);if(s<.0007){deep=Math.min(deep,s);num++;const kk=nm[main[i]];if(!(by[kk]?.[0]<=s))by[kk]=[+s.toFixed(4),..._2.toArray().map(v=>+v.toFixed(3))];let v=s;for(let r=0;r<5&&v<.0005;r++){gr(_2,_g);_2.addScaledVector(_g,.0007-v);v=sd(_2)}}}_2.toArray(pos,i*3);_n.toArray(nor,i*3)}return{pos,nor,deep,num,by,cost:h.cost,dbg:h.dbg,fix:h.fix,a:h.a}}
const _n=V(),_g=V();
/* skin colour: the scan's own creases, painted nails, and a sleeve */
const nails=[[1,.0074],[2,.0060],[3,.0063],[4,.0059],[5,.0049]].map(([k,w])=>{const b=k===1?4:1+k*3,e=tipW(k),x=e.clone().sub(J[b]).normalize(),d=off(k===1?tpad:pal,x).negate();return[e,x,d,w,k===1?.0150:k===5?.0108:.0125]});
const f3=v=>`vec3(${v.x.toFixed(5)},${v.y.toFixed(5)},${v.z.toFixed(5)})`,wr=J[1],kn=[5,8,11,14,6,9,12,15,3,4].map(i=>J[i]);
const vs=`precision highp float;in vec3 position,normal,pb,nb,rs,rnn;in float cv;uniform float mixk;uniform vec3 of;uniform mat4 modelViewMatrix,projectionMatrix;uniform mat3 normalMatrix;out vec3 n,v,r,rn;out float cav;${TIS}
void main(){vec3 P=mix(position,pb,mixk),N=normalize(mix(normal,nb,mixk));float a=dot(rs-${f3(wr)},${f3(ax0)});P+=N*smoothstep(.050,.054,a)*(.0040+.0007*sin(a*330.));P=tis(P)+of;vec4 q=modelViewMatrix*vec4(P,1.);n=normalMatrix*N;v=-q.xyz;r=rs;rn=rnn;cav=cv;gl_Position=projectionMatrix*q;}`;
const fs=`precision highp float;precision highp sampler3D;in vec3 n,v,r,rn;in float cav;uniform float al;uniform sampler3D uN;out vec4 o;void main(){vec3 N=normalize(n),W=normalize(v),K=normalize(vec3(-.5,.7,.6));float a=dot(r-${f3(wr)},${f3(ax0)});float fade=1.-smoothstep(.092,.125,a);float palm=smoothstep(-.15,.6,dot(normalize(rn),${f3(pal)}));
float t=texture(uN,r*9.).r-.5,t2=texture(uN,r*85.).r-.5,t3=texture(uN,r*30.).r-.5;vec3 c=mix(vec3(.50,.262,.155),vec3(.72,.415,.305),palm);c*=1.+t*.16+t3*.07+t2*.08;float gl=.13;
float kk=0.;${kn.map(p=>`kk=max(kk,exp(-dot(r-${f3(p)},r-${f3(p)})/.00012));`).join('')}c=mix(c,c*vec3(1.08,.80,.76),kk*.55*(1.-palm*.6));
c*=mix(vec3(1.),vec3(.62,.50,.46),clamp(cav,0.,1.));c*=1.+.16*clamp(-cav,0.,1.);
${nails.map(([p,x,d,w,L])=>`{vec3 e=r-${f3(p)};float l=-dot(e,${f3(x)}),h=dot(e,${f3(d)}),u=dot(e,${f3(V().crossVectors(x,d).normalize())})/${w.toFixed(4)};if(length(e)<.024){c=mix(c,c*vec3(1.16,.84,.78),smoothstep(.022,.004,l)*.6);if(dot(normalize(rn),${f3(d)})>.12){float q=pow(abs(u),3.)+pow(abs((l-${(L*.52).toFixed(4)})/${(L*.5).toFixed(4)}),3.4);float k=smoothstep(1.05,.93,q);vec3 nc=mix(vec3(.78,.47,.39),vec3(.92,.82,.74),max(smoothstep(.0024,.0015,l),smoothstep(${(L*.80).toFixed(4)},${(L*.95).toFixed(4)},l)*.55));c=mix(c,nc,k*.92);c*=1.-.30*smoothstep(.10,.0,abs(q-1.02));gl=mix(gl,.50,k);}}}`).join('\n')}
float sl=smoothstep(.0515,.0530,a);vec3 cl=vec3(.05,.23,.27)*(1.+.10*sin(a*2600.)*sin(dot(r,vec3(900.,300.,2100.)))-.35*exp(-pow((a-.0570)/.0009,2.)));c=mix(c,cl,sl);gl=mix(gl,.02,sl);
float d=dot(N,K),df=clamp((d+.45)/1.45,0.,1.);vec3 q=c*mix(vec3(.60,.38,.34),vec3(1.62,1.60,1.58),df);float f=1.-abs(dot(N,W));q+=vec3(.45,.20,.13)*pow(f,3.)*.32*(1.-sl);q+=pow(max(dot(N,normalize(K+W)),0.),mix(20.,60.,step(.3,gl)))*gl*(1.-.7*clamp(cav,0.,1.));q*=.80+.20*smoothstep(-.9,.2,N.y);o=vec4(pow(clamp(q,0.,1.),vec3(1./1.9)),al*fade);}`;
export function mesh(keys){const g=new THREE.BufferGeometry(),A=(n,a,s=3)=>g.setAttribute(n,new THREE.BufferAttribute(a,s));A('position',keys[0].pos);A('normal',keys[0].nor);A('pb',(keys[1]||keys[0]).pos);A('nb',(keys[1]||keys[0]).nor);A('rs',P);A('rnn',NN);A('cv',CV,1);g.setIndex(new THREE.BufferAttribute(ix,1));
 const m=new THREE.Mesh(g,new THREE.RawShaderMaterial({glslVersion:THREE.GLSL3,vertexShader:vs,fragmentShader:fs,transparent:true,depthWrite:true,uniforms:{...TU,uN:S.U.uN,mixk:{value:0},of:{value:V()},al:{value:1}}}));m.frustumCulled=false;const at=keys.map(k=>[new THREE.BufferAttribute(k.pos,3),new THREE.BufferAttribute(k.nor,3)]);let cur=0;
 /* x from 0 to 1 along the stored positions */
 m.go=x=>{if(keys.length<2)return;const s=Math.min(.99999,Math.max(0,x))*(keys.length-1),i=Math.floor(s);if(i!==cur){cur=i;g.setAttribute('position',at[i][0]);g.setAttribute('normal',at[i][1]);g.setAttribute('pb',at[i+1][0]);g.setAttribute('nb',at[i+1][1])}m.material.uniforms.mixk.value=s-i};return m}
export const deepest=k=>Math.min(...k.map(q=>q.deep));
