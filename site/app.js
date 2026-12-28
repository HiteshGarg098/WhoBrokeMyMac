const noise=(a,b)=>{const x=Math.sin(a*127.1+b*311.7)*43758.5453;return x-Math.floor(x)};
const hash=s=>{let h=2166136261;for(const c of s)h=Math.imul(h^c.charCodeAt(0),16777619)>>>0;return h%997};
// One creature is 9 by 7 dots, drawn from its seed the same way the app draws it.
const lit=(s,x,y,o)=>{const m=Math.min(x,8-x);if((y==2||y==3)&&m==2)return !!o.blink&&y==2;if(o.angry&&y==4&&m>2)return false;
 if(y==0)return m==1+s%3;if(y==6)return m==(o.step?1:2)||(m==3&&s%2==1);if(y==1||y==5)return m>=(noise(s,y)>.6?2:1);return m>1||noise(s+3,y*9+m)>.25};
const CAST=[['Tab Hoarder',.31,hash('com.google.Chrome')],['Code',.072],['Design',.05],['Chat',.031],['Mail',.018],['Music',.012],['Notes',.008],['Calls',.005]].map(([n,s,k])=>({n,s,k:k??hash('app.'+n.toLowerCase()+'.demo'),pct:(s*100).toFixed(s>.1?0:1)+'%'}));

class Page {

 state={gone:false,ask:false,pause:false,res:0,alert:1,proc:0,back:10,mob:false};
 refs=Object.fromEntries('cv bar wall say big q1 q2 q3 re tl cup crowd i0 i1 i2 i3 i4 i5'.split(' ').map(k=>[k,{current:document.querySelector(`[data-ref="${k}"]`)}]));hs=Array(8).fill(1);ps=Array(8).fill(1);sparks=[];last=0;
 KB=v=>v>=1024?(v/1024).toFixed(1)+' MB/s':v+' KB/s';PC=v=>v.toFixed(v<9.95?1:0)+'%';
 R=[['CPU',[31,7.2,5,3.1,1.8,1.2,.8,.5],this.PC,s=>s/100,s=>Math.round(s)+'%'],['Memory',[3.8,2.4,1.7,.9,.6,.5,.2,.3],v=>v>=1?v.toFixed(1)+' GB':Math.round(v*1024)+' MB',s=>s/24,s=>s.toFixed(1)+' GB'],['GPU',[12,1.4,7.5,.9,.1,.3,.1,2.1],this.PC,s=>s/100,s=>Math.round(s)+'%'],
  ['Energy',[5.2,1.1,.9,.4,.1,.3,.1,.2],v=>v.toFixed(1)+' W',s=>s/13,s=>s.toFixed(1)+' W'],['Network',[879,12,8,31,4,38,1,6],this.KB,s=>s/1500,this.KB],['Disk',[391,2150,610,98,302,96,41,77],this.KB,s=>s/6000,this.KB]];
 A=[['Nothing is wrong'],['An app is hogging your Mac','Tab Hoarder','31% of all CPU, for 35 seconds',0,1],['Memory keeps climbing','Design keeps growing','Memory up from 1.2 GB to 3.8 GB in 28 min',2],['Your Mac is low on memory','Design','Memory is low. 6.2 GB used',2,1],['An app came back','Chat came back','Something opened it again.',3]];
 P=[['Tab helper','26%',"I run what’s inside one or more of your open tabs.",'those tabs show an error until you reload them. Anything typed there may be lost.',25,0],['Extension helper','0.9%','I run one or more of your Tab Hoarder extensions.','those extensions stop until they are reloaded.',12,3],['Network helper','1.2%','I send and fetch everything Tab Hoarder needs from the internet.','Tab Hoarder usually starts a new one. Downloads may fail.',58,2]];
 at(b){const w=i=>Math.sin(b*.9+i*2.3)*.5+.5;const v=[2+w(0)*2,3+w(1)*2,2+w(2)*2,1+w(3),.8+w(4)*.6,1.2,.6,.4+w(5)*.4];let hot=-1;if(b<4){v[0]=31-b*2;hot=0}if(b>5&&b<16){v[2]=42-Math.abs(b-10)*2;hot=2}if(b>38&&b<46){v[1]=36-Math.abs(b-42)*2;hot=1}return{v,hot}}
 renderVals(){const s=this.state,g=s.gone,N=s.mob?5:8,r=this.R[s.res],sum=x=>x[1].reduce((a,b,i)=>a+(g&&!i?0:b),0),al=this.A[s.alert],pr=this.P[s.proc],now=this.at(s.back),hot=now.hot,again=()=>{if(this.mq?.matches)this.paint(0)},set=o=>()=>this.setState(o,again),lk=(on,a,b)=>on?a:b;
  const cap=[' of CPU used',' of 24 GB used',' of GPU used',' now, estimated',' now',' now'][s.res];
  return{...this.refs,title:g?'Tab Hoarder is gone':s.ask?'Quit Tab Hoarder?':'Tab Hoarder is using the most CPU',sub:g?'About 3.4 GB of memory freed.':s.ask?'“If you quit me, all my windows close and anything running in them stops. I might not ask about unsaved work.”':'31% of all CPU, for 39 seconds',action:g?'Bring it back':s.ask?'Quit anyway':'Quit',askd:s.ask?'block':'none',keep:set({ask:false}),toggle:set({pause:!s.pause}),motion:s.pause?'Play motion':'Pause motion',used:r[4](sum(r))+cap,cols:`repeat(${N}, minmax(0, 1fr))`,
   press:()=>{if(!g&&!s.ask)return this.setState({ask:true},again);if(!g)this.burst();this.setState({gone:!g,ask:false},again)},
   cast:CAST.slice(0,N).map((c,i)=>({n:!i&&g?'':c.n,v:!i&&g?'':r[2](r[1][i]),color:i||s.res?'#fff':'#FF4A4A'})),
   tabs:this.R.map((x,i)=>({n:x[0],t:x[4](sum(x)),on:String(i==s.res),press:set({res:i}),bg:lk(i==s.res,'#F2F2F2','#202020'),fg:lk(i==s.res,'#000','#fff')})),
   alerts:this.A.map((x,i)=>({n:x[0],on:String(i==s.alert),press:set({alert:i}),bg:lk(i==s.alert,'#000','#E0E3E8'),fg:lk(i==s.alert,'#fff','#17181A')})),at:al[1]||'',ad:al[2]||'',nd:lk(al[1],'flex','none'),nw:lk(al[1],'440px','190px'),nh:lk(al[1],'124px','32px'),nr:lk(al[1],'30px','13px'),
   procs:this.P.map((x,i)=>({n:x[0],v:x[1],on:String(i==s.proc),press:set({proc:i}),bg:lk(i==s.proc,'#F2F2F2','#161616'),fg:lk(i==s.proc,'#000','#fff')})),pi:pr[2],ps:pr[3],
   rt:hot<0?'All was calm':CAST[hot].n+(s.back?' was':' is')+' using the most CPU',rd:s.back?s.back+' min ago':'Now',slide:59-s.back,spoken:(s.back?s.back+' minutes ago, ':'Now, ')+(hot<0?'all was calm':CAST[hot].n+', '+this.PC(now.v[hot])),drag:e=>this.setState({back:59-e.target.value},again),
   past:CAST.slice(0,N).map((c,i)=>({n:c.n,v:this.PC(now.v[i]),color:i==hot?'#FF4A4A':'#fff'}))}}
 burst(){const top=29-this.hs[0]-4;for(let i=0;i<90;i++){const a=i*2.4,v=12+44*noise(i,3);this.sparks.push({x:7.5,y:top,vx:Math.cos(a)*v,vy:Math.sin(a)*v-12,l:.6+noise(i,5)*.9,c:i%5?'#FF2D2D':'#F2F2F2'})}}
 draw(k,W,H,z,off,fn,only){const c=this.refs[k].current;if(!c)return;if(c.width!=W*z||c.height!=H*z){c.width=W*z;c.height=H*z}if(!only){const b=c.getBoundingClientRect();if(b.bottom<-200||b.top>innerHeight+200)return}const g=c.getContext('2d'),lay={};
  fn((x,y,col)=>{x=Math.round(x);y=Math.round(y);if(x>=0&&y>=0&&x<W&&y<H)lay[y*W+x]=col});g.clearRect(0,0,W*z,H*z);for(let i=0;i<W*H;i++){const col=lay[i]||off;if(!col)continue;g.fillStyle=col;g.beginPath();g.arc((i%W+.5)*z,(Math.floor(i/W)+.5)*z,z*.44,0,7);g.fill()}}
 who(set,k,x0,y0,z,col,o={}){for(let y=0;y<7*z;y++)for(let x=0;x<9*z;x++)if(lit(k,Math.floor(x/z),Math.floor(y/z),o))set(x0+x,y0+y,col)}
 columns(set,t,W,H,N,vals,hot,hs,dt,skip){const still=this.mq.matches||this.state.pause,tot=vals.reduce((a,b)=>a+b,0);for(let i=0;i<N;i++){if(i==skip){hs[i]=0;continue}const goal=Math.max(1,Math.sqrt(vals[i]/tot)*(H-9));hs[i]=still?goal:hs[i]+(goal-hs[i])*(1-Math.exp(-dt*7));
   const red=i==hot,h=Math.max(1,Math.min(H-9,Math.round(hs[i]))),x0=Math.round((i+.5)*W/N-5.5),k=red?'#FF2D2D':'#F2F2F2';
   for(let y=0;y<h;y++)for(let x=0;x<11;x++){const e=y==h-1||x==0||x==10;if(e||(x+y+Math.floor(t*(red?9:2)))%3==0)set(x0+x,H-1-y,e?k:red?'#B01818':'#8D8D8D')}
   const s=i*1.73,hop=still?0:Math.round(Math.abs(Math.sin(t*(red?8:2)+s))*(red?2:.7));this.who(set,CAST[i].k,x0+1,H-h-hop-7,1,k,{angry:red,step:Math.floor(t*(red?9:3))%2==i%2,blink:(t*.7+s)%4<.14&&!still})}}
 paint(t){const still=this.mq.matches||this.state.pause;if(!still&&t>=this.last&&t-this.last<.04)return;const mob=matchMedia('(max-width:560px)').matches;if(mob!=this.state.mob){this.setState({mob});}const dt=Math.min(.05,Math.max(0,t-this.last));this.last=t;const s=this.state,N=mob?5:8,W=mob?78:125,r=this.R[s.res],INK='#F2F2F2',U='#1C1C1C';
  this.draw('bar',W,3,10,'#262626',set=>{let a=0;r[1].forEach((v,i)=>{if(!i&&s.gone)return;const f=r[3](v)*W,b=a+f;for(let x=Math.round(a);x<Math.round(b);x++)for(let y=0;y<3;y++)set(x,y,!i&&!s.res?'#FF2D2D':i%2?'#A0A0A0':INK);a=b})});
  this.draw('cv',W,29,10,U,set=>{this.columns(set,t,W,29,N,r[1],s.res?-1:0,this.hs,dt,s.gone?0:-1);this.sparks=still?[]:this.sparks.filter(p=>{p.l-=dt;p.vy+=34*dt;p.x+=p.vx*dt;p.y+=p.vy*dt;if(p.l>0)set(p.x,p.y,p.c);return p.l>0})});
  this.draw('wall',50,32,20,'',set=>this.who(set,CAST[5].k,2,2,5,'#B7C2D1'));
  const al=this.A[s.alert];if(al[1])this.draw('say',9,8,24,'',set=>this.who(set,CAST[al[3]].k,0,still?1:Math.round(Math.abs(Math.sin(t*5))),1,al[4]?'#FF2D2D':INK,{angry:!!al[4],step:!still&&Math.floor(t*8)%2==0}));
  const T=still?0:t;this.draw('big',50,26,20,U,set=>{this.who(set,this.P[s.proc][4],3,still?3:3-Math.round(Math.abs(Math.sin(t*1.6))),3,INK,{blink:!still&&t%4<.14,step:Math.floor(T*2)%2==0});const G='#8D8D8D',sc=this.P[s.proc][5];
   if(sc==0){for(let y=5;y<21;y++)for(let x=34;x<47;x++){if(y==5||y==20||x==34||x==46||y==8)set(x,y,INK);else if(y>9&&y%3==1&&x>35&&x<45-(y*5%4))set(x,y,(Math.floor(T*4)%4==(y-10)/3)?INK:G)}}
   if(sc==1)for(let x=33;x<49;x++){const h=3+Math.round(Math.sin(x*.7+T*3)*3+3);for(let y=0;y<h;y++)set(x,20-y,x%2?INK:G)}
   if(sc==2)for(let a=0;a<3;a++){for(let i=0;i<14;i++)set(34+i,8+a*5,'#4A4A4A');for(let j=0;j<4;j++)set(34+((a%2?13-Math.floor(T*9+a*4)%14:Math.floor(T*9+a*4)%14)+j+14)%14,8+a*5,INK)}
   if(sc==3)for(let i=0;i<6;i++){const X=35+(i%2)*6,Y=17-Math.floor(i/2)*5;if(still||Math.floor(T*2)%8>i-1)for(let y=0;y<4;y++)for(let x=0;x<5;x++)if(!y||y==3||!x||x==4)set(X+x,Y+y,i%3?INK:G)}
   if(sc==4)for(let a=0;a<3;a++)for(let x=0;x<13;x++)for(let y=0;y<4;y++)if(y==0||y==3||x==0||x==12||(y==1&&x==10&&Math.floor(T*4)%3==a))set(34+x,5+a*5+y,INK)});
  const K='#000',RU='#EC2323';this.draw('q1',34,22,10,RU,set=>this.who(set,CAST[0].k,8,4,2,K,{blink:!still&&t%4<.14}));
  this.draw('q2',34,22,10,RU,set=>{const j=still?0:Math.floor(t*14)%2;this.who(set,CAST[0].k,8+j,4,2,K,{angry:true,step:!!j});for(const[x,y]of[[4,7],[3,11],[4,15],[29,7],[30,11],[29,15]])set(x+j,y,K)});
  this.draw('q3',34,22,10,RU,set=>{const f=still?.45:Math.min(1,(t%3)/1.6);for(let y=0;y<14;y++)for(let x=0;x<18;x++)if(lit(CAST[0].k,x>>1,y>>1,{})){const e=1-Math.pow(1-f,3),n=noise(x,y);if(n<f*.75-.05)continue;const dx=x-8.5,dy=y-6.5;set(8+x+dx*e*(.5+n*1.2),4+y+dy*e*(.4+n*1.1)+e*e*3*n,K)}});
  const Z=mob?78:180,now=this.at(s.back);this.draw('re',Z,mob?30:26,10,U,set=>this.columns(set,t,Z,mob?30:26,N,now.v,now.hot,this.ps,dt,-1));
  this.draw('tl',mob?120:180,mob?16:12,10,'',set=>{const st=mob?2:3,H=mob?16:12;for(let i=0;i<60;i++){const b=59-i,m=this.at(b),sum=m.v.reduce((a,c)=>a+c,0),h=Math.max(1,Math.round(sum/60*(H-3))),x=i*st+(mob?0:1),me=b==s.back;for(let y=0;y<H-2;y++)set(x,H-1-y,y<h?(m.hot>=0?'#FF2D2D':me?'#fff':'#7A7A7A'):me?'#8D8D8D':'#1C1C1C');if(me){set(x,0,'#fff');if(!mob){set(x-1,0,'#fff');set(x+1,0,'#fff')}set(x,1,'#fff')}}});
  const CUP=['#######..','#######.#','#######.#','########.','.#####...'];this.draw('cup',52,23,20,U,set=>{this.who(set,25,3,7,2,INK,{blink:!still&&t%5<.12});CUP.forEach((r,j)=>[...r].forEach((c,i)=>{if(c=='#')for(let a=0;a<4;a++)set(29+i*2+a%2,11+j*2+(a>>1),INK)}));for(let a=0;a<3;a++)for(let y=0;y<7;y++)set(32+a*4+Math.sin(y*1.1+a+T*2.2),2+y,y<2?'#5A5A5A':'#8D8D8D')});
  const c=this.refs.crowd.current;if(c){const vw=c.parentElement.clientWidth,w=Math.floor(vw/8);c.style.width=w*8+'px';const n=Math.floor(w/13),pad=Math.floor((w-n*13)/2),bad=Math.floor(n*.62);this.draw('crowd',w,14,16,'',set=>{for(let i=0;i<n;i++){const red=i==bad,z=i*1.73;this.who(set,(i*53+17)%997,pad+i*13+2,7-(still?0:Math.round(Math.abs(Math.sin(t*(red?8:1.8)+z))*(red?3:1))),1,red?'#FF2D2D':INK,{angry:red,step:Math.floor(T*(red?9:3))%2==i%2,blink:!still&&(t*.7+z)%4<.14})}})}
  const I=[['..#######..','.#......##.','#......#..#','#.....#...#','#...##....#','#..#......#','.##......#.','..#######..'],['###########','#.........#','#...###...#','#.........#','###########','.....#.....','...#####...'],['....###....','..###......','.###.......','.###.......','.####....#.','..########.','....####...'],['..#######..','..#.....#..','..#.....#..','..#.....#..','..#.....#..','..#.....#..','..#..#..#..','..#######..'],['...#####...','..#######..','..#.###.#..','..#######..','..#######..','..#######..','..#######..','..#.#.#.#..'],['.#########.','#.........#','#..#.#.#..#','#.........#','.#########.','...##......','..##.......','..#........']];
  I.forEach((r,n)=>this.draw('i'+n,11,9,10,'',set=>r.forEach((l,y)=>[...l].forEach((q,x)=>{if(q=='#')set(x,y+1,'#17181A')}))))}


 start(){this.mq=matchMedia('(prefers-reduced-motion: reduce)');this.t0=performance.now();
  this.tick=()=>{this.paint((performance.now()-this.t0)/1000);if(!this.mq.matches)this.raf=requestAnimationFrame(this.tick)};
  this.again=()=>{cancelAnimationFrame(this.raf);this.tick()};this.mq.addEventListener('change',this.again);addEventListener('resize',this.again);this.tick()}

 setState(o,then){Object.assign(this.state,o);this.render();then?.()}
 // Fills in the page from renderVals. List items are made once and then updated, so the keyboard focus stays put.
 render(){const v=this.vals=this.renderVals(),root=document.getElementById('top');
  for(const k of ['askd','cols','nw','nh','nr','nd'])root.style.setProperty('--'+k,v[k]);
  root.querySelectorAll('[data-t]:not([data-item], [data-item] *)').forEach(e=>this.put(e,v[e.dataset.t]));
  root.querySelectorAll('template[data-list]').forEach(t=>{const all=v[t.dataset.list],made=t.made??=[];
   while(made.length>all.length)made.pop().remove();
   all.forEach((x,i)=>{let e=made[i];if(!e){e=t.content.firstElementChild.cloneNode(true);e.dataset.item='';(made[i-1]||t).after(e);made[i]=e;if('press' in e.dataset)e.onclick=()=>this.vals[t.dataset.list][i].press()}
    for(const k of ['color','bg','fg'])if(x[k])e.style.setProperty('--'+k,x[k]);
    if(x.on)e.setAttribute('aria-pressed',x.on);
    for(const c of [e,...e.querySelectorAll('[data-t]')])if(c.dataset.t)this.put(c,x[c.dataset.t])})});
  const r=root.querySelector('[data-range]');r.value=v.slide;r.setAttribute('aria-valuetext',v.spoken)}
 put(e,text){if(e.textContent!==text)e.textContent=text}
}

const page=new Page();page.mq=matchMedia('(prefers-reduced-motion: reduce)');page.render();
document.querySelectorAll('[data-on]').forEach(e=>e.onclick=()=>page.vals[e.dataset.on]());
document.querySelector('[data-range]').oninput=e=>page.vals.drag(e);
page.start();
const film=document.querySelector('#player video'),play=document.querySelector('[data-play]');
play.onclick=()=>{play.hidden=true;film.controls=true;film.play();film.focus()};

// The bar drops in once the first download button has scrolled away, and marks the section being read.
{
  const bar = document.querySelector('.stick'), first = document.querySelector('.pitch a');
  const links = [...bar.querySelectorAll('.s-links a')];
  const sections = links.map(a => document.querySelector(a.hash));
  const update = () => {
    bar.classList.toggle('on', first.getBoundingClientRect().bottom < 0);
    let here = -1;
    sections.forEach((s, i) => { const r = s.getBoundingClientRect(); if (r.top < innerHeight * .4 && r.bottom > innerHeight * .4) here = i; });
    links.forEach((a, i) => i === here ? a.setAttribute('aria-current', 'true') : a.removeAttribute('aria-current'));
  };
  addEventListener('scroll', update, { passive: true });
  addEventListener('resize', update);
  update();
}
