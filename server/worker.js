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
/* Reup core: reads Depop emails and writes the notification + Live Activity content.
   Runs in the page AND in the app's background checker (plain JavaScriptCore, no DOM), so keep it dependency free. */
var Reup=(function(){
const CAT={shirt:'Shirts',pants:'Pants',jacket:'Jackets',shoes:'Shoes',box:'Something else'};
const sort=t=>/\b(shoes?|sneakers?|boots?|trainers?|heels|loafers?|sandals?|cleats|slides|converse|vans|jordans?|dunks?)\b/i.test(t)?'shoes':/\b(jackets?|coat|bomber|puffer|windbreaker|parka|blazer|vest|trench)\b/i.test(t)?'jacket':/\b(pants?|jeans?|trousers?|cargos?|shorts|jorts|sweatpants|joggers|slacks)\b/i.test(t)?'pants':/\b(t-?shirts?|shirts?|tee|tees|top|sleeve|thermal|polo|hoodie|sweater|sweatshirt|crewneck|jersey|tank|flannel|henley|zip-?up)\b/i.test(t)?'shirt':'box';
const words=t=>String(t).toLowerCase().match(/[\p{L}\p{N}]+/gu)||[],norm=t=>words(t).join(' ');
const cash=n=>'$'+(+n||0).toFixed(n%1?2:0);
const need=i=>!i.live&&i.qty>0,isLow=i=>i.qty>0&&i.qty<=i.low;

/* ---- raw email -> {from,subject,text,ts}. Input is the message as a byte string. ---- */
const utf8=b=>{try{return decodeURIComponent(b.replace(/[%\x80-\xff]/g,c=>'%'+c.charCodeAt(0).toString(16).padStart(2,'0')))}catch(e){return b}};
const b64=s=>{const A='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';let o='',v=0,n=0;for(const c of s){const x=A.indexOf(c);if(x<0)continue;v=v<<6|x;n+=6;if(n>=8){n-=8;o+=String.fromCharCode(v>>n&255);v&=(1<<n)-1}}return o};
const qp=s=>s.replace(/=\r?\n/g,'').replace(/=([0-9a-f]{2})/gi,(_,h)=>String.fromCharCode(parseInt(h,16)));
const cs=(b,c)=>/utf-?8|ascii/i.test(c||'utf-8')?utf8(b):b;
const mimeWord=s=>s.replace(/\?=\s+=\?/g,'?==?').replace(/=\?([^?]+)\?([bq])\?([^?]*)\?=/gi,(_,c,e,t)=>cs(/b/i.test(e)?b64(t):qp(t.replace(/_/g,' ')),c));
const ent={amp:'&',lt:'<',gt:'>',quot:'"',apos:"'",nbsp:' ',pound:'£',euro:'€',rsquo:'’',lsquo:'‘',ldquo:'“',rdquo:'”',hellip:'…',ndash:'-',mdash:'-',zwnj:'',zwj:'',shy:''};
const html2=h=>h.replace(/<!--[\s\S]*?-->/g,'').replace(/<(style|script|head|title)\b[\s\S]*?<\/\1>/gi,'').replace(/\s+/g,' ').replace(/<(br|\/p|\/div|\/td|\/tr|\/li|\/h\d|\/a|\/table)\b[^>]*>/gi,'\n').replace(/<[^>]*>/g,'').replace(/&#(x?)([0-9a-f]+);/gi,(_,x,n)=>{try{return String.fromCodePoint(parseInt(n,x?16:10))}catch(e){return ''}}).replace(/&(\w+);/g,(m,n)=>n in ent?ent[n]:m);
const clean=t=>t.replace(/[\u200b-\u200f\u034f\u00ad\ufeff\u2007]/g,'').split(/\r?\n/).map(l=>l.replace(/[\s\u00a0]+/g,' ').trim()).filter(Boolean).join('\n');
const struck=h=>{const cl=[...h.matchAll(/\.([\w-]+)[^{}]*\{[^}]*line-through/gi)].map(m=>m[1]),mark=(m,_,x)=>` [was ${x.replace(/<[^>]*>/g,' ').trim()}] `;
 h=h.replace(/<(s|del|strike)(?:\s[^>]*)?>([\s\S]*?)<\/\1>/gi,mark).replace(/<(span|p|td|div|font|b|strong|em)\b[^>]*line-through[^>]*>([\s\S]*?)<\/\1>/gi,mark);
 for(const c of cl)h=h.replace(new RegExp('<(span|p|td|div|font|b|strong|em)\\b[^>]*class="[^"]*\\b'+c+'\\b[^"]*"[^>]*>([\\s\\S]*?)<\\/\\1>','gi'),mark);return h};
function part(raw,d){
 const m=/\r?\n\r?\n/.exec(raw),h=(m?raw.slice(0,m.index):raw).replace(/\r?\n[ \t]+/g,' '),body=m?raw.slice(m.index+m[0].length):'',H=n=>(new RegExp('^'+n+':\\s*(.*)$','im').exec(h)||[])[1]||'';
 const ct=H('Content-Type')||'text/plain',b=/boundary="?([^";]+)"?/i.exec(ct),r={H,plain:'',html:''};
 if(b&&d<6){for(const p of ('\r\n'+body).split('\n--'+b[1].trim()).slice(1)){if(p.startsWith('--'))break;const q=part(p.replace(/^[ \t]*\r?\n/,''),d+1);r.plain+=q.plain;r.html+=q.html}return r}
 if(!/^text\//i.test(ct.trim())||/attachment/i.test(H('Content-Disposition')))return r;
 const e=H('Content-Transfer-Encoding'),t=cs(/base64/i.test(e)?b64(body):/quoted/i.test(e)?qp(body):body,(/charset="?([^";\s]+)/i.exec(ct)||[])[1]);
 if(/html/i.test(ct))r.html+=t;else r.plain+=t+'\n';return r}
function read(raw){const p=part(raw,0),from=mimeWord(p.H('From')),a=(/<([^>]+)>/.exec(from)||[,from])[1].trim().toLowerCase(),t=Date.parse(p.H('Date').replace(/\(.*?\)/g,''));
 const h=clean(html2(struck(p.html))),pl=clean(p.plain);return{from:a,name:clean(from.replace(/<[^>]*>/,'').replace(/"/g,''))||a,subject:clean(mimeWord(utf8(p.H('Subject')))),text:h.length>=pl.length||h.length>40?h:pl,html:p.html,ts:t||0,rc:Date.parse(((/;([^;]*)$/.exec(p.H('Received'))||[])[1]||'').replace(/\(.*?\)/g,''))||0}}

/* ---- what is this email? ---- */
const MONEY=/(?:US|CA|AU)?[$£€]\s?(\d[\d,]*(?:\.\d{1,2})?)/,num=s=>+String(s).replace(/,/g,'');
const NOTMINE=/(password|verif|log ?in|sign ?in|your (purchase|refund)|you(’|')?(ve)? (just )?bought|thanks for (your order|shopping)|review|feedback|paid out|payout|deliver|on (its|the) way|has shipped|remind|don(’|')?t forget|price drop|liked your|started following|your offer|you made an offer|accepted|declined|expired|withdrawn|cancel)/i;
const OFFER=/\b(new offer|(made|sent)( you)? an? (new |counter[ -]?)?offer|(received|got|have|ve got) an? (new )?offer|offer (received|on your|for your|from)|offered( you)? [$£€])/i;
const SALE=/(\byou(’|')?(ve| have)? (just |been )?(sold|made a sale)\b|\byour (item|listing|order)?[^.\n]{0,60}\b(has|have|just|was)? ?(been )?sold\b|\b(it(’|')s|item|order) sold\b|^sold\b|\bsold!|\bnew (sale|order)\b|\bmade a sale\b|\b(bought|purchased) your\b)/i;
/* Depop's own sale email: "Sale details", then title / Size / price for each item, "Ship to", "Buyer info", "Payment details" and "What you'll receive". */
function receipt(L,items){
 const at=(re,from=0)=>{const n=L.findIndex((l,x)=>x>=from&&re.test(l));return n},cost=l=>{const m=MONEY.exec(l||'');return m?num(m[1]):0};
 const a=at(/^(sale|order|item) details:?$/i);if(a<0)return null;
 let b=at(/^(ship(ping)?( it)? (to|address)|deliver to|buyer info|payment details|what you(’|')?ll receive)\b/i,a+1);if(b<0)b=Math.min(L.length,a+40);
 const rows=[];let cur=null;
 for(const l of L.slice(a+1,b)){const p=cost(l),rest=norm(l.replace(new RegExp(MONEY.source,'g'),'')),q=/^(?:qty|quantity)\s*:?\s*(\d{1,2})$|^x\s?(\d{1,2})$/i.exec(l);
  if(q){if(cur)cur.n=Math.max(1,+(q[1]||q[2]));continue}
  if(p&&rest.length<3){if(cur)cur.price=cur.price?Math.min(cur.price,p):p;continue}
  if(/^(size|colou?r|brand|condition|sku|bundle|\d+ items?)\b\s*(:|#|$|discount)/i.test(l)||/^(one size|x{0,3}[sml]|\d{1,2}(["”]|\.5)?|view (item|listing|order).*)$/i.test(l)||rest.length<2||cur&&!cur.price&&cur.title==l)continue;
  rows.push(cur={title:l.slice(0,120),price:0,n:1})}
 if(!rows.length)return null;
 // The same title twice is two of that item.
 const got=[];for(const x of rows){const y=got.find(y=>y.title==x.title&&y.price==x.price);y?y.n+=x.n:got.push(x)}
 for(const x of got){const t=norm(x.title.replace(/\s*(…|\.\.\.)\s*$/,'')),cut=/(…|\.\.\.)\s*$/.test(x.title);
  const i=items.filter(i=>{const k=norm(i.match||i.name);return k&&((' '+t+' ').includes(' '+k+' ')||cut&&t.split(' ').length>2&&k.startsWith(t))}).sort((p,q)=>norm(q.match||q.name).length-norm(p.match||p.name).length)[0];
  x.id=i?i.id:0;if(i)x.title=i.name}
 // What really lands in the balance, after Depop's fees. A bundle shares it out by each item's price.
 const w=at(/^(what you(’|')?ll (receive|get|earn)|you(’|')?ll (receive|get|earn)|your earnings|you earned?)\b/i,a);let pay=0;if(w>=0)for(let x=w;x<Math.min(L.length,w+4)&&!pay;x++)pay=cost(L[x]);
 if(pay){const sum=got.reduce((s,x)=>s+x.price*x.n,0),cnt=got.reduce((s,x)=>s+x.n,0);got.forEach(x=>x.price=Math.round((sum?pay*x.price/sum:pay/cnt)*100)/100);
  const off=Math.round((pay-got.reduce((s,x)=>s+x.price*x.n,0))*100)/100,y=got.find(x=>x.n==1);if(off&&y)y.price=Math.round((y.price+off)*100)/100}
 const u=at(/^buyer info/i,a);let by='';if(u>=0)for(const l of L.slice(u+1,u+5)){if(!/^@?[\w.-]{1,30}$/.test(l))break;by=l.replace(/^@/,'')}
 return{kind:'sale',by,items:got.map(x=>({id:x.id,title:x.title,price:x.price,amt:0,n:x.n}))}}
function parse(m,items){
 const s=m.subject,t=m.text,head=t.slice(0,600);
 if(!/(@|\.)depop\.com$/.test(m.from))return{kind:'skip',why:'Not from Depop'};
 let kind=OFFER.test(s)&&!/your offer|you made/i.test(s)?'offer':NOTMINE.test(s)?'':SALE.test(s)?'sale':OFFER.test(head)&&!NOTMINE.test(head)?'offer':SALE.test(head)&&!NOTMINE.test(head)?'sale':'';
 if(!kind)return{kind:'skip',why:'Not a sale or an offer'};

 const T=t.replace(/\[was [^\]]*\]/g,' '),L=T.split('\n').map(l=>l.trim()).filter(Boolean),all=' '+norm(s+' '+T)+' ',key=i=>norm(i.match||i.name);
 const sold=kind=='sale'&&receipt(L,items||[]);if(sold)return sold;
 // Every price in the email, minus shipping, fees, totals, savings and "was" prices.
 const G=new RegExp(MONEY.source,'g'),BAD=/shipping|postage|\bfees?\b|total|\btax\b|\bsave|saving|discount|% ?off|earn|payout|balance|credit|\bwas\b|original|\brrp\b|you(’|')?ll (get|receive)|protection/i,lone=l=>MONEY.test(l)&&norm(l.replace(G,'')).length<3;
 const P=[];L.forEach((l,n)=>{const m=l.match(G);if(!m)return;const bad=BAD.test(l)||(lone(l)&&n>0&&!MONEY.test(L[n-1])&&BAD.test(L[n-1])&&L[n-1].length<40);m.forEach(x=>P.push({n,bad,v:num(MONEY.exec(x)[1])}))});
 const good=(a,b)=>P.filter(p=>!p.bad&&p.n>=a&&p.n<b).map(p=>p.v),low=a=>a.length?Math.min(...a):0;
 // "Item price $60 / Discount -$15" means it sold for $45.
 const cutBy=()=>{for(let n=0;n<L.length;n++)if(/\bdiscount\b/i.test(L[n])&&!/%/.test(L[n])){const m=MONEY.exec(L[n])||(L[n+1]&&lone(L[n+1])&&MONEY.exec(L[n+1]));if(m)return num(m[1])}return 0};
 // Cut-off titles ("Grunge skull chain neck…") still count when they are the start of a listed title.
 const cut=[s,...L].flatMap(l=>{const c=/(.{12,}?)\s?(…|\.\.\.)/.exec(l);return c?[norm(c[1])]:[]});
 let hit=(items||[]).filter(i=>{const k=key(i);return k&&(all.includes(' '+k+' ')||cut.some(c=>c.split(' ').length>2&&k.startsWith(c)))});
 hit=hit.filter(i=>!hit.some(j=>j!==i&&key(j)!==key(i)&&(' '+key(j)+' ').includes(' '+key(i)+' ')));
 const lineOf=i=>{const k=key(i).split(' ').slice(0,3).join(' ');return L.findIndex(l=>norm(l).includes(k))};
 const no=new Set('protection has paid will is and name address s details info service note message your the you someone buyer they just item items was been have congrats offer who user member shipping order label'.split(' ')),nm=x=>x&&!no.has(x.toLowerCase())?x:'';
 const st=s+'\n'+T,by=nm((/(?:^|[\s(])@([\w.-]{2,30})\b/.exec(st)||[])[1])||nm((/\b([\w.-]{3,30}) (?:has |just )?(?:made|sent|bought|purchased|offered)\b/i.exec(st)||[])[1])||nm((/\b(?:buyer|bought by|sold to|purchased by|offer from)\s*:?\s+([\w.-]{3,30})/i.exec(st)||[])[1]);
 const said=+(/\b(\d{1,2}) items?\b/i.exec(st)||[])[1]||0,many=said>1||/\bbundle\b/i.test(st);
 // Titles sitting above a price.
 const skip=/^(hi|hey|hello|congrat|you|total|subtotal|shipping|postage|fee|view|see|open|accept|decline|counter|price|item price|size|qty|quantity|order|buyer|the depop|depop|item|offer|sold|condition|brand|colou?r|discount|thanks|thank you|cheers|love|regards|team depop|find a|download|scan|print|make sure|here(’|')?s|now it|ship to|sale details|payment|pack up|covered by|learn more|next steps|need inspiration)\b|team depop|depop team|drop-?off|shipping label/i,isT=l=>l&&words(l).length>1&&l.length<200&&!MONEY.test(l)&&!skip.test(l)&&!BAD.test(l)&&!/[.!?]$/.test(l)&&!SALE.test(l)&&!OFFER.test(l);
 const rows=[];for(const p of P)if(!p.bad&&lone(L[p.n])){let b=null;for(let x=p.n-1;x>=Math.max(0,p.n-5);x--){if(P.some(q=>q.n==x&&!q.bad))break;if(isT(L[x])&&(!b||L[x].length>b.length))b=L[x]}
  const o=b?rows.find(r=>r.title==b):rows[rows.length-1];if(o)o.price=Math.min(o.price,p.v);else if(b)rows.push({title:b,price:p.v,n:p.n})}
 const qtyAt=n=>{for(const l of L.slice(n+1,n+7)){const m=/^(?:qty|quantity)\s*:?\s*(\d{1,2})$/i.exec(l)||/^x\s?(\d{1,2})$/i.exec(l);if(m)return Math.max(1,+m[1])}return 1};
 const stop=n=>Math.min(n+7,...hit.map(lineOf).filter(x=>x>n),...P.filter(p=>p.bad&&p.n>n).map(p=>p.n),L.length);
 if(kind=='offer'){
  const n=hit.length?lineOf(hit[0]):-1,lab=[];[s,...L].forEach((l,x,a)=>{const m=/\boffer(?:ed)?\b[^$£€]{0,30}[$£€]\s?(\d[\d,]*(?:\.\d{1,2})?)/i.exec(l)||/[$£€]\s?(\d[\d,]*(?:\.\d{1,2})?)\s+offer\b/i.exec(l)||(/^(?:their |buyer(?:’|')?s |new |the )?offer(?: price| amount)?:?$/i.test(l)&&a[x+1]&&lone(a[x+1])&&MONEY.exec(a[x+1]));if(m)lab.push(num(m[1]))});
  let c=good(0,L.length);if(n>=0&&good(Math.max(0,n-6),n+8).length)c=good(Math.max(0,n-6),n+8);
  // A buyer never offers more than the price, so the lowest real price near the item is the offer.
  const amt=low([...lab,...(lab.length>1||!lab.length?c:c.filter(v=>v<=lab[0]))]),list=low(c.filter(v=>v>amt));
  const t0=hit[0]?hit[0].name:rows[0]?rows[0].title:(/[“"]([^”"]{4,120})[”"]/.exec(st)||[])[1]||'Offer'+(by?' from @'+by:'');
  return{kind,by,items:[{id:hit[0]?hit[0].id:0,title:t0.slice(0,120),price:list||(hit[0]&&hit[0].price>=amt?hit[0].price:0),amt,n:1}]}}
 const out=hit.map(i=>{const n=lineOf(i);return{id:i.id,title:i.name,price:(n>=0&&low(good(n,stop(n))))||i.price,amt:0,n:n>=0?qtyAt(n):1,at:n}});
 const mine=r=>hit.some(i=>norm(r.title).includes(key(i))||key(i).startsWith(norm(r.title).slice(0,24)));
 if(!hit.length||many)rows.filter(r=>!mine(r)).slice(0,hit.length?Math.max(0,(said||9)-hit.length):many?said||9:1).forEach(r=>out.push({id:0,title:r.title.slice(0,120),price:r.price,amt:0,n:qtyAt(L.indexOf(r.title)),at:r.n}));
 if(!out.length){const q=/[“"]([^”"]{4,120})[”"]/.exec(st);let l=q&&q[1];if(!l){l=L.find(l=>/^[^$£€]{6,120}[-,:]?\s[$£€]\d/.test(l)&&!skip.test(l)&&!BAD.test(l));l=l&&l.replace(G,'').replace(/[-,:\s]+$/,'')}out.push({id:0,title:(l||L.find(isT)||s).slice(0,120),price:low(good(0,L.length)),amt:0,n:1,at:0})}
 // "You sold 2 items" with one title means two of that item.
 if(out.length==1&&said>1&&out[0].n==1)out[0].n=said;
 const d=out.length==1?cutBy():0;if(d&&d<out[0].price&&good(0,L.length).every(v=>v>=out[0].price))out[0].price=Math.round((out[0].price-d)*100)/100;
 return{kind,by,items:out.sort((a,b)=>a.at-b.at).map(({at,...x})=>x)}}

/* ---- words and cards ---- */
// The start of a listing title, for things that aren't on the list. Never says Y2K or relaxed.
const drop=t=>String(t).replace(/\brelaxed[ -]fit\b|\brelaxed\b|\by2k\b/gi,' ').replace(/\s+/g,' ').replace(/\(\s*\)/g,'').replace(/\s+([,.!])/g,'$1').replace(/^[\s,.\-–|/&+]+/,'').trim();
const brief=(t,max)=>{const w=drop(bare(t).replace(/\s*(…|\.\.\.)\s*$/,'')).split(' ');let o='';for(const x of w){if(o&&(o+' '+x).length>max)break;o+=(o?' ':'')+x}
 for(let p='';p!=o;){p=o;o=o.replace(/[\s,.\-–|/&+(]+$/,'').replace(/\s(and|with|w|for|in|of|the|a|an|by|on|to|x)$/i,'')}return o||'an item'};
// noun -> [singular, plural]; pairs are things you call "jeans" or "gloves", not "a jean".
const ONE='necklace choker pendant bracelet bangle cuff ring brooch pin keychain charm belt buckle chain wallet purse handbag bag tote backpack hat cap beanie scarf bandana tie watch shirt t-shirt tee top tank thermal polo hoodie sweater sweatshirt cardigan jersey flannel henley blouse corset jacket coat bomber puffer windbreaker parka blazer vest dress skirt poster patch lighter figure plush lanyard mask'.split(' '),PAIR='gloves mittens jeans pants trousers cargos shorts jorts sweatpants joggers leggings shoes sneakers boots trainers heels loafers sandals slides earrings socks sunglasses glasses warmers'.split(' ');
const SAME={'t shirt':'t-shirt',tees:'tee',jean:'jeans',glove:'gloves',shoe:'shoes',boot:'boots',sneaker:'sneakers',earring:'earrings',pant:'pants',trouser:'trousers',cargo:'cargos',sock:'socks',jort:'jorts',zip:'hoodie'},ART={necklace:'necklace',bracelet:'bracelet',cuff:'cuff',chain:'chain',belt:'belt',gloves:'gloves',shirt:'shirt',pants:'pants',jacket:'jacket',shoes:'shoes',chip:'necklace'};
const pl=w=>/(s|x|ch|sh)$/.test(w)?w+'es':/[^aeiou]y$/.test(w)?w.slice(0,-1)+'ies':w+'s';
function noun(title,art){const w=words(String(title).replace(/t-shirts?/gi,'tee').split(/\s(?:with|w\/|for)\s/i)[0]);let f='';
 for(let x of w){if(SAME[x])x=SAME[x];if(ONE.includes(x)||PAIR.includes(x))f=x;else{const o=ONE.find(y=>pl(y)==x);if(o)f=o}}
 return f||ART[art]||''}
const an=w=>(/^[aeiou]/i.test(w)?'an ':'a ')+w;
// "a necklace", "a pair of gloves", "2 belts", "a bundle of gloves and jeans"
function phrase(L,room=36){const m=new Map,max=L.length>1?Math.min(22,room):room;L.forEach(x=>{const w=(!x.e||x.i)&&noun(x.title,x.art)||'?'+brief(x.title,max);m.set(w,(m.get(w)||0)+x.n)});
 const say=(w,n,b)=>w[0]=='?'?(n>1?n+' of ':'')+w.slice(1):PAIR.includes(w)?(n>1?`${n} pairs of ${w}`:b?w:'a pair of '+w):n>1?n+' '+pl(w):an(w);
 if(m.size==1){const[[w,n]]=m;return say(w,n)}
 const p=[...m].sort((a,b)=>PAIR.includes(b[0])-PAIR.includes(a[0])).map(([w,n])=>say(w,n,1));return'a bundle of '+(p.length>3?p.slice(0,2).join(', ')+' and '+(p.length-2)+' more':p.slice(0,-1).join(', ')+' and '+p[p.length-1])}
const gid=e=>e.uid?String(e.uid).replace(/-low$|\..*$/,''):e.g||e.id,cid=e=>(e.uid?'m':'e')+gid(e);
const em=(S,k)=>{const x=S.em&&S.em[k];return x==null?{offer:'👀',msg:'💬',fb:'⭐'}[k]||'🤑':x};
const cap=s=>s[0].toUpperCase()+s.slice(1),view=(S,E)=>E.map(e=>{const i=S.items.find(x=>x.id==e.item);return{e,i,title:i?i.match&&noun(i.match)?i.match:i.name:e.t||'',name:drop(i?i.name:e.t||''),art:i?i.art:e.cat,n:e.n||1}});
const total=V=>Math.round(V.reduce((a,x)=>a+(x.e.price||(x.i?x.i.price:0))*x.n,0)*100)/100;
function headline(S,E){const V=view(S,E),e=E[0],to=e.by?' to @'+e.by:'',m=em(S,e.k=='offer'?'offer':'sold');
 const cost=(!S.on||S.on.price!==0)&&total(V)?' for '+cash(total(V)):'';
 // The live card has three lines. The title gives way so the buyer and price always fit.
 let what='',end=to+cost+(m?' '+m:'');if(e.k!='offer'){for(const n of[36,30,25,20,16,12,9]){what=phrase(V,n);if(14+what.length+end.length<=92)break}if(V.length>1&&14+what.length+end.length>98)what='a bundle of '+V.reduce((a,x)=>a+x.n,0)+' items'}
 return (e.k=='offer'?(e.by?'@'+e.by:'Someone')+(e.amt?' offered '+cash(e.amt):' sent you an offer'):`You just sold ${what}${to}${cost}`)+(m?' '+m:'')}
const isSale=e=>e.k=='sold'||e.k=='out',wants=(S,e,i)=>!S.on||(S.on[!i?'ext':isSale(e)?'sold':'offer']!==0);
function card(S,E){const V=view(S,E),e=E[0],n=V.reduce((a,x)=>a+x.n,0),c={id:cid(e),kind:e.k=='offer'?'offer':'sale',headline:headline(S,E),art:V[0].art||'box',count:n,left:'',right:'',pct:-1,act:'done'};
 if(e.k=='offer'){if(!V[0].i)c.art='tag';c.left='Tap to answer';return c}
 const sum=total(V),again=V.some(x=>x.i&&need(x.i)&&x.e.k=='sold'&&x.e.open);
 c.right=(n>1?n+' items, ':'')+cash(sum);if(again)c.act='repost';
 c.left=V.length>1?V.map(x=>x.name+(x.i?` (${x.i.qty} left)`:'')).join(', '):V[0].i?(V[0].i.qty?V[0].i.qty+' left'+(isLow(V[0].i)?', running low':'')+(again?'. Repost it':''):'That was the last one'):'Not on your list';return c}
const note=(S,E)=>{const c=card(S,E);return{id:c.id,title:c.headline,body:c.kind=='offer'?c.left+(c.right?', '+c.right.toLowerCase():''):`${c.right}. ${c.left}`}};
const OFFX=3e5,gone=(S,e)=>e.k=='offer'&&e.op&&(!S.on||S.on.offx!==0)?e.op+OFFX:0;
/* What the live card shows, newest first. Sample rows and restocks never go there. */
function cards(S,now){const g=new Map;now=now||Date.now();
 for(const e of S.ev){if(e.loc||!(e.uid||e.id>105)||!(isSale(e)||e.k=='offer')||now-e.ts>864e5)continue;const k=cid(e);g.has(k)?g.get(k).push(e):g.set(k,[e])}
 return[...g.values()].filter(E=>E.some(e=>{const i=S.items.find(x=>x.id==e.item);const x=gone(S,e);return e.open&&!(x&&now>=x)&&wants(S,e,i)&&(e.k=='sold'&&i?need(i):true)})).sort((a,b)=>b[0].ts-a[0].ts).slice(0,4).map(E=>({...card(S,E),ts:E[0].ts,exp:gone(S,E[0])}))}

/* Applies one event to the items, exactly once. Returns the events to store. */
function apply(S,e){const i=S.items.find(x=>x.id==e.item),n=e.n||1,out=[];
 if(e.k!='sold'||!i)return[{...e,item:i?i.id:0,open:1}];
 i.qty=Math.max(0,i.qty-n);i.sold+=n;i.live=0;i.np=0;S.ev.forEach(o=>{if(o.item==i.id&&(o.k=='sold'||o.k=='low'||(o.k=='offer'&&!i.qty)))o.open=0});
 out.push({...e,k:i.qty?'sold':'out',open:1});if(isLow(i))out.push({...e,uid:e.uid?e.uid+'-low':undefined,k:'low',open:1});return out}
/* A button on the live card: repost, later or done. */
function act(S,a,now){let hit=0;for(const e of S.ev){if(cid(e)!=a.key||!(isSale(e)||e.k=='offer'))continue;hit=1;const i=S.items.find(x=>x.id==e.item);
  if(a.act=='repost'&&i&&e.k=='sold'&&i.qty>0){i.live=1;i.np=0;S.ev.forEach(o=>{if(o.item==i.id&&o.k=='sold')o.open=0})}e.open=0}return hit}

/* Background entry. st: saved app state, pend: events found earlier but not yet shown to the page, mails: [{uid,raw,old,now}], acts: live card buttons the page has not seen. */
function background(stJSON,pendJSON,mailsJSON,actsJSON){
 let S;try{S=JSON.parse(stJSON)}catch(e){}if(!S||!S.items)S={items:[],ev:[]};S.ev=S.ev||[];S.on=S.on||{};
 JSON.parse(pendJSON||'[]').forEach(e=>{if(!(S.seen||[]).includes(e.uid))S.ev.push(...apply(S,e))});
 JSON.parse(actsJSON||'[]').forEach(a=>act(S,a));
 const events=[],notes=[],log=[];let last=Date.now();
 for(const m of JSON.parse(mailsJSON||'[]')){let r,p;try{r=read(m.raw);p=parse(r,S.items)}catch(x){r=r||{subject:'(could not read)',ts:0};p={kind:'skip',why:'Could not read'}}
  log.push({uid:m.uid,rc:r.rc||0,s:r.subject.slice(0,120),ts:r.ts||m.now,r:p.kind,n:describe(p)});
  if(m.old||p.kind=='skip'||(S.seen||[]).includes(m.uid))continue;const E=[];
  p.items.forEach((x,n)=>{const i=S.items.find(y=>y.id==x.id),e={uid:m.uid+(n?'.'+n:''),k:p.kind=='sale'?'sold':'offer',item:i?i.id:0,t:x.title,cat:sort(x.title),price:x.price,amt:x.amt,n:x.n,by:p.by,ts:m.now||r.ts,told:1};events.push(e);for(const o of apply(S,e)){S.ev.push(o);if(o.k!='low')E.push(o)}});
  if(E.some(e=>wants(S,e,S.items.find(x=>x.id==e.item))))notes.push(note(S,E))}
 return JSON.stringify({events,notes,cards:cards(S),log,push:S.on.push!==0,la:S.on.la!==0})}
/* A notification from the Depop app itself, handed over by a Shortcuts automation. For sales and offers it beats the email, so it stands in until the email is read.
   Only the emoji from Settings is ever shown, never Depop's own. */
const bare=t=>clean(String(t||'').replace(/[\p{Extended_Pictographic}\u{1F1E6}-\u{1F1FF}\u{1F3FB}-\u{1F3FF}\uFE0F\u20E3]/gu,'')).replace(/\n/g,' ').replace(/\s+([.,!?])/g,'$1').trim();
function notice(stJSON,title,body,now){let S;try{S=JSON.parse(stJSON)}catch(e){}S=S||{};S.on=S.on||{};now=now||Date.now();
 let T=bare(title),B=bare(body);if(T==B)B='';if(/^depop$/i.test(T)){T=B;B=''}
 const t=(T+' '+B).trim(),name=/^@?([\w.-]{3,30})$/.exec(T),solo=name&&!/^(sale|sold|depop|new|hey|offers?|reminder|news|trending|update|boost\w*|messages?|feedback)$/i.test(name[1])?name[1]:'';
 const did=/^(has |have )?(just )?(sent|made|offered|bought|purchased|liked|saved|started|followed|left|gave)\b/i.test(B),ask=/\b(leave|how was|rate your|remind|don(’|')?t forget)\b/i.test(t);
 const isFb=!ask&&/\b(left|gave|received|new|got|have)\b.{0,40}\b(feedback|review|rating)\b|\b[1-5][ -]?stars?\b/i,isMsg=/\bnew messages?\b|\bmessaged you\b|\bsent (you )?a (new )?message\b|\bmessage from\b|\breplied\b/i;
 let kind='';
 if(solo&&B&&!did)kind='msg';
 else if(OFFER.test(t)||/\boffer(ed|s)?\b/i.test(t)&&!/your offer|\d% ?off/i.test(t))kind='offer';
 else if(isMsg.test(t))kind='msg';
 else if(isFb&&isFb.test(t))kind='fb';
 else if(SALE.test(t)||/\b(sold|bought|purchased)\b/i.test(t)&&!/\byou (just )?(bought|purchased)\b/i.test(t))kind='sale';
 const noise=!kind&&(ask||/\b(liked|likes|follow(s|ed|ing)?|saved|bagged|shipped|delivered|refund|price drop|up to|your offer|you bought|you purchased|feedback|review)\b|\d% ?off/i.test(t));
 const by=(/(?:^|\s)@([\w.-]{2,30})/.exec(t)||[])[1]||solo||(/^([\w.-]{3,30}) (?:has |just )*(?:sent|made|offered|bought|purchased|left|gave|messaged|replied)\b/i.exec(T)||[])[1]||(/\bfrom:? ([\w.-]{3,30})$/i.exec(T)||[])[1]||'';
 const who=/^(you|your|someone|depop|a|the)$/i.test(by)?'':by.replace(/[.-]+$/,''),r={kind,by:who,mail:kind=='sale'||kind=='offer'||!kind&&!noise};
 const on=k=>S.on[k]!==0;if(!kind||!on('la')||(kind=='msg'?!on('msg'):kind=='fb'?!on('fb'):!on(kind=='offer'?'offer':'sold')&&!on('ext')))return JSON.stringify(r);
 const c=r.card={id:'mdepop'+now,kind,headline:'',art:kind=='offer'?'tag':'box',count:1,left:'',right:'',pct:-1,act:'done',exp:0,ts:now},$=MONEY.exec(t);
 if(kind=='offer'){c.headline=$?`${who?'@'+who:'Someone'} offered ${cash(num($[1]))}`:who?`@${who} sent you an offer`:'You got a new offer';c.left='Getting the amount'}
 else if(kind=='sale'){const q=SALE.test(T)||/sold|bought|purchased/i.test(T)?T:B;c.headline=q.replace(/[!.]+$/,'').slice(0,110);c.left='Getting the item and price'}
 else if(kind=='msg'){c.headline=who?`New message from @${who}`:'New Depop message';c.left=(isMsg.test(B)?'':B.replace(who?new RegExp('^@?'+who.replace(/[.-]/g,'\\$&')+'\\s*:\\s*','i'):/^$/,'')).slice(0,160)||'Tap to read it'}
 else{c.headline=who?`@${who} left you feedback`:'You got new feedback';const st=/\b([1-5])[ -]?stars?\b/i.exec(t);c.right=st?st[1]+(st[1]=='1'?' star':' stars'):'';c.left=(isFb.test(B)&&B.length<60?'':B).slice(0,160)||'Tap to see it'}
 const m=em(S,{sale:'sold'}[kind]||kind);if(m)c.headline+=' '+m;
 return JSON.stringify(r)}
const describe=p=>p.items?p.items.map(x=>(x.n>1?x.n+' x ':'')+x.title.slice(0,70)+', '+(p.kind=='offer'?'offer '+cash(x.amt)+(x.price?' of '+cash(x.price):''):cash(x.price))).join('; ')+(p.by?', @'+p.by:''):p.why;
return{CAT,sort,words,norm,cash,need,isLow,read,parse,describe,noun,phrase,brief,headline,note,card,cards,gone,cid,apply,act,background,notice}})();
