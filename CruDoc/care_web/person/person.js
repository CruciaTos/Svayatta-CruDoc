/* What a patient sees: the same body as the physio's, in one calm grey, with a smooth closed head, hands and feet.
   They are one surface: from the skin it dips under the muscles and fills every gap between them. Only what works, or
   is treated, has colour. The head is from Blender Studio's human base mesh (CC0), fitted to our body; its pattern is
   our own face muscles. */
import {load} from './pack.js';
import {hook,stage3 as S,TU,TIS} from './app.js';
const {THREE,R,U,cam,rigTex}=S,[m,b,fit]=await Promise.all([fetch('person.json').then(r=>r.json()),load('person.bin'),load('fit.bin')]),n=m.nv,g=new THREE.BufferGeometry();let o=0;
const at=(A,c,k,nm,nz)=>{const a=new A(b,o,n*c);g.setAttribute(nm,new THREE.BufferAttribute(a,c,nz));o+=n*c*k;return a};
const pos=at(Uint16Array,4,2,'aPos',true),nor=at(Int8Array,4,1,'aNor',false);at(Uint16Array,4,2,'aBi',false);at(Uint8Array,4,1,'aBw',true);at(Int8Array,4,1,'aFb',true);const index=new Uint32Array(b,o,m.ni);g.setIndex(new THREE.BufferAttribute(index,1));

const u={uRig:{value:rigTex},uPosed:U.uPosed,...TU,uN:U.uN};
const vs=`precision highp float;precision highp int;in vec4 aPos,aNor,aBi,aBw,aFb;out vec4 fb,Q;out float un,gr;uniform highp sampler2D uRig;uniform int uPosed;uniform mat4 modelViewMatrix,projectionMatrix;uniform mat3 normalMatrix;out vec3 n,v,w;vec3 qr(vec4 q,vec3 v){return v+2.*cross(q.xyz,cross(q.xyz,v)+q.w*v);}${TIS}
void main(){vec3 P=aPos.xyz*${m.sc.toFixed(5)}+vec3(${m.lo.map(x=>x.toFixed(5)).join(',')}),N=aNor.xyz/127.;w=P;float hi=floor(aPos.w*65535./256.);un=hi/255.;gr=(aPos.w*65535.-hi*256.)/255.;fb=aFb;Q=vec4(0.,0.,0.,1.);if(uPosed>0){vec4 a=vec4(0.),b=vec4(0.),r0=texelFetch(uRig,ivec2(int(aBi.x+.5),0),0);for(int j=0;j<4;j++){float w=aBw[j];if(w<=0.)continue;int k=int(aBi[j]+.5);vec4 q=texelFetch(uRig,ivec2(k,0),0),e=texelFetch(uRig,ivec2(k,1),0);if(dot(q,r0)<0.)w=-w;a+=q*w;b+=e*w;}float l=1./length(a);a*=l;b*=l;Q=a;P=qr(a,P)+2.*(a.w*b.xyz-b.w*a.xyz+cross(a.xyz,b.xyz));N=qr(a,N);}P=tis(P);vec4 p=modelViewMatrix*vec4(P,1.);n=normalMatrix*N;v=-p.xyz;gl_Position=projectionMatrix*p;{vec4 q=projectionMatrix*vec4(p.xy,p.z-.014*un*(1.-smoothstep(1.465,1.500,w.y+.5*w.z)*step(abs(w.x),.12)),1.);gl_Position.z=q.z/q.w*gl_Position.w;}}`;
const fs=`precision highp float;precision highp int;precision highp sampler3D;in vec3 n,v,w;in vec4 fb,Q;in float un,gr;uniform sampler3D uN;uniform mat4 viewMatrix;uniform vec4 uTc,uTf;out vec4 o;
vec3 tone(vec3 c){c*=.92;c=(c*(2.51*c+.03))/(c*(2.43*c+.59)+.14);return pow(clamp(c,0.,1.),vec3(1./2.2));}
vec3 qr(vec4 q,vec3 v){return v+2.*cross(q.xyz,cross(q.xyz,v)+q.w*v);}
float lic(vec3 p,vec3 d,float f,float st){float s=0.;for(int k=-3;k<=3;k++)s+=texture(uN,(p+d*float(k)*st)*f).r;return clamp((s/7.-.5)*2.4+.5,0.,1.);}
void main(){vec3 N=normalize(n),V=normalize(v);float back=0.;if(!gl_FrontFacing){N=-N;back=1.;}
  vec3 c;float occ=1.;{/* where a raised arm or leg would pull the layer into a web, there is none */if(un>.3&&w.y>.62){float s=length(cross(dFdx(v),dFdy(v)))/max(length(cross(dFdx(w),dFdy(w))),1e-12);if(s>1.9)discard;}/* the same fibres and greys as the muscles beside it */
  vec3 d=normalize(fb.xyz+1e-5),wn=normalize(cross(dFdx(w),dFdy(w))),bw=normalize(cross(wn,d)+1e-6);float near=1.-smoothstep(.0006,.0026,length(fwidth(w)));float co=lic(w,d,5.2,.009),fi=lic(w+.3,d,19.,.0021);
  float t=smoothstep(.34,.72,fb.w+(co-.5)*.4+(fi-.5)*.15);float m=mix(.135,.215,clamp(co*.62+fi*.38*mix(.6,1.,near),0.,1.));c=vec3(mix(m,.40+.06*co,t));/* skin: the same greys, without grain */float sk=1.-smoothstep(.25,.8,un);c=mix(c,vec3(mix(.165+.055*co,.35,fb.w)),sk);
  /* closed eyes: one lash line on the lid */{vec3 e=vec3(abs(w.x),w.yz)-vec3(${m.eye.join(',')});if(length(e*vec3(.8,1.,1.))<.0165&&w.z>${(m.eye[2]).toFixed(4)}){float l=e.y+.0052-18.*e.x*e.x;c*=1.-.72*(1.-smoothstep(.0003,.0010,abs(l)))*(1.-smoothstep(.0115,.0145,abs(e.x)));}}
  c*=vec3(.94,1.,1.05);
  float gb=(lic(w+bw*.0009,d,5.2,.009)-co)*1.2+(near>.01?(lic(w+.3+bw*.0003,d,19.,.0021)-fi)*.85*near:0.);N=normalize(N-normalize((viewMatrix*vec4(qr(normalize(Q),bw),0.)).xyz)*gb*.6*mix(1.,.45,t)*(1.-.85*sk*max(fb.w,step(1.5,w.y)*.55)));occ=mix(1.,.42,smoothstep(.12,.9,gr))*mix(1.,.80,un);}
 if(back>.5)c*=.4;
 vec3 K=normalize(vec3(-.55,.72,.62)),F=normalize(vec3(.8,.05,.55)),Rm=normalize(vec3(.75,.45,-.75)),R2=normalize(vec3(-.9,.2,-.55));float kl=dot(N,K);vec3 d=clamp((kl+vec3(.42,.2,.17))/(1.+vec3(.42,.2,.17)),0.,1.);d*=d;vec3 li=d*vec3(2.05,1.96,1.84)+max(dot(N,F),0.)*vec3(.34,.36,.42)+mix(vec3(.50,.42,.36),vec3(1.,.98,.96),N.y*.5+.5)*.62;
 float f=pow(1.-max(dot(N,V),0.),4.);vec3 q=c*li*occ;q+=pow(max(dot(N,normalize(K+V)),0.),26.)*.075*occ+(max(dot(N,Rm),0.)*.5+max(dot(N,R2),0.)*.3)*(f*2.2+.06)*vec3(1.,.93,.86)*occ;
 if(uTf.w>0.){float fl=exp(-pow(length(w-uTc.xyz)/uTf.w,2.)*1.4);q=mix(q,vec3(.80,.16,.08)*li,fl*uTf.x*.6);q=mix(q,vec3(.30,.60,.90)*li,fl*uTf.y*.6);q=mix(q,vec3(.45,.10,.16)*li,fl*uTf.z*.5);}
 o=vec4(tone(q),1.);}`;
const mesh=new THREE.Mesh(g,new THREE.RawShaderMaterial({glslVersion:THREE.GLSL3,vertexShader:vs,fragmentShader:fs,uniforms:u,side:THREE.DoubleSide}));mesh.frustumCulled=false;mesh.renderOrder=1;/* after the muscles, so what they cover is never shaded */S.scene.add(mesh);
export const person={mesh,u};window.person=person;
/* The body's own muscles, moved a little: their edges swell until they meet, so no gaps show between them, and those
   of the head lie on this face. */
{const A=S.scene.children.find(x=>x.geometry?.attributes?.aFib).geometry.attributes,P=A.aPos.array,N=A.aNor.array,F=A.aFib.array,k=fit.byteLength/14,d=new Uint32Array(fit,0,k),w=new Int8Array(fit,k*4,k*4),q=new Int16Array(fit,k*8,k*3),s=.030/32767/U.uSc.value*65535;
 for(let i=0,j=0;i<k;i++){j+=d[i];for(let c=0;c<3;c++){P[j*4+c]=Math.max(0,Math.min(65535,P[j*4+c]+q[i*3+c]*s));N[j*4+c]=w[i*4+c]}F[j*4+3]=w[i*4+3]}
 for(const a of[A.aPos,A.aNor,A.aFib])a.needsUpdate=true;}
S.redraw();
