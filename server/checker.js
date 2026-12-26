/* Reup online checker. Runs on Cloudflare: keeps one read-only line open to the mailbox and sends live cards through PushWard.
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

const hx=c=>/^#[0-9a-f]{3}$/i.test(c||'')?'#'+[...c.slice(1)].map(x=>x+x).join(''):/^#[0-9a-f]{6}$/i.test(c||'')?c:undefined;
function content(c,look,base,token,icons){
 const a=(act,title,icon)=>({url:`${base}/a/${token}/${act}`,method:'POST',title,icon}),to=c.kind=='offer'?'msg':c.act=='repost'?'make':'',tap={url:`reup://open?k=${encodeURIComponent(c.id)}&t=${to}`};
 const x={state:c.headline.slice(0,250),accent_color:hx(c.kind=='offer'?look.of:look.ok),background_color:hx(look.bg),text_color:hx(look.ink),tap_action:tap,subtitle:`${c.left}, ${c.kind=='offer'?c.right.toLowerCase():c.right}`.slice(0,250)};
 if(c.kind=='offer')return{...x,template:'generic',progress:Math.max(0,Math.min(1,(c.pct<0?100:c.pct)/100)),icon:'tag.fill',...(icons&&/^[a-z]+-[a-z]+$/.test(look.icon||'')?{image_url:`${icons}${look.icon}.png`,image_shape:'square'}:{}),url_action:a('done','Handled','checkmark'),secondary_url_action:null};
 return{...x,template:'alert',severity:'info',severity_label:c.count>1?c.count+' SOLD':'SOLD',progress:0,fired_at:Math.floor((c.ts||Date.now())/1e3),icon:'bag.fill',compact_label:'SOLD',url_action:c.act=='repost'?a('repost','Reposted','checkmark'):a('done','Nice','checkmark'),secondary_url_action:c.act=='repost'?a('later','Later','clock'):null}}

export class Checker extends DurableObject{
 constructor(ctx,env){super(ctx,env);this.d=null;this.chain=Promise.resolve();this.loop=null;this.imap=null}
 async data(){if(!this.d){const m=await this.ctx.storage.get(['cfg','st','pend','acts','box','live','log','stat']);this.d={cfg:m.get('cfg')||null,st:m.get('st')||'',pend:m.get('pend')||[],acts:m.get('acts')||[],box:m.get('box')||null,live:m.get('live')||{},log:m.get('log')||[],stat:m.get('stat')||{}}}return this.d}
 save(...k){const o={};for(const x of k)o[x]=this.d[x];return this.ctx.storage.put(o)}
 // One change at a time, so a new email and a button press can't trip over each other.
 lock(f){const p=this.chain.then(f);this.chain=p.catch(e=>console.log('failed',e&&e.message));return p}
 async wake(){const d=await this.data();if(!d.cfg)return;const next=Math.min(Date.now()+6e4,...Object.values(d.live).map(l=>l.exp||Infinity).filter(x=>x>Date.now()).map(x=>x+500));await this.ctx.storage.setAlarm(next);if(!this.loop){this.stop=false;this.loop=this.watch().finally(()=>this.loop=null)}}
 async alarm(){const d=await this.data();if(!d.cfg)return;const t=Date.now();if(Object.values(d.live).some(l=>l.exp&&l.exp<=t||l.until&&l.until<=t)||t-(this.swept||0)>36e5){this.swept=t;await this.lock(()=>this.sync([]))}await this.wake()}
 async watch(){let wait=3e3;while(!this.stop){const d=await this.data();if(!d.cfg)return;const c=this.imap=new Imap(d.cfg.acct,this.env.PLAIN);try{
   const box=await c.open();if(!d.box||d.box.validity!=box.validity){d.box={validity:box.validity,last:box.next-1};await this.save('box')}
   for(;;){const m=await c.fetchNew(d.box.last);if(this.stop)break;if(m.length)await this.lock(()=>this.took(m));d.stat={...d.stat,ok:Date.now(),on:1,err:'',bad:0};if(Date.now()-(this.savedStat||0)>36e5||wait>3e3||m.length){this.savedStat=Date.now();await this.save('stat')}wait=3e3;await c.idle(54e4);if(this.stop)break}
  }catch(e){if(this.stop)break;const was=d.stat.on;d.stat={...d.stat,on:0,bad:d.stat.bad||Date.now(),err:was&&wait==3e3?'':e.message||'Connection lost'};
   if(d.stat.err&&!d.stat.told&&(e.auth||Date.now()-d.stat.bad>18e5)){d.stat.told=1;this.pw('POST','/notifications',{title:'Reup lost your mailbox',body:e.message+'. Open Reup to reconnect.',source_display_name:'Reup',collapse_id:'reup-mail',url:'reup://open?k=mail&t='}).catch(()=>{})}
   await this.save('stat');c.close();await sleep(wait);wait=e.auth?18e5:Math.min(wait*2,3e5);if(e.auth){while(wait>0&&!this.stop){await sleep(3e4);wait-=3e4}wait=3e3}}
  finally{c.close()}if(this.d&&this.d.stat.on&&this.d.stat.told){this.d.stat.told=0}}}
 async pw(method,path,body,key){const r=await fetch((this.env.PUSH||'https://api.pushward.app')+path,{method,headers:{Authorization:'Bearer '+(key||this.d.cfg.pw),'Content-Type':method=='PATCH'?'application/merge-patch+json':'application/json'},body:body?JSON.stringify(body):undefined,signal:AbortSignal.timeout(15e3)});if(!r.ok){const t=await r.text();const e=new Error(`PushWard ${r.status}: ${t.slice(0,200)}`);e.status=r.status;throw e}return r.status==204?null:r.json().catch(()=>null)}
 async took(m){const d=this.d,now=Date.now(),mails=m.map(([id,raw])=>({uid:d.box.validity+'-'+id,raw,now}));const o=JSON.parse(Reup.background(d.st,JSON.stringify(d.pend),JSON.stringify(mails),JSON.stringify(d.acts)));
  d.pend=d.pend.concat(o.events).slice(-200);d.log=o.log.reverse().concat(d.log).slice(0,20);d.box.last=Math.max(d.box.last,...m.map(x=>x[0]));await this.save('pend','log','box');await this.sync(o.notes)}
 look(){try{return JSON.parse(this.d.st).look||{}}catch{return{}}}
 // Makes the phone show exactly the cards that should be up.
 async sync(notes){const d=this.d;if(!d.cfg)return;const o=JSON.parse(Reup.background(d.st,JSON.stringify(d.pend),'[]',JSON.stringify(d.acts))),look=this.look(),want=o.la?o.cards:[],now=Date.now(),failed=new Set;let err='';
  for(const[id,l]of Object.entries(d.live))if(!want.some(c=>c.id==id)&&!(l.until>now)){try{await this.pw('PATCH','/activities/'+l.slug,{state:'ended',dismissal_ttl:0});delete d.live[id]}catch(e){if(e.status==404)delete d.live[id];else err=e.message}}
  for(const c of want){const l=d.live[c.id],token=l?l.token:crypto.randomUUID(),k=content(c,look,d.cfg.base,token,this.env.ICONS),h=await sha(JSON.stringify([k.state,k.subtitle,k.progress,c.act,k.accent_color,k.background_color,k.image_url]));if(l){l.exp=c.exp||0;if(l.h==h)continue}
   const slug='reup-'+String(c.id).toLowerCase().replace(/[^a-z0-9_-]/g,'');try{if(!l)await this.pw('POST','/activities',{slug,name:'Reup',priority:c.kind=='offer'?5:6,dismissal_ttl:0,stale_ttl:86400,ended_ttl:86400});await this.pw('PATCH','/activities/'+slug,{state:'ongoing',content:k,...(l?{}:{sound:'default'})});d.live[c.id]={slug,token,h,exp:c.exp||0}}catch(e){err=e.message;if(!l)failed.add(c.id)}}
  for(const n of notes){if(!(o.push||failed.has(n.id)))continue;const c=o.cards.find(c=>c.id==n.id);try{await this.note(n,c)}catch(e){err=err||e.message}}
  if((d.stat.push||'')!=err){d.stat.push=err}await this.save('live','stat')}
 note(n,c){return this.pw('POST','/notifications',{title:n.title,body:n.body,collapse_id:'reup-'+n.id,thread_id:'reup',source:'reup',source_display_name:'Reup',level:'active',url:`reup://open?k=${encodeURIComponent(n.id)}&t=${!c?'':c.kind=='offer'?'msg':c.act=='repost'?'make':''}`,open_url_on_tap:true})}
 status(){const s=this.d.stat;return{on:!!s.on,ok:s.ok||0,err:s.err||'',push:s.push||''}}

 async fetch(req){const u=new URL(req.url),p=u.pathname,d=await this.data();
  if(p.startsWith('/a/')){const[,,token,act]=p.split('/'),e=Object.entries(d.live).find(([,l])=>l.token==token);if(!e||!['repost','later','done'].includes(act))return J({ok:false},404);await this.lock(async()=>{if(d.live[e[0]])d.live[e[0]].until=0;d.acts.push({id:crypto.randomUUID(),act,key:e[0]});d.acts=d.acts.slice(-100);await this.save('acts');await this.sync([])});return J({ok:true})}
  const key=(req.headers.get('Authorization')||'').replace(/^Bearer /,''),mine=d.cfg&&key.length>=32&&await sha(key)==d.cfg.key;
  if(p=='/pair'){
   if(key.length<32)return J({err:'Bad request'},400);const now=Date.now();this.tries=(this.tries||[]).filter(t=>now-t<36e5);if(this.tries.length>=15)return J({err:'Too many tries. Wait an hour.'},429);this.tries.push(now);
   const b=await req.json(),a={user:String(b.user||'').slice(0,200),pass:String(b.pass||'').slice(0,500),host:String(b.host||'').toLowerCase().slice(0,200),port:993};if(this.env.PLAIN)a.port=+b.port;
   if(!this.env.PLAIN&&!/^(?=.*[a-z])[a-z0-9-]+(\.[a-z0-9-]+)+$/.test(a.host))return J({err:'Check the mail server name'},400);
   // Already in use: only the same mailbox, with a working password, can take over (a reinstalled app).
   if(d.cfg&&!mine&&(d.cfg.acct.user!=a.user||d.cfg.acct.host!=a.host))return J({err:'This checker belongs to another mailbox'},403);
   const pw=String(b.pw||'').trim()||(mine&&d.cfg.pw)||'';if(!/^hlk_\w{10,}$/.test(pw))return J({err:"That doesn't look like a PushWard key. It starts with hlk_"},400);
   const c=new Imap(a,this.env.PLAIN);let box;try{box=await c.open()}catch(e){return J({err:e.auth?'Email or password not accepted':'Cloudflare could not reach '+a.host},400)}finally{c.close()}
   try{await this.pw('GET','/auth/me',null,pw)}catch(e){return J({err:e.status==401||e.status==403?'PushWard did not accept that key':"Couldn't reach PushWard"},400)}
   await this.halt();d.cfg={key:await sha(key),acct:a,pw,base:u.origin};if(!d.box||d.box.validity!=box.validity)d.box={validity:box.validity,last:box.next-1};if(b.state)d.st=String(b.state).slice(0,18e5);d.stat={};await this.save('cfg','box','st','stat');await this.wake();return J({ok:true})}
  if(!mine)return J({err:'Not paired'},401);
  if(p=='/state'){const b=await req.json();await this.lock(async()=>{d.st=String(b.state||'').slice(0,18e5);let seen=[];try{seen=JSON.parse(d.st).seen||[]}catch{}const S=new Set(seen),A=new Set(b.acked||[]);d.pend=d.pend.filter(e=>!S.has(e.uid));d.acts=d.acts.filter(a=>!A.has(a.id));await this.save('st','pend','acts');await this.sync([])});await this.wake();return J({ok:true,...this.status()})}
  if(p=='/sync'){await this.wake();return J({events:d.pend,acts:d.acts,log:d.log,...this.status()})}
  if(p=='/test'){const b=await req.json();this.ctx.waitUntil((async()=>{await sleep(5e3);await this.lock(async()=>{const c=b.card,look=this.look(),token=crypto.randomUUID();const old=d.live.mtest;d.live.mtest={slug:'reup-test',token,h:'',until:Date.now()+12e4};try{if(b.on){await this.pw('POST','/activities',{slug:'reup-test',name:'Reup',priority:7,dismissal_ttl:0,ended_ttl:86400});if(old)await this.pw('PATCH','/activities/reup-test',{state:'ended',dismissal_ttl:0});await this.pw('PATCH','/activities/reup-test',{state:'ongoing',sound:'default',content:content({...c,id:'mtest'},look,d.cfg.base,token,this.env.ICONS)})}if(b.push||!b.on)await this.note(b.note,c);d.stat.push=''}catch(e){d.stat.push=e.message}await this.save('live','stat')})})());return J({ok:true})}
  if(p=='/off'){await this.lock(async()=>{for(const l of Object.values(d.live))await this.pw('PATCH','/activities/'+l.slug,{state:'ended',dismissal_ttl:0}).catch(()=>{})});await this.halt();await this.ctx.storage.deleteAlarm();await this.ctx.storage.deleteAll();this.d=null;return J({ok:true})}
  return J({err:'Not found'},404)}
 async halt(){this.stop=true;if(this.imap)this.imap.close();if(this.loop)await Promise.race([this.loop,sleep(4e3)]);this.loop=null}
}
export default{async fetch(req,env){const p=new URL(req.url).pathname;if(req.method!='POST'||!/^\/(pair|state|sync|test|off|a\/[0-9a-f-]{36}\/[a-z]+)$/.test(p))return new Response('Reup checker');if(!p.startsWith('/a/')&&!req.headers.get('Authorization'))return J({err:'Not paired'},401);if(+req.headers.get('Content-Length')>2e6)return J({err:'Too big'},413);return env.CHECKER.get(env.CHECKER.idFromName('reup')).fetch(req)}};
