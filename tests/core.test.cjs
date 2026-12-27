const R=require('../core.js'),A=require('assert');
const items=[{id:1,name:'Skull pendant necklace',match:'Grunge skull chain necklace silver',price:18,qty:6,low:3,live:1,sold:4,art:'necklace'},{id:2,name:'Studded belt',match:'Double row studded belt black emo',price:28,qty:1,low:3,live:1,sold:7,art:'belt'},{id:3,name:'Belt',match:'studded belt',price:5,qty:4,low:1,live:1,sold:0,art:'belt'},{id:5,name:'Knit gloves',match:'Distressed fingerless gloves grey',price:15,qty:9,low:3,live:1,sold:0,art:'gloves'},{id:4,name:'Cuban link bracelet',match:'7mm cuban bracelet stainless',price:12,qty:14,low:4,live:1,sold:0,art:'bracelet'}];
const u8=s=>Buffer.from(s).toString('latin1');
const html=(sub,body,from='Depop <no-reply@depop.com>')=>u8(`From: ${from}\r\nSubject: ${sub}\r\nDate: Fri, 25 Dec 2026 01:00:00 -0800\r\nMIME-Version: 1.0\r\nContent-Type: multipart/alternative; boundary="b1"\r\n\r\n--b1\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nView in browser\r\n--b1\r\nContent-Type: text/html; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\n${Buffer.from('<html><head><style>.a{}</style></head><body>'+body+'</body></html>').toString('base64').replace(/.{76}/g,'$&\r\n')}\r\n--b1--\r\n`);
const S=()=>JSON.stringify({items,ev:[],on:{sold:1,offer:1,low:1,ext:1,price:0}});
const run=(raws,st=S(),p='[]')=>JSON.parse(R.background(st,p,JSON.stringify(raws.map((raw,i)=>({uid:'9-'+(i+1),raw,now:Date.now()})))));
const ok=(a,b,m)=>A.deepEqual(a,b,m);
let r=run([html('=?UTF-8?B?'+Buffer.from('You’ve sold an item 🎉').toString('base64')+'?=','<p>Congrats!</p><table><tr><td>Grunge skull chain necklace silver</td><td>$18.00</td></tr></table><p>Buyer: @claude</p>')]);
ok(r.notes[0].title,'You just sold a necklace to @claude 🤑');ok(r.events[0].item,1);A.match(r.notes[0].body,/\$18\. 5 left/);ok([r.cards[0].count,r.cards[0].act],[1,'repost']);
// bundle: one listed, one not
r=run([html('You sold 2 items','<p>Sold to @claude</p><p>Distressed fingerless gloves grey</p><p>$15.00</p><p>Baggy carpenter jeans 32x30</p><p>Size: W32</p><p>$45.00</p><p>Shipping</p><p>$7.00</p><p>Total</p><p>$67.00</p>')]);
ok(r.notes.length,1);ok(r.notes[0].title,'You just sold a bundle of gloves and Baggy carpenter jeans to @claude 🤑');ok(r.events.map(e=>e.price),[15,45]);ok([r.cards[0].count,r.cards[0].right],[2,'2 items, $60']);
// two of the same
const b2=S=>{const s=JSON.parse(S);s.items[1].qty=5;s.em={sold:'🔥'};return JSON.stringify(s)};
r=run([html('You sold an item','<p>@claude bought your item</p><p>Double row studded belt black emo</p><p>Qty: 2</p><p>$28.00</p>')],b2(S()));ok(r.notes[0].title,'You just sold 2 belts to @claude 🔥');A.match(r.notes[0].body,/3 left/);
r=run([html('You sold 2 items','<p>claude bought your items</p><p>Double row studded belt black emo</p><p>$28.00</p>')],b2(S()));ok(r.notes[0].title,'You just sold 2 belts to @claude 🔥');
// crossed-out listing price: tag, inline style, class
for(const w of ['<s>$60.00</s> <b>$45.00</b>','<span style="text-decoration:line-through">$60.00</span><span>$45.00</span>','<td>$60.00</td><td>$45.00</td>']){
 r=run([html('You sold an item','<p>Baggy carpenter jeans 32x30</p><p>'+w+'</p>')]);ok([r.events[0].price,r.events[0].t],[45,'Baggy carpenter jeans 32x30'],w);
 r=run([html('You have a new offer','<p>@claude sent you an offer</p><p>Baggy carpenter jeans 32x30</p><p>'+w+'</p><p>Offer price</p><p>$36.00</p><p>+ $7.00 shipping</p>')]);ok([r.events[0].amt,r.events[0].price],[36,45],w);
 r=run([html('New offer received','<p>Someone made an offer on your item</p><p>Baggy carpenter jeans 32x30</p><p>'+w+'</p><p>$36.00</p>')]);ok(r.events[0].amt,36,w)}
ok(r.notes[0].title,'Someone offered $36 👀');
r=run([u8('From: no-reply@depop.com\nSubject: You sold an item\nContent-Type: text/html; charset=utf-8\n\n<html><head><style>.old{color:#999;text-decoration:line-through}</style></head><body><p>Baggy carpenter jeans 32x30</p><p><span class="old">$60</span><span>$45</span></p></body></html>')]);ok(r.events[0].price,45);
r=run([html('You sold an item','<p>Baggy carpenter jeans 32x30</p><p>Item price $60.00</p><p>Discount -$15.00</p><p>Total $45.00</p>')]);ok(r.events[0].price,45);
// listed item sold below its saved price
r=run([html('You sold an item','<p>7mm cuban bracelet stainless</p><p><s>$12.00</s></p><p>$9.60</p>')]);ok(r.events[0].price,9.6);
r=run([html('You have a new offer','<p>@sam.k sent you an offer of $9.00</p><p>7mm cuban bracelet stainl…</p><p>Listed price $12.00</p>')]);ok([r.events[0].item,r.events[0].amt,r.events[0].by,r.cards[0].right],[4,9,'sam.k','']);ok(r.notes[0].title,'@sam.k offered $9 👀');
r=run([html('You made a sale!','<div>Double row studded belt black emo</div><div>$28.00</div>')]);ok([r.events.length,r.events[0].item,r.cards[0].left,r.cards[0].act],[1,2,'That was the last one','done']);
for(const s of ['Your order is on its way','Reset your password','Your offer was accepted','Don’t forget to ship your sold item','Price drop on items you liked','Your item was delivered'])ok(run([html(s,'<p>Hi there, thing you sold $5</p>')]).events.length,0,s);
ok(run([html('You sold an item','<p>x</p>','Depop <a@depop.com.evil.io>')]).events.length,0);
const one=html('You sold an item','<p>Grunge skull chain necklace silver</p><p>$18</p>');r=run([one,one]);A.match(r.notes[1].body,/4 left/);
r=run([one],S(),JSON.stringify([{uid:'8-1',k:'sold',item:1}]));A.match(r.notes[0].body,/4 left/);
// pressing "Mark reposted" before the page has seen the sale
r=JSON.parse(R.background(S(),JSON.stringify([{uid:'8-1',k:'sold',item:1,ts:Date.now()}]),'[]',JSON.stringify([{act:'repost',key:'m8-1'}])));ok(r.cards,[]);
r=run([u8('From: no-reply@depop.com\nSubject: You sold an item\nContent-Type: text/plain; charset=utf-8\nContent-Transfer-Encoding: quoted-printable\n\n7mm cuban brace=\nlet stainless =C2=A312.50\n')]);ok([r.events[0].item,r.events[0].price],[4,12.5]);
A.equal(R.background('','','[{"uid":"1","raw":"junk"}]').includes('skip'),true);
const off=JSON.parse(S());off.on.sold=0;off.on.push=0;r=run([one],JSON.stringify(off));ok([r.notes.length,r.cards.length,r.events.length,r.push],[0,0,1,false]);
for(const [t,w] of [['Vintage Tee Shirt Band','a shirt'],['Star keychain','a keychain'],['Weird thing','Weird thing'],['Silver rings','a ring'],['Leather boots size 9','a pair of boots']])ok(R.phrase([{title:t,n:1}]),w);
const pr=JSON.parse(S());pr.on.price=1;r=run([html('You sold an item','<p>@claude bought your item</p><p>7mm cuban bracelet stainless</p><p><s>$12.00</s> $10.09</p>')],JSON.stringify(pr));ok(r.cards[0].headline,'You just sold a bracelet to @claude for $10.09 🤑');
r=run([html('You sold 2 items','<p>Sold to @claude</p><p>Distressed fingerless gloves grey</p><p>$15.00</p><p>Baggy carpenter jeans 32x30</p><p>$45.50</p>')],JSON.stringify(pr));ok(r.cards[0].headline,'You just sold a bundle of gloves and Baggy carpenter jeans to @claude for $60.50 🤑');
{const T=JSON.parse(S()),t=Date.now();T.ev=[{uid:'5-1',k:'offer',item:4,price:12,amt:9,by:'x',open:1,ts:t-36e5}];ok(R.cards(T,t).length,1,'unopened offers stay');T.ev[0].op=t-299e3;ok(R.cards(T,t).length,1);ok(R.cards(T,t)[0].exp,T.ev[0].op+3e5);T.ev[0].op=t-301e3;ok(R.cards(T,t).length,0);T.on.offx=0;ok(R.cards(T,t).length,1);T.ev[0].k='sold';T.ev[0].item=0;T.on.offx=1;ok(R.cards(T,t).length,1,'sales stay')}
{const T=JSON.parse(S());T.seen=['9-1'];ok(run([one],JSON.stringify(T)).events.length,0,'already seen')}
{const n=(t,b,o)=>JSON.parse(R.notice(JSON.stringify({...JSON.parse(S()),em:{sold:'💸',offer:'💰'},...o}),t,b,1));
let x=n('@dezmin_orr17 has sent you an offer 🔥','You have 24 hours to accept, counter or decline. Tap to see more.');ok(x.kind,'offer');ok(x.by,'dezmin_orr17');ok(x.mail,true);ok(x.card.headline,'@dezmin_orr17 sent you an offer 💰');
ok(n('Depop','@claude sent you an offer of $16').card.headline,'@claude offered $16 💰');
x=n('You made a sale! 🎉🔥','@claude bought White waffle long sleeve');ok(x.kind,'sale');ok(x.card.headline,'You made a sale 💸');ok(x.by,'claude');
x=n('claude','hey is this still available? would you take an offer 😭');ok(x.kind,'msg');ok(x.mail,false);ok(x.card.headline,'New message from @claude 💬');ok(x.card.left,'hey is this still available? would you take an offer');
x=n('New message from @claude','claude: hi!');ok(x.kind,'msg');ok(x.card.left,'hi!');ok(n('@claude sent you a message 💬','').card.headline,'New message from @claude 💬');
x=n('@claude left you feedback ⭐️','5 stars. Great seller, fast shipping');ok(x.kind,'fb');ok(x.card.headline,'@claude left you feedback ⭐');ok(x.card.right,'5 stars');ok(n('You received new feedback','').kind,'fb');
ok(n('Leave feedback for @claude','How was your order?').card,undefined);ok(n('claude','liked your item').card,undefined);ok(n('claude','sent you an offer').kind,'offer');
ok(n('Big sale','Up to 50% off today').kind,'');ok(n('','').mail,true);ok(n('','').card,undefined);ok(n('claude','hi',{on:{msg:0}}).card,undefined);ok(n('@claude left you feedback','',{on:{fb:0}}).card,undefined)}
{const m=html('You have a new offer','<p>Hi verb,</p><p>@claude has sent you an offer</p><p>$19.00</p><p>You have 24 hours to accept, counter or decline.</p><p>Thanks,</p><p>Team Depop</p>'),q=run([m]);
ok(q.cards[0].headline.startsWith('@claude offered $19'),true);ok(/Team|Thanks| for /.test(q.cards[0].headline),false);ok(q.cards[0].pct,-1);ok(q.events[0].t,'Offer from @claude')}
{const sale=(rows,pay,buyer)=>html('You’ve made a sale on Depop! Here’s your USPS label',['Here’s what happens next.','You’ve made a sale!','Now it’s time to ship – here’s your prepaid shipping label.','Make sure to drop it off before Wed, Jan 6. The faster you ship, the faster you get paid.','Find a drop-off location','Download shipping label','Sale details',...rows,'Ship to','Some Person','1 Main St Apt 2','Nashville','TN 37221','US','Buyer info',...buyer,'100M+ items have been given a second life by Depop users since we were founded.','Payment details','Item price','$17.00','Payment processing fee (?',')','–$0.73','Buyer paid for shipping','What you’ll receive',pay,'Your payments will be automatically transferred to your Depop balance.','Pack up your item(s)'].map(x=>'<p>'+x+'</p>').join(''));
let q=run([sale(['Dickies dark gray double knee straight leg…','Size: 32"','$17.00'],'$16.02',['j','jacketlovermoneygang'])]);
ok(q.events.map(e=>[e.t,e.price,e.by,e.n]),[['Dickies dark gray double knee straight leg…',16.02,'jacketlovermoneygang',1]]);ok(q.notes[0].title,'You just sold Dickies dark gray double knee to @jacketlovermoneygang 🤑');
q=run([sale(['Y2K relaxed fit baggy Southpole jeans…','Size: 34"','$6.75'],'$6.02',['oldmantyler'])]);ok(q.notes[0].title,'You just sold baggy Southpole jeans to @oldmantyler 🤑');ok(/y2k|relaxed/i.test(JSON.stringify([q.notes,q.cards])),false);
q=run([sale(['Dickies dark gray double knee straight leg…','Size: 32"','$20.00','Vintage Carhartt Detroit jacket brown…','Size: L','$30.00'],'$45.00',['kai'])]);
ok(q.events.map(e=>e.price),[18,27]);ok(q.notes[0].title,'You just sold a bundle of Dickies dark gray and Vintage Carhartt to @kai 🤑');
q=run([sale(['Grunge skull chain neckl…','Size: One size','$24.00'],'$22.50',['kai'])]);ok(q.events[0].item>0,true);ok(q.events[0].price,22.5);
ok(run([html('@cmachoxsells has sent you a counter offer','<p>@cmachoxsells has sent you a counter offer</p><p>$21.00</p>')]).notes[0].title,'@cmachoxsells offered $21 👀')}
{const P=(L,by,price)=>R.headline({items:[],em:{sold:'🤤'},on:{}},L.map(t=>({k:'sold',item:0,t,by,price,n:1,uid:'1-1'})));
const T='Y2K relaxed Dickies dark gray double knee straight leg…',U='Vintage Carhartt Detroit jacket brown',W='Nike Air Force 1 low white size 10';
for(const L of[[T],[T,U],[T,U,W],[T,U,W,'Adidas track pants']])for(const by of['kai','jacketlovermoneygang']){const h=P(L,by,127.99);if(process.env.SHOW)console.log(h.length,h);A.ok(h.length<=98,h)}}
console.log('core ok');
