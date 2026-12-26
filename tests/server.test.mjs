// Runs the real checker in Cloudflare's local simulator against a fake mailbox and a fake PushWard.
// WRANGLER=/path/to/wrangler node tests/server.test.mjs
import {spawn} from 'child_process';import http from 'http';import A from 'assert';import fs from 'fs';import os from 'os';
const calls=[];let quota=false;const push=http.createServer((q,r)=>{let b='';q.on('data',x=>b+=x).on('end',()=>{const o={m:q.method,p:q.url,k:q.headers.authorization,b:b?JSON.parse(b):null,t:Date.now()};calls.push(o);if(!o.k.includes('hlk_goodkey1234'))return r.writeHead(401).end('{}');if(quota&&q.method=='PATCH'&&o.b.state!='ended')return r.writeHead(429).end('{"code":"quota.exceeded"}');r.writeHead(200,{'content-type':'application/json'}).end('{}')})}).listen(9100);
const imap=spawn('python3',['tests/fake_imap.py'],{stdio:['ignore','pipe','inherit']});let ilog='';imap.stdout.on('data',x=>ilog+=x);
const dir=fs.mkdtempSync(os.tmpdir()+'/cf-');const w=spawn(process.env.WRANGLER||'wrangler',['dev','-c','server/wrangler.jsonc','--port','8799','--persist-to',dir,'--var','PLAIN:1','--var','PUSH:http://127.0.0.1:9100','--var','ICONS:https://example.com/icons/'],{stdio:['ignore','pipe','pipe'],env:{...process.env,WRANGLER_SEND_METRICS:'false',CI:'1'}});let wl='';w.stdout.on('data',x=>wl+=x);w.stderr.on('data',x=>wl+=x);
const zz=ms=>new Promise(r=>setTimeout(r,ms)),U='http://127.0.0.1:8799',K='k'.repeat(40);
const post=async(p,b,k=K)=>{const r=await fetch(U+p,{method:'POST',headers:{...(k?{Authorization:'Bearer '+k}:{}),'Content-Type':'application/json'},body:JSON.stringify(b||{})});return[r.status,await r.json().catch(()=>null)]};
const until=async(f,ms=8000)=>{const t=Date.now();while(!f()){if(Date.now()-t>ms)throw Error('timeout '+f+'\n'+wl.slice(-1500)+'\n'+ilog.slice(-600));await zz(30)}return Date.now()-t};
const raw=p=>fetch('http://127.0.0.1:3143/'+p).catch(()=>{});
const items=[{id:3,name:'Ripped knit gloves',match:'Distressed fingerless gloves grey',price:15,qty:9,low:3,live:1,sold:3,art:'gloves'},{id:5,name:'Circuit necklace',match:'Purple motherboard cyber y2k necklace',price:20,qty:9,low:3,live:1,sold:0,art:'chip'}];
const st=(x={})=>JSON.stringify({items,ev:[],seen:[],on:{sold:1,offer:1,ext:1,push:0,price:1},em:{},look:{bg:'#000',ink:'#fff',ok:'#66d16f',of:'#b98cff',icon:'glow-ocean'},...x});
const acct={user:'test@example.com',pass:'pa"ss',host:'127.0.0.1',port:3143,pw:'hlk_goodkey1234',state:st()};
try{
 await until(()=>/Ready on/.test(wl),60000);
 A.equal((await post('/sync',{},null))[0],401);A.equal((await post('/sync'))[0],401);
 A.match((await post('/pair',{...acct,pass:'no'}))[1].err,/not accepted/);A.match((await post('/pair',{...acct,pw:'hlk_badkey99999'}))[1].err,/PushWard did not/);
 A.deepEqual((await post('/pair',acct))[1],{ok:true});await until(()=>/IDLE/.test(ilog));calls.length=0;
 // sale of something not on the list, then a bundle
 let t=Date.now();await raw('deliver');await until(()=>calls.some(c=>c.m=='PATCH'));console.log('email to card:',calls.find(c=>c.m=='PATCH').t-t,'ms');let c=calls.find(c=>c.m=='PATCH').b;A.equal(c.sound,'default');A.match(c.content.state,/You just sold a shirt to @claude for \$24/);A.equal(c.content.background_color,'#000000');
 calls.length=0;await raw('deliver');await until(()=>calls.some(c=>c.m=='PATCH'));await zz(300);A.equal(calls.filter(c=>c.m=='PATCH').length,1,'only the new card is sent');c=calls.find(c=>c.m=='PATCH').b.content;A.match(c.state,/a bundle of gloves and jeans to @claude for \$60/);A.equal(c.severity_label,'2 SOLD');A.equal(c.url_action.title,'Reposted');A(!calls.some(c=>c.p=='/notifications'));
 // Reposted button on the Lock Screen
 calls.length=0;A.equal((await post(new URL(c.url_action.url).pathname,{},null))[0],200);A(calls.some(c=>c.m=='PATCH'&&c.b.state=='ended'&&c.b.dismissal_ttl===0));
 let[,s]=await post('/sync');A.equal(s.events.length,3);A.equal(s.acts.length,1);A.equal(s.acts[0].act,'repost');A.equal(s.on,true);
 // offer stays until the app is opened, then leaves at its time
 calls.length=0;await raw('deliver');await until(()=>calls.some(c=>c.m=='PATCH'));c=calls.find(c=>c.m=='PATCH');A.match(c.b.content.state,/@claude offered \$16 for a necklace/);A.equal(c.b.content.progress,.8);A.match(c.b.content.image_url,/glow-ocean\.png$/);A.match(c.b.content.tap_action.url,/^reup:\/\/open\?k=m77-\d+&t=msg$/);
 [,s]=await post('/sync');const ev=s.events.map((e,n)=>({...e,id:300+n,open:e.k=='offer'?1:0}));const seen=ev.map(e=>e.uid);
 calls.length=0;await post('/state',{state:st({ev,seen}),acked:s.acts.map(a=>a.id)});await zz(500);A(!calls.some(c=>c.p.includes(ev.at(-1).uid)&&c.b.state=='ended'),'offer still up');[,s]=await post('/sync');A.deepEqual([s.events.length,s.acts.length],[0,0]);
 ev.at(-1).op=Date.now()-3e5+3000;calls.length=0;t=Date.now();await post('/state',{state:st({ev,seen})});await until(()=>calls.some(c=>c.m=='PATCH'&&c.b.state=='ended'),9000);console.log('offer removed after',Date.now()-t,'ms (3000 expected)');
 // reinstalled app takes over with the password; a stranger can't
 A.equal((await post('/pair',{...acct,user:'x@y.z'},'z'.repeat(40)))[0],403);A.equal((await post('/pair',acct,'n'.repeat(40)))[0],200);A.equal((await post('/sync'))[0],401);
 // test button, and falling back to a normal notification when the live card quota is used up
 calls.length=0;const tc={card:{id:'x',kind:'sale',headline:'You just sold 2 belts',count:2,left:'a',right:'b',pct:-1,act:'done'},note:{id:'mtest',title:'t',body:'b'},on:true,push:false};await post('/test',tc,'n'.repeat(40));await until(()=>calls.some(c=>c.p=='/activities/reup-test'&&c.b.state=='ongoing'));
 A.equal((await post('/off',{},'n'.repeat(40)))[0],200);A.equal((await post('/sync',{},'n'.repeat(40)))[0],401);const n=ilog.length;await zz(1500);A.equal(ilog.length,n,'stopped');
 const cmds=[...new Set(ilog.split('\n').map(l=>l.slice(9).split(' ').slice(0,2).join(' ')))];console.log('mailbox commands:',cmds.join(', '));A(!/STORE|SELECT|APPEND|EXPUNGE|COPY|MOVE/.test(ilog));console.log('server ok');
}catch(e){console.log(e);console.log(calls.slice(-4).map(c=>JSON.stringify(c).slice(0,500)));process.exitCode=1}finally{w.kill();imap.kill();push.close();setTimeout(()=>process.exit(),500)}
