'use strict';
// সাধারণ যন্ত্রপাতি: সার্ভার, সময়, ফোনের জমা, তালা, ছবি, PDF, শব্দ
const $=s=>document.querySelector(s),K=['ক','খ','গ','ঘ'];
const bn=n=>String(n).replace(/\d/g,d=>'০১২৩৪৫৬৭৮৯'[d]);
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const cls=c=>bn(c)+(c<11?'ম':'শ');
const LS={get(k){try{return JSON.parse(localStorage.getItem('tx_'+k))}catch{return null}},set(k,v){try{v==null?localStorage.removeItem('tx_'+k):localStorage.setItem('tx_'+k,JSON.stringify(v))}catch{}}};
const uid=()=>Array.from(crypto.getRandomValues(new Uint8Array(12)),b=>b.toString(16).padStart(2,'0')).join('');
let DEVICE=LS.get('dev');if(!DEVICE)LS.set('dev',DEVICE=uid());
class NetErr extends Error{}
async function api(fn,args={},ms=45000){
 const c=new AbortController(),t=setTimeout(()=>c.abort(),ms);let r;
 try{r=await fetch(TX.url+'/rest/v1/rpc/tx_'+fn,{method:'POST',signal:c.signal,headers:{'content-type':'application/json',apikey:TX.key,...(TX.key.startsWith('ey')?{authorization:'Bearer '+TX.key}:{})},body:JSON.stringify(args)})}
 catch{throw new NetErr('নেট পাওয়া যাচ্ছে না')}finally{clearTimeout(t)}
 const x=await r.text();let j=null;try{j=x?JSON.parse(x):null}catch{}
 if(!r.ok){if(r.status>=500||r.status==429)throw new NetErr('সার্ভার এখন সাড়া দিচ্ছে না');const e=new Error(j?.message||'কাজটা হয়নি');if(j?.code=='P0401'&&ME){LS.set('auth',null);TOKEN=null;ME=null;location.hash='';setTimeout(()=>window.boot(),0)}throw e}
 return j}
let AUTH=LS.get('auth'),TOKEN=AUTH?.token||null,ME=AUTH?.me||null;
const call=(fn,a={},ms)=>api(fn,{p_token:TOKEN,...a},ms);
// সার্ভারের সময়। ফোনের ঘড়ি বদলালেও পরীক্ষার সময় বদলাবে না
const mono=()=>{try{if(window.Native?.elapsed)return Number(Native.elapsed())}catch{}return performance.timeOrigin+performance.now()};
let CLK=LS.get('clk')||{off:0,m:null};
const boot0=()=>{try{return window.Native?.boot?String(Native.boot()):'web'}catch{return 'web'}};
if(!window.Native?.elapsed||CLK.boot!==boot0())CLK={off:Date.now()+(CLK.skew||0)-mono(),skew:CLK.skew||0,boot:boot0()};
const now=()=>mono()+CLK.off;
async function syncTime(){const a=mono();const j=await api('time',{},8000);const b=mono();if(b-a<6000){const s=Date.parse(j.now);CLK={off:s-(a+b)/2,skew:s+(b-a)/2-Date.now(),boot:boot0()};LS.set('clk',CLK)}return j}
const fmt=ms=>{let s=Math.max(0,Math.ceil(ms/1000));const p=x=>String(x).padStart(2,'0'),h=s/3600|0,m=(s%3600)/60|0;return bn(h?`${h}:${p(m)}:${p(s%60)}`:`${p(m)}:${p(s%60)}`)};
const when=t=>new Date(t).toLocaleString('bn-BD',{weekday:'short',day:'numeric',month:'short',hour:'numeric',minute:'2-digit'});
const clock=t=>new Date(t).toLocaleTimeString('bn-BD',{hour:'numeric',minute:'2-digit'});
// ফোনে জমা (IndexedDB)
let _db;const db=()=>_db||=new Promise((ok,no)=>{const r=indexedDB.open('trigo',1);r.onupgradeneeded=()=>r.result.createObjectStore('kv');r.onsuccess=()=>ok(r.result);r.onerror=()=>no(r.error)});
const tx=async(mode,f)=>{const d=await db();return new Promise((ok,no)=>{const t=d.transaction('kv',mode),r=f(t.objectStore('kv'));t.oncomplete=()=>ok(r?.result);t.onerror=t.onabort=()=>no(t.error||new Error('ফোনে জায়গা নেই'))})};
const DB={get:k=>tx('readonly',s=>s.get(k)),set:(k,v)=>tx('readwrite',s=>s.put(v,k)),del:k=>tx('readwrite',s=>s.delete(k)),keys:()=>tx('readonly',s=>s.getAllKeys())};
// প্রশ্নপত্রের তালা: ৮ অক্ষরের কোডে AES
const b64=async u8=>{const r=new FileReader();return new Promise(ok=>{r.onload=()=>ok(r.result.split(',')[1]);r.readAsDataURL(new Blob([u8]))})};
const unb64=s=>Uint8Array.from(atob(s),c=>c.charCodeAt(0));
const newCode=()=>{const A='ABCDEFGHJKMNPQRSTUVWXYZ23456789';let o='';while(o.length<8){const b=crypto.getRandomValues(new Uint8Array(1))[0];if(b<A.length*8)o+=A[b%A.length]}return o};
async function lockKey(code,salt){const k=await crypto.subtle.importKey('raw',new TextEncoder().encode(code.trim().toUpperCase()),'PBKDF2',false,['deriveKey']);return crypto.subtle.deriveKey({name:'PBKDF2',salt,iterations:250000,hash:'SHA-256'},k,{name:'AES-GCM',length:256},false,['encrypt','decrypt'])}
async function lock(u8,code){const s=crypto.getRandomValues(new Uint8Array(28)),c=new Uint8Array(await crypto.subtle.encrypt({name:'AES-GCM',iv:s.subarray(16)},await lockKey(code,s.subarray(0,16)),u8)),o=new Uint8Array(28+c.length);o.set(s);o.set(c,28);return o}
const unlock=async(u8,code)=>new Uint8Array(await crypto.subtle.decrypt({name:'AES-GCM',iv:u8.slice(16,28)},await lockKey(code,u8.slice(0,16)),u8.slice(28)));
// PDF দেখানো
let _pj;const pdfjs=()=>_pj||=new Promise((ok,no)=>{const s=document.createElement('script');s.src='vendor/pdf.min.js';s.onload=()=>{pdfjsLib.GlobalWorkerOptions.workerSrc='vendor/pdf.worker.min.js';ok(pdfjsLib)};s.onerror=()=>{_pj=null;no(new Error('PDF খোলা যায়নি'))};document.head.append(s)});
async function showPdf(el,u8){const L=await pdfjs(),d=await L.getDocument({data:u8.slice(),isEvalSupported:false}).promise;
 for(let i=1;i<=d.numPages;i++){const p=await d.getPage(i),v0=p.getViewport({scale:1}),v=p.getViewport({scale:Math.min(1500/v0.width,3)}),c=document.createElement('canvas');c.width=v.width;c.height=v.height;c.setAttribute('role','img');c.setAttribute('aria-label',`প্রশ্নপত্রের পাতা ${bn(i)}`);el.append(c);await p.render({canvasContext:c.getContext('2d'),viewport:v}).promise}return d.numPages}
// JPEG থেকে PDF
async function toPdf(jpegs){const enc=new TextEncoder(),parts=[],off=[];let len=0;const put=x=>{const u=typeof x=='string'?enc.encode(x):x;parts.push(u);len+=u.length},obj=(n,h,b)=>{off[n]=len;put(`${n} 0 obj\n${h}\n`);if(b){put('stream\n');put(b);put('\nendstream\n')}put('endobj\n')};
 put('%PDF-1.4\n%\xE2\xE3\n');const n=jpegs.length;obj(1,'<</Type/Catalog/Pages 2 0 R>>');obj(2,`<</Type/Pages/Count ${n}/Kids[${jpegs.map((_,i)=>`${3+i*3} 0 R`).join(' ')}]>>`);
 for(let i=0;i<n;i++){const b=await createImageBitmap(new Blob([jpegs[i]],{type:'image/jpeg'})),W=595,H=Math.round(595*b.height/b.width),q=enc.encode(`q ${W} 0 0 ${H} 0 0 cm /I Do Q`),a=3+i*3;
  obj(a,`<</Type/Page/Parent 2 0 R/MediaBox[0 0 ${W} ${H}]/Contents ${a+1} 0 R/Resources<</XObject<</I ${a+2} 0 R>>>>>>`);obj(a+1,`<</Length ${q.length}>>`,q);obj(a+2,`<</Type/XObject/Subtype/Image/Width ${b.width}/Height ${b.height}/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/DCTDecode/Length ${jpegs[i].length}>>`,jpegs[i])}
 const x=len,N=3+n*3;put(`xref\n0 ${N}\n0000000000 65535 f \n`);for(let i=1;i<N;i++)put(String(off[i]).padStart(10,'0')+' 00000 n \n');put(`trailer<</Size ${N}/Root 1 0 R>>\nstartxref\n${x}\n%%EOF`);return new Blob(parts,{type:'application/pdf'})}
async function saveFile(blob,name){if(window.Native?.save){Native.save(name,await b64(blob));return}const a=document.createElement('a');a.href=URL.createObjectURL(blob);a.download=name;a.click();setTimeout(()=>URL.revokeObjectURL(a.href),60000)}
// ছবি: ঝাপসা ধরা, ছায়া কমানো
const cv=(w,h)=>{const c=document.createElement('canvas');c.width=w;c.height=h;return c};
function sharpness(src,w,h){const W=640,H=Math.round(h*W/w),c=cv(W,H),g=c.getContext('2d',{willReadFrequently:true});g.drawImage(src,0,0,W,H);const d=g.getImageData(0,0,W,H).data,y=new Float32Array(W*H);let l=0;for(let i=0;i<y.length;i++){y[i]=.3*d[i*4]+.59*d[i*4+1]+.11*d[i*4+2];l+=y[i]}
 // প্রতিটি ছোট ঘরের ধার মেপে সবচেয়ে ধারালো ঘরগুলোর গড় নেওয়া হয়, যেন ফাঁকা পাতা ভুলে ঝাপসা না ধরে
 const B=[];for(let by=8;by+40<H;by+=40)for(let bx=8;bx+40<W;bx+=40){let s=0,s2=0,n=0;for(let j=by;j<by+40;j+=1)for(let i=bx;i<bx+40;i+=1){const k=j*W+i,v=4*y[k]-y[k-1]-y[k+1]-y[k-W]-y[k+W];s+=v;s2+=v*v;n++}B.push(s2/n-(s/n)**2)}
 B.sort((a,b)=>b-a);const t=B.slice(0,Math.max(4,B.length*.15|0));return {sharp:t.reduce((a,b)=>a+b,0)/t.length,light:l/y.length}}
function clean(src,w,h,max=1500){const k=Math.min(1,max/Math.max(w,h)),W=Math.round(w*k),H=Math.round(h*k),c=cv(W,H),g=c.getContext('2d',{willReadFrequently:true});g.imageSmoothingQuality='high';g.drawImage(src,0,0,W,H);
 const im=g.getImageData(0,0,W,H),d=im.data,S=16,sw=Math.ceil(W/S),sh=Math.ceil(H/S),bg=[0,1,2].map(()=>new Float32Array(sw*sh));
 for(let y=0;y<sh;y++)for(let x=0;x<sw;x++)for(let ch=0;ch<3;ch++){let m=0;for(let j=y*S;j<Math.min(H,y*S+S);j+=2)for(let i=x*S;i<Math.min(W,x*S+S);i+=2)m=Math.max(m,d[(j*W+i)*4+ch]);bg[ch][y*sw+x]=m}
 const bl=a=>{const o=new Float32Array(a.length);for(let y=0;y<sh;y++)for(let x=0;x<sw;x++){let s=0,n=0;for(let j=-2;j<3;j++)for(let i=-2;i<3;i++){const X=x+i,Y=y+j;if(X>=0&&Y>=0&&X<sw&&Y<sh){s+=a[Y*sw+X];n++}}o[y*sw+x]=s/n}return o},G=bg.map(a=>bl(bl(a)));
 for(let y=0;y<H;y++){const fy=Math.min(sh-1.001,Math.max(0,y/S-.5)),y0=fy|0,ty=fy-y0,y1=Math.min(sh-1,y0+1);for(let x=0;x<W;x++){const fx=Math.min(sw-1.001,Math.max(0,x/S-.5)),x0=fx|0,tx=fx-x0,x1=Math.min(sw-1,x0+1),i=(y*W+x)*4;
  for(let ch=0;ch<3;ch++){const a=G[ch],b=(a[y0*sw+x0]*(1-tx)+a[y0*sw+x1]*tx)*(1-ty)+(a[y1*sw+x0]*(1-tx)+a[y1*sw+x1]*tx)*ty;let v=d[i+ch]/Math.max(50,b);v=v>.93?1:Math.max(0,(v-.12)/.81);d[i+ch]=v**1.15*255}}}
 g.putImageData(im,0,0);return c}
const jpeg=async(c,q=.72)=>new Uint8Array(await (await new Promise(r=>c.toBlob(r,'image/jpeg',q))).arrayBuffer());
// বার্তা ও শব্দ
function toast(t,w){const d=document.createElement('div');if(w)d.className='w';d.textContent=t;const B=$('#toast');B.className=$('#exam,#cam')?'top':'';B.replaceChildren(d);setTimeout(()=>d.remove(),w?8000:4000)}
let SOUND=LS.get('snd')!==false;
function say(t,w){toast(t,w);if(!SOUND)return;try{if(window.Native?.speak){Native.speak(t);return}const v=speechSynthesis.getVoices().find(v=>/^bn/i.test(v.lang));if(v){speechSynthesis.cancel();const u=new SpeechSynthesisUtterance(t);u.voice=v;u.lang=v.lang;speechSynthesis.speak(u)}}catch{}try{navigator.vibrate?.(w?[200,100,200]:120)}catch{}}
// ছোট প্রশ্নের জানালা (confirm-এর বদলে)
function ask(t,yes='হ্যাঁ',no='না'){return new Promise(ok=>{const d=document.createElement('dialog');d.style.cssText='border:0;border-radius:16px;padding:20px;max-width:min(420px,92vw);background:var(--card);color:var(--ink)';d.innerHTML=`<div class="g"><p>${esc(t)}</p><div class="row"><button class="go" value="1">${esc(yes)}</button><button value="0">${esc(no)}</button></div></div>`;d.onclick=e=>{const b=e.target.closest('button');if(b){d.close();d.remove();ok(b.value=='1')}};d.oncancel=()=>{d.remove();ok(false)};document.body.append(d);d.showModal()})}
async function copy(t){try{await navigator.clipboard.writeText(t);toast('কপি হয়েছে')}catch{toast('কপি করা যায়নি',1)}}
const ACT={};
document.addEventListener('click',async e=>{const b=e.target.closest('[data-a]');if(!b||b.disabled)return;const f=ACT[b.dataset.a];if(!f)return;const busy=b.dataset.busy!=null;if(busy)b.disabled=true;try{await f(b.dataset.v,b.dataset.p,b)}catch(x){toast(x.message||'কাজটা হয়নি',1);console.warn(x)}finally{if(busy&&b.isConnected)b.disabled=false}});
document.addEventListener('submit',async e=>{e.preventDefault();const f=ACT[e.target.dataset.f];if(!f)return;const b=e.target.querySelector('button.go');if(b.disabled)return;b.disabled=true;try{await f(Object.fromEntries(new FormData(e.target)),e.target)}catch(x){toast(x.message||'কাজটা হয়নি',1);console.warn(x)}finally{b.disabled=false}});
const head=(t,s='',b='')=>`<header class="head"><img src="logo.webp" alt="Trigo লোগো"><div><h1 style="font-size:24px">${t}</h1><p class="m">${s}</p></div>${b}</header>`;
// কাটা খাতার লাল দাগ
const inkOne=a=>a.t=='o'?`<ellipse cx="${+a.x}" cy="${+a.y}" rx="${+a.a}" ry="${+a.b}"/>`:a.t=='p'?`<path ${a.w?`style="stroke-width:${+a.w}"`:''} d="M${a.d.map(p=>+p[0]+' '+ +p[1]).join('L')}"/>`:a.t=='v'?`<path style="stroke-width:.8" d="M${a.x-2.2} ${+a.y}l2 2.6 4.6-6.6"/>`:a.t=='x'?`<path style="stroke-width:.8" d="M${a.x-2} ${a.y-2}l4 4m0-4l-4 4"/>`:`<text x="${+a.x}" y="${+a.y}">${esc(a.s)}</text>`;
const nums=(marks,pg)=>Object.values(marks).filter(m=>m.p==pg&&m.y!=null).map(m=>`<text class="n" x="${+m.x}" y="${+m.y}">${bn(+m.v)}</text>`).join('');
async function burn(img,ann,marks,pg){const c=cv(img.naturalWidth,img.naturalHeight),g=c.getContext('2d'),k=c.width/100;g.drawImage(img,0,0);g.strokeStyle=g.fillStyle='#d0121a';g.lineCap=g.lineJoin='round';await document.fonts.load('600 20px HS','একক');
 for(const a of ann||[]){g.lineWidth=(a.t=='p'?a.w||.55:a.t=='o'?.55:.8)*k;g.beginPath();if(a.t=='o')g.ellipse(a.x*k,a.y*k,a.a*k,a.b*k,0,0,7);else if(a.t=='p')a.d.forEach((p,i)=>g[i?'lineTo':'moveTo'](p[0]*k,p[1]*k));else if(a.t=='v'){g.moveTo((a.x-2.2)*k,a.y*k);g.lineTo((a.x-.2)*k,(a.y+2.6)*k);g.lineTo((a.x+4.4)*k,(a.y-4)*k)}else if(a.t=='x'){g.moveTo((a.x-2)*k,(a.y-2)*k);g.lineTo((a.x+2)*k,(a.y+2)*k);g.moveTo((a.x+2)*k,(a.y-2)*k);g.lineTo((a.x-2)*k,(a.y+2)*k)}else{g.font=`600 ${3.4*k}px HS`;g.fillText(a.s,a.x*k,a.y*k);continue}g.stroke()}
 g.font=`600 ${5.4*k}px HS`;for(const m of Object.values(marks||{}))if(m.p==pg&&m.y!=null)g.fillText(bn(m.v),m.x*k,m.y*k);return jpeg(c,.8)}
const loadImg=b=>new Promise((ok,no)=>{const i=new Image;i.onload=()=>ok(i);i.onerror=no;i.src='data:image/jpeg;base64,'+b});
