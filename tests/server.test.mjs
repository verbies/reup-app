// Runs the real checker in Cloudflare's local simulator against a fake mailbox and a fake Apple push server.
// WRANGLER=/path/to/wrangler node tests/server.test.mjs
import {spawn} from 'child_process';import http from 'http';import A from 'assert';import fs from 'fs';import os from 'os';
import {generateKeyPairSync,verify} from 'crypto';
const {privateKey,publicKey}=generateKeyPairSync('ec',{namedCurve:'P-256'}),p8=privateKey.export({type:'pkcs8',format:'pem'});
const calls=[];let refuse='';const push=http.createServer((q,r)=>{let b='';q.on('data',x=>b+=x).on('end',()=>{const h=q.headers,[a,c,g]=h.authorization.slice(7).split('.'),o={p:q.url,h,b:JSON.parse(b),t:Date.now(),kind:h['apns-push-type']};const no=x=>r.writeHead(400,{'content-type':'application/json'}).end(JSON.stringify({reason:x}));
 if(!verify('sha256',Buffer.from(a+'.'+c),{key:publicKey,dsaEncoding:'ieee-p1363'},Buffer.from(g,'base64url')))return no('InvalidProviderToken');const claim=JSON.parse(Buffer.from(c,'base64url')),head=JSON.parse(Buffer.from(a,'base64url'));if(claim.iss!='TEAM123456'||head.kid!='KEY1234567')return no('InvalidProviderToken');if(refuse&&refuse==o.kind)return no('BadDeviceToken');calls.push(o);r.writeHead(200).end()})}).listen(9100);
const imap=spawn('python3',['tests/fake_imap.py'],{stdio:['ignore','pipe','inherit']});let ilog='';imap.stdout.on('data',x=>ilog+=x);
const dir=fs.mkdtempSync(os.tmpdir()+'/cf-');const w=spawn(process.env.WRANGLER||'wrangler',['dev','-c','server/wrangler.jsonc','--port','8799','--persist-to',dir,'--var','PLAIN:1','--var','PUSH:http://127.0.0.1:9100'],{stdio:['ignore','pipe','pipe'],env:{...process.env,WRANGLER_SEND_METRICS:'false',CI:'1'}});let wl='';w.stdout.on('data',x=>wl+=x);w.stderr.on('data',x=>wl+=x);
const zz=ms=>new Promise(r=>setTimeout(r,ms)),U='http://127.0.0.1:8799',K='k'.repeat(40);
const post=async(p,b,k=K)=>{const r=await fetch(U+p,{method:'POST',headers:{...(k?{Authorization:'Bearer '+k}:{}),'Content-Type':'application/json'},body:JSON.stringify(b||{})});return[r.status,await r.json().catch(()=>null)]};
const until=async(f,ms=8000)=>{const t=Date.now();while(!f()){if(Date.now()-t>ms)throw Error('timeout '+f+'\n'+wl.slice(-1500)+'\n'+ilog.slice(-600));await zz(30)}return Date.now()-t};
const raw=p=>fetch('http://127.0.0.1:3143/'+p).catch(()=>{});
const items=[{id:3,name:'Ripped knit gloves',match:'Distressed fingerless gloves grey',price:15,qty:9,low:3,live:1,sold:3,art:'gloves'},{id:5,name:'Circuit necklace',match:'Purple motherboard cyber y2k necklace',price:20,qty:9,low:3,live:1,sold:0,art:'chip'}];
const st=(x={})=>JSON.stringify({items,ev:[],seen:[],on:{sold:1,offer:1,ext:1,push:0,price:1},em:{},look:{bg:'#000',ink:'#fff',ok:'#66d16f',of:'#b98cff',icon:'glow-ocean'},...x});
const TA='a1'.repeat(32),TS='b2'.repeat(40),acct={user:'test@example.com',pass:'pa"ss',host:'127.0.0.1',port:3143,p8,kid:'KEY1234567',team:'TEAM123456',topic:'com.reup.app',tokens:{alert:TA,start:TS},state:st()};
const live=()=>calls.filter(c=>c.kind=='liveactivity');
try{
 await until(()=>/Ready on/.test(wl),60000);
 A.equal((await post('/sync',{},null))[0],401);A.equal((await post('/sync'))[0],401);
 A.match((await post('/pair',{...acct,pass:'no'}))[1].err,/not accepted/);A.match((await post('/pair',{...acct,team:'OTHER12345'}))[1].err,/belong together/);A.match((await post('/pair',{...acct,p8:'x'}))[1].err,/Choose your/);A.match((await post('/pair',{...acct,p8:'-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----'}))[1].err,/isn't an Apple push key/);A.match((await post('/pair',{...acct,tokens:{}}))[1].err,/push address/);
 A.deepEqual((await post('/pair',acct))[1],{ok:true});A.equal(calls.at(-1).kind,'background');await until(()=>/IDLE/.test(ilog));calls.length=0;
 let t=Date.now();await raw('deliver');await until(()=>live().length);console.log('email to Apple:',live()[0].t-t,'ms');let c=live()[0];
 A.equal(c.p,'/3/device/'+TS);A.equal(c.h['apns-topic'],'com.reup.app.push-type.liveactivity');A.equal(c.h['apns-priority'],'10');let a=c.b.aps;A.equal(a.event,'start');A.equal(a['attributes-type'],'ReupCard');A.equal(a.attributes.key,a['content-state'].cards[0].id);A.match(a.alert.title,/You just sold White waffle long sleeve M to @claude for \$24/);A(a.alert.sound);
 calls.length=0;await raw('deliver');await until(()=>live().length);await zz(300);A.equal(calls.length,1,'one card, no regular notification');a=live()[0].b.aps;const k=a['content-state'].cards[0];A.match(k.headline,/a bundle of gloves and Baggy carpenter jeans to @claude for \$60/);A.deepEqual([k.count,k.act],[2,'repost']);A(JSON.stringify(live()[0].b).length<3800);
 let[,s]=await post('/sync');A.equal(s.events.length,3);A.equal(s.on,true);
 // the app catches up: nothing is sent twice
 const ev=s.events.map((e,n)=>({...e,id:300+n,open:1})),seen=ev.map(e=>e.uid);calls.length=0;await post('/state',{state:st({ev,seen}),tokens:{alert:TA,start:TS}});await zz(400);A.equal(calls.length,0);[,s]=await post('/sync');A.equal(s.events.length,0);
 calls.length=0;await raw('deliver');await until(()=>live().length);a=live()[0].b;A.match(a.aps['content-state'].cards[0].headline,/@claude offered \$16 /);A.equal(a.aps['content-state'].cards[0].pct,-1);fs.writeFileSync('tests/push-start.json',JSON.stringify(a,null,1)+'\n');
 // same mailbox can move to a reinstalled app; nobody else can
 A.equal((await post('/pair',{...acct,user:'x@y.z'},'z'.repeat(40)))[0],403);const N='n'.repeat(40);calls.length=0;A.equal((await post('/pair',{...acct,state:st({ev,seen})},N))[0],200);A.equal((await post('/sync'))[0],401);await zz(300);A.equal(live().length,0,'old cards are not sent again');
 // live card refused: a regular notification steps in
 refuse='liveactivity';calls.length=0;const tc={card:k,note:{id:'x',title:'t',body:'b'},on:true,push:false};await post('/test',tc,N);await until(()=>calls.length);A.deepEqual([calls[0].kind,calls[0].h['apns-topic'],calls[0].p],['alert','com.reup.app','/3/device/'+TA]);await zz(200);[,s]=await post('/sync',{},N);A.match(s.push,/push address/);refuse='';
 calls.length=0;await post('/test',tc,N);await until(()=>live().length);await zz(200);A.equal(calls.length,1);[,s]=await post('/sync',{},N);A.equal(s.push,'');
 A.equal((await post('/off',{},N))[0],200);A.equal((await post('/sync',{},N))[0],401);const n=ilog.length;await zz(1500);A.equal(ilog.length,n,'stopped');
 const cmds=[...new Set(ilog.split('\n').map(l=>l.slice(9).split(' ').slice(0,2).join(' ')))];console.log('mailbox commands:',cmds.join(', '));A(!/STORE|SELECT|APPEND|EXPUNGE|COPY|MOVE/.test(ilog));console.log('server ok');
}catch(e){console.log(e);console.log(wl.slice(-900));console.log(calls.slice(-4).map(c=>JSON.stringify(c).slice(0,500)));process.exitCode=1}finally{w.kill();imap.kill();push.close();setTimeout(()=>process.exit(),500)}
