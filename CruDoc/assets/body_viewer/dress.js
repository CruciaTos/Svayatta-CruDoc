/* The other way to see the body: a dressed person in place of the muscles, in every exercise and treatment.
   He stands on the same joints and has the same skin, so everything that moves or touches the body fits him too.
   What works, or is treated, glows softly through. The lens shows the other figure in a round window.
   Figure: MakeHuman (CC0), clothes and hair our own; made by tool/dressed_figure. */
import {load} from './pack.js';
import {PERSON,hook,stage3 as S,app,TIS,TU,HOST} from './app.js';
const {THREE,ST,U,R}=S,rj=await(await fetch('rig.json')).json(),$=s=>document.querySelector(s),calm=matchMedia('(prefers-reduced-motion:reduce)').matches;
const W={want:false,on:false,lens:false,ready:null,k:0,t0:0,ms:0,from:0,at:[0,0],r:0};
/* the joints, and for each upper arm one more that turns only partly with it: skin near the shoulder follows that one, so it never wrings */
const rig=S.rig,NB=rig.n+2,RD=new Float32Array(NB*8),rigD=new THREE.DataTexture(RD,NB,2,THREE.RGBAFormat,THREE.FloatType);rigD.needsUpdate=true;
const ARM=['R','L'].map((s,i)=>{const h=rig.ix['hum'+s],c=rig.ix['scap'+s],J=b=>new THREE.Vector3().fromArray(rj.bones[b].j),j=J(h);return{i,h,c,j,a:J(rig.ix['ulna'+s]).sub(j).normalize(),t:0}}),q1=new THREE.Quaternion(),q2=new THREE.Quaternion(),q3=new THREE.Quaternion(),v1=new THREE.Vector3();
function joints(){const D=rig.data,n=rig.n;RD.set(D.subarray(0,n*4),0);RD.set(D.subarray(n*4,n*8),NB*4);for(const A of ARM){const H=rig.b[A.h],c=rig.b[A.c];q1.copy(c.q).invert().multiply(H.q);/* swing, then twist about the arm */const d=q1.x*A.a.x+q1.y*A.a.y+q1.z*A.a.z;let t=2*Math.atan2(d,q1.w);while(t-A.t>Math.PI)t-=2*Math.PI;while(t-A.t<-Math.PI)t+=2*Math.PI;if(Math.abs(t)>3.9)t=2*Math.atan2(d*Math.sign(q1.w||1),Math.abs(q1.w));A.t=t;q2.setFromAxisAngle(A.a,-t*.62);q3.copy(H.q).multiply(q2);/* same joint, less turn */v1.copy(A.j).applyQuaternion(H.q).add(H.t);const o=A.j.clone().applyQuaternion(q3);v1.sub(o);const k=(n+A.i)*4,e=(NB+n+A.i)*4;RD[k]=q3.x;RD[k+1]=q3.y;RD[k+2]=q3.z;RD[k+3]=q3.w;
 RD[e]=.5*(v1.x*q3.w+v1.y*q3.z-v1.z*q3.y);RD[e+1]=.5*(v1.y*q3.w+v1.z*q3.x-v1.x*q3.z);RD[e+2]=.5*(v1.z*q3.w+v1.x*q3.y-v1.y*q3.x);RD[e+3]=-.5*(v1.x*q3.x+v1.y*q3.y+v1.z*q3.z)}rigD.needsUpdate=true}
const u={uRig:{value:rigD},uPosed:U.uPosed,...TU,uN:U.uN,uPic:{value:null},uBias:{value:0},uLens:U.uLens,uSw:U.uSw,uWin:{value:new THREE.Vector4(0,0,0,0)},uRoll:{value:new THREE.Vector4(0,0,0,9)},uDk:{value:0}};
let mesh=null,near=null,deep=null,glowL=null,groups=null,parts=null,bare=-1;
const SK=`vec3 qr(vec4 q,vec3 v){return v+2.*cross(q.xyz,cross(q.xyz,v)+q.w*v);}`;
function make(m,b,pic){
 const n=m.nv,V8=new DataView(b),raw=new Uint8Array(b),g=new THREE.BufferGeometry(),P=new Uint16Array(n*4),T=new Uint16Array(n*2),N=new Int8Array(n*4),B=new Uint8Array(n*4),Q=new Uint8Array(n*4),X=new Uint8Array(n*4);
 for(let i=0,o=0;i<n;i++,o+=26){for(let k=0;k<3;k++)P[i*4+k]=V8.getUint16(o+k*2,true);T[i*2]=V8.getUint16(o+6,true);T[i*2+1]=V8.getUint16(o+8,true);for(let k=0;k<4;k++){N[i*4+k]=V8.getInt8(o+10+k);B[i*4+k]=raw[o+14+k];Q[i*4+k]=raw[o+18+k];X[i*4+k]=raw[o+22+k]}}
 const at=(k,a,c,z)=>g.setAttribute(k,new THREE.BufferAttribute(a,c,z));at('aPos',P,4,true);at('aUv',T,2,true);at('aNor',N,4,true);at('aBi',B,4,false);at('aBw',Q,4,true);at('aX',X,4,true);
 g.setIndex(new THREE.BufferAttribute(new Uint16Array(b.slice(n*26,n*26+m.ni*2)),1));parts=m.parts;
 const vs=`precision highp float;precision highp int;in vec4 aPos,aNor,aBi,aBw,aX;in vec2 aUv;uniform highp sampler2D uRig;uniform int uPosed;uniform float uBias;uniform mat4 modelViewMatrix,projectionMatrix;uniform mat3 normalMatrix;out vec3 n,v,w;out vec2 t;out vec4 x;${SK}${TIS}
void main(){vec3 P=aPos.xyz*${m.sc.toFixed(6)}+vec3(${m.lo.map(a=>a.toFixed(6)).join(',')}),N=aNor.xyz;w=P;t=aUv;x=aX;if(uPosed>0){vec4 a=vec4(0.),b=vec4(0.),r0=texelFetch(uRig,ivec2(int(aBi.x+.5),0),0);for(int j=0;j<4;j++){float w=aBw[j];if(w<=0.)continue;int k=int(aBi[j]+.5);vec4 q=texelFetch(uRig,ivec2(k,0),0),e=texelFetch(uRig,ivec2(k,1),0);if(dot(q,r0)<0.)w=-w;a+=q*w;b+=e*w;}float l=1./length(a);a*=l;b*=l;P=qr(a,P)+2.*(a.w*b.xyz-b.w*a.xyz+cross(a.xyz,b.xyz));N=qr(a,N);}P=tis(P);
vec4 p=modelViewMatrix*vec4(P,1.);n=normalMatrix*N;v=-p.xyz;gl_Position=projectionMatrix*p;/* a hair's breadth further away, so pads, straps and hands always lie on him; and what is worn lies over what is under it */vec4 q=projectionMatrix*vec4(p.xy,p.z-uBias-.013*aX.w,1.);gl_Position.z=q.z/q.w*gl_Position.w;}`;
 const fs=`precision highp float;precision highp int;precision highp sampler3D;in vec3 n,v,w;in vec2 t;in vec4 x;uniform sampler3D uN;uniform sampler2D uPic;uniform vec4 uTc,uTf,uLens,uWin,uRoll;uniform vec2 uSw;uniform float uDk;out vec4 o;
vec3 tone(vec3 c){c*=.92;c=(c*(2.51*c+.03))/(c*(2.43*c+.59)+.14);return pow(clamp(c,0.,1.),vec3(1./2.2));}
void main(){float sw=0.;${S.cutaway('w','')}
 int k=int(x.z*255.+.5);vec3 N=normalize(n),V=normalize(v);bool in_=!gl_FrontFacing;if(in_)N=-N;vec3 c,wr=vec3(.38,.26,.22);float gl=.06,pw=22.,rim=1.,hem=1.;
 if(k==0){c=pow(texture(uPic,vec2(t.x,1.-t.y)).rgb,vec3(2.2));float l=dot(c,vec3(.33)),hr=step(1.5,w.y)*(1.-smoothstep(.012,.05,l));c*=mix(.66,1.3,hr)*vec3(.95,1.02,1.12);gl=mix(.055,.10,hr);pw=mix(20.,30.,hr);rim=mix(.8,.5,hr);}
 else if(k==3){c=pow(texture(uPic,vec2(t.x,1.-t.y)).rgb,vec3(2.2))*.75;gl=.35;pw=90.;rim=.2;}
 else{float e=x.y*.03,cut=9.;
  if(k==2){if(uWin.w>0.)cut=min(cut,length(w-uWin.xyz)-uWin.w);if(uRoll.x!=0.)cut=min(cut,w.x*uRoll.x>0.||abs(w.x)<.001?w.y-(uRoll.y+uRoll.z*abs(w.x)):9.);cut=min(cut,uRoll.w-w.y);if(cut<0.)discard;e=min(e,cut);}
  c=k==1?vec3(.118,.235,.315):vec3(.010,.088,.100);float fw=length(fwidth(w)),nr=1.-smoothstep(.00022,.0006,fw);/* jersey: fine ribs, and a stitched hem */
  c*=mix(1.,.95+.05*sin(w.x*3600.+w.z*3600.)*sin(w.y*3000.),nr);c*=.94+.12*texture(uN,w*6.).r;hem=mix(.55,1.,smoothstep(0.,.0016,e))*mix(1.,.80,smoothstep(.0016,.0,abs(e-.0125)-.0004)*(1.-.5*nr*step(.5,fract((w.x+w.z)*160.+w.y*90.))));c*=hem;wr=vec3(.26);gl=.025;pw=10.;rim=.9;if(in_)c*=.5;}
 float ao=mix(.42,1.,x.x);if(in_&&k==0)c*=.35;
 vec3 K=normalize(vec3(-.55,.72,.62)),F=normalize(vec3(.8,.05,.55)),Rm=normalize(vec3(.75,.45,-.75)),R2=normalize(vec3(-.9,.2,-.55));float kl=dot(N,K);vec3 d=clamp((kl+wr)/(1.+wr),0.,1.);d*=d;vec3 oc=k==0?mix(vec3(.5,.34,.28)*ao,vec3(1.),ao):vec3(ao);
 vec3 li=d*vec3(2.05,1.96,1.84)+max(dot(N,F),0.)*vec3(.34,.36,.42)+mix(vec3(.50,.42,.36),vec3(1.,.98,.96),N.y*.5+.5)*.62;float f=pow(1.-min(abs(dot(N,V))+.02,1.),4.);vec3 q=c*li*oc;q+=pow(max(dot(N,normalize(K+V)),0.),pw)*gl*ao*hem+(max(dot(N,Rm),0.)*.5+max(dot(N,R2),0.)*.3)*(f*1.5+.03)*vec3(1.,.95,.9)*ao*rim*.55;
 if(k==0&&uTf.w>0.){float fl=exp(-pow(length(w-uTc.xyz)/uTf.w,2.)*1.4);q=mix(q,vec3(.80,.20,.10)*li,fl*uTf.x*.5);q=mix(q,vec3(.34,.62,.90)*li,fl*uTf.y*.5);q=mix(q,vec3(.45,.10,.16)*li,fl*uTf.z*.5);}
 q=mix(q,vec3(.25,.95,.95),sw*.85);o=vec4(tone(q),1.);}`;
 u.uPic.value=pic;mesh=new THREE.Mesh(g,new THREE.RawShaderMaterial({glslVersion:THREE.GLSL3,vertexShader:vs,fragmentShader:fs,uniforms:u,side:THREE.DoubleSide}));mesh.frustumCulled=false;mesh.visible=false;S.scene.add(mesh);
 /* what works shines through: strong where it lies right under the skin, faint from deep inside */
 glowL=new S.List(1,S.parts,p=>ST[p.i*4]===1&&(hook.mode==='treat'?ST[p.i*4+1]===2||(ST[p.i*4+2]&127)>0&&p.k===0:hook.work.has(p.i)&&(ST[p.i*4+2]&127)>0));
 const GF=`precision highp float;precision highp sampler3D;uniform sampler3D uN;uniform vec4 uLens;uniform vec2 uSw;uniform float uA;in vec3 vV,vN,vW,vF;in float vT,vAO,vAO2;flat in uvec4 vS;flat in float vP;out vec4 o;void main(){float sw=0.;${S.cutaway('vW','')}vec3 n=normalize(vN);bool sx=vS.b>=128u;float e=sx?float(vS.b-128u)/127.:float(vS.b)/127.;float d=clamp((dot(n,normalize(vec3(-.55,.72,.62)))+.5)/1.5,0.,1.),f=max(dot(n,normalize(-vV)),0.);vec3 h=vS.g==2u&&e<.05?vec3(.0,.42,.46):sx?vec3(.16,.56,.90):vec3(1.,.40,.05);if(vS.g==2u)e=max(e,.55);o=vec4(h*(.55+.55*d),uA*mix(.22,1.,pow(e,.6))*smoothstep(0.,.75,f)*(1.-.55*max(vT,0.)));}`;
 const gm=(a,pull,ro)=>{const m=S.material(1,GF,{opt:{transparent:true,depthWrite:false},uniforms:{uA:{value:a}}});m.uniforms.uPull.value=pull;const x=new THREE.Mesh(glowL.g[0],[m,m]);x.frustumCulled=false;x.renderOrder=ro;x.visible=false;S.scene.add(x);return x};
 deep=gm(.16,.3,1);near=gm(.52,.034,2);
}
/* only fetched when it is first wanted */
const get=()=>W.ready??=Promise.all([fetch('dress.json').then(r=>r.json()),load('dress.bin'),fetch('dress.webp').then(r=>r.blob()).then(b=>createImageBitmap(b,{colorSpaceConversion:'none'}))]).then(([m,b,i])=>{const t=new THREE.Texture(i);t.flipY=false;t.generateMipmaps=true;t.minFilter=THREE.LinearMipmapLinearFilter;t.anisotropy=Math.min(4,R.capabilities.getMaxAnisotropy());t.needsUpdate=true;make(m,b,t)}).catch(e=>{W.ready=null;throw e});
/* which pieces are drawn: 0 skin, 1 skin under the top, 2 skin under the shorts, 3 shorts, 4 shorts under the top, 5 top */
function wear(top,open){const k=(top?1:0)|(open?2:0);if(k===bare)return;bare=k;const g=mesh.geometry;g.clearGroups();const l=[0,3];if(top)l.push(5);else l.push(1,4);if(open)l.push(2);l.sort();for(const i of l)if(parts[i][1])g.addGroup(parts[i][0],parts[i][1],0);mesh.material=[].concat(mesh.material)}
/* clothes make way for a treatment: the top comes off, a leg of the shorts is rolled up, the waistband goes down, or the cloth opens around the point */
function dressFor(){const s=hook.mode==='treat'?hook.wear?.():null;u.uBias.value=s?.006:.003;u.uWin.value.w=0;u.uRoll.value.set(0,0,0,9);if(!s||s.moves)return wear(true,false);const{p,n,big}=s,ax=Math.abs(p.x),trunk=ax<.2&&p.y>.855&&p.y<1.52&&!(ax>.135&&p.y<1.3);let open=false;
 if(p.y<1.14&&p.y>.93&&ax<.2){u.uRoll.value.w=Math.max(.93,Math.min(1.02,p.y-(big?.13:.085)));open=true}
 else if(p.y<=.93&&p.y>.80&&ax<.2){u.uWin.value.set(p.x,p.y,p.z,big?.125:.085);open=true}
 else if(p.y<=.80&&p.y>.42&&ax<.2){u.uRoll.value.set(Math.sign(p.x)||1,.775,.55,9);open=true}
 wear(!trunk,open)}
const active=()=>W.on&&!PERSON&&hook.mode!=='chart'&&!!mesh;
const box=()=>({w:R.domElement.clientWidth,h:R.domElement.clientHeight});
/* called for every picture: says whether the muscles can stay away */
let was='';
hook.dress=()=>{if(was!==hook.mode){was=hook.mode;app.ui();if(hook.mode!=='chart'&&W.want&&!mesh)dress.figure(true,true)}if(!mesh)return W.want&&hook.mode!=='chart'?2:0;const a=active()||W.k>0&&hook.mode!=='chart';let k=W.to;if(W.ms){k=Math.min(1,(performance.now()-W.t0)/W.ms);if(k>=1){W.ms=0;if(!W.to0)S.redraw()}else S.redraw();k=W.from+(W.to-W.from)*(k*k*(3-2*k))}W.k=k??0;const lens=W.lens&&hook.mode!=='chart',show=hook.mode!=='chart'&&(W.k>0||lens);
 mesh.visible=show;if(!show){near.visible=deep.visible=false;u.uLens.value.w=u.uSw.value.y=0;el&&(el.hidden=!lens);return 0}
 joints();dressFor();u.uSw.value.y=W.k;const q=box(),pr=R.getPixelRatio();u.uLens.value.w=0;if(el)el.hidden=!lens;if(lens){place();u.uLens.value.set(W.at[0]*pr,(q.h-W.at[1])*pr,W.r*pr,W.k>=.5?1:-1)}
 glowL.fit(near,deep);{const t=hook.mode==='treat';near.material[0].uniforms.uA.value=t?.30:.52;deep.material[0].uniforms.uA.value=t?.34:.16}if(W.k<1&&!lens)near.visible=deep.visible=near.visible&&W.k>0;
 return W.k>=1&&!lens?2:1};
/* muscles nobody sees are not worked out while a movement plays (the full page lists how long each one is, so there they are) */
const skip0=S.mus.skip;if(!PERSON)S.mus.skip=id=>{if(!HOST||!W.on||W.lens||W.ms||W.k<1||hook.mode!=='exercise')return skip0?.(id)??false;const p=S.byId.get(id);return!!p&&!hook.work.has(p.i)};
/* ---------- the lens ---------- */
let el=null,drag=null;
function lensEl(){if(el||PERSON)return;el=document.createElement('div');el.id='lens';el.hidden=true;el.setAttribute('aria-hidden','true');el.innerHTML='<i></i>';$('#stage').append(el);const cv=$('#gl'),hit=e=>{const r=cv.getBoundingClientRect();return[e.clientX-r.left,e.clientY-r.top]};
 cv.addEventListener('pointerdown',e=>{if(!W.lens||hook.mode==='chart'||drag)return;const p=hit(e);if(Math.hypot(p[0]-W.at[0],p[1]-W.at[1])>W.r+10)return;drag=[e.pointerId,p[0]-W.at[0],p[1]-W.at[1]];cv.setPointerCapture(e.pointerId);e.stopImmediatePropagation()},true);
 cv.addEventListener('pointermove',e=>{if(!W.lens||!drag||drag[0]!==e.pointerId)return;const p=hit(e);W.at=[p[0]-drag[1],p[1]-drag[2]];W.moved=true;e.stopImmediatePropagation();S.redraw()},true);
 for(const t of['pointerup','pointercancel'])cv.addEventListener(t,e=>{if(drag?.[0]!==e.pointerId)return;drag=null;e.stopImmediatePropagation()},true)}
function place(){const q=box();W.r=Math.max(44,Math.min(120,Math.min(q.w,q.h)*.19));if(!W.moved){/* starts over what is at work */const t=aim();W.at=t||[q.w/2,q.h/2]}W.at=[Math.max(W.r*.3,Math.min(q.w-W.r*.3,W.at[0])),Math.max(W.r*.3,Math.min(q.h-W.r*.3,W.at[1]))];el.style.cssText=`width:${W.r*2}px;height:${W.r*2}px;transform:translate(${(W.at[0]-W.r).toFixed(1)}px,${(W.at[1]-W.r).toFixed(1)}px)`}
const tv=new THREE.Vector3(),t0=new THREE.Vector3(),c0=new THREE.Vector3();
function aim(){const q=box();let n=0;c0.set(0,0,0);if(hook.mode==='treat'){const p=hook.spot?.();if(!p)return null;c0.copy(p);n=1}else {const l=[...hook.work].map(i=>S.parts[i]).filter(p=>p.k===0),r=l.filter(p=>p.side!==(hook.exSide==='L'?'R':'L'));for(const p of r.length?r:l)for(let j=0;j<9;j++){const v=Math.floor((j+.5)/9*p.vc);S.skinPoint(S.rig,S.skin,p.vo+v,S.vert(p,v,t0),tv);c0.add(tv);n++}}if(!n)return null;tv.copy(c0).multiplyScalar(1/n).project(S.cam);return[(tv.x+1)/2*q.w,(1-tv.y)/2*q.h]}
/* ---------- what the app and the full page can ask for ---------- */
/* asked by the buttons and the small pictures; any: also on the chart, which always shows the anatomy */
hook.person=any=>W.want&&(!!any||hook.mode!=='chart');
hook.figure=l=>{if(l==='person'){dress.figure(true);return true}if(W.want&&hook.mode!=='chart'){dress.figure(false);app.setLook(l);return true}};
const tell=()=>{app.ui();hook.pictures?.();const b=$('#lensB');if(b){b.setAttribute('aria-pressed',W.lens);b.classList.toggle('on',W.lens)}const f=$('#figB');if(f){f.classList.toggle('on',W.want);f.setAttribute('aria-pressed',W.want)}hook.dressed?.({person:W.want,lens:W.lens})};
export const dress={get person(){return W.want},get lens(){return W.lens},
 /* v: show the person; quick: without the sweep */
 async figure(v,quick){W.want=!!v;if(!mesh&&v&&hook.mode==='chart'){tell();return true}/* fetched with the first exercise or treatment */if(v||W.lens)try{await get()}catch(e){console.warn('dressed figure',e);W.want=W.on=false;tell();S.redraw();return false}if(W.want!==!!v)return false;W.from=W.k;W.to=v?1:0;W.on=W.want;W.ms=quick||calm||document.body.hasAttribute('data-lite')||hook.mode==='chart'?0:620;W.t0=performance.now();if(!W.ms)W.k=W.to;
  if(v&&app.look==='focus')app.setLook('atlas');hook.paint?.();S.stTex.needsUpdate=true;S.redraw();tell();return true},
 async look(v){W.lens=!!v;W.moved=false;if(v){lensEl();try{await get()}catch(e){W.lens=false;tell();return false}}if(el)el.hidden=!W.lens;hook.paint?.();S.stTex.needsUpdate=true;S.redraw();tell();return true},
 at(x,y){const q=box();W.at=[x*q.w,y*q.h];W.moved=true;S.redraw()},get state(){return{...W,ready:!!mesh}}};
W.to=0;window.dress=dress;{const b=$('#lensB'),f=$('#figB');if(b)b.onclick=()=>dress.look(!W.lens);if(f)f.onclick=()=>dress.figure(!W.want)}
