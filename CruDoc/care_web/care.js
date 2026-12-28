/* The patient's page. The code after the # in the address says whose exercises these are; the server
   answers with what the clinic sent. The 3D body is the physio's own page (studio.js), told not to edit. */
const API=['localhost','127.0.0.1'].includes(location.hostname)?'/api':'https://asia-south1-svayatta-crudoc-dev.cloudfunctions.net/carePage',REPORT=API==='/api'?'/api/report':API.replace('carePage','careReport');
const $=s=>document.querySelector(s),B=document.body,H=$('#plan');
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>`&#${c.charCodeAt(0)};`);
const PLAY='<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M8 5.5v13l10.5-6.5z" fill="currentColor"/></svg>';
const TICK='<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5.5 12.5l4.2 4.2L18.5 8" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/></svg>';
let page,P,T,play,steps=null,want=null,failed=false;
/* what the patient ticks today; the server keeps one answer a day */
let mine={done:[],pain:null,feel:{}},today='',sending=null,again=false;
const localDay=(d=new Date())=>`${d.getFullYear()}-${String(d.getMonth()+1).padStart(2,'0')}-${String(d.getDate()).padStart(2,'0')}`;

const dose=e=>[`${e.sets} ${e.sets>1?'sets':'set'}`,`${e.reps} times`,e.hold?`hold ${e.hold} s`:'',`${e.perDay===1?'once':e.perDay===2?'twice':e.perDay+' times'} a day`].filter(Boolean).join(', ');
const place=t=>`${t.place}, ${t.side==='L'?'left':'right'}`;
const program=()=>page.sessions.find(s=>s.exercises.length);
const day=d=>{const t=new Date(d+'T00:00'),n=new Date(),k=Math.round((new Date(n.getFullYear(),n.getMonth(),n.getDate())-t)/864e5);return k===0?'Today':k===1?'Yesterday':t.toLocaleDateString('en-IN',{weekday:'short',day:'numeric',month:'short',...(t.getFullYear()!==n.getFullYear()&&{year:'numeric'})})};
const count=s=>[[s.exercises.length,'exercise'],[s.treatments.length,'treatment']].filter(a=>a[0]).map(([n,w])=>`${n} ${w}${n>1?'s':''}`).join(', ');

function message(title,text,retry){H.innerHTML=`<div class="msg"><h1>${title}</h1><p>${text}</p>${retry?'<button class="pill main">Try again</button>':''}</div>`;if(retry)H.querySelector('button').onclick=start}

function draw(){
 const now0=program();
 const row=(s,k,i,name,small)=>`<button class="go" data-s="${s}" data-k="${k}" data-i="${i}">${PLAY}<span><b>${esc(name)}</b><small>${esc(small)}</small></span></button>`;
 const tick=x=>`<button class="tick" data-id="${esc(x.exerciseId)}" aria-pressed="false" aria-label="${esc(x.name)}: done today">${TICK}<i>Done</i></button>`;
 const line=(s,i,x,j)=>s===now0&&asks()?`<div class="ex" data-ex="${esc(x.exerciseId)}"><div class="two">${row(i,'e',j,x.name,dose(x))}${tick(x)}</div><div class="feel" hidden role="group" aria-label="How was ${esc(x.name)}?">${[['hard','Too hard'],['easy','Too easy']].map(([v,t])=>`<button data-id="${esc(x.exerciseId)}" data-feel="${v}" aria-pressed="false">${t}</button>`).join('')}</div></div>`:row(i,'e',j,x.name,dose(x));
 const body=(s,i)=>{const e=s.exercises.map((x,j)=>line(s,i,x,j)).join(''),t=s.treatments.map((x,j)=>row(i,'t',j,x.name,place(x))).join('');return (s===now0?'<p class="stop">Stop if you feel sharp pain, dizziness, numbness or tingling.</p>':'')+e+(s===now0&&asks()?ask():'')+(t?`<h3>${e?'Treatments you had':'Treatments'}</h3>${t}`:'')};
 const [now,...old]=page.sessions,ill=form(),by=[page.by,page.clinic].filter(Boolean).map(esc).join(', ');
 H.innerHTML=`<header><h1>${title(now0,ill)}</h1>${by?`<p>From ${by}</p>`:''}</header>${ill}${now?`<section><h2>${day(now.date)}</h2>${body(now,0)}</section>`:''}${old.map((s,i)=>`<section><details${s===now0?' open':''}><summary>${day(s.date)}<small>${count(s)}</small></summary>${body(s,i+1)}</details></section>`).join('')}`;
 H.querySelectorAll('.go').forEach(b=>b.onclick=()=>tapped(b));
 H.querySelectorAll('.tick').forEach(b=>b.onclick=()=>{const id=b.dataset.id;mine.done=mine.done.includes(id)?mine.done.filter(x=>x!==id):[...mine.done,id];if(!mine.done.includes(id))delete mine.feel[id];said()});
 H.querySelectorAll('[data-feel]').forEach(b=>b.onclick=()=>{const{id,feel}=b.dataset;if(mine.feel[id]===feel)delete mine.feel[id];else mine.feel[id]=feel;said()});
 H.querySelectorAll('[data-pain]').forEach(b=>b.onclick=()=>{const n=+b.dataset.pain;mine.pain=mine.pain===n?null:n;said()});
 if(now0&&asks())paint();
 if($('#health'))health();
}
const title=(now0,ill)=>{const n=page.first?esc(page.first)+', ':'',t=ill&&!page.health.sent?n?'a few health questions':'A few health questions':!page.sessions.length?n?'thank you':'Thank you':n?`here ${now0?'are your exercises':'is your session'}`:now0?'Your exercises':'Your session';return n+t};

/* the clinic's health questions; what is ticked here stays on the phone until it is sent */
const sick={has:new Set(),medicines:'',allergies:''};let filled=false;
const form=()=>{const h=page.health;if(!h)return '';
 if(h.sent)return `<section id="health"><h2>Health questions</h2><p class="stop" role="status">Sent. Your clinic will go through it with you.</p><button class="pill" id="redo">Fill in again</button></section>`;
 return `<section id="health"><h2 id="hq">Do you have any of these?</h2><p class="stop">Tap what you have, now or in the past. Leave the rest.</p><div role="group" aria-labelledby="hq">${h.items.map(x=>`<button class="has" data-has="${esc(x.id)}" aria-pressed="${sick.has.has(x.id)}"><span>${esc(x.label)}</span>${TICK}</button>`).join('')}</div>${[['medicines','Medicines you take'],['allergies','Allergies']].map(([k,t])=>`<label class="say">${t}<textarea data-say="${k}" rows="2" maxlength="500">${esc(sick[k])}</textarea></label>`).join('')}<button class="pill main" id="post"></button><p id="posted" role="status"></p><p class="note">Only your clinic sees this. In an emergency, call 112.</p></section>`};
function health(){
 const word=()=>{const b=$('#post');if(b)b.textContent=sick.has.size||sick.medicines.trim()||sick.allergies.trim()?'Send to your clinic':'I have none of these'};word();
 H.querySelectorAll('[data-has]').forEach(b=>b.onclick=()=>{const id=b.dataset.has,on=!sick.has.has(id);sick.has[on?'add':'delete'](id);b.setAttribute('aria-pressed',on);filled=true;word()});
 H.querySelectorAll('[data-say]').forEach(t=>t.oninput=()=>{sick[t.dataset.say]=t.value;filled=true;word()});
 if($('#redo'))$('#redo').onclick=()=>{page.health.sent=false;draw()};
 if($('#post'))$('#post').onclick=async e=>{
  const b=e.currentTarget,say=t=>{b.disabled=false;$('#posted').textContent=t};b.disabled=true;$('#posted').textContent='Sending';let r;
  try{r=await fetch(REPORT,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({link:location.hash.slice(1),health:{has:[...sick.has],medicines:sick.medicines,allergies:sick.allergies}})})}catch{return say('No connection. Check your internet and send again.')}
  if(r.status===404)return message('This link is closed','Ask your clinic to send you a new one.');
  if(r.status===403){delete page.health;return page.sessions.length?draw():message('This link is closed','Tell your clinic at your visit.')}
  if(!r.ok)return say(r.status===429?'Too many tries. Send again in an hour.':'Not sent yet. Please try again.');
  filled=false;page.health.sent=true;draw();$('#home').scrollTop=0;
 };
}
// leaving with something ticked and not sent
addEventListener('beforeunload',e=>{if(filled)e.preventDefault()});
/* the server says whether the clinic takes answers now; an older one says nothing, and has nowhere to put them */
const asks=()=>page.asks===true;
const ask=()=>`<div id="ask" hidden><h3 id="q">How much did it hurt?</h3><div class="pain" role="group" aria-labelledby="q">${Array.from({length:11},(_,n)=>`<button data-pain="${n}" aria-pressed="false">${n}</button>`).join('')}</div><p class="ends"><span>No pain</span><span>Worst pain</span></p><p id="call" role="alert" hidden><b>Stop and call your clinic.</b> Do not do more today.</p></div><p id="saved" role="status"></p><p class="note">Your clinic can see what you mark here, but nobody watches it live. In an emergency, call 112.</p>`;

/* the page as today's answers stand */
function paint(){
 H.querySelectorAll('.tick').forEach(b=>b.setAttribute('aria-pressed',mine.done.includes(b.dataset.id)));
 H.querySelectorAll('.feel').forEach(d=>{const id=d.parentElement.dataset.ex;d.hidden=!mine.done.includes(id)});
 H.querySelectorAll('[data-feel]').forEach(b=>b.setAttribute('aria-pressed',mine.feel[b.dataset.id]===b.dataset.feel));
 H.querySelectorAll('[data-pain]').forEach(b=>b.setAttribute('aria-pressed',mine.pain===+b.dataset.pain));
 $('#ask').hidden=!mine.done.length&&mine.pain===null;
 $('#call').hidden=mine.pain===null||mine.pain<(page.stopAt??7);
}
const status=t=>{const e=$('#saved');if(e)e.textContent=t};
/* a tap shows at once and goes to the clinic a moment later */
function said(){
 // left open overnight: a new day starts empty
 if(today!==localDay()){const keep=mine;today=localDay();const fresh=page.reports?.[today];mine=fresh??{done:[],pain:null,feel:{}};if(!fresh&&keep){status('It is a new day. Mark again what you did today.');paint();return}}
 paint();status('Saving');clearTimeout(sending);sending=setTimeout(send,700);
}
async function send(){
 sending=null;let r;
 try{r=await fetch(REPORT,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({link:location.hash.slice(1),day:today,...mine})})}catch{again=true;return status('Not sent yet. It will go when you are back online.')}
 if(sending)return;
 if(r.ok){again=false;return status('Saved. Your clinic can see it.')}
 if(r.status===404)return message('This link is closed','Ask your clinic to send you a new one.');
 if(r.status===403){again=false;page.asks=false;draw();return}
 again=true;status(r.status===429?'Too many changes. It will try again in a few minutes.':'Not saved yet. It will try again.');
 sending=setTimeout(send,r.status===429?3e5:15e3);
}
addEventListener('online',()=>{if(again)send()});
// closing the page straight after a tap must not lose it
addEventListener('pagehide',()=>{if(!sending)return;clearTimeout(sending);fetch(REPORT,{method:'POST',keepalive:true,headers:{'Content-Type':'application/json'},body:JSON.stringify({link:location.hash.slice(1),day:today,...mine})}).catch(()=>{})});

/* without 3D (a very old phone, a lost connection) an exercise still opens as its steps in words */
async function words(b){
 const at=b.closest('.two')??b;if(at.nextElementSibling?.tagName==='OL')return at.nextElementSibling.remove();
 const s=page.sessions[b.dataset.s];if(b.dataset.k!=='e')return;
 steps??=await fetch('lib.json').then(r=>r.json()).catch(()=>null);
 const x=steps?.find(x=>x.id===s.exercises[b.dataset.i].exerciseId);
 if(x)at.insertAdjacentHTML('afterend',`<ol>${x.steps.map(t=>`<li>${esc(t)}</li>`).join('')}</ol>`);
}

function tapped(b){
 if(failed)return words(b);
 if(!P){want=b;b.querySelector('small').textContent='Opening';return}
 const s=page.sessions[b.dataset.s];want=null;draw3D(s,b.dataset.k,+b.dataset.i);
 history.pushState({body:true},'');
}

function draw3D(s,k,i){
 B.dataset.page='body';$('#modes').hidden=!s.exercises.length||!s.treatments.length;
 window.body.session({edit:false,title:day(s.date),findings:[],exercises:s.exercises,treatments:s.treatments});
 P.tab=T.Q.tab='plan';B.removeAttribute('data-more');
 if(k==='e'){const id=s.exercises[i].exerciseId;if(!P.list.includes(id))return home();P.e=null;play.setMode('exercise');play.rows();if(P.e?.x.id!==id)play.open(id);P.play=true}
 else{const t=T.Q.list.find(t=>t.id===s.treatments[i].id&&t.place===s.treatments[i].place);if(!t)return home();play.setMode('treat');T.openGiven(t);T.Q.play=true;T.Q.pp?.()}
 dispatchEvent(new Event('resize'));
}
function home(){B.dataset.page='plan';if(P)P.play=false;if(T)T.Q.play=false}
addEventListener('popstate',home);
addEventListener('hashchange',()=>location.reload());

/* the 3D page speaks to whoever shows it; here that is this file */
window.flutter_inappwebview={callHandler(_,j){const m=JSON.parse(j);if(m.type==='back')history.back();else if(m.type==='error')broken()}};
function broken(){failed=true;$('#wait').hidden=true;if(want){const b=want;want=null;draw();words(H.querySelector(`[data-s="${b.dataset.s}"][data-k="${b.dataset.k}"][data-i="${b.dataset.i}"]`))}}

async function load3D(){
 const w=$('#wait'),bar=$('#load s'),seen=new MutationObserver(()=>{w.style.width=bar.style.width});w.hidden=false;seen.observe(bar,{attributes:true});
 try{
  await Promise.all([import('./studio.js'),import('./person.js')]);if(failed||!window.body)throw 0;
  [play,T]=await Promise.all([import('./play.js'),import('./treat.js')]);P=play.P;
  window.body.frame({own:true,top:0,bottom:0});
  if(want){const b=want;draw();tapped(b)}
 }catch(e){console.error(e);broken()}
 seen.disconnect();w.hidden=true;
}

async function start(){
 const link=location.hash.slice(1);H.innerHTML='';
 if(!link)return message('Open your link','Use the link your clinic sent you.');
 let r;try{r=await fetch(API,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({link})})}catch{return message('No connection','Check your internet and try again.',true)}
 if(r.status===404)return message('This link is closed','Ask your clinic to send you a new one.');
 if(!r.ok)return message('Something went wrong','Please try again in a minute.',true);
 page=await r.json();if(!page.sessions.length&&!page.health)return message('Nothing here right now','Your clinic will send you a link when there is something for you.');today=localDay();mine=page.reports?.[today]??mine;draw();if(page.sessions.length)load3D();
}
start();
