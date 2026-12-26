'use strict';
let GUEST=false,READY=null;
ACT.toLogin=()=>{GUEST=false;SV.pr=null;boot()};ACT.guest=()=>{GUEST=true;SV.tab='prac';studentHome()};
ACT.login=async f=>{const r=await api('login',{p_code:f.code,p_pin:f.pin,p_device:DEVICE});if(r.error)throw new Error(r.error);signIn(r)};
ACT.setup=async f=>{const r=await api('setup',{p_key:f.key,p_name:f.name,p_code:f.code,p_pin:f.pin});if(r.error)throw new Error(r.error);READY=true;signIn(r)};
function signIn(r){TOKEN=r.token;ME=r.me;LS.set('auth',r);SV.exams=SV.stats=SV.pr=null;SV.tab='live';TV.tab='exams';navigator.storage?.persist?.();boot()}
ACT.logout=async()=>{let left=0;if(ME.role=='s')for(const k of await DB.keys())if(k.startsWith(`run/${ME.id}/`)){const r=await DB.get(k);if(r.mcqDone&&!r.mcqSent||r.clean?.length&&!r.cqSent)left++}if(!await ask(left?'একটি পরীক্ষার খাতা এখনো পাঠানো বাকি। নেট চালু করে পাঠিয়ে তারপর বের হও।':'লগআউট করবেন?','বের হই','থাকি'))return;clearInterval(TV.poll);try{await call('logout',{},6000)}catch{}LS.set('auth',null);TOKEN=ME=null;boot()};
window.boot=async()=>{clearInterval(TV.poll);const app=$('#app');app.className='';if(ME)return ME.role=='s'?studentHome():teacherHome();if(GUEST||!TX.url)return ACT.guest();
 if(READY==null){try{READY=(await syncTime()).ready}catch{READY=undefined}}
 app.innerHTML=head('Trigo Exam','Trigo Academy, কুমিল্লা')+(READY===false?`<form class="panel" data-f="setup"><h2>প্রথমবার চালু করা</h2><label>সেটআপ কোড<input name="key" required autocomplete="off"></label><label>আপনার নাম<input name="name" required></label><label>অ্যাডমিন আইডি<input name="code" required autocapitalize="none" value="sakib"></label><label>পিন (অন্তত ৬ অক্ষর)<input type="password" name="pin" required minlength="6" autocomplete="new-password"></label><button class="go">চালু করি</button></form>`:`<form class="panel" data-f="login"><h2>লগইন</h2>${READY===undefined?'<p class="err">নেট পাওয়া যাচ্ছে না।</p>':''}<label>আইডি<input name="code" required autocapitalize="none" autocomplete="username"></label><label>পিন<input type="password" name="pin" required autocomplete="current-password"></label><button class="go">ঢুকি</button></form>`)+`<section class="panel"><h2>ফ্রি প্র্যাকটিস</h2><p>লগইন ছাড়াই ৯ম–১২শ শ্রেণির MCQ দাও, শেষে উত্তর ও ব্যাখ্যা দেখো।</p><button data-a="guest">প্র্যাকটিস শুরু করি</button></section>`};
addEventListener('beforeunload',e=>{if(RUN&&['mcq','cq','proof','clean'].includes(RUN.phase))e.preventDefault()});
if('serviceWorker' in navigator&&!window.Native)navigator.serviceWorker.register('sw.js').catch(()=>{});
boot();if(ME)syncTime().catch(()=>{});
