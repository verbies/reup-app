// Draws every app icon (4 styles x 12 colours) plus the small pictures used by Live Activities.
// Run: node tools/icons.mjs
import {createRequire} from 'module';import fs from 'fs';import {P} from './art.js';
const {chromium}=createRequire(import.meta.url)('playwright');
const DIMG='data:image/png;base64,'+fs.readFileSync(new URL('./d.png',import.meta.url)).toString('base64');
export const COLORS={purple:'#b48cff',midnight:'#5b9dff',emerald:'#2fd08a',luna:'#b79bff',chrome:'#d3dde6',bone:'#c4173a',dusk:'#e876b0',ocean:'#00d4ff',violet:'#8a2be2',neon:'#ff1493',moss:'#8ba84a',slate:'#6a8cbc'};
export const STYLES=['plum','glow','white','theme'];
const hsl=h=>{let [r,g,b]=(h.length==4?[...h.slice(1)].map(x=>x+x):h.slice(1).match(/../g)).map(x=>parseInt(x,16)/255),M=Math.max(r,g,b),m=Math.min(r,g,b),d=M-m,l=(M+m)/2,H=0;if(d)H=M==r?((g-b)/d+6)%6:M==g?(b-r)/d+2:(r-g)/d+4;return[H*60,d?d/(1-Math.abs(2*l-1)):0,l]};
const hex=(h,s,l)=>{h=(h%360+360)%360;const f=n=>{const k=(n+h/30)%12;return Math.round(255*(l-s*Math.min(l,1-l)*Math.max(-1,Math.min(k-3,9-k,1)))).toString(16).padStart(2,'0')};return'#'+f(0)+f(8)+f(4)};
function svg(k,c){
 const ac=COLORS[c],[H,S]=hsl(ac),low=c=='chrome'?.12:c=='slate'?.55:c=='moss'?.72:c=='dusk'?.62:1;
 // Shift the hand-tuned purple palette onto another hue, keeping its light and dark steps.
 const u=x=>{if(c=='purple')return x;const[h,s,l]=hsl(x),off=((h-268+540)%360-180)*(['midnight','ocean','emerald','moss'].includes(c)?.55:.6);return hex((c=='luna'?252:H)+off,Math.min(1,s*(c=='violet'?1.35:c=='neon'?1.7:c=='luna'?.8:low)),l)};
 const b=c=='bone';
 const rg=(id,x,y,r,cc,o)=>`<radialGradient id="${id}" gradientUnits="userSpaceOnUse" cx="${x}" cy="${y}" r="${r}"><stop stop-color="${cc}" stop-opacity="${o}"/><stop offset=".5" stop-color="${cc}" stop-opacity="${o*.42}"/><stop offset="1" stop-color="${cc}" stop-opacity="0"/></radialGradient>`;
 const lg=(id,a)=>`<linearGradient id="${id}" x1="0" y1="0" x2="1" y2="1">${a.map((x,i)=>`<stop offset="${i/(a.length-1)}" stop-color="${x}"/>`).join('')}</linearGradient>`;
 const R=f=>`<rect width="512" height="512" fill="url(#${f})"/>`,D=(f,x='')=>`<rect width="512" height="512" fill="${f}" mask="url(#dm)" ${x}/>`;
 const GP='M32 0V512M96 0V512M160 0V512M224 0V512M288 0V512M352 0V512M416 0V512M480 0V512M0 32H512M0 96H512M0 160H512M0 224H512M0 288H512M0 352H512M0 416H512M0 480H512',grid=(cc,o)=>`<path d="${GP}" stroke="${cc}" stroke-opacity="${o}" stroke-width="2"/>`;
 let defs,body,bl=30;
 if(k=='white'){defs=lg('lb',['#111','#090909','#111'])+lg('lm',['#fff','#e8e8e8']);body=R('lb')+grid(ac,.75)+D(ac,'opacity=".55" filter="url(#lf)"')}
 else if(k=='theme'&&b){defs=lg('lb',['#f6f3ec','#ebe6db','#ded7c9'])+rg('l1',150,140,330,'#fff',.7)+rg('l2',390,400,340,ac,.28)+lg('lm',['#2a2228','#17151a']);body=R('lb')+R('l1')+R('l2')+grid(ac,.24)+D(ac,'opacity=".45" filter="url(#lf)"')}
 else if(k=='theme'){defs=lg('lb',['#111','#0a0a0a','#111'])+rg('l1',150,140,330,ac,.5)+rg('l2',390,400,340,ac,.4)+rg('l3',256,256,250,ac,.35)+lg('lm',['#fff','#f8f8f8','#eee']);body=R('lb')+R('l1')+R('l2')+R('l3')+grid(ac,.2)+D(ac,'opacity=".5" filter="url(#lf)"')+D(ac,'opacity=".4" filter="url(#ls)"')}
 else if(k=='glow'){defs=lg('lb',['#150c26','#0d0818','#120a20'].map(u))+lg('lm',['#e3c4ff','#bf8df5','#9560e6','#7446d0','#5a3fc4'].map(u))+rg('l1',150,140,330,u('#a04fd0'),.5)+rg('l2',390,400,340,u('#4a3cc8'),.55)+rg('l3',256,256,250,u('#7d45d8'),.45);body=R('lb')+R('l1')+R('l2')+R('l3')+grid(u('#b48cff'),.24)+D(u('#8a45ee'),'filter="url(#lf)"')+D(u('#b56cf5'),'opacity=".75" filter="url(#ls)"')}
 else if(b){bl=16;defs=lg('lb',['#fbf8f2','#f1ebe0','#e4dccd','#d6ccba'])+rg('l1',70,40,330,'#fff',.8)+rg('l2',470,430,320,'#c9a99a',.5)+lg('lm',['#e23a5b','#c4173a','#8f0f2a']);body=R('lb')+R('l1')+R('l2')+D(ac,'opacity=".28" filter="url(#lf)"')}
 else{bl=16;defs=lg('lb',['#7a4bb0','#5f3c98','#49307f','#352464','#24194a'].map(u))+rg('l1',70,40,330,u('#b777dc'),.75)+rg('l2',470,130,300,u('#5a48c4'),.7)+rg('l3',120,480,320,u('#7a2f8e'),.6)+rg('l4',430,470,260,u('#17103a'),.7)+lg('lm',['#ffffff',u('#fbf6ff'),u('#e6d6fb')]);body=R('lb')+R('l1')+R('l2')+R('l3')+R('l4')+D(u('#e2b8ff'),'opacity=".45" filter="url(#lf)"')}
 return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512" style="display:block;width:100%;height:100%"><defs>${defs}<mask id="dm"><image href="${DIMG}" width="512" height="512"/></mask><filter id="lf" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="${bl}"/></filter><filter id="ls" x="-30%" y="-30%" width="160%" height="160%"><feGaussianBlur stdDeviation="9"/></filter></defs>${body}<g mask="url(#dm)">${R('lm')}</g></svg>`}
const w=(p,d)=>{fs.mkdirSync(p.replace(/\/[^/]+$/,''),{recursive:true});fs.writeFileSync(p,d)};
const J=o=>JSON.stringify(o,null,1),info={author:'xcode',version:1};
const br=await chromium.launch(),big=await br.newPage({viewport:{width:1024,height:1024}}),sm=await br.newPage({viewport:{width:180,height:180}});
const A='Reup/Assets.xcassets',L='ReupLive/Assets.xcassets';
for(const d of [A,L])for(const f of fs.existsSync(d)?fs.readdirSync(d):[])if(/iconset$|imageset$/.test(f))fs.rmSync(`${d}/${f}`,{recursive:true});
fs.rmSync('icons',{recursive:true,force:true});w(L+'/Contents.json',J({info}));
for(const k of STYLES)for(const c of Object.keys(COLORS)){
 const h=`<body style="margin:0;background:#000">${svg(k,c)}`,n=`${k}-${c}`;
 await big.setContent(h);const b=await big.screenshot();await big.evaluate(()=>0);
 for(const s of n=='plum-purple'?['AppIcon','Icon-'+n]:['Icon-'+n]){w(`${A}/${s}.appiconset/icon.png`,b);w(`${A}/${s}.appiconset/Contents.json`,J({images:[{filename:'icon.png',idiom:'universal',platform:'ios',size:'1024x1024'}],info}))}
 const t=await sm.evaluate(async u=>{const i=new Image;i.src=u;await i.decode();const c=document.createElement('canvas');c.width=c.height=180;const x=c.getContext('2d');x.imageSmoothingQuality='high';x.drawImage(i,0,0,180,180);return c.toDataURL('image/png').split(',')[1]},'data:image/png;base64,'+b.toString('base64'));
 const tb=Buffer.from(t,'base64');w(`icons/${n}.png`,tb);w(`${L}/icon-${n}.imageset/i.png`,tb);w(`${L}/icon-${n}.imageset/Contents.json`,J({images:[{filename:'i.png',idiom:'universal'}],info}))}
const ap=await br.newPage({viewport:{width:144,height:144}});
for(const a of ['necklace','belt','gloves','bracelet','cuff','shirt','pants','jacket','shoes','chip','chain','box','loop','tag','low','ok']){
 await ap.setContent(`<body style="margin:0"><svg viewBox="0 0 24 24" width="144" height="144" fill="none" stroke="#000" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" style="display:block">${P[a]}</svg>`);
 w(`${L}/art-${a}.imageset/i.png`,await ap.screenshot({omitBackground:true}));w(`${L}/art-${a}.imageset/Contents.json`,J({images:[{filename:'i.png',idiom:'universal'}],info,properties:{'template-rendering-intent':'template'}}))}
const sh=await br.newPage({viewport:{width:12*150,height:4*150}});
await sh.setContent('<body style="margin:0;background:#222;display:grid;grid-template-columns:repeat(12,150px)">'+STYLES.flatMap(k=>Object.keys(COLORS).map(c=>`<img style="width:126px;margin:12px;border-radius:29px" src="data:image/png;base64,${fs.readFileSync(`icons/${k}-${c}.png`).toString('base64')}">`)).join(''));
await sh.screenshot({path:process.env.SHEET||'/tmp/sheet.png'});await br.close();
