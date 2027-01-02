/* The full-screen 3D body: the chart, the exercises and the treatments, with what belongs to one session.
   The app keeps the records. It calls window.body, and hears back through say(). Only ids, doses,
   positions and the physio's picks cross over, never who the patient is. */
const say=m=>window.flutter_inappwebview?.callHandler?window.flutter_inappwebview.callHandler('body',JSON.stringify(m)):(window.said??=[]).push(m);
try{
const {hook,app,stage3:S,PAD,BOX,setGround,tintGround}=await import('./app.js');
const {setMode,P,open,rows,info,bar,ALL,dose,given,art,fill}=await import('./play.js');
const T=await import('./treat.js');
const {sliceBox}=await import('./slice.js');
const {dress}=await import('./dress.js');
hook.dressed=d=>say({type:'figure',...d});
const {TREATS,GROUPS,AREAS}=await import('./treats.js');
const {Q,where}=T,$=s=>document.querySelector(s),$$=s=>[...document.querySelectorAll(s)],V=(...a)=>new S.THREE.Vector3(...a),low=s=>s.replace(/^./,c=>c.toLowerCase()),up=s=>s.replace(/^./,c=>c.toUpperCase());
const label=p=>app.sideOf(p)+(p.side==='M'?app.nice(p):low(app.nice(p)));
const STATUS={affected:'Affected',improving:'Improving',resolved:'Resolved'};
/* kept: what this model does not know stays in the record. quiet: the app has just sent this, so it is not told about it again */
let edit=true,title='',choose=false,send=false,used=null,last={title:'',exercises:[],treatments:[]},quiet=true,kept=[],keptE=[],keptT=[];

/* ---------- what goes back to the app ---------- */
const saveFindings=()=>quiet||say({type:'findings',list:[...app.find.map(f=>({id:f.id,status:f.status,condition:f.issue||'',pain:f.pain||0,treatment:f.treat||'',at:f.saved===null?null:f.at.toArray().map(v=>+v.toFixed(4))})),...kept]});
let sent={};const tell=m=>{const j=JSON.stringify(m.list);if(sent[m.type]===j)return;sent[m.type]=j;if(!quiet)say(m)};
hook.listed=()=>{tell({type:'exercises',list:[...P.list.map(id=>{const x=ALL.find(a=>a.id===id);return{exerciseId:id,name:x.name,...(({sets,reps,holdSeconds,perDay})=>({sets,reps,hold:holdSeconds,perDay}))(given(x))}}),...keptE]});tell({type:'treatments',list:[...Q.list.map(t=>({...t,name:TREATS.find(x=>x.id===t.id).name})),...keptT]})};

/* what a treatment used up, in the app's words, by the same key as the app's treatmentKey(). Nothing until the app has said */
const useKey=t=>[t.id,t.area,t.side,t.place,t.part].map(v=>v??'').join('|'),esc=s=>s.replace(/[&<>"]/g,c=>`&#${c.charCodeAt(0)};`);
const uses=(t,i)=>{const u=used?.[useKey(t)];return used&&(u||edit)?`<button class="use" data-u="${i}" ${edit?'':'disabled'}>${u?esc(u):'Add supplies'}</button>`:''};

/* what the patient had last time and does not have now: offered one by one, never added by itself */
const hintE=()=>edit?last.exercises.filter(e=>!P.list.includes(e.exerciseId)&&ALL.some(a=>a.id===e.exerciseId&&a.def)):[];
const hintT=()=>edit?last.treatments.filter(t=>TREATS.some(x=>x.id===t.id)&&!Q.list.some(q=>useKey(q)===useKey(t))):[];
const hints=(l,k,text)=>l.length?`<h4>From last time, ${esc(last.title)}</h4>`+l.map((h,i)=>`<button class="line hint" data-${k}="${i}" aria-label="Add ${esc(h.name)}">${art(h.exerciseId||h.id)}<span><b>${esc(h.name)}</b><small>${esc(text(h))}${k==='ht'?hook.safeTag(h):''}</small></span><em>Add</em></button>`).join(''):'';

/* whether a treatment suits this patient, in the app's words. Nothing until the app has said */
let safety=null;
hook.safe=t=>{const m=safety?.at[t.id],i=m?.[`${t.area||t.near}|${t.side}`];return i==null?null:{level:safety.texts[i][0],text:safety.texts[i][1]}};
hook.safeTag=t=>{const s=hook.safe(t);return s?.level==='avoid'?'<small class="stop">Do not use</small>':s?.level==='care'?'<small class="care">Take care</small>':''};
hook.safeBox=t=>{const s=hook.safe(t);return s?`<div class="safe ${s.level}"><span>${esc(s.text)}</span>${s.level==='unknown'&&edit?`<button data-health="${esc(JSON.stringify({id:t.id,name:t.name,area:t.area||t.near,side:t.side}))}">Check</button>`:''}</div>`:''};

/* ---------- the card on the chart ---------- */
const CH='<svg class="ch" viewBox="0 0 24 24"><path d="M7 14l5-5 5 5" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg>';
const BODY='<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="4.5" r="2"/><path d="M4 9.5c3 1 5 1.300 8 1.300s5-.3 8-1.300M12 10.800v3.700M12 14.500L8 21M12 14.500L16 21"/></svg>';
const CAL='<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="4" y="5.500" width="16" height="14.500" rx="3"/><path d="M4 10h16M8.500 3.500v3.500M15.500 3.500v3.500"/></svg>';
const SEND='<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M12 15V4M8 7.500L12 3.500l4 4M6 11.500v7A1.500 1.500 0 0 0 7.500 20h9a1.500 1.500 0 0 0 1.500-1.500v-7"/></svg>';
const X='<svg viewBox="0 0 24 24"><path d="M7 7l10 10M17 7L7 17" stroke="currentColor" stroke-width="2" stroke-linecap="round"/></svg>';
const changed=()=>{app.paint();app.tags();hook.card();saveFindings()};
/* the card keeps its place, so several can be taken in a row */
const took=()=>{const y=$('#card').scrollTop;hook.listed();hook.card();$('#card').scrollTop=y};
/* a tapped part becomes a finding with the first thing said about it */
const make=f=>{if(app.find.includes(f))return f;f.status??='affected';f.issue??='';f.pain??=0;app.find.push(f);return f};
hook.card=()=>{const K=$('#card');if(!K)return;const f=app.sel;K.scrollTop=0;
 if(!f){const F=app.find,line=(k,i,b,s,e='',pic='')=>`<button class="line" data-${k}="${i}">${pic}<span><b>${b}</b>${s?`<small>${s}</small>`:''}</span>${e}</button>`;
  const n=(l,w)=>l.length?`${l.length} ${w}${l.length>1?'s':''}`:'',sum=[n(F,'finding'),n(P.list,'exercise'),n(Q.list,'treatment')].filter(Boolean).join(', ');
  K.innerHTML=`<div class="top"><h2>${title||'This session'}</h2><button class="nm">${P.list[0]||Q.list[0]?art(P.list[0]||Q.list[0].id):`<i class="art none">${BODY}</i>`}<span><b>${title||'This session'}${CH}</b><small>${sum||(hintE().length+hintT().length?'See what they had last time':edit?'Tap the body to add a finding':'Nothing recorded')}</small></span></button>${choose?`<button class="ico" id="other" aria-label="Change session">${CAL}</button>`:''}${send&&sum.match(/exer|treat/)?`<button class="ico put" id="send" aria-label="Send to the patient">${SEND}</button>`:''}</div>
  <div class="sec"><h3>Findings</h3></div>${F.map((f,i)=>line('f',i,label(S.byId.get(f.id)),[f.issue,f.pain?`Pain ${f.pain} of 10`:'',f.treat].filter(Boolean).join(' · '),`<em class="${f.status==='resolved'?'ok':f.status==='improving'?'':'bad'}">${STATUS[f.status]}</em>`)).join('')}${edit||!F.length?`<p class="note">${edit?'Tap a muscle, bone, ligament or nerve to add one.':'Nothing recorded.'}</p>`:''}
  <div class="sec"><h3>Exercises</h3>${edit?'<button data-go="exercise">Add</button>':''}</div>${P.list.map((id,i)=>line('e',i,ALL.find(x=>x.id===id).name,dose(ALL.find(x=>x.id===id)),'',art(id))).join('')||(hintE().length?'':'<p class="note">None yet.</p>')}${hints(hintE(),'he',h=>h.text)}
  <div class="sec"><h3>Treatments</h3>${edit?'<button data-go="treat">Add</button>':''}</div>${Q.list.map((t,i)=>line('t',i,TREATS.find(x=>x.id===t.id).name,where(t)+hook.safeTag(t),'',art(t.id))+uses(t,i)).join('')||(hintT().length?'':'<p class="note">None yet.</p>')}${hints(hintT(),'ht',where)}`;
  const snd=$('#send');if(snd)snd.onclick=()=>say({type:'send'});const oth=$('#other');if(oth)oth.onclick=()=>say({type:'sessions'});K.querySelectorAll('[data-f]').forEach(b=>b.onclick=()=>app.choose(F[+b.dataset.f]));
  K.querySelectorAll('[data-e]').forEach(b=>b.onclick=()=>{const id=P.list[+b.dataset.e];P.tab='plan';setMode('exercise');rows();open(id)});
  K.querySelectorAll('[data-t]').forEach(b=>b.onclick=()=>{const t=Q.list[+b.dataset.t];Q.tab='plan';setMode('treat');T.openGiven(t)});
  K.querySelectorAll('[data-he]').forEach(b=>b.onclick=()=>{const e=hintE()[+b.dataset.he];P.list.push(e.exerciseId);P.dose.set(e.exerciseId,{sets:e.sets,reps:e.reps,holdSeconds:e.hold||0,perDay:e.perDay||1});took()});
  K.querySelectorAll('[data-ht]').forEach(b=>b.onclick=()=>{Q.list.push({...hintT()[+b.dataset.ht]});took()});
  K.querySelectorAll('[data-u]').forEach(b=>b.onclick=()=>say({type:'supplies',list:[Q.list[+b.dataset.u]]}));
  K.querySelectorAll('[data-go]').forEach(b=>b.onclick=()=>{goTo(b.dataset.go,true)});return}
 const p=S.byId.get(f.id),treat=app.mode==='treat',o=app.opts()[treat?'treatments':'issues'][p.k]||[],now=treat?f.treat:f.issue,all=now&&!o.includes(now)?[now,...o]:o,has=app.find.includes(f);
 const g=(app.sideOf(p)+low(app.group(p))).replace(/^./,c=>c.toUpperCase());
 K.innerHTML=`<div class="top"><button class="grp" title="Show the whole group">${g}</button><button class="nm"><span><b>${app.pickG?`${g}, whole group`:label(p)}${CH}</b><small>${[now||(treat?'What you are doing':'What is wrong?'),has&&f.pain&&!treat?`pain ${f.pain} of 10`:'',has?STATUS[f.status].toLowerCase():''].filter(Boolean).join(', ')}</small></span></button><button class="x" aria-label="Close">${X}</button></div><h2>${app.pickG?`${g}, whole group`:label(p)}</h2>
 <div class="seg wide" role="group" aria-label="Issue or treatment"><button data-m="issue" class="${treat?'':'on'}">Issue</button><button data-m="treat" class="${treat?'on':''}">Treatment</button></div>
 <h3>${treat?'What you are doing':'What is wrong'}</h3>${edit?`<div class="pick">${all.map(x=>`<button data-i="${x}" class="${x===now?'on':''}">${x}</button>`).join('')}</div>`:`<p>${now||'Not recorded'}</p>`}
 ${has&&!treat?`<h3>Pain <span id="pv">${f.pain||0}</span> of 10</h3>${edit?`<input id="pain" type="range" min="0" max="10" value="${f.pain||0}" aria-label="Pain out of 10"><div class="seg wide" role="group" aria-label="Status">${Object.entries(STATUS).map(([k,n])=>`<button data-s="${k}" class="${f.status===k?'on':''}">${n}</button>`).join('')}</div>`:''}`:''}
 ${has&&edit?'<button class="clear">Remove finding</button>':''}`;
 K.querySelector('.x').onclick=()=>app.choose(null);K.querySelector('.grp').onclick=()=>app.pickGroup();
 K.querySelectorAll('[data-m]').forEach(b=>b.onclick=()=>app.setMode(b.dataset.m));
 K.querySelectorAll('[data-i]').forEach(b=>b.onclick=()=>{make(f);const k=treat?'treat':'issue';f[k]=f[k]===b.dataset.i?'':b.dataset.i;changed()});
 K.querySelectorAll('[data-s]').forEach(b=>b.onclick=()=>{f.status=b.dataset.s;changed()});
 const q=$('#pain');if(q){fill(q);q.oninput=()=>{f.pain=+q.value;fill(q);$('#pv').textContent=q.value};q.onchange=saveFindings}
 const c=K.querySelector('.clear');if(c)c.onclick=()=>{app.find.splice(app.find.indexOf(f),1);app.choose(null);app.tags();saveFindings()}};

/* ---------- room for the panels: the body stays in the middle of what is left ---------- */
let busy=false;
const box=s=>{const e=$(s),r=e?.getBoundingClientRect();return r&&r.width?r:null};
const room=()=>{const w=innerWidth,h=innerHeight,show=document.body.hasAttribute('data-show'),phone=mq.matches,I=box(hook.mode==='chart'?'#card':'#info'),L=box('#list'),B=box('#bar'),H=box('header'),p={l:0,t:0,r:0,b:0};
 if(show){p.t=phone?60:16;p.b=h-($('.say')?.offsetTop??B?.top??h);return p}
 p.t=H?H.bottom:0;if(phone){document.documentElement.style.setProperty('--bh',(B?B.height:0)+'px');const J=box(hook.mode==='chart'?'#card':'#info');const low=h<=500,wide=low&&document.body.hasAttribute('data-more');if(wide){p.r=w-(B||J||{left:w}).left;return p}p.b=Math.max(J?h-J.top:0,B?h-B.top:0);return p}
 p.r=I?w-I.left:0;p.b=B?h-B.top:0;return p};
/* the body glides to its new place: what is worked out in this turn sees the place it ends in */
let goal=null,glide=0;const calm=()=>document.body.hasAttribute('data-lite')||matchMedia('(prefers-reduced-motion:reduce)').matches;
const mark=()=>{const m=$('#modes'),b=m.querySelector('.on');if(b?.offsetWidth){m.style.setProperty('--x',b.offsetLeft+'px');m.style.setProperty('--w',b.offsetWidth+'px')}};
const drift=from=>{const id=++glide,t0=performance.now(),e={...goal};queueMicrotask(()=>{if(id!==glide)return;Object.assign(PAD,from);const go=t=>{if(id!==glide)return;const k=Math.min(1,(t-t0)/340),q=1-(1-k)**3;for(const c of'ltrb')PAD[c]=from[c]+(e[c]-from[c])*q;S.redraw();if(k<1)requestAnimationFrame(go)};requestAnimationFrame(go)})};
/* the card in the patient's page, and the way between it and the full screen */
let mini=null,going=0;
hook.pads=()=>{mark();if(mini||going)return false;const p=room();if('ltrb'.split('').every(k=>Math.abs(p[k]-(goal??PAD)[k])<1))return false;const from={...PAD},first=!goal;goal=p;Object.assign(PAD,p);if(!first&&!calm())drift(from);const r=document.documentElement.style;r.setProperty('--l',p.l+'px');r.setProperty('--b',p.b+'px');S.redraw();return true};
const refit=()=>{const at={...PAD};if(goal)Object.assign(PAD,goal);hook.ease=calm()?0:340;hook.mode==='chart'?app.size():hook.size?.();hook.ease=0;Object.assign(PAD,at)};
let due=0;const fitted=()=>{if(busy||!hook.pads())return;clearTimeout(due);due=setTimeout(refit,30)};
const ro=new ResizeObserver(fitted);['#stage','#card','#info','#bar','#list'].forEach(s=>ro.observe($(s)));

/* ---------- phone: how the body is drawn sits behind one button ---------- */
const mq=matchMedia('(max-width:820px),(max-height:500px)'),place=()=>{if(mq.matches){$('#rail').prepend($('#looks'));$('#rail').append($('#layB'),$('#credit'));$('#stage').append($('#modes'));$('#libB').before($('#figB'),$('#lensB'))}else{$('#viewB').before($('#modes'),$('#looks'),$('#lensB'));$('#stage').append($('#layB'),$('#credit'))}};mq.addEventListener('change',place);place();
/* the small player grows into the whole one, and goes back into itself */
const has=()=>document.body.hasAttribute('data-more'),EASE='cubic-bezier(.32,.72,0,1)';let runs=[],closing=false;
const parts=()=>hook.mode==='chart'?[$('#card')]:[$('#bar'),$('#info')];
const stop=()=>{runs.forEach(a=>a.cancel());runs=[];busy=closing=false};
const slide=(a,b,done)=>{busy=true;runs=parts().map(e=>e.animate([{transform:`translateY(${a}px)`},{transform:`translateY(${b}px)`}],{duration:360,easing:EASE,fill:'both'}));runs[0].onfinish=()=>{stop();done?.();fitted()}};
const more=(v=!has(),quick=false,from=0)=>{const set=q=>document.body.toggleAttribute('data-more',q),top=()=>parts()[0].getBoundingClientRect().top;
 if(v===has()&&!closing&&!from)return;if(!v&&closing&&!quick)return;stop();if(!mq.matches||quick||calm()){set(v);return}
 if(v){const y=has()?null:top();set(true);const d=y===null?from:y-top();if(hook.pads())refit();T.Q.on&&T.step();slide(d,0);return}
 const y=top();set(false);const d=top()-y;if(hook.pads())refit();set(true);closing=true;slide(from,d,()=>set(false));closing=true};
let shut=null;const openList=v=>{const L=$('#list');shut?.cancel();shut=null;if(!v&&L.hasAttribute('data-open')&&mq.matches&&!calm()){shut=L.animate([{transform:'none'},{transform:'translateY(100%)'}],{duration:300,easing:EASE,fill:'both'});shut.onfinish=()=>{L.toggleAttribute('data-open',false);shut?.cancel();shut=null};return}L.toggleAttribute('data-open',v);if(v){view(false);if(mq.matches)more(false);L.querySelector('.row.on')?.scrollIntoView({block:'center'})}};
/* on a phone the details close whenever something else is picked */
const tidy=()=>{view(false);openList(false);if(mq.matches)more(false)};
const view=v=>{$('#rail').toggleAttribute('data-open',v);$('#viewB').setAttribute('aria-expanded',v);if(v&&mq.matches)more(false)};
$('#viewB').onclick=()=>view(!$('#rail').hasAttribute('data-open'));
$('#gl').addEventListener('pointerdown',tidy,true);
/* to the exercises or treatments. With none in this session yet it opens on the list, at the place last marked on the body */
const RG={neck:'neck',neckc:'neck',shoulder:'shoulder',upback:'upperBack',elbow:'elbowWrist',forearm:'elbowWrist',hand:'elbowWrist',lowback:'lowBack',hip:'hip',thigh:'knee',ham:'knee',knee:'knee',calf:'ankleFoot',ankle:'ankleFoot',heel:'ankleFoot',foot:'ankleFoot'};
const goTo=(m,add)=>{const ex=m==='exercise',none=ex?!P.list.length:!Q.list.length,f=app.find.includes(app.sel)?app.sel:app.find.filter(f=>f.status!=='resolved').at(-1),pick=m!=='chart'&&edit&&(add||none);
 const side=f&&(f.at.x>.01?'L':'R'),a=pick&&f&&T.areaAt(f.at,side);tidy();if(pick)P.tab=Q.tab='all';if(ex&&a)P.reg=RG[a];setMode(m);
 if(ex){if($('#reg'))$('#reg').value=P.reg||'';rows();if(a&&none)open(ALL.find(x=>x.def&&x.region===P.reg)?.id||P.e.x.id)}else if(m==='treat'&&a){Q.side=side;T.open(Q.x.id,{area:a});T.bar()}
 if(pick)openList(true)};
$$('#modes button').forEach(b=>b.onclick=()=>goTo(b.dataset.mode));
$('#stage').addEventListener('click',e=>{const c=s=>e.target.closest(s);if(c('#bar .nm,#card .nm'))more();else if(c('#list .done'))openList(false);else if(c('#ls,#tls,#libB'))openList(!$('#list').hasAttribute('data-open'));else if(c('#list .nm'))openList(false);else if(c('#pt,#tsh')){more(false,true);tidy()}else if(c('#card .line:not(.hint),#card .x'))tidy();else if(c('[data-health]'))say({type:'health',list:[JSON.parse(c('[data-health]').dataset.health)]});else if(c('#out'))say({type:'back'})});
/* pull the player up, push it down */
{let y=null,d=0;for(const e of['#bar','#card'].map($)){
 e.addEventListener('touchstart',v=>{const t=v.target;d=0;y=!mq.matches||busy||t.closest('input,select,.pick')||(e.id==='card'&&e.scrollTop>4)?null:v.touches[0].clientY},{passive:true});
 e.addEventListener('touchmove',v=>{if(y===null)return;d=v.touches[0].clientY-y;if(!has()){if(d<-14){y=null;more(true)}return}if(d>6&&!calm()){v.preventDefault();for(const p of parts())p.style.transform=`translateY(${d}px)`}},{passive:false});
 const end=()=>{if(y===null)return;y=null;for(const p of parts())p.style.transform='';if(has()&&d>6)more(d<70,false,d)};e.addEventListener('touchend',end);e.addEventListener('touchcancel',end)}}
$('#layB').addEventListener('click',()=>view(false));
sliceBox({open:innerWidth>1180&&!mq.matches,redraw:T.step,reframe:()=>{if(hook.mode==='treat')T.shot(300)}});


/* ---------- the card grows into the full screen, and goes back into itself ---------- */
/* One body and one picture all the way: the box it is drawn in grows from its top left corner while the app
   moves that corner, so nothing is loaded, swapped or cropped on the way. Same curve as the app's. */
hook.picked=h=>{if(mini)say({type:'pick',part:h?{id:h.p.id,name:label(h.p),kind:['muscle','bone','ligament','cartilage','','nerve'][h.p.k]||'muscle',at:h.at?h.at.toArray().map(v=>+v.toFixed(4)):null}:null})};
const curve=x=>{let a=0,b=1;for(let i=0;i<22;i++){const u=(a+b)/2;3*u*(1-u)*(1-u)*.32+u*u*u<x?a=u:b=u}const u=(a+b)/2;return 3*u*(1-u)*(1-u)*.72+3*u*u*(1-u)+u*u*u};
const lerp=(a,b,k)=>a+(b-a)*k,trim=v=>{hook.mini=v;document.body.toggleAttribute('data-mini',v)},foot=()=>document.documentElement.style.setProperty('--boxh',BOX.h?BOX.h+'px':'100%');
/* to: the box, the room and the colours it ends with, read on every step because the controls may still change.
   off: said to the app, which waits for it, once the first pictures are really out. They are the slow ones */
const travel=(to,ms,whole,off,done)=>{const id=++going;let t0=performance.now();const C=S.C,w=BOX.w||innerWidth,h=BOX.h||innerHeight,pad={...PAD},f0=full,from={yaw:C.yaw,pitch:C.pitch,dist:C.dist,t:C.t.clone()};glide++;app.clearFly();hook.moves=true;
 const turn=whole==null?from.yaw:from.yaw+Math.atan2(Math.sin(whole-from.yaw),Math.cos(whole-from.yaw)),home=whole!=null||app.still,mid=V(0,.86,0),begun=app.still;
 const step=t=>{if(id!==going)return;const x=ms?Math.max(0,Math.min(1,(t-t0)/ms)):1,k=x<1?curve(x):1,e=to();
  BOX.w=lerp(w,e.w,k);BOX.h=lerp(h,e.h,k);for(const c of'ltrb')PAD[c]=lerp(pad[c],e.pad[c],k);full=lerp(f0,e.full,k);foot();tint();
  if(home){const d=S.fit();C.yaw=lerp(from.yaw,turn,k);if(whole!=null)C.pitch=lerp(from.pitch,.04,k);C.dist=begun?d:lerp(from.dist,d,k);C.t.lerpVectors(from.t,mid,k)}
  if(e.dress!=null&&x>=e.at)trim(e.dress);document.body.toggleAttribute('data-narrow',BOX.w<560);S.redraw();
  if(x<1)return requestAnimationFrame(step);if(home)app.home(true);hook.moves=false;done()};
 const wait=n=>{if(id!==going)return;if(n){S.redraw();return requestAnimationFrame(()=>wait(n-1))}t0=performance.now();off();step(t0)};wait(ms?3:0)};
/* what is on screen now, fading over what comes next */
const ghost=()=>{app.draw();const g=$('#gl'),c=document.createElement('canvas');c.width=g.width;c.height=g.height;c.getContext('2d').drawImage(g,0,0);c.className='ghost';g.after(c);c.animate([{opacity:1},{opacity:0}],{duration:200,easing:'ease-out',fill:'both'}).onfinish=()=>c.remove()};
/* CARD: the size of the page while it fills just the card. When the page is that size already (Back pressed before it had grown), all of it is the card */
let CARD=null;const inCard=()=>!!CARD&&Math.abs(innerWidth-CARD.w)<2&&Math.abs(innerHeight-CARD.h)<2;
const share=o=>inCard()?{w:innerWidth,h:innerHeight}:({w:o.w?o.w*innerWidth:innerWidth,h:o.h?o.h*innerHeight:innerHeight});
new ResizeObserver(()=>{if(!mini||going)return;Object.assign(BOX,mini.w?share(mini):{w:0,h:0});foot();app.size()}).observe($('#stage'));

/* ---------- what the app can ask for ---------- */
const col=h=>[1,3,5].map(i=>parseInt(h.slice(i,i+2),16)/255);
const spot=p=>{const c=V(...p.c),q=V();let b=null,d=1e9;for(let i=0;i<p.vc;i+=Math.max(1,p.vc>>9)){S.vert(p,i,q);const e=q.distanceToSquared(c)-Math.abs(q.z)*.002;if(e<d){d=e;b=q.clone()}}return b||c};
const finding=f=>{const p=S.byId.get(f.id);if(!p)return null;const at=f.at?V(...f.at):spot(p);return{id:f.id,at,saved:f.at??null,r:.03,wide:p.k!==0,sev:f.status==='affected'?0:1,status:f.status||'affected',issue:f.condition||'',pain:f.pain||0,treat:f.treatment||'',name:app.nice(p),dist:1.7,yaw:Math.atan2(at.x*1.4,at.z||.001),pitch:.08}};
const mix=(a,b,k)=>a.map((v,i)=>v+(b[i]-v)*k);let look=null,hue=null,now0=true,wash=0,full=1;
/* the stage takes the colour of what is on it; plain when that is only the chart */
const ground=(c,plain)=>{const lit=col(look.panel)[0]>.5,h=col(c),k=plain?.1:lit?.34:.07;return[mix(col(look.top),lit?mix([1,1,1],h,plain?0:.12):h,lit?.6:plain?.1:.13),mix(col(look.bottom),h,k)]};
/* full: 0 in the card, which has its own colours, 1 in the full screen */
const lit=()=>{const at=wash&&wash.at||ground(hue||look.accent||'#3155e0',now0);return full===1||!look.cardTop?at:[mix(col(look.cardTop),at[0],full),mix(col(look.cardBottom),at[1],full)]};
const tint=()=>{if(look)tintGround(...lit())};
hook.tone=c=>{const plain=!c;now0=plain;hue=c||look?.accent||'#3155e0';document.documentElement.style.setProperty('--hue',hue);if(!look)return;const to=ground(hue,plain),from=wash&&wash.at||to,w=wash={at:from},t0=performance.now();const go=t=>{if(w!==wash)return;const q=calm()?1:Math.min(1,(t-t0)/450);w.at=to.map((v,i)=>mix(from[i],v,q));tint();if(q<1)requestAnimationFrame(go)};go(t0)};
window.body={
 theme(t){const r=document.documentElement.style;for(const k in t)if(k!=='top'&&k!=='bottom')r.setProperty('--'+k,t[k]);r.colorScheme=col(t.panel)[0]<.5?'dark':'light';r.setProperty('--veil',t.panel+'99');look=t;if(now0)hue=t.accent||'#3155e0';wash=0;setGround(lit())},
 /* full screen on a phone: room for the status bar, and its own back and session buttons */
 frame(o){const r=document.documentElement.style;document.body.toggleAttribute('data-lite',!!o.lite);r.setProperty('--st',(o.top||0)+'px');r.setProperty('--sb',(o.bottom||0)+'px');choose=!!o.own;send=!!o.send;$('#out').hidden=!o.own;hook.card();fitted()},
 /* what the patient had last time: {title, exercises, treatments} */
 suggest(o){last=o;if(!app.sel)hook.card()},
 /* whether each treatment suits this patient: {texts: [[level, text]], at: {treatment: {'area|side': index}}} */
 safety(o){safety=o;if(!app.sel)hook.card();if(hook.mode==='treat'){T.rows();T.info()}},
 /* what each treatment used up: {key: text} */
 supplies(o){used=o;if(!app.sel)hook.card()},
 /* the card in the patient's page: only the body and its findings. w and h: the part of the page it fills, when that is not all of it */
 mini(o){mini=o;going=0;hook.moves=false;glide++;goal=null;trim(true);const b=o.w?share(o):{w:0,h:0};Object.assign(BOX,b);Object.assign(PAD,{l:0,r:0,t:o.t||0,b:o.b||0});full=0;foot();tint();app.size()},
 /* asked just before the app gives the page the whole screen. The picture holds still until it has, then grows with it */
 grow(o){if(!mini)return;hook.moves=true;const m=mini,w=innerWidth,h=innerHeight,t0=performance.now();mini=null;CARD=m.w?null:{w,h};const id=++going;BOX.w=BOX.w||w;BOX.h=BOX.h||h;app.choose(null);
  const go=()=>{if(id!==going)return;if(!m.w&&innerWidth===w&&innerHeight===h&&performance.now()-t0<600)return requestAnimationFrame(go);
   travel(()=>({w:innerWidth,h:innerHeight,pad:room(),full:1,dress:false,at:.4}),o.ms,null,()=>say({type:'grown'}),()=>{going=0;BOX.w=BOX.h=0;goal={...PAD};const r=document.documentElement.style;r.setProperty('--l',PAD.l+'px');r.setProperty('--b',PAD.b+'px');app.size();fitted()})};go()},
 /* back into the card: the whole body again, from the side it was nearly facing */
 shrink(o){if(mini)return;going=going||1;const chart=hook.mode==='chart',swap=!chart||document.body.hasAttribute('data-show');if(swap)ghost();trim(true);stop();document.body.toggleAttribute('data-more',false);document.body.toggleAttribute('data-show',false);$('#list').toggleAttribute('data-open',false);view(false);if(!chart)setMode('chart');app.choose(null);/* the card has no switches for these, so nothing chosen here may stay behind in it */app.setLayer(0);app.setMode('issue');nerves.on=null;if(dress.lens)dress.look(false);
  const C=S.C,back=Math.cos(C.yaw)<0,look=app.look;
  /* an exercise or treatment was seen from close by: it fades into the whole body, which then goes back */
  if(swap){app.clearFly();glide++;Object.assign(PAD,room());C.yaw=back?Math.PI:0;C.pitch=.04;C.dist=S.fit();C.t.set(0,.86,0)}
  travel(()=>({...share(o),pad:{l:0,r:0,t:o.t||0,b:o.b||0},full:0}),o.ms,back?Math.PI:0,()=>say({type:'faced',back,look}),()=>{going=0;goal=null;mini=o.whole?{t:o.t,b:o.b,w:o.w,h:o.h}:{t:o.t,b:o.b};if(o.whole)return;if(inCard()||innerWidth<=BOX.w+1&&innerHeight<=BOX.h+1){BOX.w=BOX.h=0;foot();app.size()}})},
 findings(l){const keep=app.sel?.id,q=quiet;quiet=true;app.find.length=0;for(const f of l.slice(0,8)){const x=finding(f);if(x)app.find.push(x)}app.paint();app.tags();if(keep)app.choose(app.find.find(f=>f.id===keep)||app.sel,false);quiet=q},
 select(id){const f=app.find.find(f=>f.id===id);if(f)return app.choose(f);const p=S.byId.get(id);if(!p)return app.choose(null);const at=spot(p);app.choose({id,at,r:.03,sev:1,name:app.nice(p),dist:1.7,yaw:Math.atan2(at.x*1.4,at.z||.001),pitch:.08})},
 clear(){app.choose(null)},
 look(l){app.setLook(l)},
 /* the dressed person in exercises and treatments, or the anatomy; kept on this device */
 figure(o){if(o.person!==undefined&&o.person!==dress.person)dress.figure(o.person,o.quick)},
 view(v){app.view(v)},
 /* one session: its findings, exercises and treatments */
 session(o){quiet=true;edit=P.edit=Q.edit=o.edit!==false;title=o.title||'';
  app.find.length=0;kept=[];keptE=[];keptT=(o.treatments||[]).filter(t=>!TREATS.some(x=>x.id===t.id));
  for(const f of o.findings||[]){const x=finding(f);x?app.find.push(x):kept.push(f)}
  P.list=[];P.dose.clear();for(const e of o.exercises||[]){if(!ALL.some(a=>a.id===e.exerciseId&&a.def)){keptE.push(e);continue}P.list.push(e.exerciseId);P.dose.set(e.exerciseId,{sets:e.sets,reps:e.reps,holdSeconds:e.hold||0,perDay:e.perDay||1})}
  Q.list=(o.treatments||[]).filter(t=>TREATS.some(x=>x.id===t.id));
  app.choose(null);app.tags();if(hook.mode==='exercise'){rows();if(P.e){info();bar()}}if(hook.mode==='treat'){T.rows();T.info()}
  sent={};hook.listed();quiet=false},
};
document.addEventListener('contextmenu',e=>e.preventDefault());
document.addEventListener('keydown',e=>{if(e.key==='Escape')($('#show')&&document.body.hasAttribute('data-show')?$('#back'):$('#card .x'))?.click()});
document.addEventListener('visibilitychange',()=>{if(!document.hidden)S.redraw()});
hook.card();hook.pads();app.view('front');
say({type:'ready',treatments:TREATS.map(t=>({id:t.id,name:t.name,group:GROUPS[t.g],area:t.area})),areas:Object.entries(AREAS).map(([id,a])=>({id,name:a[0]}))});
}catch(e){console.error(e);say({type:'error',message:String(e?.message||e)})}
