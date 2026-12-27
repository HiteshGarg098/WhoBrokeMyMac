// Makes the soundtrack. node music.mjs [arcade|heist|lofi|synthwave], arcade if left out.
import fs from 'node:fs';
const STYLE=process.argv[2]||'arcade';if(!['arcade','heist','lofi','synthwave'].includes(STYLE))throw new Error('Unknown style '+STYLE);
const R=48000,D=54,N=R*D,L=new Float32Array(N),Rr=new Float32Array(N),SL=new Float32Array(N),SR=new Float32Array(N);
let sd=7;const rnd=()=>{sd=(sd*1664525+1013904223)>>>0;return sd/2147483648-1};
const hz=m=>440*2**((m-69)/12);
function add(t,len,fn,vol=1,pan=0,send=0){const a=Math.round(t*R),n=Math.round(len*R),l=Math.cos((pan+1)*Math.PI/4)*vol*1.2,r=Math.sin((pan+1)*Math.PI/4)*vol*1.2;for(let i=0;i<n;i++){const k=a+i;if(k<0||k>=N)continue;const v=fn(i/R,i/n);L[k]+=v*l;Rr[k]+=v*r;if(send){SL[k]+=v*l*send;SR[k]+=v*r*send}}}
const env=(t,a,d)=>Math.min(1,t/a)*Math.exp(-t/d),sq=(p,w=.5)=>(p%1)<w?1:-1,tri=p=>4*Math.abs((p%1)-.5)-1,saw=p=>2*(p%1)-1;
const kick=(t,v=.9)=>add(t,.4,x=>Math.sin(6.283*(48*x+(150/28)*(1-Math.exp(-x*28))))*Math.exp(-x*9)+(x<.004?.4*rnd():0),v);
const hat=(t,v=.12,d=.03,p=.2)=>{let z=0;add(t,.2,x=>{const w=rnd(),h=w-z;z=w;return h*Math.exp(-x/d)},v,p)};
const clap=(t,v=.35)=>{let z=0,b=0;add(t,.35,x=>{const w=rnd();z+=.45*(w-z);b+=.08*(z-b);const e=(x<.03?Math.abs(Math.sin(x*314)):1)*Math.exp(-x*15);return(z-b)*e},v,0,.35)};
const bass=(t,m,l,v=.3)=>{let y=0;add(t,l,x=>{const f=hz(m),s=.6*saw(f*x)+.5*sq(f*x);y+=(.05+.22*Math.exp(-x*13))*(s-y);return y*Math.min(1,x*300)*Math.min(1,(l-x)*80)},v)};
const blip=(t,m,v=.13,d=.12,p=0,w=.25,s=.35)=>STYLE=='heist'||STYLE=='lofi'?add(t,d*7,x=>(Math.sin(6.283*hz(m)*x)+.25*Math.sin(6.283*hz(m)*4*x)*Math.exp(-x*30))*env(x,.002,d*1.4),v*1.5,p,s):add(t,d*5,x=>sq(hz(m)*x,w)*env(x,.002,d),v,p,s);
const bell=(t,m,v=.16,p=0)=>add(t,2.2,x=>(Math.sin(6.283*hz(m)*x+1.6*Math.exp(-x*5)*Math.sin(6.283*hz(m)*2*x)))*env(x,.002,.55),v,p,.6);
const pad=(t,l,ms,v=.05)=>ms.forEach((m,i)=>[-.06,.06].forEach((dt,j)=>{let y=0;add(t,l,x=>{y+=.09*(saw(hz(m+dt)*x+i*.3)-y);return y*Math.min(1,x/.5)*Math.min(1,(l-x)/.6)},v,j?.6:-.6,.6)}));
const click=t=>{add(t,.03,x=>rnd()*Math.exp(-x*350),.55);add(t+.07,.03,x=>rnd()*Math.exp(-x*450),.3)};
const whoosh=(t,l,v=.3,up=true)=>{let y=0,b=0;add(t,l,(x,k)=>{const c=up?.01+.3*k*k:.3*(1-k)**2+.008;y+=c*(rnd()-y);b+=.01*(y-b);return(y-b)*Math.sin(Math.PI*Math.min(1,up?k*.62:k*.5+.5))*2},v,0,.3)};
const boom=(t,v=1)=>{add(t,1.6,x=>Math.sin(6.283*(34*x+9*(1-Math.exp(-x*9))))*Math.exp(-x*2.8),v);let y=0;add(t,1.4,x=>{y+=(.02+.5*Math.exp(-x*7))*(rnd()-y);return y*Math.exp(-x*4)},v*.7,0,.5)};
// 0-4: typing, a fan spinning up, then the sound itself stutters
{let y=0;add(0,8,(x)=>{const k=Math.min(1,x/4);y+=(.02+.05*k)*(rnd()-y);return(y+.04*k*Math.sin(6.283*(70*x+18*x*x)))*k*(1-Math.max(0,(x-7.6)/.4))},.55)}
[...'Your Mac is slow.'].forEach((c,i)=>c!=' '&&add(.38+i*.055,.03,x=>rnd()*Math.exp(-x*220),.22,(i-8)/12));
[1.75,2.3,2.62,3.2,3.45,3.95].forEach((t,i)=>{for(let k=0;k<4;k++)blip(t+k*.035,45-i,.17,.02,0,.5,.1);add(t,.14,x=>Math.sin(6.283*(90-i*6)*x)*Math.exp(-x*18),.5)});
// 4-8: sneaking about
for(let i=0;i<8;i++){blip(4+i*.25,[57,60,64,67,55,69,72,76][i],.17,.05,(i-3.5)/5);add(4+i*.25,.12,x=>Math.sin(6.283*(260*x-500*x*x))*Math.exp(-x*30),.35,(i-3.5)/5)}
[33,null,36,33,null,40,39,38].forEach((m,i)=>m&&add(4+i*.5,.45,x=>tri(hz(m+12)*x)*env(x,.004,.13),.55,0,.2));
for(let i=0;i<8;i++)hat(4.25+i*.5,.1);
[...'Who did it?'].forEach((c,i)=>c!=' '&&add(6+i*.05,.03,x=>rnd()*Math.exp(-x*220),.18));
whoosh(6.9,1.02,.6);for(let i=0;i<8;i++)blip(7+i*.125,57+i,.07+i*.008,.03,0,.5);
// 8-20.75: the beat
const prog=[33,29,36,31],ch=[[57,60,64,69],[53,57,60,65],[55,60,64,67],[55,59,62,67]];
// other bands: each plays the same bars, so the cuts still land
const snap=(t,v=.5)=>{let a=0,b=0;add(t,.14,x=>{const w=rnd();a+=.6*(w-a);b+=.22*(a-b);return(a-b)*(Math.exp(-x*70)+.5*Math.exp(-Math.abs(x-.012)*260))},v,.15,.5)};
const upright=(t,m,l=.42,v=.6)=>{let y=0;add(t,l,x=>{const f=hz(m);y+=.16*(tri(f*x)+.35*saw(f*x)-y);return(y+(x<.008?rnd()*.25:0))*Math.min(1,x*400)*Math.exp(-x*4.2)*Math.min(1,(l-x)*40)},v)};
const vibes=(t,m,v=.13,p=0)=>add(t,1.4,x=>(Math.sin(6.283*hz(m)*x)+.3*Math.sin(6.283*hz(m)*4*x)*Math.exp(-x*9))*(1+.25*Math.sin(x*36))*env(x,.003,.4),v,p,.6);
const brass=(t,ms,l=.16,v=.1)=>ms.forEach((m,i)=>{let y=0;add(t,l+.1,x=>{const k=Math.min(1,x*40)*Math.min(1,Math.max(0,l+.1-x)*14);y+=(.06+.3*k*Math.exp(-x*6))*(saw(hz(m)*x+i*.2)-y);return y*k},v,(i-1)*.4,.4)});
const brush=(t,v=.12,l=.16)=>{let z=0;add(t,l,(x,k)=>{const w=rnd();z+=.35*(w-z);return(w-z)*Math.sin(k*3.14)*.6},v,.25)};
const rhodes=(t,ms,l=1.6,v=.085)=>ms.forEach((m,i)=>add(t+i*.012,l,x=>Math.sin(6.283*hz(m)*x+(.9*Math.exp(-x*5)+.15)*Math.sin(6.283*hz(m)*x))*(1+.2*Math.sin(x*28+i))*env(x,.005,.7)*Math.min(1,(l-x)*12),v,(i-1.5)*.3,.35));
const softSnare=(t,v=.4)=>{let y=0;add(t,.25,x=>{y+=.4*(rnd()-y);return y*Math.exp(-x*20)+.5*Math.sin(6.283*185*x)*Math.exp(-x*28)},v,0,.25)};
const gated=(t,v=.5)=>{let y=0;add(t,.3,x=>{y+=.55*(rnd()-y);return(y*(x<.19?.8:Math.max(0,1-(x-.19)*25))+.8*Math.sin(6.283*(170*x+4*(1-Math.exp(-x*40))))*Math.exp(-x*15))},v,0,.4)};
const lead=(t,m,l,v=.085)=>[-.07,.07].forEach((d,j)=>{let y=0;add(t,l+.15,x=>{const f=hz(m+d);y+=.24*(saw(f*x+.012*Math.sin(x*33)*Math.min(1,x*3))-y);return y*Math.min(1,x*50)*Math.min(1,Math.max(0,l+.15-x)*8)},v,j?.35:-.35,.7)});
const BAND={
 heist(t,b,bar,o){const v=o.soft?.7:1,walk=[[33,36,38,39],[40,39,38,36],[29,33,36,35],[28,32,35,32]][bar];upright(t,walk[b],.44,.95*v);if(b%2)snap(t,.95*v);brush(t,.3*v);hat(t+.333,.13*v,.02);if(b%2)hat(t,.15*v,.05);
  if(!o.soft)kick(t,b%2?.25:.5);const c=[[69,72,76,78],[69,72,76,79],[69,72,75,77],[68,71,74,76]][bar];if(b==0){vibes(t+.333,c[2],.17,-.3);vibes(t+.5,c[3],.17,.3)}if(b==2){vibes(t,c[1],.14,.2);vibes(t+.333,c[0],.14,-.2)}
  if(!o.soft&&b==1)brass(t+.333,c.slice(0,3),.1,.2);if(!o.soft&&b==3&&bar%2)brass(t,c.slice(0,3),.26,.2)},
 lofi(t,b,bar,o){const v=o.soft?.75:1,c=[[57,60,64,67,71],[53,57,60,64,67],[48,55,59,64,67],[55,59,62,65,69]][bar],n=[33,29,36,31][bar];
  if(b==0){rhodes(t+.01,c,1.7,.11*v);kick(t,.75*v);upright(t,n,.8,.9*v)}if(b==1){upright(t+.36,n+7,.3,.6*v);kick(t+.36,.5*v)}if(b==2){softSnare(t+.015,.6*v);upright(t+.36,n+12,.4,.65*v);rhodes(t+.36,c.slice(2),.8,.08*v)}if(b==3){kick(t+.36,.35*v);vibes(t,c[(bar+3)%5]+12,.1,.4);vibes(t+.36,c[(bar+1)%5]+12,.09,-.4)}
  hat(t+.02,.13*v,.025);hat(t+.29,.08*v,.02,-.2)},
 synthwave(t,b,bar,o){const v=o.soft?.75:1,n=[33,29,36,31][bar],c=[[57,60,64],[53,57,60],[55,60,64],[55,59,62]][bar];
  if(b%2==0)kick(t,.95*v);else{kick(t,.4*v);gated(t,.62*v)}for(let i=0;i<4;i++)bass(t+i*.125,n+(i%2?12:0),.11,.42*v);hat(t+.25,.15*v,.06);if(b==0)pad(t,2.1,c,.055*v);
  const l=[[76,2],[74,1],[72,1]],L2=[[[76,1.5],[74,.5],[72,1],[69,1]],[[72,1.5],[74,.5],[76,2],null],[[79,1.5],[76,.5],[74,1],[72,1]],[[74,2],null,[71,2],null]][bar];
  if(!o.soft){let p=0;for(const q of L2){if(!q)continue;if(Math.floor(p)==b)lead(t+(p%1)*.5,q[0],q[1]*.46,.12);p+=q[1]}}else for(let i=0;i<4;i++)blip(t+i*.125,c[i%3]+12,.045,.06,i%2?.5:-.5)}};
function groove(t0,t1,o={}){if(BAND[STYLE]){for(let b=0;b<(t1-t0)*2-.01;b++){const k=Math.round((t0-(o.root??8))*2)+b;BAND[STYLE](t0+b*.5,k%4,Math.floor(k/4)%4,o)}return}
 for(let b=0;b<(t1-t0)*2-.01;b++){const t=t0+b*.5,bar=Math.floor((t-(o.root??8))/2)%4,n=prog[bar],c=ch[bar];
 kick(t,o.soft?.55:.9);if(b%2)clap(t,o.soft?.18:.35);hat(t+.25,.2,.05);hat(t+.125,.07);hat(t+.375,.07,.03,-.2);
 [0,.125,.25,.375].forEach((d,i)=>i&&bass(t+d,n+(i==3&&b%2?12:0),.115,.38));
 for(let i=0;i<4;i++){const q=c[(b*4+i*3)%4]+12*((b+i)%3==0);blip(t+i*.125,q+(o.lift??0),o.arp??.085,.07,i%2?.45:-.45)}}}
boom(8,.9);groove(8,11);add(8.05,.6,(x)=>sq(hz(45)*x*(1+x*1.6),.3)*Math.exp(-x*4),.16,0,.3);
whoosh(10.75,.5,.4,false);groove(11,16,{soft:true,arp:.05});
[11.6,12.1].forEach(t=>add(t,.25,x=>Math.sin(6.283*110*x)*env(x,.01,.1),.4));
whoosh(12.4,.35,.35);bell(12.6,76,.16);bell(12.72,81,.16);
click(15.9);whoosh(15.95,.45,.5);boom(16,.45);groove(16,20.5,{arp:.095});pad(16,4.6,[57,64,69],.05);
for(let i=0;i<8;i++)blip(16.25+i*.05,81-i*2,.09,.04,(i-4)/5);
// 20.75-24.5: it begs
click(20.75);whoosh(20.8,.35,.35,false);pad(21,3.4,[45,51,57],.09);
for(let i=0;i<30;i++)blip(21.4+i*.055,[52,55,51,54,50][i%5],.075,.02,-.2,.5,.1);
for(let i=0;i<7;i++){const t=21+i*.5;add(t,.2,x=>Math.sin(6.283*55*x)*env(x,.004,.06),.75);add(t+.16,.2,x=>Math.sin(6.283*50*x)*env(x,.004,.05),.5)}
for(let i=0;i<8;i++)blip(23.4+i*.125,69+i,.05+i*.008,.03,0,.5);whoosh(23.5,.9,.3);
click(24.45);boom(24.5,1.15);
for(let i=0;i<46;i++){const u=.05+Math.pow(i/46,1.4)*1.9;blip(24.5+u,88-Math.floor(i*.6)+(i*5)%7,.065*(1-i/52),.03,rnd()*.8,.25,.6)}
// 26-29: quiet
pad(25.4,4,[53,60,64,69],.075);bell(26,76,.14,-.3);bell(26.5,72,.12,.3);bell(27.1,79,.16);bell(27.22,84,.16);bell(28,81,.1,-.3);
// 29-39: the night shift
{const lull=[69,64,72,64,71,67,64,60];for(let i=0;i<16;i++)bell(29.5+i*.25,lull[i%8]-(i>7?5:0),.075,i%2?.4:-.4)}
pad(29.4,4.4,[45,52,60],.07);for(let i=0;i<3;i++)add(31.4+i*.8,.7,x=>Math.sin(6.283*(95+18*Math.sin(x*4.5))*x)*Math.sin(x/.7*3.14)*.5,.28);
whoosh(30.9,.45,.3);click(33.6);boom(33.6,.45);{let y=0;add(33.62,1.6,x=>{const w=rnd();y+=.5*(w-y);return(w-y)*Math.min(1,x*4)*Math.exp(-x*2.2)},.16,-.4)}
[57,64,69,76,81].forEach((n,i)=>bell(33.62+i*.07,n,.12,(i-2)/4));
groove(34,37,{soft:true,arp:.055,root:34});for(let i=0;i<26;i++)add(35.8+i*.055,.02,x=>rnd()*Math.exp(-x*500),.2,i%2?.3:-.3);
bell(37.25,76,.17);bell(37.37,81,.17);bell(37.49,84,.15);groove(37,39,{soft:true,arp:.05,root:35});
// 39-47: four quick ones, one bar each
whoosh(38.6,.5,.45);groove(39,47,{arp:.095,root:39});[39,41,43,45].forEach((t,i)=>{boom(t,.45);blip(t,[69,65,72,71][i],.16,.12);blip(t+.06,[76,72,79,79][i],.14,.12)});
for(let i=0;i<5;i++)blip(39.2+i*.07,72+i*3,.09,.04,(i-2)/3);
for(let i=0;i<23;i++)add(41.35+.8*Math.sqrt(i/23),.03,x=>sq(hz(90-i)*x)*Math.exp(-x*150),.14,.6-i/23);
for(let i=0;i<14;i++)blip(43.3+i*.1,52+i,.06,.04,0,.5);
bell(45.1,83,.16);bell(45.25,88,.16);whoosh(46.5,.6,.35);
// 47.2-54: the icon
whoosh(47,1.3,.55);for(let i=0;i<8;i++)blip(48.12+i*.04,69+[0,3,7,10,12,15,19,22][i],.13,.06,(i%3-1)*.6);
boom(49,.9);bell(49,69,.2);bell(49,76,.17);bell(49,81,.17);
groove(49,52.5,{root:49,arp:.07});pad(49,5,[57,64,69,72],.06);
[...'WhoBrokeMyMac'].forEach((c,i)=>add(49.2+i*.045,.03,x=>rnd()*Math.exp(-x*220),.2,(i-6)/9));
boom(52.5,.6);bell(52.5,69,.18);bell(52.5,76,.15);bell(52.62,81,.15,.3);bell(52.74,88,.1,-.3);
if(STYLE=='lofi')for(let i=0;i<420;i++)add((rnd()+1)*27,.004,()=>rnd(),.05+.06*Math.abs(rnd()),rnd());
// room
function comb(src,d,fb){const o=new Float32Array(N);let lp=0;for(let i=0;i<N;i++){const z=i>=d?o[i-d]:0;lp+=.45*(z-lp);o[i]=src[i]+lp*fb}return o}
for(const[src,dst,ds]of[[SL,L,[1687,1931,2293,2621]],[SR,Rr,[1723,1973,2239,2707]]])for(const d of ds){const o=comb(src,d,.8);for(let i=600;i<N;i++)dst[i]+=o[i-600]*.11}
const b=Buffer.alloc(44+N*4);b.write('RIFF',0);b.writeUInt32LE(36+N*4,4);b.write('WAVEfmt ',8);b.writeUInt32LE(16,16);b.writeUInt16LE(1,20);b.writeUInt16LE(2,22);b.writeUInt32LE(R,24);b.writeUInt32LE(R*4,28);b.writeUInt16LE(4,32);b.writeUInt16LE(16,34);b.write('data',36);b.writeUInt32LE(N*4,40);
for(let i=0;i<N;i++){const f=Math.min(1,(N-i)/(R*.8));b.writeInt16LE(Math.round(Math.tanh(L[i]*.8)*f*31000),44+i*4);b.writeInt16LE(Math.round(Math.tanh(Rr[i]*.8)*f*31000),46+i*4)}
fs.writeFileSync(STYLE=='arcade'?'music.wav':`music-${STYLE}.wav`,b);
