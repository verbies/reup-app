/* Reup online checker. Runs on Cloudflare: keeps one read-only line open to the mailbox and starts Reup's own live cards through Apple's push service.
   Built together with core.js by tools/build_server.sh, so it reads emails exactly like the app does. */
import {connect} from 'cloudflare:sockets';
import {DurableObject} from 'cloudflare:workers';
const J=(o,s=200)=>Response.json(o,{status:s}),sleep=ms=>new Promise(r=>setTimeout(r,ms)),hex=b=>[...new Uint8Array(b)].map(x=>x.toString(16).padStart(2,'0')).join('');
const sha=async t=>hex(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(t)));
class Problem extends Error{constructor(t,auth){super(t);this.auth=auth}}

/* The only commands ever sent: LOGIN, EXAMINE (opens read only), UID SEARCH, UID FETCH BODY.PEEK, IDLE. */
class Imap{
 constructor(a,plain){this.a=a;this.buf='';this.n=0;this.news=false;this.s=connect({hostname:a.host,port:a.port},{secureTransport:plain?'off':'on',allowHalfOpen:false});this.s.closed.catch(()=>{});this.w=this.s.writable.getWriter();this.r=this.s.readable.getReader()}
 close(){try{this.s.close().catch(()=>{})}catch{}}
 async within(ms,p){let t;try{return await Promise.race([p,new Promise((_,j)=>{t=setTimeout(()=>{this.close();j(new Problem("The mail server didn't answer"))},ms)})])}finally{clearTimeout(t)}}
 send(t){return this.w.write(new TextEncoder().encode(t+'\r\n'))}
 async more(){const{value,done}=await this.r.read();if(done)throw new Problem('The mail server closed the connection');let o='';for(let i=0;i<value.length;i+=8192)o+=String.fromCharCode.apply(null,value.subarray(i,i+8192));this.buf+=o}
 async line(){let text='',lit=null;for(;;){let i;while((i=this.buf.indexOf('\r\n'))<0)await this.more();const s=this.buf.slice(0,i);this.buf=this.buf.slice(i+2);text+=s;const m=/\{(\d+)\}$/.exec(s);if(!m||+m[1]>5e6){if(/^\* \d+ EXISTS/i.test(text))this.news=true;return{text,lit}}while(this.buf.length<+m[1])await this.more();lit=this.buf.slice(0,+m[1]);this.buf=this.buf.slice(+m[1])}}
 async cmd(c){const t='R'+ ++this.n;await this.send(t+' '+c);const out=[];for(;;){const l=await this.line();if(l.text.startsWith(t+' ')){if(/^\S+ OK/i.test(l.text))return out;throw new Problem(l.text.slice(t.length+1,200),/^\S+ NO/i.test(l.text)&&!/UNAVAILABLE/i.test(l.text))}out.push(l)}}
 q(s){if(/[\r\n\0]/.test(s))throw new Problem('Remove line breaks from the email or password',true);return'"'+s.replace(/[\\"]/g,'\\$&')+'"'}
 open(){return this.within(25e3,(async()=>{if(!/^\* OK/i.test((await this.line()).text))throw new Problem("That server isn't a mailbox server");try{await this.cmd(`LOGIN ${this.q(this.a.user)} ${this.q(this.a.pass)}`)}catch(e){throw e.auth?new Problem('Email or password not accepted',true):e}
  const r=(await this.cmd('EXAMINE INBOX')).map(l=>l.text).join('\n'),g=k=>(new RegExp(k+' (\\d+)').exec(r)||[])[1]||'';return{validity:g('UIDVALIDITY'),next:+g('UIDNEXT')||1}})())}
 fetchNew(last){return this.within(40e3,(async()=>{this.news=false;const ids=(await this.cmd(`UID SEARCH UID ${last+1}:* FROM "depop"`)).filter(l=>/^\* SEARCH/i.test(l.text)).flatMap(l=>l.text.split(' ').slice(2).map(Number)).filter(n=>n>last).sort((a,b)=>a-b).slice(0,25),out=[];
  for(const id of ids){const l=(await this.cmd(`UID FETCH ${id} (BODY.PEEK[]<0.400000>)`)).find(l=>l.lit!=null);if(l)out.push([id,l.lit])}return out})())}
 async idle(ms){if(this.news)return;const t='R'+ ++this.n;let ended=false,dead;const done=()=>{if(!ended){ended=true;this.send('DONE').catch(()=>{});dead=setTimeout(()=>this.close(),15e3)}};const clock=setTimeout(done,ms);await this.send(t+' IDLE');
  try{for(;;){const l=await this.line();if(this.news)done();if(/^\* BYE/i.test(l.text))throw new Problem('The mail server closed the connection');if(l.text.startsWith(t+' ')){if(/^\S+ OK/i.test(l.text))return;throw new Problem(l.text)}}}finally{clearTimeout(clock);clearTimeout(dead)}}
}

const b64u=b=>btoa(typeof b=='string'?b:String.fromCharCode(...new Uint8Array(b))).replace(/\+/g,'-').replace(/\//g,'_').replace(/=+$/,'');
// What Apple's answers mean, in plain words.
const WHY={InvalidProviderToken:"Apple didn't accept the key. Check that the .p8 file, Key ID and Team ID belong together",ExpiredProviderToken:'Apple said the key check expired. Try again',DeviceTokenNotForTopic:"That key belongs to a different team than the certificate Reup is signed with",TopicDisallowed:"That key isn't allowed to send to this copy of Reup. It must come from the team that signed it",BadEnvironmentKeyInToken:'That key only works for the other push environment. Make one for Sandbox and Production',BadDeviceToken:"Apple doesn't know this phone's push address. Open Reup again and retry",Unregistered:'Reup was removed or signed again. Open Reup to reconnect',ExpiredToken:'Reup was removed or signed again. Open Reup to reconnect',MissingTopic:'The app ID is missing'};
const LOOK={bg:'#070b16',card:'#0f1526',ink:'#f4f7ff',mute:'#97a3bd',ac:'#5b9dff',btn:'#2b68d6',on:'#ffffff',ok:'#66d16f',warn:'#ffb938',of:'#b98cff',grid:24,icon:'plum-purple',glass:false};
// Must match the Card and Look types in Shared/ReupActivity.swift, or iPhone drops the card without a word.
const cardOf=c=>({id:String(c.id),kind:c.kind,headline:String(c.headline).slice(0,240),art:String(c.art||'box'),count:Math.round(c.count)||1,left:String(c.left).slice(0,200),right:String(c.right).slice(0,60),pct:Math.round(c.pct),act:c.act,exp:0});
const lookOf=l=>Object.fromEntries(Object.entries(LOOK).map(([k,d])=>[k,typeof l[k]==typeof d&&l[k]!==''?k=='grid'?Math.round(l[k]):l[k]:d]));
const goes=c=>!c?'':c.kind=='offer'?'msg':c.act=='repost'?'make':'';

export class Checker extends DurableObject{
 constructor(ctx,env){super(ctx,env);this.d=null;this.chain=Promise.resolve();this.loop=null;this.imap=null}
 async data(){if(!this.d){const m=await this.ctx.storage.get(['cfg','st','pend','box','live','log','stat']);this.d={cfg:m.get('cfg')||null,st:m.get('st')||'',pend:m.get('pend')||[],box:m.get('box')||null,live:m.get('live')||{},log:m.get('log')||[],stat:m.get('stat')||{}}}return this.d}
 save(...k){const o={};for(const x of k)o[x]=this.d[x];return this.ctx.storage.put(o)}
 // One change at a time, so a new email and a button press can't trip over each other.
 lock(f){const p=this.chain.then(f);this.chain=p.catch(e=>console.log('failed',e&&e.message));return p}
 async wake(){const d=await this.data();if(!d.cfg)return;await this.ctx.storage.setAlarm(Date.now()+6e4);if(!this.loop){this.stop=false;this.loop=this.watch().finally(()=>this.loop=null)}}
 async alarm(){const d=await this.data();if(!d.cfg)return;await this.wake()}
 async watch(){let wait=3e3;while(!this.stop){const d=await this.data();if(!d.cfg)return;const c=this.imap=new Imap(d.cfg.acct,this.env.PLAIN);try{
   const box=await c.open();if(!d.box||d.box.validity!=box.validity){d.box={validity:box.validity,last:box.next-1};await this.save('box')}
   for(;;){const m=await c.fetchNew(d.box.last);if(this.stop)break;if(m.length)await this.lock(()=>this.took(m));d.stat={...d.stat,ok:Date.now(),on:1,err:'',bad:0};if(Date.now()-(this.savedStat||0)>36e5||wait>3e3||m.length){this.savedStat=Date.now();await this.save('stat')}wait=3e3;await c.idle(54e4);if(this.stop)break}
  }catch(e){if(this.stop)break;const was=d.stat.on;d.stat={...d.stat,on:0,bad:d.stat.bad||Date.now(),err:was&&wait==3e3?'':e.message||'Connection lost'};
   if(d.stat.err&&!d.stat.told&&(e.auth||Date.now()-d.stat.bad>18e5)){d.stat.told=1;this.alert({id:'mail',title:'Reup lost your mailbox',body:e.message+'. Open Reup to reconnect.'}).catch(()=>{})}
   await this.save('stat');c.close();await sleep(wait);wait=e.auth?18e5:Math.min(wait*2,3e5);if(e.auth){while(wait>0&&!this.stop){await sleep(3e4);wait-=3e4}wait=3e3}}
  finally{c.close()}if(this.d&&this.d.stat.on&&this.d.stat.told){this.d.stat.told=0}}}
 async jwt(a){if(this.tok&&this.tok.kid==a.kid&&this.tok.team==a.team&&this.tok.p8==a.p8&&Date.now()-this.tok.at<24e5)return this.tok.t;let k;try{const d=Uint8Array.from(atob(a.p8.replace(/-----[^-]+-----|\s/g,'')),c=>c.charCodeAt(0));k=await crypto.subtle.importKey('pkcs8',d,{name:'ECDSA',namedCurve:'P-256'},false,['sign'])}catch{throw new Error("That file isn't an Apple push key (.p8)")}
  const h=b64u(JSON.stringify({alg:'ES256',kid:a.kid}))+'.'+b64u(JSON.stringify({iss:a.team,iat:Math.floor(Date.now()/1e3)})),t=h+'.'+b64u(await crypto.subtle.sign({name:'ECDSA',hash:'SHA-256'},k,new TextEncoder().encode(h)));this.tok={t,p8:a.p8,kid:a.kid,team:a.team,at:Date.now()};return t}
 // kind: liveactivity, alert or background
 async apns(kind,token,payload,extra={},a=this.d.cfg.apns){if(!token)throw new Error('Open Reup once so Apple can give it a push address');const hosts=this.env.PUSH?[this.env.PUSH]:['https://api.push.apple.com','https://api.sandbox.push.apple.com'];if(a.sandbox)hosts.reverse();let last;
  for(const[n,h]of hosts.entries()){for(let t=0;t<3;t++){let r;try{r=await fetch(`${h}/3/device/${token}`,{method:'POST',headers:{authorization:'bearer '+await this.jwt(a),'apns-topic':a.topic+(kind=='liveactivity'?'.push-type.liveactivity':''),'apns-push-type':kind,'apns-priority':kind=='background'?'5':'10','apns-expiration':String(Math.floor(Date.now()/1e3)+21600),...extra},body:JSON.stringify(payload),signal:AbortSignal.timeout(1e4)})}catch(e){if(/isn't an Apple/.test(e.message))throw e;last=new Error("Couldn't reach Apple");await sleep(500*(t+1));continue}
    if(r.ok){if(n)a.sandbox=!a.sandbox;return}const reason=await r.json().then(j=>j.reason).catch(()=>'')||r.status;last=Object.assign(new Error(WHY[reason]||'Apple refused the alert: '+reason),{reason});if(r.status>=500||r.status==429){await sleep(800*(t+1));continue}break}
   if(!last.reason||!/BadDeviceToken|BadEnvironmentKeyInToken/.test(last.reason))break}throw last}
 start(c,note){const now=Math.floor(Date.now()/1e3);return this.apns('liveactivity',this.d.cfg.dev.start,{aps:{timestamp:now,event:'start','content-state':{cards:[cardOf(c)],look:lookOf(this.look())},'attributes-type':'ReupCard',attributes:{key:String(c.id)},alert:{title:note.title,body:note.body,sound:'default'},'relevance-score':100}})}
 alert(n,c){return this.apns('alert',this.d.cfg.dev.alert,{aps:{alert:{title:n.title,body:n.body},sound:'default','thread-id':'reup'},key:String(n.id),go:goes(c)},{'apns-collapse-id':'reup-'+String(n.id).slice(0,50)})}
 async took(m){const d=this.d,now=Date.now(),mails=m.map(([id,raw])=>({uid:d.box.validity+'-'+id,raw,now}));const o=JSON.parse(Reup.background(d.st,JSON.stringify(d.pend),JSON.stringify(mails),'[]'));
  d.pend=d.pend.concat(o.events).slice(-200);d.log=o.log.reverse().concat(d.log).slice(0,20);d.box.last=Math.max(d.box.last,...m.map(x=>x[0]));await this.save('pend','log','box');await this.sync(o.notes)}
 look(){try{return JSON.parse(this.d.st).look||{}}catch{return{}}}
 // Starts a live card for everything new. Reup itself changes or removes cards later, right on the phone.
 async sync(notes,quiet){const d=this.d;if(!d.cfg)return;const o=JSON.parse(Reup.background(d.st,JSON.stringify(d.pend),'[]','[]')),now=Date.now(),done=new Set;let err='',sent=0;
  for(const[id,t]of Object.entries(d.live))if(now-t>1e8)delete d.live[id];
  for(const c of o.cards){if(d.live[c.id])continue;d.live[c.id]=now;done.add(c.id);if(quiet)continue;sent++;await this.save('live');
   const n=notes.find(n=>n.id==c.id)||{id:c.id,title:c.headline,body:`${c.left}. ${c.right}`};let ok=false;
   if(o.la)try{await this.start(c,n);ok=true}catch(e){err=e.message}
   // Regular one too if wanted, if the live card failed, or if so many cards are up that iPhone may refuse another.
   if(o.push||(o.la&&(!ok||o.cards.length>3)))try{await this.alert(n,c)}catch(e){err=err||e.message}}
  for(const n of notes)if(!done.has(n.id)&&o.push){sent++;try{await this.alert(n,o.cards.find(c=>c.id==n.id))}catch(e){err=e.message}}
  if(sent)d.stat.push=err;await this.save('live','stat','cfg')}
 status(){const s=this.d.stat;return{on:!!s.on,ok:s.ok||0,err:s.err||'',push:s.push||''}}

 async fetch(req){const u=new URL(req.url),p=u.pathname,d=await this.data();
  const key=(req.headers.get('Authorization')||'').replace(/^Bearer /,''),mine=d.cfg&&key.length>=32&&await sha(key)==d.cfg.key;
  if(p=='/pair'){
   if(key.length<32)return J({err:'Bad request'},400);const now=Date.now();this.tries=(this.tries||[]).filter(t=>now-t<36e5);if(this.tries.length>=15)return J({err:'Too many tries. Wait an hour.'},429);this.tries.push(now);
   const b=await req.json(),a={user:String(b.user||'').slice(0,200),pass:String(b.pass||'').slice(0,500),host:String(b.host||'').toLowerCase().slice(0,200),port:993};if(this.env.PLAIN)a.port=+b.port;
   if(!this.env.PLAIN&&!/^(?=.*[a-z])[a-z0-9-]+(\.[a-z0-9-]+)+$/.test(a.host))return J({err:'Check the mail server name'},400);
   // Already in use: only the same mailbox, with a working password, can take over (a reinstalled app).
   if(d.cfg&&!mine&&(d.cfg.acct.user!=a.user||d.cfg.acct.host!=a.host))return J({err:'This checker belongs to another mailbox'},403);
   const t=x=>/^[0-9a-f]{32,400}$/i.test(x||'')?x:'',dev={alert:t(b.tokens&&b.tokens.alert),start:t(b.tokens&&b.tokens.start)},ap={p8:String(b.p8||'')||(mine&&d.cfg.apns.p8)||'',kid:String(b.kid||'').trim(),team:String(b.team||'').trim(),topic:String(b.topic||''),sandbox:!!b.sandbox};
   if(!/PRIVATE KEY/.test(ap.p8)||ap.p8.length>2e3)return J({err:'Choose your Apple push key (.p8)'},400);if(!/^[A-Z0-9]{10}$/.test(ap.kid)||!/^[A-Z0-9]{10}$/.test(ap.team))return J({err:'Key ID and Team ID are 10 letters and numbers each'},400);if(!/^[\w.-]{3,150}$/.test(ap.topic))return J({err:'Bad app ID'},400);if(!dev.alert)return J({err:"This phone hasn't received a push address from Apple yet"},400);
   const c=new Imap(a,this.env.PLAIN);let box;try{box=await c.open()}catch(e){return J({err:e.auth?'Email or password not accepted':'Cloudflare could not reach '+a.host},400)}finally{c.close()}
   // A silent push proves that the key, the certificate and this phone fit together.
   try{await this.apns('background',dev.alert,{aps:{'content-available':1}},{},ap)}catch(e){return J({err:e.message},400)}
   await this.halt();d.cfg={key:await sha(key),acct:a,apns:ap,dev};if(!d.box||d.box.validity!=box.validity)d.box={validity:box.validity,last:box.next-1};if(b.state)d.st=String(b.state).slice(0,18e5);d.stat={};await this.save('cfg','box','st','stat');await this.lock(()=>this.sync([],true));await this.wake();return J({ok:true})}
  if(!mine)return J({err:'Not paired'},401);
  if(p=='/state'){const b=await req.json(),k=b.tokens||{};for(const x of['alert','start'])if(/^[0-9a-f]{32,400}$/i.test(k[x]||''))d.cfg.dev[x]=k[x];await this.lock(async()=>{d.st=String(b.state||'').slice(0,18e5);let seen=[];try{seen=JSON.parse(d.st).seen||[]}catch{}const S=new Set(seen);d.pend=d.pend.filter(e=>!S.has(e.uid));await this.save('st','pend','cfg');await this.sync([])});await this.wake();return J({ok:true,...this.status()})}
  if(p=='/sync'){await this.wake();return J({events:d.pend,log:d.log,...this.status()})}
  if(p=='/test'){const b=await req.json(),go=async()=>{const e=[];if(b.on)await this.start({...b.card,id:'mtest'},b.note).catch(x=>e.push(x.message));if(b.push||!b.on||e.length)await this.alert({...b.note,id:'mtest'}).catch(x=>e.push(x.message));d.stat.push=e[0]||'';await this.save('stat','cfg')};this.ctx.waitUntil(sleep(5e3).then(go).catch(()=>{}));return J({ok:true})}
  if(p=='/off'){await this.halt();await this.ctx.storage.deleteAlarm();await this.ctx.storage.deleteAll();this.d=null;return J({ok:true})}
  return J({err:'Not found'},404)}
 async halt(){this.stop=true;if(this.imap)this.imap.close();if(this.loop)await Promise.race([this.loop,sleep(4e3)]);this.loop=null}
}
export default{async fetch(req,env){const p=new URL(req.url).pathname;if(req.method!='POST'||!/^\/(pair|state|sync|test|off)$/.test(p))return new Response('Reup checker');if(!req.headers.get('Authorization'))return J({err:'Not paired'},401);if(+req.headers.get('Content-Length')>2e6)return J({err:'Too big'},413);return env.CHECKER.get(env.CHECKER.idFromName('reup')).fetch(req)}};
