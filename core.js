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
function part(raw,d){
 const m=/\r?\n\r?\n/.exec(raw),h=(m?raw.slice(0,m.index):raw).replace(/\r?\n[ \t]+/g,' '),body=m?raw.slice(m.index+m[0].length):'',H=n=>(new RegExp('^'+n+':\\s*(.*)$','im').exec(h)||[])[1]||'';
 const ct=H('Content-Type')||'text/plain',b=/boundary="?([^";]+)"?/i.exec(ct),r={H,plain:'',html:''};
 if(b&&d<6){for(const p of ('\r\n'+body).split('\n--'+b[1].trim()).slice(1)){if(p.startsWith('--'))break;const q=part(p.replace(/^[ \t]*\r?\n/,''),d+1);r.plain+=q.plain;r.html+=q.html}return r}
 if(!/^text\//i.test(ct.trim())||/attachment/i.test(H('Content-Disposition')))return r;
 const e=H('Content-Transfer-Encoding'),t=cs(/base64/i.test(e)?b64(body):/quoted/i.test(e)?qp(body):body,(/charset="?([^";\s]+)/i.exec(ct)||[])[1]);
 if(/html/i.test(ct))r.html+=t;else r.plain+=t+'\n';return r}
function read(raw){const p=part(raw,0),from=mimeWord(p.H('From')),a=(/<([^>]+)>/.exec(from)||[,from])[1].trim().toLowerCase(),t=Date.parse(p.H('Date').replace(/\(.*?\)/g,''));
 const h=clean(html2(p.html)),pl=clean(p.plain);return{from:a,subject:clean(mimeWord(utf8(p.H('Subject')))),text:h.length>=pl.length||h.length>40?h:pl,ts:t||0}}

/* ---- what is this email? ---- */
const MONEY=/(?:US|CA|AU)?[$£€]\s?(\d[\d,]*(?:\.\d{1,2})?)/,num=s=>+String(s).replace(/,/g,'');
const NOTMINE=/(password|verif|log ?in|sign ?in|your (purchase|refund)|you(’|')?(ve)? (just )?bought|thanks for (your order|shopping)|review|feedback|paid out|payout|deliver|on (its|the) way|has shipped|remind|don(’|')?t forget|price drop|liked your|started following|your offer|you made an offer|accepted|declined|expired|withdrawn|cancel)/i;
const OFFER=/\b(new offer|(made|sent)( you)? an offer|(received|got|have|ve got) an? (new )?offer|offer (received|on your|for your|from)|offered( you)? [$£€])/i;
const SALE=/(\byou(’|')?(ve| have)? (just |been )?(sold|made a sale)\b|\byour (item|listing|order)?[^.\n]{0,60}\b(has|have|just|was)? ?(been )?sold\b|\b(it(’|')s|item|order) sold\b|^sold\b|\bsold!|\bnew (sale|order)\b|\bmade a sale\b|\b(bought|purchased) your\b)/i;
function parse(m,items){
 const s=m.subject,t=m.text,head=t.slice(0,600);
 if(!/(@|\.)depop\.com$/.test(m.from))return{kind:'skip',why:'Not from Depop'};
 let kind=OFFER.test(s)&&!/your offer|you made/i.test(s)?'offer':NOTMINE.test(s)?'':SALE.test(s)?'sale':OFFER.test(head)&&!NOTMINE.test(head)?'offer':SALE.test(head)&&!NOTMINE.test(head)?'sale':'';
 if(!kind)return{kind:'skip',why:'Not a sale or an offer'};
 const L=t.split('\n'),all=' '+norm(s+' '+t)+' ',key=i=>norm(i.match||i.name);
 // Cut-off titles ("Grunge skull chain neck…") still count when they are the start of a listed title.
 const cut=[s,...L].flatMap(l=>{const c=/(.{12,}?)\s?(…|\.\.\.)/.exec(l);return c?[norm(c[1])]:[]});
 let hit=(items||[]).filter(i=>{const k=key(i);return k&&(all.includes(' '+k+' ')||cut.some(c=>c.split(' ').length>2&&k.startsWith(c)))});
 hit=hit.filter(i=>!hit.some(j=>j!==i&&key(j)!==key(i)&&(' '+key(j)+' ').includes(' '+key(i)+' ')));
 const near=i=>{const k=key(i).split(' ').slice(0,3).join(' '),n=L.findIndex(l=>norm(l).includes(k));if(n<0)return 0;for(const l of L.slice(n,n+5)){const x=MONEY.exec(l);if(x)return num(x[1])}return 0};
 const first=(MONEY.exec(s)||MONEY.exec(t)||[,0])[1],by=(/(?:^|[\s(])@([\w.]{2,30})\b/.exec(s+'\n'+t)||/\b([\w.]{3,30}) (?:has |just )?(?:made|sent)(?: you)? an offer/i.exec(s+'\n'+t)||[,''])[1];
 const amt=kind=='offer'?num((/offer[^$£€]{0,80}[$£€]\s?(\d[\d,]*(?:\.\d{1,2})?)/i.exec(s+'\n'+t)||[,first])[1]):0;
 if(hit.length)return{kind,by,items:(kind=='offer'?hit.slice(0,1):hit).map(i=>({id:i.id,title:i.name,price:kind=='offer'?i.price:near(i)||i.price,amt}))};
 const bad=/^(hi|hey|hello|congrat|you|total|subtotal|shipping|postage|fee|view|see|open|accept|price|size|qty|quantity|order|buyer|the depop|depop|item|offer|sold)\b/i,q=/[“"]([^”"]{4,120})[”"]/.exec(s)||/[“"]([^”"]{4,120})[”"]/.exec(t);
 let title=q&&q[1];
 if(!title){const n=L.findIndex(l=>MONEY.test(l)&&norm(l.replace(MONEY,'')).length<14);for(let x=n-1;x>=Math.max(0,n-4)&&n>0;x--)if(words(L[x]).length>1&&!bad.test(L[x])){title=L[x];break}}
 if(!title){const l=L.find(l=>/^[^$£€]{6,120}[-,:]?\s[$£€]\d/.test(l)&&!bad.test(l));if(l)title=l.replace(MONEY,'').replace(/[-,:\s]+$/,'')}
 const big=Math.max(0,...(t.match(new RegExp(MONEY.source,'g'))||[]).map(x=>num(MONEY.exec(x)[1])));
 return{kind,by,items:[{id:0,title:(title||s).slice(0,120),price:kind=='offer'?big||amt:num(first),amt}]}}

/* ---- words and cards ---- */
function note(e,i,S){const n=i?i.name:e.t;
 if(e.k=='offer'){const p=i?i.price:e.price,o=p>e.amt?`, ${Math.round((1-e.amt/p)*100)}% off`:'';return{title:`Offer ${cash(e.amt)}: ${n}`,body:(e.by?`From @${e.by}. `:'')+`Listed at ${cash(p)}${o}`+(i?'':'. Not on your list')}}
 if(!i)return{title:'Sold: '+n,body:`${cash(e.price)}. Not on your list, ${CAT[e.cat]||CAT.box}`};
 if(e.k=='low')return{title:'Running low: '+n,body:`${i.qty} left. Time to restock.`};
 if(e.k=='out')return{title:'Sold out: '+n,body:'That was the last one, so nothing to repost.'};
 return{title:'Sold: '+n,body:`${i.qty} left. Time to repost it.`}}
const cid=e=>e.uid?'m'+e.uid:'e'+e.id;
function card(e,i){const x=!i;const c={id:cid(e),kind:e.k,title:i?i.name:e.t,art:i?i.art:e.cat,item:i?i.id:0,status:'',left:'',right:'',seg:0,on:0,now:0,pct:-1};
 if(e.k=='offer'){const p=i?i.price:e.price,r=p?Math.max(0,Math.min(100,Math.round(e.amt/p*100))):100;c.status='Offer '+cash(e.amt);c.pct=r;c.left=(e.by?`@${e.by}, `:'')+'listed '+cash(p);c.right=r<100?(100-r)+'% off':'Full price'}
 else if(e.k=='sold'&&x){c.kind='xsold';c.status='Sold';c.seg=3;c.on=3;c.left='Not on your list';c.right=cash(e.price)}
 else if(e.k=='sold'){c.status='Sold';c.seg=3;c.on=1;c.now=1;c.left='Step 2/3: repost it';c.right=i.qty+' left'}
 else if(e.k=='low'){c.status='Running low';c.seg=Math.max(i.low,1);c.on=Math.min(i.qty,i.low);c.left='Time to restock';c.right=i.qty+' left'}
 else if(e.k=='live'){c.status='Complete';c.seg=3;c.on=3;c.left='Step 3/3: live again';c.right='100%'}
 return c}

/* Applies one event to the items, exactly once. Returns the events to store. */
function apply(S,e){const i=S.items.find(x=>x.id==e.item),out=[];
 if(e.k!='sold'||!i)return[{...e,item:i?i.id:0,open:e.k=='offer'?1:0}];
 i.qty=Math.max(0,i.qty-1);i.sold++;i.live=0;S.ev.forEach(o=>{if(o.item==i.id&&(o.k=='sold'||o.k=='low'||(o.k=='offer'&&!i.qty)))o.open=0});
 out.push({...e,k:i.qty?'sold':'out',open:i.qty?1:0});if(isLow(i))out.push({...e,uid:e.uid+'-low',k:'low',open:1});return out}

/* Background entry. st: saved app state, pending: events found earlier but not yet shown to the page, mails: [{uid,raw,old}]. */
function background(stJSON,pendJSON,mailsJSON){
 let S;try{S=JSON.parse(stJSON)}catch(e){}if(!S||!S.items)S={items:[],ev:[],on:{sold:1,offer:1,low:1,ext:1}};S.ev=S.ev||[];
 JSON.parse(pendJSON||'[]').forEach(e=>{if(!(S.seen||[]).includes(e.uid))S.ev.push(...apply(S,e))});
 const events=[],notes=[],cards=[],log=[];
 for(const m of JSON.parse(mailsJSON)){let r,p;try{r=read(m.raw);p=parse(r,S.items)}catch(x){r=r||{subject:'(could not read)',ts:0};p={kind:'skip',why:'Could not read'}}
  log.push({uid:m.uid,s:r.subject.slice(0,120),ts:r.ts||m.now,r:p.kind,n:p.items?p.items.map(x=>x.title).join(', ').slice(0,120):p.why});
  if(m.old||p.kind=='skip')continue;
  p.items.forEach((x,n)=>{const uid=m.uid+(n?'.'+n:''),i=S.items.find(y=>y.id==x.id),e={uid,k:p.kind=='sale'?'sold':'offer',item:i?i.id:0,t:x.title,cat:sort(x.title),price:x.price,amt:x.amt,by:p.by,ts:r.ts||m.now,told:1};events.push(e);
   for(const o of apply(S,e)){S.ev.push(o);const on=!i?'ext':o.k=='offer'?'offer':o.k=='low'?'low':'sold';if(!S.on||S.on[on]!==0){notes.push({id:cid(o),...note(o,i,S)});if(o.k!='out'&&o.k!='low')cards.push(card(o,i))}}})}
 return JSON.stringify({events,notes,cards,log})}
return{CAT,sort,words,norm,cash,need,isLow,read,parse,note,card,cid,apply,background}})();
if(typeof module!='undefined')module.exports=Reup;
