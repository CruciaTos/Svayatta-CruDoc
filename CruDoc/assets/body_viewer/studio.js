/* The full-screen 3D body: the chart, the exercises and the treatments, with what belongs to one session.
   The app keeps the records. It calls window.body, and hears back through say(). Only ids, doses,
   positions and the physio's picks cross over, never who the patient is. */
const say=m=>window.flutter_inappwebview?.callHandler?window.flutter_inappwebview.callHandler('body',JSON.stringify(m)):(window.said??=[]).push(m);
try{
const {hook,app,stage3:S,PAD,setGround}=await import('./app.js');
const {setMode,P,open,rows,info,bar,ALL,dose,given}=await import('./play.js');
const T=await import('./treat.js');
const {sliceBox}=await import('./slice.js');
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
const hints=(l,k,text)=>l.length?`<h4>From last time, ${esc(last.title)}</h4>`+l.map((h,i)=>`<button class="line hint" data-${k}="${i}" aria-label="Add ${esc(h.name)}"><span><b>${esc(h.name)}</b><small>${esc(text(h))}${k==='ht'?hook.safeTag(h):''}</small></span><em>Add</em></button>`).join(''):'';

/* whether a treatment suits this patient, in the app's words. Nothing until the app has said */
let safety=null;
hook.safe=t=>{const m=safety?.at[t.id],i=m?.[`${t.area||t.near}|${t.side}`];return i==null?null:{level:safety.texts[i][0],text:safety.texts[i][1]}};
hook.safeTag=t=>{const s=hook.safe(t);return s?.level==='avoid'?'<small class="stop">Do not use</small>':s?.level==='care'?'<small class="care">Take care</small>':''};
hook.safeBox=t=>{const s=hook.safe(t);return s?`<div class="safe ${s.level}">${esc(s.text)}${s.level==='unknown'&&edit?'<button data-health>Check now</button>':''}</div>`:''};

/* ---------- the card on the chart ---------- */
const CH='<svg class="ch" viewBox="0 0 24 24"><path d="M7 14l5-5 5 5" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg>';
const X='<svg viewBox="0 0 24 24"><path d="M7 7l10 10M17 7L7 17" stroke="currentColor" stroke-width="2" stroke-linecap="round"/></svg>';
const changed=()=>{app.paint();app.tags();hook.card();saveFindings()};
/* the card keeps its place, so several can be taken in a row */
const took=()=>{const y=$('#card').scrollTop;hook.listed();hook.card();$('#card').scrollTop=y};
/* a tapped part becomes a finding with the first thing said about it */
const make=f=>{if(app.find.includes(f))return f;f.status??='affected';f.issue??='';f.pain??=0;app.find.push(f);return f};
hook.card=()=>{const K=$('#card');if(!K)return;const f=app.sel;K.scrollTop=0;
 if(!f){const F=app.find,line=(k,i,b,s,e='')=>`<button class="line" data-${k}="${i}"><span><b>${b}</b>${s?`<small>${s}</small>`:''}</span>${e}</button>`;
  const n=(l,w)=>l.length?`${l.length} ${w}${l.length>1?'s':''}`:'',sum=[n(F,'finding'),n(P.list,'exercise'),n(Q.list,'treatment')].filter(Boolean).join(', ');
  K.innerHTML=`<div class="top"><h2>${title||'This session'}</h2><button class="nm"><b>${title||'This session'}${CH}</b><small>${sum||(hintE().length+hintT().length?'See what they had last time':edit?'Tap the body to add a finding':'Nothing recorded')}</small></button>${send&&sum.match(/exer|treat/)?'<button class="go" id="send">Send</button>':''}${choose?'<button class="go" id="other">Change</button>':''}</div>
  <div class="sec"><h3>Findings</h3></div>${F.map((f,i)=>line('f',i,label(S.byId.get(f.id)),[f.issue,f.pain?`Pain ${f.pain} of 10`:'',f.treat].filter(Boolean).join(' · '),`<em class="${f.status==='resolved'?'ok':f.status==='improving'?'':'bad'}">${STATUS[f.status]}</em>`)).join('')}${edit||!F.length?`<p class="note">${edit?'Tap a muscle, bone, ligament or nerve to add one.':'Nothing recorded.'}</p>`:''}
  <div class="sec"><h3>Exercises</h3>${edit?'<button data-go="exercise">Add</button>':''}</div>${P.list.map((id,i)=>line('e',i,ALL.find(x=>x.id===id).name,dose(ALL.find(x=>x.id===id)))).join('')||(hintE().length?'':'<p class="note">None yet.</p>')}${hints(hintE(),'he',h=>h.text)}
  <div class="sec"><h3>Treatments</h3>${edit?'<button data-go="treat">Add</button>':''}</div>${Q.list.map((t,i)=>line('t',i,TREATS.find(x=>x.id===t.id).name,where(t)+hook.safeTag(t))+uses(t,i)).join('')||(hintT().length?'':'<p class="note">None yet.</p>')}${hints(hintT(),'ht',where)}`;
  const snd=$('#send');if(snd)snd.onclick=()=>say({type:'send'});const oth=$('#other');if(oth)oth.onclick=()=>say({type:'sessions'});K.querySelectorAll('[data-f]').forEach(b=>b.onclick=()=>app.choose(F[+b.dataset.f]));
  K.querySelectorAll('[data-e]').forEach(b=>b.onclick=()=>{const id=P.list[+b.dataset.e];P.tab='plan';setMode('exercise');rows();open(id)});
  K.querySelectorAll('[data-t]').forEach(b=>b.onclick=()=>{const t=Q.list[+b.dataset.t];Q.tab='plan';setMode('treat');T.openGiven(t)});
  K.querySelectorAll('[data-he]').forEach(b=>b.onclick=()=>{const e=hintE()[+b.dataset.he];P.list.push(e.exerciseId);P.dose.set(e.exerciseId,{sets:e.sets,reps:e.reps,holdSeconds:e.hold||0,perDay:e.perDay||1});took()});
  K.querySelectorAll('[data-ht]').forEach(b=>b.onclick=()=>{Q.list.push({...hintT()[+b.dataset.ht]});took()});
  K.querySelectorAll('[data-u]').forEach(b=>b.onclick=()=>say({type:'supplies',list:[Q.list[+b.dataset.u]]}));
  K.querySelectorAll('[data-go]').forEach(b=>b.onclick=()=>{P.tab=Q.tab='all';setMode(b.dataset.go);if(b.dataset.go==='exercise')rows();openList(true)});return}
 const p=S.byId.get(f.id),treat=app.mode==='treat',o=app.opts()[treat?'treatments':'issues'][p.k]||[],now=treat?f.treat:f.issue,all=now&&!o.includes(now)?[now,...o]:o,has=app.find.includes(f);
 const g=(app.sideOf(p)+low(app.group(p))).replace(/^./,c=>c.toUpperCase());
 K.innerHTML=`<div class="top"><button class="grp" title="Show the whole group">${g}</button><button class="nm"><b>${app.pickG?`${g}, whole group`:label(p)}${CH}</b><small>${[now||(treat?'What you are doing':'What is wrong?'),has&&f.pain&&!treat?`pain ${f.pain} of 10`:'',has?STATUS[f.status].toLowerCase():''].filter(Boolean).join(', ')}</small></button><button class="x" aria-label="Close">${X}</button></div><h2>${app.pickG?`${g}, whole group`:label(p)}</h2>
 <div class="seg wide" role="group" aria-label="Issue or treatment"><button data-m="issue" class="${treat?'':'on'}">Issue</button><button data-m="treat" class="${treat?'on':''}">Treatment</button></div>
 <h3>${treat?'What you are doing':'What is wrong'}</h3>${edit?`<div class="pick">${all.map(x=>`<button data-i="${x}" class="${x===now?'on':''}">${x}</button>`).join('')}</div>`:`<p>${now||'Not recorded'}</p>`}
 ${has&&!treat?`<h3>Pain <span id="pv">${f.pain||0}</span> of 10</h3>${edit?`<input id="pain" type="range" min="0" max="10" value="${f.pain||0}" aria-label="Pain out of 10"><div class="seg wide" role="group" aria-label="Status">${Object.entries(STATUS).map(([k,n])=>`<button data-s="${k}" class="${f.status===k?'on':''}">${n}</button>`).join('')}</div>`:''}`:''}
 ${has&&edit?'<button class="clear">Remove finding</button>':''}`;
 K.querySelector('.x').onclick=()=>app.choose(null);K.querySelector('.grp').onclick=()=>app.pickGroup();
 K.querySelectorAll('[data-m]').forEach(b=>b.onclick=()=>app.setMode(b.dataset.m));
 K.querySelectorAll('[data-i]').forEach(b=>b.onclick=()=>{make(f);const k=treat?'treat':'issue';f[k]=f[k]===b.dataset.i?'':b.dataset.i;changed()});
 K.querySelectorAll('[data-s]').forEach(b=>b.onclick=()=>{f.status=b.dataset.s;changed()});
 const q=$('#pain');if(q){q.oninput=()=>{f.pain=+q.value;$('#pv').textContent=q.value};q.onchange=saveFindings}
 const c=K.querySelector('.clear');if(c)c.onclick=()=>{app.find.splice(app.find.indexOf(f),1);app.choose(null);app.tags();saveFindings()}};

/* ---------- room for the panels: the body stays in the middle of what is left ---------- */
const box=s=>{const e=$(s),r=e?.getBoundingClientRect();return r&&r.width?r:null};
const room=()=>{const w=innerWidth,h=innerHeight,show=document.body.hasAttribute('data-show'),phone=mq.matches,I=box(hook.mode==='chart'?'#card':'#info'),L=box('#list'),B=box('#bar'),H=box('header'),p={l:0,t:0,r:0,b:0};
 if(show){p.t=phone?60:16;p.b=h-(box('.say')||B||{top:h}).top;return p}
 p.t=H?H.bottom:0;if(phone){document.documentElement.style.setProperty('--bh',(B?h-B.top:0)+'px');const J=box(hook.mode==='chart'?'#card':'#info');p.b=Math.max(J?h-J.top:0,B?h-B.top:0);return p}
 p.r=I?w-I.left:0;p.b=B?h-B.top:0;return p};
hook.pads=()=>{const p=room();if('ltrb'.split('').every(k=>Math.abs(p[k]-PAD[k])<1))return false;Object.assign(PAD,p);const r=document.documentElement.style;r.setProperty('--l',p.l+'px');r.setProperty('--b',p.b+'px');S.redraw();return true};
let due=0;const fitted=()=>{if(!hook.pads())return;clearTimeout(due);due=setTimeout(()=>{hook.mode==='chart'?app.size():hook.size?.()},30)};
const ro=new ResizeObserver(fitted);['#stage','#card','#info','#bar','#list'].forEach(s=>ro.observe($(s)));

/* ---------- phone: how the body is drawn sits behind one button ---------- */
const mq=matchMedia('(max-width:820px),(max-height:500px)'),place=()=>{mq.matches?$('#rail').prepend($('#looks')):$('#viewB').before($('#looks'))};mq.addEventListener('change',place);place();
const more=v=>document.body.toggleAttribute('data-more',v);
const openList=v=>{const L=$('#list');L.toggleAttribute('data-open',v);if(v){view(false);if(mq.matches)more(false);L.querySelector('.row.on')?.scrollIntoView({block:'center'})}};
/* on a phone the details close whenever something else is picked */
const tidy=()=>{view(false);openList(false);if(mq.matches)more(false)};
const view=v=>{$('#rail').toggleAttribute('data-open',v);$('#viewB').setAttribute('aria-expanded',v);if(v&&mq.matches)more(false)};
$('#viewB').onclick=()=>view(!$('#rail').hasAttribute('data-open'));
$('#gl').addEventListener('pointerdown',tidy,true);
$$('#modes button').forEach(b=>b.addEventListener('click',()=>{tidy();if(b.dataset.mode==='exercise')rows()}));
$('#stage').addEventListener('click',e=>{const c=s=>e.target.closest(s);if(c('#bar .nm,#card .nm'))more(!document.body.hasAttribute('data-more'));else if(c('#ls,#tls'))openList(!$('#list').hasAttribute('data-open'));else if(c('#list .nm'))openList(false);else if(c('#card .line:not(.hint),#card .x,#pt,#tsh'))tidy();else if(c('[data-health]'))say({type:'health'});else if(c('#out'))say({type:'back'})});
sliceBox({open:innerWidth>1180&&!mq.matches,redraw:T.step,reframe:()=>{if(hook.mode==='treat')T.shot(300)}});


/* ---------- what the app can ask for ---------- */
const col=h=>[1,3,5].map(i=>parseInt(h.slice(i,i+2),16)/255);
const spot=p=>{const c=V(...p.c),q=V();let b=null,d=1e9;for(let i=0;i<p.vc;i+=Math.max(1,p.vc>>9)){S.vert(p,i,q);const e=q.distanceToSquared(c)-Math.abs(q.z)*.002;if(e<d){d=e;b=q.clone()}}return b||c};
window.body={
 theme(t){const r=document.documentElement.style;for(const k in t)if(k!=='top'&&k!=='bottom')r.setProperty('--'+k,t[k]);r.colorScheme=col(t.panel)[0]<.5?'dark':'light';r.setProperty('--veil',t.panel+'99');setGround([col(t.top),col(t.bottom)])},
 /* full screen on a phone: room for the status bar, and its own back and session buttons */
 frame(o){const r=document.documentElement.style;r.setProperty('--st',(o.top||0)+'px');r.setProperty('--sb',(o.bottom||0)+'px');choose=!!o.own;send=!!o.send;$('#out').hidden=!o.own;hook.card();fitted()},
 /* what the patient had last time: {title, exercises, treatments} */
 suggest(o){last=o;if(!app.sel)hook.card()},
 /* whether each treatment suits this patient: {texts: [[level, text]], at: {treatment: {'area|side': index}}} */
 safety(o){safety=o;if(!app.sel)hook.card();if(hook.mode==='treat'){T.rows();T.info()}},
 /* what each treatment used up: {key: text} */
 supplies(o){used=o;if(!app.sel)hook.card()},
 /* one session: its findings, exercises and treatments */
 session(o){quiet=true;edit=P.edit=Q.edit=o.edit!==false;title=o.title||'';
  app.find.length=0;kept=[];keptE=[];keptT=(o.treatments||[]).filter(t=>!TREATS.some(x=>x.id===t.id));
  for(const f of o.findings||[]){const p=S.byId.get(f.id);if(!p){kept.push(f);continue}const at=f.at?V(...f.at):spot(p);app.find.push({id:f.id,at,saved:f.at??null,r:.03,wide:p.k!==0,sev:f.status==='affected'?0:1,status:f.status||'affected',issue:f.condition||'',pain:f.pain||0,treat:f.treatment||'',name:app.nice(p),dist:1.7,yaw:Math.atan2(at.x*1.4,at.z||.001),pitch:.08})}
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
