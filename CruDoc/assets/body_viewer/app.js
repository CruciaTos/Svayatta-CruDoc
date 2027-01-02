import * as THREE from 'three';
import {Rig,merge,lerp,skinPoint,REST} from './rig.js';
import {Muscles} from './muscle.js';
import {unpack,load} from './pack.js';
export const hook={mode:'chart',work:new Set(),tick:null,tap:null,paint:null,look:null,off:null};
/* the small card inside the app, where the app draws every control; without it this is the full page (studio.html) */
/* the page a patient opens: a clothed person instead of the muscles (person.js) */
export const PERSON=document.documentElement.hasAttribute('data-person');
export const HOST=document.documentElement.hasAttribute('data-host');
const $=s=>document.querySelector(s), $$=s=>[...document.querySelectorAll(s)], V=(...a)=>new THREE.Vector3(...a);
const calm=matchMedia('(prefers-reduced-motion:reduce)').matches;

/* ---------- body data: positions, normals + tendon, fibre direction + occlusion, triangles ---------- */
let got=0;async function bytes(url){
  const r=await fetch(url); if(!r.ok) throw Error(url+' '+r.status);
  const rd=r.body.getReader(), ch=[]; let n=0;
  for(;;){const{done,value}=await rd.read(); if(done)break; ch.push(value); n+=value.length; got+=value.length; $('#lp').textContent=(got/1e6).toFixed(1)+' of '+(meta.bytes/1e6).toFixed(0)+' MB'; $('#load s').style.width=Math.min(100,got/meta.bytes*100)+'%';}
  const o=new Uint8Array(n); let k=0; for(const c of ch){o.set(c,k);k+=c.length} return unpack(o.buffer);
}
const meta=await (await fetch('body.json')).json();
const [buf,skb,rj,mj]=await Promise.all([bytes('body.bin'),bytes('skin.bin'),fetch('rig.json').then(r=>r.json()),fetch('muscles.json').then(r=>r.json())]), skin=new Uint8Array(skb), rig=new Rig(rj), nv=meta.nv, ni=meta.ni;
const pos=new Uint16Array(buf,0,nv*4), nor=new Int8Array(buf,nv*8,nv*4), fib=new Int8Array(buf,nv*12,nv*4), tri=new Uint16Array(buf,nv*16,ni);
const parts=meta.parts, byId=new Map(parts.map((p,i)=>[p.id,(p.i=i,p)])), lo=V(...meta.lo), sc=meta.sc;
const vert=(p,k,o)=>{const j=(p.vo+k)*4;return o.set(pos[j]/65535*sc+lo.x,pos[j+1]/65535*sc+lo.y,pos[j+2]/65535*sc+lo.z)};

/* ---------- anatomy groups ---------- */
const G=[['Rotator cuff',/supraspinatus|infraspinatus|teres_minor|subscapularis/],['Hamstrings',/biceps_femoris|semitendinosus|semimembranosus/],['Quadriceps',/rectus_femoris|vastus/],['Calf',/gastrocnemius|soleus|plantaris_muscle|calcaneal_tendon/],['Deltoid',/deltoid/],['Trapezius',/trapezius/],['Gluteals',/m_gluteus|tensor_fasciae|iliotibial/],['Adductors',/m_adductor_(l|b|m)|gracilis|pectineus/],['Hip flexors',/iliacus|psoas|sartorius/],['Deep hip rotators',/piriformis|gemellus|obturator|quadratus_femoris/],['Erector spinae',/iliocostalis|longissimus|spinalis_(thor|coll|cap)/],['Deep back',/multifidus|rotatores|semispinalis|interspinales|quadratus_lumb|thoracolumbar/],['Abdominals',/abdominal_obl|abdominis|pyramidalis/],['Pectorals',/pectoralis|subclavius/],['Biceps and brachialis',/biceps_brachii|brachialis|coracobrach/],['Triceps',/triceps_brachii|anconeus/],['Latissimus and teres major',/latissimus|teres_major/],['Scapular stabilisers',/rhomboid|levator_scap|serratus/],['Forearm extensors',/m_.*(extensor_(carpi|digitorum_[lr]|digiti|indicis|pollicis)|brachioradialis|supinator|abductor_pollicis_longus)/],['Forearm flexors',/m_.*(flexor_(carpi|digitorum_(sup|prof)|pollicis_l)|pronator|palmaris)/],['Shin and foot lifters',/tibialis_ant|extensor_(digitorum_longus|hallucis_l)|fibularis_tert/],['Fibularis',/fibularis/],['Neck flexors',/sternocleido|scalenus|longus_c|hyoid/],['Neck extensors',/splenius|capitis/],
['Lateral ankle ligaments',/l_.*(talofibular|calcaneofibular|tibiofibular)/],['Knee ligaments and menisci',/l_.*(cruciate|menisc|collateral_ligament_[lr]|tibial_collateral|popliteal|ligament_of_knee)/],['Shoulder ligaments',/l_.*(glenoh|coraco|acromio|conoid|trapezoid_lig|humeral_lig|glenoid)/],['Hip ligaments',/l_.*(femor|acetab)/],['Cervical spine',/vertebra_c|atlas|axis_c2|disc_c/],['Thoracic spine',/vertebra_t|disc_t/],['Lumbar spine',/vertebra_l|disc_l/],['Rib cage',/rib|sternum|costal|xiphoid/],['Pelvis',/hip_bone|sacrum|coccyx|sacro|pubic/],['Shoulder girdle',/clavicle|scapula/],['Foot',/_of_foot|metatars|calcane|talus|navicul|cuneiform|cuboid|plantar|tars|hallucis|digitorum_brevis/],['Hand and wrist',/_of_hand|metacarp|carp|scaph|lunate|triquet|pisi|capitate|hamate|trapezi|trapezoid|pollicis|palmar/],['Leg',/femur|tibia|fibula|patella/],['Arm',/humerus|radius|ulna/],['Skull',/bone|mandible|maxilla|tooth|canine|premolar|incisor/]];
const group=p=>p.g??=(G.find(g=>g[1].test(p.id))||[p.region||'Other'])[0];
const sideOf=p=>p.side==='R'?'Right ':p.side==='L'?'Left ':'';
{const T={m_ascending_part_of_trapezius_muscle:'Upper trapezius',m_descending_part_of_trapezius_muscle:'Lower trapezius',m_transverse_part_of_trapezius_muscle:'Middle trapezius'};for(const p of parts){const n=T[p.id.replace(/_[lr]$/,'')];if(n)p.name=n}}
const nice=p=>{let n=p.name.replace(/ muscles?( of (hand|foot))?$/i,'').replace(/^Vertebra (\w)(\d+)/i,(m,a,b)=>a.toUpperCase()+b+' vertebra').replace(/^Intervertebral disc (\w\d+)[ -]+(\w\d+)/i,(m,a,b)=>a.toUpperCase()+'–'+b.toUpperCase()+' disc'); return n[0].toUpperCase()+n.slice(1)};
const SURF=/trapezius|deltoid|pectoralis_major|latissimus|external_abdominal|gluteus_maximus|gastrocnemius|biceps_brachii|rectus_femoris|vastus_(lat|med)|sartorius|iliotibial|tensor_fasc|sternocleido|brachioradialis|triceps_brachii_|biceps_femoris|semitendinosus|gracilis|posterior_layer|extensor_carpi_radialis_longus|extensor_digitorum_[lr]|flexor_carpi|palmaris|plantar_apon|palmar_apon|calcaneal_tendon|tibialis_anterior|fibularis_longus|superficial_part_of_mass|epicranial|frontalis|occipitalis|orbicularis|zygomat|risorius|nasalis|procerus|depressor|levator_(lab|ang)|sternohyoid|omohyoid|rectus_abdominis/;
const lbsSet=new Set(rj.lbs);parts.forEach(p=>{p.lbs=lbsSet.has(p.id);p.k={muscle:0,bone:1,lig:2}[p.kind]; if(p.k===1&&/disc|cartilage|symphysis/.test(p.id))p.k=3; if(p.k===1&&/ligament|flava/.test(p.id))p.k=2; p.ab=/abdominal_obl|transversus_abd/.test(p.id); p.surf=p.k===0&&SURF.test(p.id);});

/* ---------- geometry: one buffer, one draw call ---------- */
const R=new THREE.WebGLRenderer({canvas:$('#gl'),antialias:true,powerPreference:'high-performance'});
const DPR=Math.min(devicePixelRatio||1,innerWidth<820?1.6:2); R.setPixelRatio(DPR); R.autoClear=false; R.outputColorSpace=THREE.LinearSRGBColorSpace;
const scene=new THREE.Scene(), ghosts=new THREE.Scene(), extra=new THREE.Scene(), cam=new THREE.PerspectiveCamera(21,1,.1,20);
const T3=THREE,attr={aPos:new THREE.BufferAttribute(pos,4,true),aNor:new THREE.BufferAttribute(nor,4,true),aFib:new THREE.BufferAttribute(fib,4,true)};
const s16=new Uint16Array(nv*4),s8=new Uint8Array(nv*4);for(let i=0;i<nv;i++)for(let j=0;j<4;j++){s16[i*4+j]=skin[i*12+j*2]|skin[i*12+j*2+1]<<8;s8[i*4+j]=skin[i*12+8+j]}attr.aBi=new THREE.BufferAttribute(s16,4,false);attr.aBw=new THREE.BufferAttribute(s8,4,true);
rig.solve(merge({sh:REST.sh}));const restPt=v=>{const j=v*4;return V(pos[j]/65535*sc+lo.x,pos[j+1]/65535*sc+lo.y,pos[j+2]/65535*sc+lo.z)};for(const b of rig.b){b.q.set(0,0,0,1);b.t.set(0,0,0)}for(let i=0;i<rig.n;i++){rig.data.fill(0,i*4,i*4+3);rig.data[i*4+3]=1;rig.data.fill(0,(rig.n+i)*4,(rig.n+i)*4+4)}
const tq=()=>V(),mus=new Muscles(rig,mj,v=>skinPoint(rig,skin,v,restPt(v),V()));rig.mus=mus;
/* on the patient's figure the deep muscles lie out of sight under the closed surface: they are not drawn, nor moved while a movement plays (measuring and framing still move them all), unless they are the muscle at work or a nerve that rides on them is shown */
const UNDER=/pterygoid|longus_c|rectus_\w+_capitis|obliquus_\w+_capitis|scalenus_post|iliocostalis_(thor|colli)|longissimus_c|spinalis_(colli|thor)|splenius_colli|multifidus|rotatores|interspinales|intertransversarii|levatores|rhomboid|serratus_posterior|subclavius|transversus_thoracis|quadratus_lumborum|psoas_major|piriformis|gemellus/;
const idle=p=>UNDER.test(p.id)&&!hook.work.has(p.i);
if(PERSON){const at=new Map(parts.map(p=>[p.id,p]));mus.skip=id=>{const p=at.get(id);return!hook.nerveOn&&!!p&&idle(p)}}
{rig.scapPts={};const ch=mus.sh[0];for(const s of 'RL'){const p=byId.get('b_scapula_'+s.toLowerCase()),v=[];for(let i=0;i<p.vc;i++)v.push(vert(p,i,V()));const ys=v.map(a=>a.y),y0=Math.min(...ys),y1=Math.max(...ys);const at=(a,b)=>v.filter(z=>z.y>y0+(y1-y0)*a&&z.y<y0+(y1-y0)*b).sort((m,n)=>Math.abs(m.x)-Math.abs(n.x))[0].clone();rig.scapPts[s]=[at(0,.06),at(.28,.34),at(.55,.62),at(.78,.86)].map(p=>({p,d:mus.depth(ch,p.x,Math.min(ch.prof[13][0],p.y),p.z,null)}))}}
const musTex=new THREE.DataTexture(mus.data,mus.W,mus.H,THREE.RGBAFormat,THREE.FloatType);musTex.needsUpdate=true;
const rigTex=new THREE.DataTexture(rig.data,rig.n,2,THREE.RGBAFormat,THREE.FloatType);
const pid=new Uint16Array(nv); parts.forEach(p=>pid.fill(p.i,p.vo,p.vo+p.vc)); attr.aPart=new THREE.BufferAttribute(pid,1);
function geom(list){let n=0;list.forEach(p=>n+=p.ic);const ix=new Uint32Array(n);let k=0;for(const p of list)for(let j=0;j<p.ic;j++)ix[k++]=tri[p.io+j]+p.vo;const g=new THREE.BufferGeometry();for(const a in attr)g.setAttribute(a,attr[a]);g.setIndex(new THREE.BufferAttribute(ix,1));g.boundingSphere=new THREE.Sphere(V(0,.85,0),2);return g}
const muscles=parts.filter(p=>p.k===0), ST=new Uint8Array(1024*4*2), stTex=new THREE.DataTexture(ST,1024,2,THREE.RGBAIntegerFormat,THREE.UnsignedByteType); stTex.internalFormat='RGBA8UI';
const N=64, nd=new Uint8Array(N**3); {let s=7;for(let i=0;i<nd.length;i++){s=(s*1103515245+12345)&0x7fffffff;nd[i]=s>>16&255}}
const noise=new THREE.Data3DTexture(nd,N,N,N);noise.format=THREE.RedFormat;noise.wrapS=noise.wrapT=noise.wrapR=THREE.RepeatWrapping;noise.magFilter=THREE.LinearFilter;noise.minFilter=THREE.LinearMipmapLinearFilter;noise.generateMipmaps=true;noise.needsUpdate=true;
const U={uRig:{value:rigTex},uMus:{value:musTex},uPosed:{value:0},uSt:{value:stTex},uN:{value:noise},uLo:{value:lo},uSc:{value:sc},uSpot:{value:Array.from({length:8},()=>new THREE.Vector4(0,0,0,0))},uSpotI:{value:Array.from({length:8},()=>new THREE.Vector4(-9,0,0,0))},uTime:{value:0},uFocus:{value:0},uDim:{value:0},uBones:{value:0},uDeep:{value:.3},uFast:{value:0},uLens:{value:new THREE.Vector4(0,0,0,0)},uSw:{value:new THREE.Vector2(0,0)}};
/* where the muscles give way to the dressed person (dress.js) and back: a round window, or a line that runs down the body. Each pixel belongs to one of the two, so neither shows through the other */
export const cutaway=(w,no)=>`if(uLens.w!=0.){if(${no}((length(gl_FragCoord.xy-uLens.xy)-uLens.z)*uLens.w<0.))discard;}else if(uSw.y>0.&&uSw.y<1.){float h=${w}.y+(texture(uN,${w}*2.2).r-.5)*.05-mix(-.08,1.86,1.-uSw.y);if(${no}(h<0.))discard;sw=1.-smoothstep(0.,.05,abs(h));}`;
/* tissue that gives, shakes, lifts and twitches under a treatment; used by muscle, skin, nerve, pads and hands alike so nothing cuts into anything else */
export const TU={uTc:{value:new THREE.Vector4(0,0,0,0)},uTd:{value:new THREE.Vector4(0,0,1,.05)},uTa:{value:new THREE.Vector4()},uTb:{value:new THREE.Vector4()},uTt:{value:new THREE.Vector4()},uTi:{value:-1},uTf:{value:new THREE.Vector4()}};
export const TIS=`uniform vec4 uTc,uTd,uTa,uTb,uTt;
vec3 tis(vec3 P){if(uTc.w<=0.)return P;vec3 e=P-uTc.xyz,d=uTd.xyz;float z=dot(e,d);float r=length(e-z*d)/(uTc.w*(1.+max(-z,0.)/.022));if(r>4.||z>uTd.w)return P;float g=exp(-r*r),dp=1.-smoothstep(-.002,uTd.w,z);dp*=dp;
P+=d*dp*(uTa.x*(g-.22*r*r*exp(-r*r*.8))-uTa.y*g+uTa.z*g*sin(z*330.-uTb.x*36.)+uTa.w*exp(-pow((r-fract(uTb.x*1.5)*3.2)*2.2,2.))*(1.-fract(uTb.x*1.5)));P+=uTt.xyz*uTt.w*g*dp;return P;}`;
Object.assign(U,TU);
const VS=`precision highp int;in vec4 aPos,aNor,aFib;in float aPart;in vec4 aBi,aBw;uniform highp usampler2D uSt;uniform highp sampler2D uRig,uMus;uniform int uPosed;uniform vec3 uLo;uniform float uSc;uniform int uPass;uniform float uPull;
out vec3 vW,vV,vN,vF;out vec4 vQ;out float vT,vAO,vAO2;flat out uvec4 vS;uniform float uTi;${TIS}
vec3 qr(vec4 q,vec3 v){return v+2.*cross(q.xyz,cross(q.xyz,v)+q.w*v);}flat out float vP;
void main(){int i=int(aPart+.5);vS=texelFetch(uSt,ivec2(i&1023,i>>10),0);if(int(vS.r)!=uPass){gl_Position=vec4(2.,2.,2.,0.);return;}vP=float(i);vW=aPos.xyz*uSc+uLo;vec3 P=vW,nn=aNor.xyz;float ef=vS.b<128u?float(vS.b)/127.:0.;if(uPosed>0){if(ef>0.)P+=nn*ef*.0035*(1.-max(aNor.w,0.));vec4 a=vec4(0.);if(aBi.x>255.5){vec3 S=vec3(0.),NN=vec3(0.);vec4 r0;for(int j=0;j<4;j++){float w=aBw[j];if(w<=0.)continue;int k=int(aBi[j]+.5)-256;ivec2 c=ivec2(k&2047,(k>>11)*4);vec4 A=texelFetch(uMus,c,0),B=texelFetch(uMus,c+ivec2(0,1),0),D=texelFetch(uMus,c+ivec2(0,2),0),q=texelFetch(uMus,c+ivec2(0,3),0);if(j==0)r0=q;S+=w*vec3(dot(A.xyz,P)+A.w,dot(B.xyz,P)+B.w,dot(D.xyz,P)+D.w);a+=q*(dot(q,r0)<0.?-w:w);}a=normalize(a);P=S;}else{vec4 b=vec4(0.),r0=texelFetch(uRig,ivec2(int(aBi.x+.5),0),0);for(int j=0;j<4;j++){float w=aBw[j];if(w<=0.)continue;int k=int(aBi[j]+.5);vec4 q=texelFetch(uRig,ivec2(k,0),0),e=texelFetch(uRig,ivec2(k,1),0);if(dot(q,r0)<0.)w=-w;a+=q*w;b+=e*w;}float l=1./length(a);a*=l;b*=l;P=qr(a,P)+2.*(a.w*b.xyz-b.w*a.xyz+cross(a.xyz,b.xyz));}nn=qr(a,nn);vQ=a;}else vQ=vec4(0.,0.,0.,1.);vN=normalMatrix*nn;vF=aFib.xyz;vT=max(aNor.w,0.);vAO=aFib.w;vAO2=aPos.w;
if(uTc.w>0.&&(vS.a&15u)!=1u){if(abs(vP-uTi)<.5&&uTb.y>0.){vec3 e=P-uTc.xyz;float z=dot(e,uTd.xyz),l=dot(e,uTt.xyz);float c=length(e-z*uTd.xyz-l*uTt.xyz);P+=nn*uTb.y*exp(-c*c/.00022)*exp(-l*l/.0035)*(.45+.55*cos(l*170.-uTb.x*46.));}P=tis(P);}
vec4 mv=modelViewMatrix*vec4(P,1.);vV=mv.xyz;gl_Position=projectionMatrix*mv;float pl=uPull+((vS.a&128u)>0u?.016:(vS.a&64u)>0u?.008:0.);if(uPosed>0&&pl>0.){vec4 q=projectionMatrix*vec4(mv.xy,mv.z+pl,1.);gl_Position.z=q.z/q.w*gl_Position.w;}}`;
const TONE=`vec3 tone(vec3 c){c*=.92;c=(c*(2.51*c+.03))/(c*(2.43*c+.59)+.14);return pow(clamp(c,0.,1.),vec3(1./2.2));}`;
/* what the patient's figure leaves out */
const BARE=`if(vW.y>1.490-.5*vW.z&&abs(vW.x)<.2){/* on the head: its outer muscles only, lips and lids stay free */if((vS.a&32u)==0u||vW.z>.05&&min(length(vec2(vW.x/.0265,(vW.y-1.5315)/.0120)),length((vec2(abs(vW.x),vW.y)-vec2(.0309,1.5915))/vec2(.0170,.0105)))<1.)discard;}if((k!=0&&vW.y>1.47-.24*vW.z)||((vS.a&32u)==0u&&vW.z<.02&&abs(vW.x)<.12&&vW.y>1.440-.5*vW.z)||(abs(vW.x)>.2&&vW.y<.858)||vW.y<.070)discard;`;
const FS=`precision highp float;precision highp int;precision highp sampler3D;uniform sampler3D uN;uniform vec4 uSpot[8],uSpotI[8];uniform float uTime,uFocus,uDim,uBones,uDeep,uFast;uniform vec4 uLens;uniform vec2 uSw;
in vec3 vW,vV,vN,vF;in vec4 vQ;in float vT,vAO,vAO2;flat in uvec4 vS;flat in float vP;out vec4 o;${TONE}
vec3 qr(vec4 q,vec3 v){return v+2.*cross(q.xyz,cross(q.xyz,v)+q.w*v);}
float lic(vec3 p,vec3 d,float f,float st){float s=0.;for(int k=-3;k<=3;k++)s+=texture(uN,(p+d*float(k)*st)*f).r;return clamp((s/7.-.5)*2.4+.5,0.,1.);}
vec3 L(float a,float b,float c){return pow(vec3(a,b,c)/255.,vec3(2.2));}
void main(){float sw=0.;${PERSON?'':cutaway('vW','!')}vec3 n=normalize(vN);if(!gl_FrontFacing)n=-n;vec3 v=normalize(-vV),d=normalize(vF+1e-5);int k=int(vS.a)&15;
#ifdef CUT
if(k==4){if(vT>.72)discard;k=0;}
#endif
float h=fract(sin(vP*12.9898)*43758.5453);
 float fw=length(fwidth(vW)),near=1.-smoothstep(.0006,.0026,fw);float ao=k==0?mix(vAO,vAO2,uDeep):mix(vAO,vAO2,max(.75,max(uBones,uFocus)));
 vec3 c;float bump=0.,gloss,aniso=0.,gb=0.;vec3 wn=normalize(cross(dFdx(vW),dFdy(vW))),bw=normalize(cross(wn,d)+1e-6);vec4 Qn=normalize(vQ);
 if(k==0){float co=lic(vW,d,5.2,.009),fi=lic(vW+.3,d,19.,.0021);float t=smoothstep(.28,.72,vT+(co-.5)*.55+(fi-.5)*.2);
  vec3 red=mix(L(92.,30.,27.),L(170.,82.,68.),clamp(co*.62+fi*.38*mix(.6,1.,near)+(h-.5)*.18,0.,1.));red=mix(red,red*vec3(1.05,.86,.8),h);
  vec3 ten=mix(L(196.,178.,150.),L(243.,232.,212.),clamp(co*.5+fi*.5,0.,1.));c=mix(red,ten,t);float ec=.0009,ef=.0003;if(uFast>.5){vec3 ex=dFdx(vW),ey=dFdy(vW);float a=dot(ex,bw),b=dot(ey,bw),q=max(a*a+b*b,1e-10);gb=clamp((dFdx(co)*a+dFdy(co)*b)/q*.0011+(dFdx(fi)*a+dFdy(fi)*b)/q*.00026*near,-1.6,1.6);}else{gb=(lic(vW+bw*ec,d,5.2,.009)-co)*.0011/ec;if(near>.01)gb+=(lic(vW+.3+bw*ef,d,19.,.0021)-fi)*.00026/ef*near;}gb*=mix(1.,.5,t);gloss=mix(.5,.42,t);aniso=mix(.55,.9,t);
 }else if(k==1){float m=texture(uN,vW*3.).r*.6+texture(uN,vW*9.).r*.4,g=texture(uN,vW*24.).r;c=mix(L(203.,184.,150.),L(240.,230.,208.),m*.75+.2);c*=mix(1.,.93+.1*g,near);bump=(g*.00016+m*.0003);gloss=.42;}
 else if(k==2){float fi=lic(vW,d,16.,.0014);c=mix(L(206.,196.,176.),L(246.,241.,228.),fi);bump=fi*.0004;gloss=.36;aniso=.6;}
 else{c=L(170.,196.,204.);gloss=.3;}
#ifdef STATUE
 ${BARE}
 {float g=k==0?mix(mix(.115,.20,clamp(dot(c,vec3(2.6)),0.,1.)),.50,smoothstep(.28,.72,vT)):.50;c=vec3(g)*vec3(.94,1.,1.05);aniso*=.12;gloss=.78;}
#endif
 vec3 px=dFdx(vV),py=dFdy(vV);vec3 r1=cross(py,n),r2=cross(n,px);float det=dot(px,r1);vec3 g=sign(det)*(dFdx(bump)*r1+dFdy(bump)*r2);n=normalize(abs(det)*n-g*(1.-smoothstep(.0012,.004,fw)*.6));
 n=normalize(n-normalize((viewMatrix*vec4(qr(Qn,bw),0.)).xyz)*gb*.75);float grey=dot(c,vec3(.35,.5,.15));bool on=vS.g>0u;if(!on)c=mix(c,mix(vec3(grey),c,.5)*.93+.02,uDim);
 vec3 occ=mix(k==0?vec3(.16,.045,.035):vec3(.2,.13,.09),vec3(1.),pow(vec3(clamp(ao*1.12,0.,1.)),vec3(1.25,1.45,1.5)));
 
#ifdef STATUE
 occ=mix(vec3(.13),vec3(1.),pow(clamp(ao*1.12,0.,1.),1.35));
#endif
 vec3 K=normalize(vec3(-.55,.72,.62)),Fl=normalize(vec3(.8,.05,.55)),Rm=normalize(vec3(.75,.45,-.75)),R2=normalize(vec3(-.9,.2,-.55));
 vec3 wrap=k==0?vec3(.42,.2,.17):vec3(.34,.29,.24);float kd=dot(n,K);vec3 dk=clamp((kd+wrap)/(1.+wrap),0.,1.);dk*=dk;
 vec3 sky=mix(vec3(.50,.42,.36),vec3(1.0,.98,.96),n.y*.5+.5);sky=mix(sky,mix(vec3(.12,.2,.24),vec3(.62,.78,.84),n.y*.5+.5),uFocus);
 vec3 li=dk*vec3(2.05,1.96,1.84)+max(dot(n,Fl),0.)*vec3(.34,.36,.42)+sky*.62;vec3 col=c*li*occ;
 vec3 H=normalize(K+v),H2=normalize(Rm+v);float a=gloss*gloss,nh=max(dot(n,H),0.),D=a*a/pow(nh*nh*(a*a-1.)+1.,2.)*.08;vec3 T=normalize((viewMatrix*vec4(qr(Qn,d),0.)).xyz);float th=dot(T,H),ks=pow(sqrt(max(1.-th*th,0.)),34.)*max(kd,0.);
 float fr=pow(1.-max(dot(n,v),0.),4.);col+=(D*(1.-aniso*.5)*max(kd,0.)+ks*aniso*.13)*occ.g*1.25;col+=(max(dot(n,Rm),0.)*.5+max(dot(n,R2),0.)*.3)*(fr*2.2+.06)*mix(vec3(1.,.93,.86),vec3(.55,.9,1.),uFocus)*occ.g;
 if(k==0&&vS.b>0u){bool sx=vS.b>=128u;float e=sx?float(vS.b-128u)/127.:float(vS.b)/127.;float lu=dot(col,vec3(.4,.4,.2));vec3 h=sx?vec3(.03,.42,.62):vec3(1.,.27,.015);
#ifdef STATUE
 lu*=.62;h=sx?vec3(.05,.42,.72):vec3(1.,.15,.02);e=pow(e,.7);
#endif
 col=mix(col,h*(lu*2.6+.10),e*.8);}if(k==2&&vS.g==3u)col=mix(col,L(232.,70.,18.)*dot(li*occ,vec3(.33)),.8);if(vS.g==2u){col=mix(col,col*vec3(.45,1.0,1.02)+vec3(0.,.10,.11),.62);}else if(vS.g==3u)col=col*1.1+vec3(.09,.045,.02);else if(vS.g==4u)col=mix(col*1.15,L(255.,150.,60.)*clamp(dot(li*occ,vec3(.33)),.2,1.6),.5);
 for(int i=0;i<8;i++){vec4 s=uSpot[i],q=uSpotI[i];if(s.w<=0.)continue;if(q.x>=0.&&abs(q.x-vP)>.5)continue;vec3 e=vW-s.xyz;float al=dot(e,d);if(k==0)e-=d*al*.45;float r=length(e)/s.w;float w=smoothstep(1.,.0,r);if(w<=0.)continue;
  float lum=clamp(dot(li*occ,vec3(.33)),.35,1.5);vec3 A=q.y<.5?L(226.,52.,14.):q.y<1.5?L(238.,140.,20.):L(8.,140.,150.),B=q.y<.5?L(255.,196.,60.):q.y<1.5?L(255.,232.,130.):L(150.,244.,236.);
  float rg=1.-smoothstep(.0,.06,abs(fract(r*3.-uTime*.35)-.5)-.40);float tex=clamp(dot(c,vec3(.4,.4,.2))/(k==0?.13:.62),.55,1.35);vec3 hot=mix(A,B,smoothstep(.55,1.05,w)*.8)*(.42+.62*lum)*mix(1.,tex,.75);col=mix(col,hot,smoothstep(0.,.55,w)*q.z*(k==0||q.x>=0.?.96:k==2?.85:.88));}
 col=mix(col,vec3(.25,.95,.95),sw*.7);o=vec4(tone(col),1.);}`;
const mk=(pass,fs,x={})=>new THREE.RawShaderMaterial({glslVersion:THREE.GLSL3,uniforms:{...U,uPass:{value:pass},uPull:{value:0},...(x.uniforms||{})},vertexShader:'uniform mat4 modelViewMatrix,projectionMatrix,viewMatrix;uniform mat3 normalMatrix;'.replace(/^/,'precision highp float;precision highp usampler2D;')+VS,fragmentShader:fs.replace('precision highp float;','precision highp float;precision highp usampler2D;uniform mat4 viewMatrix;'),...x.opt});
/* Draw lists. Only the parts that show are sent, outer muscles first so they hide what is behind them; 'far' is the simpler body for small or moving pictures. */
const inOrder=[...parts].sort((a,b)=>(a.ab-b.ab)||((b.surf|0)-(a.surf|0))||((a.k?0:1)-(b.k?0:1)));let far=false;
/* parts worth sending, by number (cull below) */const keep=new Uint8Array(parts.length).fill(1);
class List{constructor(pass,set,on){this.on=on||(p=>ST[p.i*4]===pass);this.pass=pass;this.set=set;this.g=[0,1].map(l=>{const g=new THREE.BufferGeometry();for(const a in attr)g.setAttribute(a,attr[a]);let n=0;for(const p of set)n+=l?p.jc:p.ic;g.setIndex(new THREE.BufferAttribute(new Uint32Array(n),1));g.boundingSphere=new THREE.Sphere(V(0,.85,0),2);g.sig='';return g})}
 fit(...ms){const see=p=>keep[p.i]&&this.on(p);const l=far?1:0,g=this.g[l];let sig='';for(const p of this.set)sig+=see(p)?1:0;if(sig!==g.sig){g.sig=sig;const ix=g.index.array;let k=0,cut=0,open=true;for(const p of this.set){if(p.ab&&open){cut=k;open=false}if(!see(p))continue;const o=l?p.jo:p.io,n=l?p.jc:p.ic,v=p.vo;for(let j=0;j<n;j++)ix[k++]=tri[o+j]+v}if(open)cut=k;g.count=k;g.index.clearUpdateRanges();if(k)g.index.addUpdateRange(0,k);g.index.needsUpdate=true;g.clearGroups();g.addGroup(0,cut,0);g.addGroup(cut,k-cut,1)}for(const m of ms){m.geometry=g;m.visible=g.count>0}}}
const HEADM=/^m_.*(frontalis|nasalis|orbital_part|orbicularis_oris|zygomaticus|depressor_(ang|lab)|procerus|risorius|levator_(lab|ang)|occipitalis|temporalis|corrugator|mentalis|bucinator|part_of_masseter|sternocleido|ascending_part_of_trap|splenius_capitis)/;
const L1=new List(1,inOrder),L2=new List(2,muscles.slice().sort((a,b)=>a.ab-b.ab));
const FB=PERSON?FS.replace('precision highp float;','#define STATUE\nprecision highp float;'):FS,seen={opt:{depthWrite:false}},mS=mk(1,FB,seen),mC=mk(1,FB.replace('precision highp float;','#define CUT\nprecision highp float;'),seen);const solid=new THREE.Mesh(L1.g[0],[mS,mC]);solid.frustumCulled=false;scene.add(solid);
/* The same body once more, before it, without colour: it only settles which surface is in front, so what lies behind is never coloured. It must leave out exactly what FS leaves out. */
const ZS=`precision highp float;precision highp int;precision highp sampler3D;uniform sampler3D uN;uniform vec4 uLens;uniform vec2 uSw;in vec3 vW;in float vT;flat in uvec4 vS;out vec4 o;void main(){float sw=0.;${PERSON?'':cutaway('vW','!')}int k=int(vS.a)&15;
#ifdef CUT
if(k==4){if(vT>.72)discard;k=0;}
#endif
${PERSON?BARE:''}
o=vec4(1.);}`,hid={opt:{colorWrite:false}},front=new THREE.Mesh(L1.g[0],[mk(1,ZS,hid),mk(1,ZS.replace('precision highp float;','#define CUT\nprecision highp float;'),hid)]);front.frustumCulled=false;front.renderOrder=-1;scene.add(front);
/* what works inside the patient's hand or foot shines softly through the skin */
const inHF=p=>Math.abs(p.c[0])+p.s[0]/2>.2&&p.c[1]-p.s[1]/2<.88||p.c[1]-p.s[1]/2<.09;
const L3=PERSON&&new List(1,muscles.filter(inHF).sort((a,b)=>a.ab-b.ab),p=>ST[p.i*4]===1&&(ST[p.i*4+2]&127)>0),thru=[];
/* seen from the front, nothing shines through the face: x = height of the jaw at rest, y = how much the face looks at the viewer */
const uJaw={value:new THREE.Vector2(0,0)},faceV=V(),faceD=V();{const m=PERSON&&byId.get('b_mandible');uJaw.value.x=m?m.c[1]-m.s[1]/2+.012:9}
/* and so does a working muscle that lies under others anywhere else in the body, or on the side turned away */
const L4=PERSON&&new List(1,muscles.slice().sort((a,b)=>a.ab-b.ab),p=>ST[p.i*4]===1&&(ST[p.i*4+2]&127)>0),deep=[];
if(PERSON){const XF=`precision highp float;in vec3 vV,vN,vW,vF;in float vT,vAO,vAO2;flat in uvec4 vS;flat in float vP;out vec4 o;void main(){if(!((abs(vW.x)>.2&&vW.y<.88)||vW.y<.09))discard;vec3 n=normalize(vN);if(!gl_FrontFacing)n=-n;bool sx=vS.b>=128u;float e=sx?float(vS.b-128u)/127.:float(vS.b)/127.;float d=clamp((dot(n,normalize(vec3(-.55,.72,.62)))+.5)/1.5,0.,1.);vec3 h=sx?vec3(.22,.60,.86):vec3(1.,.42,.16);o=vec4(h*(.45+.65*d),mix(.25,.88,pow(e,.6))*.8*(1.-.7*vT)*(vW.y<.1?1.-smoothstep(.078,.09,vW.y):1.-smoothstep(.866,.88,vW.y)));}`;
 for(const opt of[{colorWrite:false},{transparent:true,depthWrite:false}]){const m=mk(1,XF,{opt});m.uniforms.uPull.value=.014;const x=new THREE.Mesh(L3.g[0],[m,m]);x.frustumCulled=false;x.renderOrder=2+thru.length;thru.push(x);scene.add(x)}thru[0].material[0].transparent=true
 const DF=XF.replace('if(!((abs(vW.x)>.2&&vW.y<.88)||vW.y<.09))discard;','if((abs(vW.x)>.2&&vW.y<.88)||vW.y<.09)discard;').replace(/mix\(\.25,\.88,pow\(e,\.6\)\)[^;]*;/,'mix(.12,.62,pow(e,.6))*(1.-.7*vT)*(1.-uJaw.y*smoothstep(uJaw.x-.012,uJaw.x+.012,vW.y)));').replace('precision highp float;','precision highp float;uniform vec2 uJaw;');
 for(const opt of[{colorWrite:false,transparent:true},{transparent:true,depthWrite:false}]){const m=mk(1,DF,{opt,uniforms:{uJaw}});m.uniforms.uPull.value=.3;const x=new THREE.Mesh(L4.g[0],[m,m]);x.frustumCulled=false;x.renderOrder=4+deep.length;deep.push(x);scene.add(x)}}
const GF=`precision highp float;precision highp sampler3D;uniform sampler3D uN;uniform vec4 uLens;uniform vec2 uSw;uniform vec3 uE;uniform float uA;in vec3 vV,vN,vW,vF;in float vT,vAO,vAO2;flat in uvec4 vS;flat in float vP;out vec4 o;void main(){float sw=0.;${PERSON?'':cutaway('vW','!')}float f=1.-abs(dot(normalize(vN),normalize(-vV)));float e=pow(f,2.1);float l=.5+.5*normalize(vN).y;o=vec4(uE*(.75+.35*l),(.05+e*.78+(1.-vAO)*.10)*uA);}`;
const gU={uE:{value:new THREE.Color()},uA:{value:1}};
const two=m=>[m,m],pre=new THREE.Mesh(L2.g[0],two(mk(2,GF,{uniforms:gU,opt:{colorWrite:false}}))), gm=new THREE.Mesh(L2.g[0],two(mk(2,GF,{uniforms:gU,opt:{transparent:true,depthWrite:false,depthFunc:THREE.LessEqualDepth}})));
pre.frustumCulled=gm.frustumCulled=false;gm.renderOrder=1;ghosts.add(pre,gm);

/* ---------- ground ---------- */
const bgMat=new THREE.RawShaderMaterial({glslVersion:THREE.GLSL3,depthTest:false,depthWrite:false,uniforms:{a:{value:new THREE.Color()},b:{value:new THREE.Color()},asp:{value:1},cx:{value:.5},bx:{value:new THREE.Vector2(1,1)}},vertexShader:'precision highp float;in vec3 position;out vec2 u;void main(){u=position.xy*.5+.5;gl_Position=vec4(position.xy,1.,1.);}',fragmentShader:'precision highp float;uniform vec3 a,b;uniform float asp,cx;uniform vec2 bx;in vec2 u;out vec4 o;void main(){float r=length((vec2(u.x,1.-(1.-u.y)*bx.y)*vec2(bx.x,1.)-vec2(cx,.6))*vec2(asp*.8,1.));float n=fract(sin(dot(gl_FragCoord.xy,vec2(12.9,78.2)))*43758.5)/255.;o=vec4(mix(a,b,smoothstep(0.05,.95,r))+n,1.);}'});
const bg=new THREE.Mesh(new THREE.PlaneGeometry(2,2),bgMat);bg.frustumCulled=false;const bgS=new THREE.Scene();bgS.add(bg);
const flat0=(c,a,o={})=>new THREE.MeshBasicMaterial({color:c,transparent:true,opacity:a,side:THREE.DoubleSide,depthWrite:false,toneMapped:false,...o});
const shC=document.createElement('canvas');shC.width=shC.height=128;{const x=shC.getContext('2d'),g=x.createRadialGradient(64,64,4,64,64,64);g.addColorStop(0,'rgba(0,0,0,.55)');g.addColorStop(.5,'rgba(0,0,0,.2)');g.addColorStop(1,'rgba(0,0,0,0)');x.fillStyle=g;x.fillRect(0,0,128,128)}
const sh=new THREE.Mesh(new THREE.PlaneGeometry(.95,.55),new THREE.MeshBasicMaterial({map:new THREE.CanvasTexture(shC),transparent:true,depthWrite:false}));sh.rotation.x=-Math.PI/2;sh.position.set(0,.004,-.01);bgS.add(sh);

/* ---------- sample case ---------- */
const A=(id,x,y,z)=>{const p=byId.get(id);let b=null,bd=9,q=V();for(let i=0;i<p.vc;i++){vert(p,i,q);const s=q.distanceToSquared(V(x,y,z));if(s<bd){bd=s;b=q.clone()}}return b};
const hum=byId.get('b_humerus_r'), top=(()=>{const q=V(),o=V();let n=0,t=hum.c[1]+hum.s[1]/2;for(let i=0;i<hum.vc;i++){vert(hum,i,q);if(q.y>t-.04){o.add(q);n++}}return o.divideScalar(n)})();
const find=[];
const ISS={0:['Strain','Tightness','Weakness','Trigger point','Tendinopathy','Spasm'],1:['Movement restricted','Fracture','Stress reaction','Tenderness','Swelling'],2:['Sprain','Laxity','Tear','Tenderness','Swelling'],3:['Bulge','Degeneration','Movement restricted','Tenderness'],5:['Irritated','Trapped','Not sliding freely','Tender','Numbness']};
const TRT={0:['Isometric holds','Eccentric loading','Dry needling','Stretching','Soft tissue release'],1:['Joint mobilisation','Taping','Active range work','Rest and protect'],2:['Taping, balance work','Bracing','Graded loading','Ice and elevate'],3:['Joint mobilisation','Traction','Core stability','Posture work'],5:['Nerve glides','TENS','Posture and position work','Rest and protect']};
let look=(location.hash.slice(1)==='focus')?'focus':'atlas',layer=0,sel=null,pickG=null,mode='issue',peel=new Set(),dirty=true;

/* ---------- movement arc ---------- */
const arcG=new THREE.Group();extra.add(arcG);
const armP=parts.filter(p=>p.side==='R'&&p.k===1&&/humerus|radius|ulna|carpal|_of_hand|scaphoid|lunate|triquet|pisiform|trapezi|trapezoid|capitate|hamate/.test(p.id));
const armM=new THREE.Mesh(geom(armP),mk(1,`precision highp float;uniform vec3 uE;uniform float uA;in vec3 vV,vN,vW,vF;in float vT,vAO,vAO2;flat in uvec4 vS;flat in float vP;out vec4 o;void main(){float f=1.-abs(dot(normalize(vN),normalize(-vV)));o=vec4(uE,(.16+pow(f,1.6)*.7)*uA);}`,{uniforms:gU,opt:{transparent:true}}));armM.frustumCulled=false;armM.matrixAutoUpdate=false;extra.add(armM);
function ring(m,a0,a1,r0,r1,mat){const n=Math.max(2,Math.ceil(Math.abs(a1-a0)/2)),p=[],ix=[];for(let i=0;i<=n;i++){const t=(a0+(a1-a0)*i/n)*Math.PI/180,e=m.u.clone().multiplyScalar(Math.cos(t)).addScaledVector(m.w,Math.sin(t));for(const r of[r0,r1])p.push(...m.c.clone().addScaledVector(e,r).toArray());if(i<n){const k=i*2;ix.push(k,k+1,k+2,k+1,k+3,k+2)}}const g=new THREE.BufferGeometry();g.setAttribute('position',new THREE.Float32BufferAttribute(p,3));g.setIndex(ix);const o=new THREE.Mesh(g,mat);arcG.add(o)}
function arcs(){arcG.children.slice().forEach(o=>{o.geometry.dispose();arcG.remove(o)});armM.visible=false;const m=sel&&!pickG&&sel.rom;if(!m||mode!=='issue')return;const f=look==='focus',flat=(c,a)=>flat0(c,a,{depthTest:!m.top}),good=f?0x7fe3e4:0x0c7f86,bad=f?0xff7a4a:0xd3340f;
 ring(m,m.rest,m.val,m.r0*.12,m.r0,flat(good,.13));ring(m,m.rest,m.val,m.r0,m.r1,flat(good,.9));for(let a=m.val+1.5;a<m.max;a+=5)ring(m,a,Math.min(a+3,m.max),m.r0,m.r1,flat(bad,.85));ring(m,m.val-.5,m.val+.5,m.r0*.12,m.r1+.02,flat(bad,1));ring(m,m.max-.4,m.max+.4,m.r0*.9,m.r1+.02,flat(f?0xffffff:0x2a1f1b,.7));
 if(m.arm){armM.visible=true;const a=(m.val-m.rest)*Math.PI/180;armM.matrix.makeTranslation(m.c.x,m.c.y,m.c.z).multiply(new THREE.Matrix4().makeRotationZ(-a)).multiply(new THREE.Matrix4().makeTranslation(-m.c.x,-m.c.y,-m.c.z));armM.matrixWorldNeedsUpdate=true}}

/* ---------- which structure looks how ---------- */
const flagged=()=>new Map(find.map(f=>[f.id,f]));
function paint(){const chartOn=hook.mode==='chart',F=chartOn?flagged():new Map();U.uFocus.value=look==='focus'?1:0;U.uBones.value=layer===2?1:0;U.uDeep.value=layer===1||peel.size||look==='focus'?.9:.3;U.uDim.value=look==='atlas'&&chartOn&&(sel||HL.size)?.62:0;
 for(const p of parts){const f=F.get(p.id),inG=pickG&&group(p)===pickG.name&&(p.side===pickG.side||p.side==='M'||pickG.side==='M');let s=1,g=0;
  if(HL.has(p.id.replace(/_[lr]$/,'')))g=1;if(f&&f.status!=='resolved')g=mode==='treat'?2:3;if(inG)g=mode==='treat'?2:4;if(chartOn&&sel&&sel.id===p.id)g=mode==='treat'?2:sel.issue?3:4;
  const wk=g||hook.work.has(p.i);if(p.k===0){if(layer===2)s=g?1:0;else if(look==='focus')s=wk?1:(layer===1&&p.surf?0:2);else{if(layer===1&&p.surf&&!wk)s=0;if(chartOn&&peel.has(p.i)&&!g)s=2}}
  const j=p.i*4;ST[j]=PERSON&&(/^b_[a-z]+_rib_|cartilage_of_(eighth|ninth|tenth)/.test(p.id)||p.k===0&&(idle(p)||/occipital_belly|occipitalis/.test(p.id)))?0:s;/* a patient sees no ribs */ST[j+1]=g;ST[j+2]=0;ST[j+3]=(p.ab?4:p.k)|(p.lbs?16:0)|(PERSON&&HEADM.test(p.id)?32:0)|(/part_of_trapezius/.test(p.id)?128:/latissimus/.test(p.id)?64:0)}/* the two broad outer sheets of the back stay in front of what they cover */
 stTex.needsUpdate=true;U.uSpot.value.forEach((s,i)=>{const f=find[i];if(!chartOn||!f||!f.issue){s.w=0;return}s.set(f.at.x,f.at.y,f.at.z,f.r*(f===sel?1:1.15));U.uSpotI.value[i].set(f.wide?-1:byId.get(f.id).i,mode==='treat'?2:f.sev,f===sel||!sel?1:.8,0)});
 arcs();hook.paint?.();stTex.needsUpdate=true;dirty=true}

/* ---------- camera ---------- */
const C={yaw:Math.PI+.42,pitch:.05,dist:5.2,t:V(0,.86,0)};let fly=null,home=true;
/* the body may lie down: nothing on it moves, only which way is up. LIE turns the room's up into the body's own directions */
const LIE=new THREE.Quaternion(),lieTo=new THREE.Quaternion(),lie=q=>{q?lieTo.copy(q):lieTo.identity();dirty=true};
const wide=()=>innerWidth>820;
/* room the app's own controls take at each edge, in pixels */
export const PAD={l:0,t:0,r:0,b:0};export const HL=new Set();
/* the picture sits in this much of the page, from its top left corner. 0: all of it. The card and the full screen are the same picture, in a box that grows */
export const BOX={w:0,h:0};const boxW=()=>BOX.w||stage.clientWidth,boxH=()=>BOX.h||stage.clientHeight;
const fit=()=>{const h=boxH(),w=boxW(),a=w/h,t=Math.tan(cam.fov*Math.PI/360);return Math.max(.95/t*h/(h-PAD.t-PAD.b),.46/(t*a)*w/(w-PAD.l-PAD.r))};
const stage=$('#stage');
function to(o,ms=850){const s={yaw:C.yaw,pitch:C.pitch,dist:C.dist,t:C.t.clone()};let dy=(o.yaw-s.yaw)%(2*Math.PI);if(dy>Math.PI)dy-=2*Math.PI;if(dy<-Math.PI)dy+=2*Math.PI;s.q=LIE.clone();fly={s,e:{...o,yaw:s.yaw+dy},t0:performance.now(),ms:calm?1:ms};dirty=true}
const view=n=>{home=true;to({yaw:{front:0,back:Math.PI,side:-Math.PI/2}[n],pitch:.04,dist:fit(),t:V(0,.86,0)})};
function place(){const w=boxW(),h=boxH(),W=stage.clientWidth,H=stage.clientHeight;bgMat.uniforms.asp.value=w/h;bgMat.uniforms.bx.value.set(W/w,H/h);cam.position.set(Math.sin(C.yaw)*Math.cos(C.pitch),Math.sin(C.pitch),Math.cos(C.yaw)*Math.cos(C.pitch))
 .multiplyScalar(C.dist).applyQuaternion(fly?LIE:LIE.copy(lieTo)).add(C.t);cam.up.set(0,1,0).applyQuaternion(LIE);cam.lookAt(C.t);cam.near=Math.max(.02,C.dist-1.6);cam.far=C.dist+2.2;
 if(hook.off){const o=hook.off(w,h);cam.setViewOffset(w,h,o[0],o[1],W,H)}else cam.setViewOffset(w,h,(PAD.r-PAD.l)/2,(PAD.b-PAD.t)/2,W,H);cam.updateProjectionMatrix();cam.updateMatrixWorld()}
let page='',live=false;
function size(){const w=stage.clientWidth,h=stage.clientHeight;if(!w||!h)return;const grew=page!==w+'x'+h;if(grew){page=w+'x'+h;R.setSize(w,h,false)}document.body.toggleAttribute('data-narrow',boxW()<560);if(hook.size)hook.size();else if(home){if(fly)fly.e.dist=fit();else if(hook.ease)to({yaw:C.yaw,pitch:C.pitch,dist:fit(),t:C.t.clone()},hook.ease);else C.dist=fit()}$('#lines').setAttribute('viewBox',`0 0 ${w} ${h}`);dirty=true;/* a new size empties the canvas: fill it before it is shown */if(grew&&live){dirty=false;draw(hook.moves?q:0)}}
new ResizeObserver(size).observe(stage);

/* ---------- picking ---------- */
const ray=new THREE.Ray(),bx=new THREE.Box3(),tmp=V(),a_=V(),b_=V(),c_=V(),hp=V();
/* the flat sheet in front of the abs is not drawn (CUT above), so a tap goes through it too */
const bc_=V(),cutAt=(p,j)=>{THREE.Triangle.getBarycoord(hp,a_,b_,c_,bc_);const t=k=>Math.max(0,nor[(p.vo+tri[p.io+j+k])*4+3]/127);return bc_.x*t(0)+bc_.y*t(1)+bc_.z*t(2)};
function cast(origin,dir,ok){ray.origin.copy(origin);ray.direction.copy(dir);const out=[];for(const p of parts){if(!ok(p))continue;bx.min.set(p.c[0]-p.s[0]/2-.001,p.c[1]-p.s[1]/2-.001,p.c[2]-p.s[2]/2-.001);bx.max.set(p.c[0]+p.s[0]/2+.001,p.c[1]+p.s[1]/2+.001,p.c[2]+p.s[2]/2+.001);if(!ray.intersectBox(bx,tmp))continue;let best=1e9,at=null;for(let j=0;j<p.ic;j+=3){vert(p,tri[p.io+j],a_);vert(p,tri[p.io+j+1],b_);vert(p,tri[p.io+j+2],c_);if(ray.intersectTriangle(a_,b_,c_,true,hp)){if(p.ab&&cutAt(p,j)>.72)continue;const d=hp.distanceTo(origin);if(d<best){best=d;at=hp.clone()}}}if(at)out.push({p,d:best,at})}return out.sort((x,y)=>x.d-y.d)}
function pick(x,y){const n=new THREE.Vector2(x/stage.clientWidth*2-1,1-y/stage.clientHeight*2),o=cam.position.clone(),d=V(n.x,n.y,.5).unproject(cam).sub(o).normalize();const vis=cast(o,d,p=>ST[p.i*4]===1),g=vis.length?null:cast(o,d,p=>ST[p.i*4]===2);if(vis.length&&look==='focus'&&vis[0].p.k!==0){const m=cast(o,d,p=>ST[p.i*4]===2)[0];const F=flagged();if(m&&!F.has(vis[0].p.id)&&layer===0)return m}return vis[0]||g?.[0]||null}
function cover(f,yaw,pitch){peel.clear();const p=byId.get(f.id);if(p.k!==0&&!f.wide)return;const e=V(Math.sin(yaw)*Math.cos(pitch),Math.sin(pitch),Math.cos(yaw)*Math.cos(pitch)),r=V().crossVectors(V(0,1,0),e).normalize(),u=V().crossVectors(e,r);const c=[];for(let i=0;p.k!==5&&i<p.vc;i+=Math.ceil(p.vc/16)){c.push(vert(p,i,V()))}c.push(f.at.clone());for(const q of c.filter(q=>q.distanceTo(f.at)<.1))for(const[x,y]of[[0,0],[.018,0],[-.018,0],[0,.018]]){const s=q.clone().addScaledVector(r,x).addScaledVector(u,y).addScaledVector(e,.004);for(const h of cast(s,e,z=>z.k===0&&z.id!==f.id&&(p.k!==0||true)))peel.add(h.p.i)}}

/* ---------- selection and card ---------- */
function groupPeel(){peel.clear();if(pickG)parts.forEach(p=>{if(/iliotibial|posterior_layer|epicranial/.test(p.id)&&group(p)!==pickG.name)peel.add(p.i)})}
function choose(f,move=true){sel=f;pickG=null;if(f&&move){home=false;const yaw=f.yaw??C.yaw,pitch=f.pitch??C.pitch;cover(f,yaw,pitch);const zoom=wide()?1:1.35;const t=f.at.clone();if(f.lift)t.y+=f.lift;if(f.rom?.arm)t.add(V(-.13,-.02,0));to({yaw,pitch,dist:(f.dist??1.5)*zoom,t})}else if(!f)peel.clear();paint();card()}
/* What shows beside the body belongs to the page: the app's own widgets, or studio.js. */
const card=()=>hook.card?.();

/* ---------- labels ---------- */
function tags(){$('#tags').innerHTML=find.map((f,i)=>`<button data-n="${i}"><b></b><span></span></button>`).join('');$$('#tags button').forEach((b,i)=>{const f=find[i],p=byId.get(f.id);b.children[0].textContent=sideOf(p)+(p.side==='M'?(f.name||nice(p)):(f.name||nice(p)).replace(/^./,c=>c.toLowerCase()));b.children[1].textContent=mode==='treat'?f.treat||'No treatment yet':f.rom?`${f.issue==='Movement restricted'?'Restricted':f.issue}, ${f.rom.val}° of ${f.rom.max}°`:f.issue;b.onclick=()=>{choose(f,!HOST&&!hook.mini);hook.picked?.({p,at:f.at})}});dirty=true}
function layout(){const w=boxW(),h=boxH(),cw=stage.clientWidth,ch=stage.clientHeight,W=w>=560,bs=$$('#tags button'),R0=w-10-PAD.r,Lx=10+PAD.l,items=[];let svg='';
 find.forEach((f,i)=>{const q=f.at.clone().project(cam),x=(q.x+1)/2*cw,y=(1-q.y)/2*ch,b=bs[i];if(!b)return;const off=x<-20||x>(W?R0+30:w+20)||y<PAD.t||y>h-PAD.b;const hide=off||pickG||(sel&&sel!==f&&!home);b.style.display=hide?'none':'';b.classList.toggle('on',f===sel);if(!hide)items.push({f,b,x,y,bw:b.offsetWidth,bh:b.offsetHeight})});
 const mid=(V(0,C.t.y,0).project(cam).x+1)/2*cw,top=PAD.t+10;for(const s of[0,1]){const L=items.filter(o=>(o.x<mid?0:1)===s).sort((a,b)=>a.y-b.y);let y=top;for(const o of L){let ty=Math.max(y,Math.min(o.y-o.bh/2-(W?26:18),h-PAD.b-34-o.bh));y=ty+o.bh+10;const gap=W?120:34;let tx=s?Math.min(o.x+gap,R0-o.bw):Math.max(o.x-gap-o.bw,Lx);o.b.style.transform=`translate(${tx|0}px,${ty|0}px)`;const ex=s?tx:tx+o.bw,ey=ty+o.bh/2;const c=o.f.status==='resolved'?'var(--ok)':o.f.status==='improving'?'var(--mid)':'var(--bad)';o.b.style.setProperty('--c',c);svg+=`<path d="M${ex} ${ey}L${(ex+(o.x-ex)*.45)|0} ${ey}L${o.x|0} ${o.y|0}"/><circle style="--c:${c}" cx="${o.x|0}" cy="${o.y|0}" r="4.5"/>`}}
 $('#lines').innerHTML=svg}

/* ---------- input ---------- */
const pts=new Map(),cv=$('#gl');let moved=0,pd=0;
cv.addEventListener('pointerdown',e=>{cv.setPointerCapture(e.pointerId);pts.set(e.pointerId,[e.clientX,e.clientY]);if(pts.size===1)moved=0;pd=0;fly=null});
cv.addEventListener('pointermove',e=>{const o=pts.get(e.pointerId);if(!o)return;const dx=e.clientX-o[0],dy=e.clientY-o[1];moved+=Math.abs(dx)+Math.abs(dy);const pan=(x,y)=>{const k=C.dist*Math.tan(cam.fov*Math.PI/360)*2/boxH(),r=V(1,0,0).applyQuaternion(cam.quaternion),u=V(0,1,0).applyQuaternion(cam.quaternion);C.t.addScaledVector(r,-x*k).addScaledVector(u,y*k)};
 if(pts.size===1){if(e.shiftKey||e.buttons===2)pan(dx,dy);else{C.yaw-=dx*.0075;C.pitch=Math.max(-1.2,Math.min(1.3,C.pitch+dy*.006))}}else pan(dx/2,dy/2);pts.set(e.pointerId,[e.clientX,e.clientY]);if(pts.size===2){const[a,b]=[...pts.values()],d=Math.hypot(a[0]-b[0],a[1]-b[1]);if(pd)zoom(pd/d);pd=d}if(moved>6)dirty=true});
const up=e=>{const had=pts.delete(e.pointerId);pd=0;if(had&&!pts.size&&moved<6&&e.type==='pointerup'){if(hook.tap)return hook.tap(e);const r=cv.getBoundingClientRect(),h=hook.nerveAt?.(e.clientX-r.left,e.clientY-r.top)||pick(e.clientX-r.left,e.clientY-r.top);if(!h){choose(null);return hook.picked?.(null)}const f=find.find(f=>f.id===h.p.id);if(f){choose(f,!HOST&&!hook.mini);return hook.picked?.(h)}hook.picked?.(h);sel={id:h.p.id,at:h.at,r:h.p.k===0?Math.min(.05,Math.max(.014,Math.max(...h.p.s)*.22)):.022,wide:h.p.k!==0,sev:0};pickG=null;paint();card()}};
cv.addEventListener('pointerup',up);cv.addEventListener('pointercancel',up);cv.addEventListener('contextmenu',e=>e.preventDefault());
const zoom=k=>{C.dist=Math.max(.3,Math.min(9,C.dist*k));home=false;dirty=true};cv.addEventListener('wheel',e=>{e.preventDefault();zoom(Math.exp(e.deltaY*.001))},{passive:false});
$$('#layers button').forEach(b=>b.onclick=()=>{layer=+b.dataset.l;ui();paint()});$$('#views button').forEach(b=>b.onclick=()=>{choose(null);view(b.dataset.v)});$$('#looks button').forEach(b=>b.onclick=()=>hook.figure?.(b.dataset.look)||setLook(b.dataset.look));/* the dressed person is a third look (dress.js) */
addEventListener('hashchange',()=>{const h=location.hash.slice(1);if(h==='focus'||h==='atlas')setLook(h)});
const ui=()=>{$$('#layers button').forEach(b=>b.classList.toggle('on',+b.dataset.l===layer));$$('#looks button').forEach(b=>b.classList.toggle('on',b.dataset.look===(hook.person?.()?'person':look)))};
let ground={light:[[.97,.97,.975],[.93,.935,.945]],focus:[[.115,.215,.255],[.035,.075,.098]]};/* the same, without drawing the rest again */
export const tintGround=(a,b)=>{ground.light=[a,b];if(look!=='focus'){bgMat.uniforms.a.value.setRGB(...a);bgMat.uniforms.b.value.setRGB(...b)}dirty=true};
export const setGround=g=>{ground.light=g;setLook(look)};
function setLook(l){look=l;document.body.dataset.look=l;const f=l==='focus';{const g=f?ground.focus:ground.light;bgMat.uniforms.a.value.setRGB(...g[0]);bgMat.uniforms.b.value.setRGB(...g[1])}gU.uE.value.setRGB(...(f?[.62,.88,.95]:[.52,.30,.25]));gU.uA.value=f?.8:.75;sh.material.opacity=f?.9:.6;hook.look?.(l);ui();paint();card()}

/* ---------- draw ---------- */
/* Smoothness: while the picture moves, give up only as much detail as this device needs; once it rests, draw it again in full. */
const STEP=[[1,0,0],[1,1,0],[1,1,1],[.8,1,1],[.62,1,1]];/* sharpness, cheaper pixels, simpler body */
let last=0,q=2,cap=0,slow=0,since=0,run=0,rest=9,shown='';const Qs={get:()=>({q,far,slow}),lock:null};
function level(k){const[r,f,s]=STEP[k];U.uFast.value=f;const px=2*C.dist*Math.tan(cam.fov*Math.PI/360)/Math.max(1,boxH()*DPR*r)*1000;far=s>0||px>1.15;const w=String(r);if(w!==shown){shown=w;const p=Math.max(.7,DPR*r);R.setPixelRatio(p);R.setSize(stage.clientWidth,stage.clientHeight,false)}}
function frame(t){requestAnimationFrame(frame);if(hook.asleep)return;hook.tick?.(t);const act=pts.size>0||fly;
 if(dirty){run++;rest=0}else{rest++;if(run>2&&rest>7&&!act){run=0;dirty=true}else if(run<=2&&rest>7)run=0}
 const mv=run>2||!!hook.moves;if(mv&&dirty&&last){const d=Math.min(120,t-last);slow=slow?slow*.82+d*.18:d;if(t-since>260){if(slow>25&&q<STEP.length-1){q++;cap=t+6000;since=t;slow=0}else if(slow<18.5&&q>0&&t>cap){q--;since=t;slow=0}}}last=mv?t:0;if(!mv)since=t;
 if(fly){const k=Math.min(1,(t-fly.t0)/fly.ms),e=k<0?0:1-(1-k)**4,s=fly.s,q=fly.e;C.yaw=s.yaw+(q.yaw-s.yaw)*e;C.pitch=s.pitch+(q.pitch-s.pitch)*e;C.dist=s.dist+(q.dist-s.dist)*e;C.t.lerpVectors(s.t,q.t,e);LIE.slerpQuaternions(s.q,lieTo,e);if(k>=1)fly=null;dirty=true}
 if(!dirty)return;dirty=false;live=true;draw(Qs.lock??(mv?q:0))}
/* Zoomed in on the still body: leave out the parts outside the picture. What is sent reaches well past the edges and is renewed before an edge gets there, so nothing ever comes in late. Limbs that move (exercises, treatments) are always sent. */
const eye=new THREE.Frustum(),eyeM=new THREE.Matrix4(),edge=(p,m)=>eye.planes.every(({normal:n,constant:c})=>n.x*p.c[0]+n.y*p.c[1]+n.z*p.c[2]+c+m+(Math.abs(n.x)*p.s[0]+Math.abs(n.y)*p.s[1]+Math.abs(n.z)*p.s[2])/2>=0);
function cull(){if(hook.mode!=='chart'||U.uPosed.value){keep.fill(1);return}eye.setFromProjectionMatrix(eyeM.multiplyMatrices(cam.projectionMatrix,cam.matrixWorldInverse));const m=.03+C.dist*.1;let late=false,has=0,want=0;for(const p of parts){if(keep[p.i])has+=p.ic;else if(edge(p,.015))late=true;if(edge(p,m))want+=p.ic}if(late||has>want*1.7)for(const p of parts)keep[p.i]=edge(p,m)?1:0}
function draw(k){level(k);place();cull();L1.fit(front,solid);if(PERSON){hook.before?.();L3.fit(...thru);L4.fit(...deep);faceD.set(0,0,1).applyQuaternion(rig.b[rig.ix.head].q);faceV.copy(cam.position).sub(rig.joint('head')).normalize();uJaw.value.y=THREE.MathUtils.smoothstep(faceV.dot(faceD),-.35,.05)}else{L2.fit(pre,gm);/* the dressed person stands in for the muscles (dress.js) */if(hook.dress?.()===2)front.visible=solid.visible=pre.visible=gm.visible=false}R.clear();R.render(bgS,cam);sh.visible=!hook.lying;R.render(scene,cam);if(!PERSON)R.render(ghosts,cam);R.render(extra,cam);if(hook.mode==='chart')layout();hook.after?.()}

window.chart={q:Qs,only:(rx,s)=>{const r=new RegExp(rx),z=new RegExp(s||'^$');parts.forEach(p=>{ST[p.i*4]=r.test(p.id)||z.test(p.id)?1:0;ST[p.i*4+1]=0});U.uDim.value=0;stTex.needsUpdate=true;U.uSpot.value.forEach(s=>s.w=0);find.length=0;tags();dirty=true},cam:(y,p,d,x,Y,z)=>{fly=null;home=false;C.yaw=y;C.pitch=p;C.dist=d;C.t.set(x,Y,z);dirty=true},choose:i=>choose(find[i]??null),view,look:setLook,layer:l=>{layer=l;ui();paint()},mode:m=>{mode=m;paint();card();tags()},C,info:()=>R.info.render,table:()=>parts.map(p=>({id:p.id,name:nice(p),side:p.side,kind:['muscle','bone','ligament','cartilage'][p.k],group:group(p),layer:p.k===0?(p.surf?'surface':'deep'):'joint',centre:p.c,size:p.s})),opts:()=>({issues:ISS,treatments:TRT}),group:id=>{const p=byId.get(id);sel={id,at:V(...p.c),r:.03,sev:0};pickG={name:group(p),side:p.side};groupPeel();paint();card()},settle:()=>{if(fly){fly.t0=-1e9;dirty=true}},pickAt:(x,y)=>pick(x,y)?.p.id};
export const app={tags,size,ui,opts:()=>({issues:ISS,treatments:TRT}),get mode(){return mode},setMode:m=>{mode=m;paint();card();tags()},get pickG(){return pickG},pickGroup(){const p=byId.get(sel.id);if(p.k===5)return;pickG=pickG?null:{name:group(p),side:p.side};groupPeel();paint();card()},paint,choose,view,setLook,place,cast,nice,sideOf,group,get look(){return look},get layer(){return layer},get sel(){return sel},get find(){return find},setLayer:l=>{layer=l;ui();paint()},sh,extra,scene,clearFly:()=>{fly=null},draw:()=>{dirty=false;draw(0)},get still(){return home},get flying(){return !!fly},home:v=>{home=v}};
rig.solve(merge({}));mus.base=new Map(mus.len);size();setLook(look);tags();$('#load').remove();requestAnimationFrame(frame);
/* pose hook */
export const stage3={THREE,muscles,rig,skin,parts,byId,vert,ST,stTex,U,R,scene,extra,cam,C,to,fit,material:mk,wide,rigTex,musTex,mus,index:tri,merge,lerp,skinPoint,lie,lieTo,List,cutaway,redraw:()=>{dirty=true}};
window.chart.pose=(p,q)=>{rig.solve(merge(p,q));U.uPosed.value=1;rigTex.needsUpdate=true;musTex.needsUpdate=true;dirty=true;return [...rig.warn].join('; ')};
window.chart.rig=rig;
