/* The body's nerves: thin cords that bend with the bones, can be tapped, and carry a visible signal. Paths are from the source model. */
import {load} from './pack.js';
import {hook,stage3 as S,app,TU,TIS} from './app.js';
const {THREE,U,cam,byId}=S,V=(x=0,y=0,z=0)=>new THREE.Vector3(x,y,z),$=s=>document.querySelector(s);
const m=await(await fetch('nerves.json')).json(),b=await load('nerves.bin'),n=m.nv,g=new THREE.BufferGeometry();let o=0;const raw={};
const at=(A,c,k,nm,nz)=>{const a=raw[nm]=new A(b,o,n*c);g.setAttribute(nm,new THREE.BufferAttribute(a,c,nz));o+=n*c*k};at(Uint16Array,4,2,'aPos',true);at(Int8Array,4,1,'aNor',true);at(Uint16Array,4,2,'aBi',false);at(Uint8Array,4,1,'aBw',true);at(Uint16Array,4,2,'aC',false);g.setIndex(new THREE.BufferAttribute(new Uint32Array(b,o,m.ni),1));
/* centre line, for finding and tapping */
const K=6,N=n/K,CP=new Float32Array(N*3),CI=new Uint16Array(N),CR=new Float32Array(N);for(let i=0;i<N;i++){for(let q=0;q<K;q++)for(let a=0;a<3;a++)CP[i*3+a]+=(raw.aPos[(i*K+q)*4+a]/65535*m.sc+m.lo[a])/K;CI[i]=raw.aC[i*K*4+1];CR[i]=raw.aC[i*K*4+2]/1e5}
/* A nerve lies against soft tissue, so when the body moves it goes with the muscle beside it, not with the bone alone
   (nerves_hold.bin, made by tools/nerve_hold.mjs: four places on muscles for each point, and how firmly it is held). */
const HB=await load('nerves_hold.bin'),HI=new Uint16Array(HB,0,N*4),HW=new Uint8Array(HB,N*8,N*4),HF=new Uint8Array(HB,N*12,N),RT=new Float32Array(256*Math.ceil(N/256)*2*4),NT=Math.ceil(N/256)*256;for(let i=0;i<N;i++)for(let a=0;a<3;a++)RT[(NT+i)*4+a]=CP[i*3+a];
const pT=new THREE.DataTexture(RT,256,RT.length/1024,THREE.RGBAFormat,THREE.FloatType);pT.needsUpdate=true;
const LK=(()=>{const l=Array.from({length:N},()=>new Set()),ix=g.index.array;for(let i=0;i<ix.length;i++){const a=ix[i]/K|0,b=ix[i-i%3+(i+1)%3]/K|0;if(a!==b){l[a].add(b);l[b].add(a)}}
 /* a branch stays joined to the nerve it leaves */
 for(let i=0;i<N;i++)if(l[i].size===1){let b=1.6e-5,r=-1;for(let j=0;j<N;j++)if(CI[j]!==CI[i]){const d=(CP[j*3]-CP[i*3])**2+(CP[j*3+1]-CP[i*3+1])**2+(CP[j*3+2]-CP[i*3+2])**2;if(d<b){b=d;r=j}}if(r>=0){l[i].add(r);l[r].add(i)}}
 const at=new Uint32Array(N+1),o=[];l.forEach((q,i)=>{o.push(...q);at[i+1]=o.length});return{at,to:Uint16Array.from(o)}})();
const NP=new Float32Array(N*3);let D=new Float32Array(N*3),E=new Float32Array(N*3),ver=-1,vkey='';
function follow(){const k=key+(W.on?1:0);if(S.rigTex.version===ver&&k===vkey)return;ver=S.rigTex.version;vkey=k;const R=S.rigTex.image.data,rn=S.rig.n*4,O=S.mus.data,bi=raw.aBi,bw=raw.aBw,all=un.all.value>0;
 const live=[];for(let i=0;i<N;i++){if(!all&&!st[CI[i]]){D[i*3]=D[i*3+1]=D[i*3+2]=0;continue}live.push(i);const x=CP[i*3],y=CP[i*3+1],z=CP[i*3+2],v=i*K*4;let ax=0,ay=0,az=0,aw=0,bx=0,by=0,bz=0,bb=0;const r0=bi[v]*4;
  for(let j=0;j<4;j++){let w=bw[v+j];if(!w)continue;const q=bi[v+j]*4;if(R[q]*R[r0]+R[q+1]*R[r0+1]+R[q+2]*R[r0+2]+R[q+3]*R[r0+3]<0)w=-w;ax+=R[q]*w;ay+=R[q+1]*w;az+=R[q+2]*w;aw+=R[q+3]*w;bx+=R[rn+q]*w;by+=R[rn+q+1]*w;bz+=R[rn+q+2]*w;bb+=R[rn+q+3]*w}
  const l=1/(Math.hypot(ax,ay,az,aw)||1);ax*=l;ay*=l;az*=l;aw*=l;bx*=l;by*=l;bz*=l;bb*=l;const ux=2*(ay*z-az*y),uy=2*(az*x-ax*z),uz=2*(ax*y-ay*x);const X=x+aw*ux+ay*uz-az*uy+2*(aw*bx-bb*ax+ay*bz-az*by),Y=y+aw*uy+az*ux-ax*uz+2*(aw*by-bb*ay+az*bx-ax*bz),Z=z+aw*uz+ax*uy-ay*ux+2*(aw*bz-bb*az+ax*by-ay*bx);NP[i*3]=X;NP[i*3+1]=Y;NP[i*3+2]=Z;
  const h=HF[i]/255;if(!h){D[i*3]=D[i*3+1]=D[i*3+2]=0;continue}let mx=0,my=0,mz=0;for(let j=0;j<4;j++){const f=HW[i*4+j]/255;if(!f)continue;const id=HI[i*4+j]-256,c=id&2047,r=(id>>11)*4;for(let e=0;e<3;e++){const t=((r+e)*2048+c)*4,q=f*(O[t]*x+O[t+1]*y+O[t+2]*z+O[t+3]);e?e>1?mz+=q:my+=q:mx+=q}}D[i*3]=(mx-X)*h;D[i*3+1]=(my-Y)*h;D[i*3+2]=(mz-Z)*h}
 for(let it=0;it<14;it++){for(const i of live){const a=LK.at[i],b=LK.at[i+1];let x=0,y=0,z=0,n=0;for(let q=a;q<b;q++){const j=LK.to[q];if(!all&&!st[CI[j]])continue;x+=D[j*3];y+=D[j*3+1];z+=D[j*3+2];n++}const f=n?.6/n:0,k=n?.4:1;E[i*3]=D[i*3]*k+x*f;E[i*3+1]=D[i*3+1]*k+y*f;E[i*3+2]=D[i*3+2]*k+z*f}[D,E]=[E,D]}
 for(const i of live)for(let a=0;a<3;a++)RT[i*4+a]=NP[i*3+a]+=D[i*3+a];pT.needsUpdate=true}
m.parts.forEach((p,i)=>{p.i=1000+i;p.k=5;p.ni=i;p.g='Nerve';p.ic=0;p.name=p.name.replace(/ \([IVX]+\)$/,'').replace(/^Common palmar digital branches of (\w+) nerve$/,'Finger branches of $1 nerve');p.c=[0,0,0];p.s=[.02,.02,.02];byId.set(p.id,p)});
const st=new Uint8Array(256),sT=new THREE.DataTexture(st,256,1,THREE.RedFormat,THREE.UnsignedByteType);sT.needsUpdate=true;
const un={uRig:{value:S.rigTex},uPosed:U.uPosed,...TU,sT:{value:sT},pT:{value:pT},all:{value:0},sg:{value:new THREE.Vector4(1,.4,.2,0)},ph:{value:0},gh:{value:0}};
const vs=`precision highp float;precision highp int;in vec4 aPos,aNor,aBi,aBw,aC;uniform highp sampler2D uRig,sT,pT;uniform int uPosed;uniform float all,gh;uniform mat4 modelViewMatrix,projectionMatrix;uniform mat3 normalMatrix;out vec3 nn,v;out float s;flat out float on;vec3 qr(vec4 q,vec3 v){return v+2.*cross(q.xyz,cross(q.xyz,v)+q.w*v);}${TIS}
void main(){vec3 P=aPos.xyz*${m.sc.toFixed(5)}+vec3(${m.lo.map(x=>x.toFixed(5)).join(',')}),N=aNor.xyz;on=texelFetch(sT,ivec2(int(aC.y+.5),0),0).r;P+=N*(on>.5?.0007:.0006*all);if(uPosed>0){vec4 a=vec4(0.),r0=texelFetch(uRig,ivec2(int(aBi.x+.5),0),0);for(int j=0;j<4;j++){float w=aBw[j];if(w<=0.)continue;int k=int(aBi[j]+.5);vec4 q=texelFetch(uRig,ivec2(k,0),0);if(dot(q,r0)<0.)w=-w;a+=q*w;}float l=1./length(a);a*=l;int c=gl_VertexID/6;P=texelFetch(pT,ivec2(c&255,c>>8),0).xyz+qr(a,P-texelFetch(pT,ivec2(c&255,(c>>8)+${NT/256}),0).xyz);N=qr(a,N);}P=tis(P);vec4 p=modelViewMatrix*vec4(P,1.);nn=normalMatrix*N;v=-p.xyz;s=aC.x;gl_Position=projectionMatrix*p;if(max(all,on)<.02)gl_Position=vec4(2.,2.,2.,0.);}`;
const fs=`precision highp float;in vec3 nn,v;in float s;flat in float on;uniform float all,ph,gh;uniform vec4 sg;out vec4 o;void main(){vec3 N=normalize(nn),W=normalize(v);float d=clamp((dot(N,normalize(vec3(-.5,.7,.6)))+.4)/1.4,0.,1.),f=1.-abs(dot(N,W));
vec3 c=mix(vec3(.98,.80,.30),vec3(.98,.76,.16),on);c*=.55+.62*d;c*=.94+.06*sin(s*2.2);c+=pow(max(dot(N,normalize(normalize(vec3(-.5,.75,.6))+W)),0.),36.)*.4;c=mix(c,c*.55,pow(f,3.)*.6);
float u=fract(s/70.+ph),w=smoothstep(.0,.05,u)*smoothstep(.42,.05,u);c=mix(c,sg.rgb,w*sg.w*on);float a=gh>.5?mix(.66*all,.62+w*sg.w*.3,on):1.;o=vec4(c,a);}`;
const mk=(gh,x)=>new THREE.RawShaderMaterial({glslVersion:THREE.GLSL3,vertexShader:vs,fragmentShader:fs,uniforms:{...un,gh:{value:gh}},...x});
const solid=new THREE.Mesh(g,mk(0,{})),ghost=new THREE.Mesh(g,mk(1,{transparent:true,depthWrite:false,depthFunc:THREE.GreaterDepth}));solid.frustumCulled=ghost.frustumCulled=false;S.scene.add(solid);S.extra.add(ghost);
let key='';/* on: true = every nerve, false = none, null = only the nerve that the treatment, exercise or finding is about */
const W={on:null,shown:false,want:[],sig:null};
function set(ids,all){const k=all+'|'+ids.join();if(k===key)return;key=k;st.fill(0);for(const id of ids){const p=byId.get(id);if(p?.k===5)st[p.ni]=255}sT.needsUpdate=true;un.all.value=all?1:0;hook.nerveOn=solid.visible=ghost.visible=!!(all||ids.length);S.redraw()}
/* nearest named nerve to a point; skin branches only when nothing larger is close */
export function near(p,side,max=.045){let b=max,r=null;const q=V();for(let i=0;i<N;i++){const d=q.fromArray(CP,i*3).distanceTo(p);if(d>.07)continue;const P=m.parts[CI[i]];if(P.side&&P.side!==side)continue;const e=d+(/cutaneous|calcan|dorsal digital|intercostal|sympath|ansa/i.test(P.name)?.018:0)-CR[i]*1.5;if(e<b){b=e;r={p:P,d,at:q.clone()}}}return r}
export const ids=(names,side)=>m.parts.filter(p=>(!p.side||p.side===side)&&names.includes(p.name)).map(p=>p.id);
/* closest point of given nerves */
export function onNerve(list,p){const s=new Set(list.map(i=>byId.get(i)?.ni));let b=1e9,r=null;const q=V();for(let i=0;i<N;i++)if(s.has(CI[i])){const d=q.fromArray(CP,i*3).distanceTo(p);if(d<b){b=d;r=q.clone()}}return r&&{at:r,d:b}}
hook.nerveAt=(x,y)=>{if(!W.on)return null;const w=S.R.domElement.clientWidth,h=S.R.domElement.clientHeight,q=V(),R=matchMedia('(pointer:coarse)').matches?15:9;const A=U.uPosed.value?NP:CP;let best=1e9,r=null;for(let i=0;i<N;i++){q.fromArray(A,i*3).project(cam);if(q.z>1)continue;const d=Math.hypot((q.x+1)/2*w-x,(1-q.y)/2*h-y);if(d>R)continue;const c=q.fromArray(A,i*3).distanceTo(cam.position)+d*.004;if(c<best){best=c;r=i}}if(r===null)return null;const p=m.parts[CI[r]];return{p,at:V().fromArray(CP,r*3)}};
const EX=[[/sciatic-nerve|slump/,['Sciatic nerve','Tibial nerve','Medial plantar nerve']],[/median-nerve/,['Roots of brachial plexus','Median nerve']],[/ulnar-nerve/,['Roots of brachial plexus','Inferior trunk of brachial plexus','Ulnar nerve']]];
const old=hook.tick;let lt=0;hook.tick=t=>{old?.(t);const d=Math.min(.1,(t-lt)/1000);lt=t;let w=[];const md=hook.mode;un.sg.value.w=0;
 if(md==='chart')w=[app.sel,...app.find].filter(f=>f&&byId.get(f.id)?.k===5).map(f=>f.id);
 else if(md==='exercise'){const e=EX.find(e=>e[0].test(hook.exId||''));if(e){w=ids(e[1],hook.exSide||'R')}}
 else if(W.want.length){w=W.want;if(W.sig){un.sg.value.set(...W.sig.c,W.sig.a);un.ph.value=(un.ph.value+d*W.sig.v*(W.sig.run?1:0))%1e3}}
 if(W.on===false)w=[];const sh=!!(W.on||w.length);if(sh!==W.shown){W.shown=sh;$('#nervB').classList.toggle('on',sh);$('#nervB').setAttribute('aria-pressed',sh)}
 set(w,!!W.on);if(solid.visible&&U.uPosed.value)follow()};
$('#nervB').onclick=()=>{W.on=!W.shown;S.redraw()};
set([],false);export const nerves=W;window.nerves=W;
