const {BANK,build,practiceSet}=require('../bank.js');let n=0,t=0,bad=0;
for(const c of BANK){for(const [i,it] of c.items.entries()){t++;for(let k=0;k<400;k++){const b=build(it,'x');n++;if(!b||b.opts.length!=4||new Set(b.opts).size!=4||b.ans<0||/NaN|undefined|Infinity|\^/.test(JSON.stringify(b))){bad++;console.log(c.c,i,JSON.stringify(b));break}}}
 const s=practiceSet(c,15);if(s.length<Math.min(5,c.items.length))console.log('ছোট সেট',c.c,s.length)}
console.log({chapters:BANK.length,items:t,made:n,bad});process.exit(bad?1:0);
