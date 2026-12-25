/* The patient's page. The code after the # in the address says whose exercises these are; the server
   answers with what the clinic sent. The 3D body is the physio's own page (studio.js), told not to edit. */
const API=['localhost','127.0.0.1'].includes(location.hostname)?'/api':'https://asia-south1-svayatta-crudoc-dev.cloudfunctions.net/carePage';
const $=s=>document.querySelector(s),B=document.body,H=$('#plan');
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>`&#${c.charCodeAt(0)};`);
const PLAY='<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M8 5.5v13l10.5-6.5z" fill="currentColor"/></svg>';
let page,P,T,play,steps=null,want=null,failed=false;

const dose=e=>[`${e.sets} ${e.sets>1?'sets':'set'}`,`${e.reps} times`,e.hold?`hold ${e.hold} s`:'',`${e.perDay===1?'once':e.perDay===2?'twice':e.perDay+' times'} a day`].filter(Boolean).join(', ');
const place=t=>`${t.place}, ${t.side==='L'?'left':'right'}`;
const day=d=>{const t=new Date(d+'T00:00'),n=new Date(),k=Math.round((new Date(n.getFullYear(),n.getMonth(),n.getDate())-t)/864e5);return k===0?'Today':k===1?'Yesterday':t.toLocaleDateString('en-IN',{weekday:'short',day:'numeric',month:'short',...(t.getFullYear()!==n.getFullYear()&&{year:'numeric'})})};
const count=s=>[[s.exercises.length,'exercise'],[s.treatments.length,'treatment']].filter(a=>a[0]).map(([n,w])=>`${n} ${w}${n>1?'s':''}`).join(', ');

function message(title,text,retry){H.innerHTML=`<div class="msg"><h1>${title}</h1><p>${text}</p>${retry?'<button class="pill main">Try again</button>':''}</div>`;if(retry)H.querySelector('button').onclick=start}

function draw(){
 const row=(s,k,i,name,small)=>`<button class="go" data-s="${s}" data-k="${k}" data-i="${i}">${PLAY}<span><b>${esc(name)}</b><small>${esc(small)}</small></span></button>`;
 const body=(s,i)=>{const e=s.exercises.map((x,j)=>row(i,'e',j,x.name,dose(x))).join(''),t=s.treatments.map((x,j)=>row(i,'t',j,x.name,place(x))).join('');return e+(t?`<h3>${e?'Treatments you had':'Treatments'}</h3>${t}`:'')};
 const any=page.sessions.some(x=>x.exercises.length),[now,...old]=page.sessions,by=[page.by,page.clinic].filter(Boolean).map(esc).join(', ');
 H.innerHTML=`<header><h1>${page.first?`${esc(page.first)}, here ${any?'are your exercises':'is your session'}`:any?'Your exercises':'Your session'}</h1>${by?`<p>From ${by}</p>`:''}</header><section><h2>${day(now.date)}</h2>${body(now,0)}</section>${old.map((s,i)=>`<section><details><summary>${day(s.date)}<small>${count(s)}</small></summary>${body(s,i+1)}</details></section>`).join('')}`;
 H.querySelectorAll('.go').forEach(b=>b.onclick=()=>tapped(b));
}

/* without 3D (a very old phone, a lost connection) an exercise still opens as its steps in words */
async function words(b){
 if(b.nextElementSibling?.tagName==='OL')return b.nextElementSibling.remove();
 const s=page.sessions[b.dataset.s];if(b.dataset.k!=='e')return;
 steps??=await fetch('lib.json').then(r=>r.json()).catch(()=>null);
 const x=steps?.find(x=>x.id===s.exercises[b.dataset.i].exerciseId);
 if(x)b.insertAdjacentHTML('afterend',`<ol>${x.steps.map(t=>`<li>${esc(t)}</li>`).join('')}</ol>`);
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
 page=await r.json();draw();load3D();
}
start();
