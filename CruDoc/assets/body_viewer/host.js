/* The link between the 3D body and the app. The app draws every control and calls window.body;
   the body answers through say(). Only ids, positions and progress cross over, never patient data. */
const say=m=>window.flutter_inappwebview?.callHandler?window.flutter_inappwebview.callHandler('body',JSON.stringify(m)):(window.said??=[]).push(m);
try{
const {hook,app,stage3:S,PAD,HL,setGround}=await import('./app.js');
const {setMode,P,open,poseAt}=await import('./play.js');
const {Q,openTreat,goArea,aim,step,shot,txt,plain,now}=await import('./treat.js');
const {TREATS,GROUPS,AREAS}=await import('./treats.js');
const {nerves}=await import('./nerves.js');
const {sliceBox}=await import('./slice.js');
const {dress}=await import('./dress.js');
const V=(...a)=>new S.THREE.Vector3(...a),$=s=>document.querySelector(s),cv=$('#gl');
const kinds=['muscle','bone','ligament','cartilage','','nerve'];
const label=p=>app.sideOf(p)+(p.side==='M'?app.nice(p):app.nice(p).replace(/^./,c=>c.toLowerCase()));
const part=(p,at)=>({id:p.id,name:label(p),kind:kinds[p.k]||'muscle',at:at?at.toArray().map(v=>+v.toFixed(4)):null});
let asked=0;

/* ---------- chart ---------- */
hook.picked=h=>say({type:'pick',part:h?part(h.p,h.at):null});
/* a finding saved without a point sits on the middle of its part, on the side facing out */
const spot=p=>{const c=V(...p.c),q=V();let b=null,d=1e9;for(let i=0;i<p.vc;i+=Math.max(1,p.vc>>9)){S.vert(p,i,q);const e=q.distanceToSquared(c)-Math.abs(q.z)*.002;if(e<d){d=e;b=q.clone()}}return b||c};
const findings=l=>{const keep=app.sel?.id;app.find.length=0;for(const f of l){const p=S.byId.get(f.id);if(!p)continue;const at=f.at?V(...f.at):spot(p);app.find.push({id:f.id,at,r:.03,wide:p.k===1,sev:f.status==='affected'?0:1,status:f.status,issue:f.condition||'',pain:f.pain,name:app.nice(p),dist:1.7,yaw:Math.atan2(at.x*1.4,at.z||.001),pitch:.08})}if(app.find.length>8)app.find.length=8;window.chart.mode('issue');if(keep)app.choose(app.find.find(f=>f.id===keep)||app.sel,false)};

/* ---------- progress ---------- */
let last=0,lastKey='';
hook.played=()=>{const n=performance.now();let m;
 if(hook.mode==='exercise'&&P.e)m={type:'play',at:P.t/P.e.T,playing:P.play,step:P.e.step??0,rep:P.rep,reps:P.e.x.reps};
 else if(hook.mode==='treat'&&Q.site){const z=now();m={type:'play',at:(Q.t%z.T)/z.T,playing:Q.play,step:z.i}}
 else return;
 const k=m.playing+'/'+m.step+'/'+m.rep;if(k===lastKey&&n-last<120)return;lastKey=k;last=n;say(m)};
hook.dressed=d=>say({type:'figure',...d});
let told=0;hook.site=()=>{if(told||hook.mode!=='treat'||!Q.site)return;told=1;queueMicrotask(()=>{told=0;const x=Q.x,s=Q.site,T=s.L[s.ti],ribs=/neck|upback/.test(Q.area)||s.L.some(l=>l.k==='bone'&&/rib|costal/.test(l.p.id));
 say({type:'treat',id:x.id,area:Q.tap?null:Q.area,side:Q.side,close:Q.close,
  steps:x.s.map(q=>({name:q[0],patient:txt(q[1],true),doctor:txt(q[2])})),
  layers:x.only?[]:s.L.map((l,i)=>({name:l.name,from:Math.round(l.d0),to:l.k==='bone'?null:Math.round(l.d1),on:i===s.ti,can:!!l.p})),
  settings:x.set,care:x.care,evidence:x.ev,tell:plain(x),
  warn:/needle/.test(x.tool)&&ribs?'The lung lies just under the ribs here.':''})})};

/* ---------- what the app can ask for ---------- */
const col=h=>[1,3,5].map(i=>parseInt(h.slice(i,i+2),16)/255);
window.body={
 theme(t){const r=document.documentElement.style;for(const k of['ink','soft','panel','bad','mid','ok'])r.setProperty('--'+k,t[k]);setGround([col(t.top),col(t.bottom)])},
 pad(p){Object.assign(PAD,p);for(const k of'ltrb')document.documentElement.style.setProperty('--'+k,PAD[k]+'px');S.redraw();if(hook.mode==='chart')app.size();if(hook.mode==='exercise'&&P.e){clearTimeout(asked);asked=setTimeout(()=>hook.size?.(),30)}},
 chart(){if(hook.mode!=='chart')setMode('chart')},
 findings,
 highlight(l){HL.clear();l.forEach(i=>HL.add(i));app.paint()},
 select(id){const f=app.find.find(f=>f.id===id);if(f)return app.choose(f);const p=S.byId.get(id);if(!p)return app.choose(null);const at=spot(p);app.choose({id,at,r:.03,sev:1,name:app.nice(p),dist:1.7,yaw:Math.atan2(at.x*1.4,at.z||.001),pitch:.08})},
 clear(){app.choose(null)},
 layer(n){app.setLayer(n)},
 look(l){app.setLook(l)},
 nerves(v){nerves.on=v;S.redraw()},
 /* the dressed person or the muscles, in exercises and treatments; lens: the other one in a round window */
 figure(o){if(o.person!==undefined&&o.person!==dress.person)dress.figure(o.person,o.quick);if(o.lens!==undefined&&o.lens!==dress.lens)dress.look(o.lens)},
 view(v){app.view(v)},
 exercise(o){if(hook.mode!=='exercise')setMode('exercise');P.play=o.play??true;P.speed=o.speed??P.speed;open(o.id,{flip:o.side==='L',jump:o.jump})
  ;say({type:'exercise',id:o.id,ok:P.e?.x.id===o.id,oneSided:!!P.e?.d.side})},
 treat(o){if(hook.mode!=='treat')setMode('treat');Q.side=o.side??Q.side;Q.close=o.close??Q.close;Q.play=o.play??true;Q.speed=o.speed??Q.speed;openTreat(o.id,{area:o.area})},
 area(a,s){Q.side=s??Q.side;Q.tap=false;goArea(a||Q.area);hook.site()},
 side(s){Q.side=s;Q.tap=false;goArea(Q.area);hook.site()},
 depth(i){Q.site.ti=i;aim();step();hook.site()},
 close(v){Q.close=v;app.paint();shot();step();hook.site()},
 play(v){if(hook.mode==='exercise')P.play=v;else{Q.play=v}lastKey='';hook.played();S.redraw()},
 speed(v){P.speed=Q.speed=v},
 seek(f){if(hook.mode==='exercise'&&P.e){P.play=false;P.t=f*P.e.T*.9999;hook.paint();S.stTex.needsUpdate=true;S.redraw()}else if(Q.site){Q.play=false;Q.t=f*now().T*.9999;step()}},
 sleep(v){hook.asleep=v;S.redraw()},
 still(){window.chart.settle()},
};
sliceBox({open:innerWidth>=560,redraw:step,reframe:()=>{if(hook.mode==='treat'&&Q.site)shot(300)}});
/* taps play or pause in a movement; a treatment tap moves the applicator to that point */
new ResizeObserver(()=>{if(hook.mode!=='chart')hook.size?.()}).observe($('#stage'));
document.addEventListener('contextmenu',e=>e.preventDefault());
document.addEventListener('visibilitychange',()=>{if(!document.hidden)S.redraw()});
say({type:'ready',treatments:TREATS.map(t=>({id:t.id,name:t.name,group:GROUPS[t.g],area:t.area})),areas:Object.entries(AREAS).map(([id,a])=>({id,name:a[0]}))});
}catch(e){console.error(e);say({type:'error',message:String(e?.message||e)})}
