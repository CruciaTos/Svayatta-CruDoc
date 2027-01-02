/* Puts the patient page together in care_web/dist: this folder's page around the app's own 3D viewer
   (assets/body_viewer). The viewer sits in a folder named after its contents, so a phone keeps it for good
   and still gets a new one the moment anything changes.
     node care_web/build.mjs
     npx vercel deploy --prod --yes --scope svayatta --cwd care_web/dist      (project crudoc-care) */
import fs from 'node:fs';
import path from 'node:path';
import {createHash} from 'node:crypto';
import {fileURLToPath} from 'node:url';
const here=path.dirname(fileURLToPath(import.meta.url)),viewer=path.join(here,'../assets/body_viewer'),out=path.join(here,'dist');
const files=[];(function walk(d,to){for(const e of fs.readdirSync(d,{withFileTypes:true})){const f=path.join(d,e.name),t=to+e.name;if(e.isDirectory())walk(f,t+'/');else if(!['index.html','studio.html','host.js','style.css'].includes(t)&&!/^(dress\.|art_person\/)/.test(t))files.push([f,t])}})(viewer,'');
// what a patient sees in place of the bare anatomy: the grey figure, and its own small pictures
for(const f of['person.js','person.bin','person.json','fit.bin'])files.push([path.join(here,'person',f),f]);
for(const f of files)if(f[1].startsWith('art/')){const own=path.join(here,f[1]);if(fs.existsSync(own))f[0]=own}
files.push([path.join(here,'care.js'),'care.js'],[path.join(here,'care.css'),'care.css'],[path.join(here,'../android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png'),'icon.png']);
files.sort((a,b)=>a[1]<b[1]?-1:1);
const h=createHash('sha256');for(const[f,t]of files)h.update(t).update(fs.readFileSync(f));const dir='v-'+h.digest('hex').slice(0,12);
// everything but which Vercel project this is
fs.mkdirSync(out,{recursive:true});for(const e of fs.readdirSync(out))if(e!=='.vercel')fs.rmSync(path.join(out,e),{recursive:true,force:true});
for(const[f,t]of files){const to=path.join(out,dir,t);fs.mkdirSync(path.dirname(to),{recursive:true});fs.copyFileSync(f,to)}
const studio=fs.readFileSync(path.join(viewer,'studio.html'),'utf8').replace(/\r\n/g,'\n'),pick=r=>{const m=studio.match(r);if(!m)throw Error('studio.html has changed: '+r);return m[0]};
const map=pick(/<script type="importmap">.*?<\/script>/s),code=map.replace(/<\/?script[^>]*>/g,'');
const csp=`default-src 'none'; script-src 'self' 'sha256-${createHash('sha256').update(code).digest('base64')}'; style-src 'self' 'unsafe-inline'; font-src 'self'; img-src 'self' data: blob:; connect-src 'self' https://asia-south1-svayatta-crudoc-dev.cloudfunctions.net; base-uri 'self'; form-action 'none'`;
let page=fs.readFileSync(path.join(here,'index.html'),'utf8').replace(/\r\n/g,'\n');
for(const[a,b]of[['<!--csp-->',`<meta http-equiv="Content-Security-Policy" content="${csp}">`],['<base href="/">',`<base href="/${dir}/">`],['<!--importmap-->',map],['<!--stage-->',pick(/<main id="stage">.*<\/main>/s)]]){if(!page.includes(a))throw Error('index.html has lost '+a);page=page.replace(a,()=>b)}
fs.writeFileSync(path.join(out,'index.html'),page);
const set=o=>Object.entries(o).map(([key,value])=>({key,value}));
fs.writeFileSync(path.join(out,'vercel.json'),JSON.stringify({headers:[
 {source:'/(.*)',headers:set({'X-Content-Type-Options':'nosniff','X-Frame-Options':'DENY','Referrer-Policy':'no-referrer','X-Robots-Tag':'noindex'})},
 {source:'/v-(.*)',headers:set({'Cache-Control':'public, max-age=31536000, immutable'})}]},null,1));
console.log(dir,files.length,'files');
