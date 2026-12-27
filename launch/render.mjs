// Makes the launch film. In this folder: node music.mjs && node render.mjs. Needs Google Chrome, Node and ffmpeg.
import {open} from './cdp.mjs';import {spawn} from 'node:child_process';
const F=60,D=54,K=4,total=F*D,size=60;const cs=await Promise.all(Array.from({length:K},()=>open('file://'+process.cwd()+'/film.html')));
await Promise.all(cs.map(c=>c.ev('ready.then(()=>1)')));
const ff=spawn('ffmpeg',['-y','-loglevel','error','-f','image2pipe','-c:v','mjpeg','-framerate',''+F,'-i','-','-i','music.wav','-vf','scale=in_range=full:out_range=tv:out_color_matrix=bt709,format=yuv420p','-af','loudnorm=I=-14:TP=-1.5:LRA=11,aresample=48000','-c:v','libx264','-preset','slow','-crf','16','-colorspace','bt709','-color_primaries','bt709','-color_trc','bt709','-color_range','tv','-c:a','aac','-b:a','256k','-movflags','+faststart','-t',''+D,'WhoBrokeMyMac-launch.mp4'],{stdio:['pipe','inherit','inherit']});
const job=(c,a)=>c.ev(`(()=>{const o=[];for(let i=${a};i<${Math.min(a+20,total)};i++){render(i/${F});o.push(document.getElementById('c').toDataURL('image/jpeg',.97).slice(23))}return o})()`);
for(let a=0;a<total;a+=20*K){const r=await Promise.all(cs.map((c,k)=>a+k*20<total?job(c,a+k*20):[]));for(const x of r.flat())if(!ff.stdin.write(Buffer.from(x,'base64')))await new Promise(r=>ff.stdin.once('drain',r))}
ff.stdin.end();await new Promise(r=>ff.on('close',r));cs.forEach(c=>c.close());setTimeout(()=>process.exit(0),1500);
