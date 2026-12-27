import {spawn} from 'node:child_process';import fs from 'node:fs';
export async function open(url,w=1920,h=1080){
 const dir=fs.mkdtempSync(process.cwd()+'/prof-');
 const p=spawn('/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',['--headless=new','--remote-debugging-port=0','--user-data-dir='+dir,'--allow-file-access-from-files',`--window-size=${w},${h}`,'about:blank'],{stdio:['ignore','ignore','pipe']});
 const ws=await new Promise(r=>{let b='';p.stderr.on('data',d=>{b+=d;const m=b.match(/ws:\/\/127[^\s]+/);if(m)r(m[0])})});
 const port=new URL(ws).port;const t=(await (await fetch(`http://127.0.0.1:${port}/json`)).json()).find(x=>x.type=='page');
 const s=new WebSocket(t.webSocketDebuggerUrl);await new Promise(r=>s.onopen=r);
 let id=0;const wait={};s.onmessage=m=>{const d=JSON.parse(m.data);if(d.id&&wait[d.id]){wait[d.id](d);delete wait[d.id]}};
 const send=(method,params={})=>new Promise(r=>{wait[++id]=r;s.send(JSON.stringify({id,method,params}))});
 await send('Page.enable');await send('Page.navigate',{url});await new Promise(r=>setTimeout(r,1200));
 const ev=async e=>{const r=await send('Runtime.evaluate',{expression:e,awaitPromise:true,returnByValue:true});if(r.result.exceptionDetails)throw new Error(JSON.stringify(r.result.exceptionDetails).slice(0,900));return r.result.result.value};
 return {ev,close(){s.close();p.kill();setTimeout(()=>fs.rmSync(dir,{recursive:true,force:true}),500)}};
}
