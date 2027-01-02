/* The small pictures of every exercise and treatment (assets/body_viewer/art), taken from the 3D body itself.
   Run again after an exercise or treatment changes:   node tool/body_art.mjs [id ...]
   with the dressed person instead of the muscles (assets/body_viewer/art_person):   node tool/body_art.mjs --person [id ...]
   and the same for the patient's figure (care_web/art):   node tool/body_art.mjs --patient [id ...] */
import {createRequire} from 'module';import http from 'http';import fs from 'fs';import path from 'path';import {fileURLToPath} from 'url';
const here=path.dirname(fileURLToPath(import.meta.url)),R=path.join(here,'../assets/body_viewer'),who=process.argv.includes('--patient'),man=!who&&process.argv.includes('--person'),W=path.join(here,'../care_web'),O=who?path.join(W,'art'):path.join(R,man?'art_person':'art'),T={js:'text/javascript',css:'text/css',html:'text/html',json:'application/json'};
const rq=createRequire(path.join(here,'../dental3d/package.json')),pp=(await import('file:///'+rq.resolve('puppeteer-core').replaceAll('\\','/'))).default;
const s=http.createServer((q,r)=>{const u=q.url.split('?')[0];if(who&&u==='/studio.html'){r.writeHead(200,{'content-type':'text/html'});return r.end(fs.readFileSync(path.join(R,u),'utf8').replace('<html','<html data-person').replace('<script type="module" src="studio.js">','<script type="module" src="person.js"></script><script type="module" src="studio.js">'))}const own=path.join(W,'person',u),f=who&&u.length>1&&fs.existsSync(own)?own:path.join(R,u);if(!fs.existsSync(f)){r.writeHead(404);return r.end()}r.writeHead(200,{'content-type':T[f.split('.').pop()]||'application/octet-stream'});r.end(fs.readFileSync(f))});await new Promise(r=>s.listen(0,'127.0.0.1',r));
fs.mkdirSync(O,{recursive:true});
const only=process.argv.slice(2).filter(a=>!a.startsWith('--')),N=3;
await Promise.all([...Array(N).keys()].map(async w=>{const b=await pp.launch({channel:'chrome',headless:true,args:['--use-angle=d3d11','--ignore-gpu-blocklist']}),p=await b.newPage();p.on('pageerror',e=>console.log('page',e.message));p.on('console',m=>m.type()==='error'&&console.log(m.text()));await p.setViewport({width:264,height:264});await p.goto(`http://127.0.0.1:${s.address().port}/studio.html`);
 await p.waitForFunction('window.said&&said.some(m=>m.type=="ready")',{timeout:25000,polling:200});await p.addStyleTag({content:'#stage>:not(#gl),#stage:after{display:none!important}'});
 await p.evaluate(()=>{document.body.setAttribute('data-lite','');body.theme({panel:'#ffffff',top:'#f1f5f9',bottom:'#e8edf3'})});
 if(man)await p.evaluate(()=>{lab.mode('exercise');return dress.figure(true,true)});
 const all=await p.evaluate(()=>[...lab.ids().map(id=>['e',id]),...treat.ids().map(id=>['t',id])]);
 for(const[k,id]of all.filter((x,i)=>i%N===w&&(!only.length||only.includes(x[1])))){
  await p.evaluate(async(k,id)=>{const {stage3:S}=await import('/app.js');if(k==='e'){lab.open(id,{jump:true});/* where the body has moved furthest */const e=lab.P.e,z=e.keys.length>2?e.keys[Math.floor(e.keys.length/2)][0]/e.T:.5;lab.at(z);S.C.dist*=.84}else{lab.mode('treat');treat.open(id);treat.at(2,.5)}},k,id);
  await new Promise(r=>setTimeout(r,60));await p.evaluate(()=>chart.settle());await new Promise(r=>setTimeout(r,k==='t'?260:90));
  await p.screenshot({path:path.join(O,id+'.webp'),type:'webp',quality:72})}await b.close()}));
s.close();const f=fs.readdirSync(O);console.log(f.length,'pictures',Math.round(f.reduce((a,x)=>a+fs.statSync(path.join(O,x)).size,0)/1024)+' KB');process.exit();
