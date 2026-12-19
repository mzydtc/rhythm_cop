// BeatPeck • timing comedy. Native 9:16 and 16:9 layouts on one music clock.
'use strict';
const fs=require('node:fs'),path=require('node:path'),os=require('node:os');
const {spawn}=require('node:child_process'),{once}=require('node:events');
const runtime=path.join(os.homedir(),'.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/@napi-rs/canvas');
const {createCanvas,GlobalFonts,loadImage}=require(fs.existsSync(runtime)?runtime:'@napi-rs/canvas');
const root=path.resolve(__dirname,'../../..'),work=path.join(root,'build/astra'),base=path.join(root,'docs/promo'),out=path.join(base,'astra');
fs.mkdirSync(out,{recursive:true});
GlobalFonts.registerFromPath(path.join(root,'assets/fonts/NotoSansSC-Variable.ttf'),'Hans');
for(const [file,name] of [['ariblk.ttf','Strong'],['bahnschrift.ttf','Tech'],['impact.ttf','Number']])
  GlobalFonts.registerFromPath('C:/Windows/Fonts/'+file,name);
const V=process.argv[2]==='short',W=V?1080:1920,H=V?1920:1080,seconds=V?45:90;
const name=V?'BeatPeck-45s':'BeatPeck-90s',fps=30;
const C=createCanvas(W,H),g=C.getContext('2d'),pi=Math.PI,tau=pi*2;
const cream='#FFF8E8',lime='#DBFA73',mint='#78F0DA',red='#FF856E',yellow='#FFCD63',gray='#B4C7CB',navy='#10232F';
const clamp=(x,a=0,b=1)=>Math.min(b,Math.max(a,x)),mix=(a,b,t)=>a+(b-a)*t,mod=(n,d)=>((n%d)+d)%d;
function ease(t){return 1-(1-clamp(t))**3}
function smooth(t){t=clamp(t);return t*t*(3-2*t)}
function pop(t){t=clamp(t)-1;return 1+2.7*t**3+1.7*t*t}
const env=(t,center,w)=>Math.exp(-(((t-center)/w)**2));
function save(fn){g.save();fn();g.restore()}
function rect(x,y,w,h,c,r=0){g.fillStyle=c;if(!r){g.fillRect(x,y,w,h);return}g.beginPath();g.roundRect(x,y,w,h,r);g.fill()}
function circle(x,y,r,c){if(r<=0)return;g.fillStyle=c;g.beginPath();g.arc(x,y,r,0,tau);g.fill()}
function ring(x,y,r,c,w=2,b=0,e=tau){if(r<=0)return;g.strokeStyle=c;g.lineWidth=w;g.beginPath();g.arc(x,y,r,b,e);g.stroke()}
function line(x,y,u,v,c,w=2){g.strokeStyle=c;g.lineCap='round';g.lineWidth=w;g.beginPath();g.moveTo(x,y);g.lineTo(u,v);g.stroke()}
function font(sz,weight=820,face='Hans'){g.font=(Math.round(weight/100)*100)+' '+sz.toFixed(2)+'px '+face;g.fontVariationSettings='"wght" '+weight}
function txt(str,x,y,size,color=cream,align='left',weight=820,maxW=Infinity,face='Hans'){
  font(size,weight,face);g.textBaseline='alphabetic';g.textAlign=align;g.fillStyle=color;
  let w=g.measureText(str).width;
  if(w>maxW){size*=maxW/w;font(size,weight,face)}
  g.fillText(str,x,y);return Math.min(w,maxW)
}
function number(str,x,y,size,c,align='left',width=Infinity){return txt(str,x,y,size,c,align,400,width,'Number')}
function capsule(str,x,y,c=lime,ink=navy,sz=31,rot=-.035){
  save(()=>{g.translate(x,y);g.rotate(rot);font(sz,850);let w=g.measureText(str).width+sz*1.2;
    rect(-w/2,-sz*.90,w,sz*1.65,c,sz*.42);txt(str,0,sz*.30,sz,ink,'center',850)})
}
function star(x,y,r,c,phase=0,n=4){
  save(()=>{g.translate(x,y);g.rotate(phase);g.beginPath();
   for(let i=0;i<2*n;i++){const a=i*pi/n,rr=i%2?r*.27:r;g.lineTo(Math.cos(a)*rr,Math.sin(a)*rr)}
   g.closePath();g.fillStyle=c;g.fill()})
}
function arrow(x1,y1,x2,y2,c,w=6){
  let a=Math.atan2(y2-y1,x2-x1);line(x1,y1,x2,y2,c,w);
  for(let s of [-1,1])line(x2,y2,x2-3*w*Math.cos(a+s*.6),y2-3*w*Math.sin(a+s*.6),c,w)
}
function cliprect(x,y,w,h,r=26){g.beginPath();g.roundRect(x,y,w,h,r);g.clip()}
function tagImage(img,x,y,w){save(()=>{cliprect(x,y,w,w,w*.245);g.drawImage(img,x,y,w,w)})}
const assets={},backs={};
async function loadAssets(){
  const uiDir=path.join(work,'ui');
  for(const f of fs.readdirSync(uiDir).filter(f=>f.endsWith('.png'))){
    assets[+f.slice(0,2)]=await loadImage(path.join(uiDir,f));
  }
  assets.logo=await loadImage(path.join(root,'assets/branding/beatpeck.png'));
  for(const k of ['warm','cool','light','blue','pink']){
    let c=createCanvas(W,H),q=c.getContext('2d');
    const [c1,c2,c3]=({warm:['#704036','#302536','#161B2A'],cool:['#17515B','#112F3B','#0B1927'],light:['#FFF8E9','#F5ECD9','#E9DEC5'],blue:['#253C55','#182941','#101B2B'],pink:['#593041','#352438','#19192E']})[k];
    let bg=q.createRadialGradient(W*(V?.5:.76),H*.49,0,W*.62,H*.42,Math.max(W,H)*.80);bg.addColorStop(0,c1);bg.addColorStop(.54,c2);bg.addColorStop(1,c3);q.fillStyle=bg;q.fillRect(0,0,W,H);
    // Fine stable print grain, fixed per plate to avoid codec shimmer.
    let data=q.getImageData(0,0,W,H),p=data.data,seed=7788;
    for(let i=0;i<p.length;i+=4){seed=(Math.imul(1664525,seed)+1013904223)>>>0;const d=(seed>>>29)-3;
      p[i]+=d*.58;p[i+1]+=d*.60;p[i+2]+=d*.63}
    q.putImageData(data,0,0);backs[k]=c;
  }
}
function bg(k){g.drawImage(backs[k],0,0)}
function signature(t,light=false,showDemo=false){
  const x=V?66:82,y=V?90:58,ink=light?navy:cream,mute=light?'#49606A':gray;
  tagImage(assets.logo,x,y-28,58);txt('BeatPeck',x+73,y+14,38,ink,'left',900,240,'Strong');
  if(showDemo)txt('合成样例',W-(V?98:84),y+13,29,mute,'right',680);
  else{
    const v=mod(t,.6),a=clamp(1-v/.29);
    for(let i=0;i<4;i++){const active=Math.floor(t/.6)%4===i;
       rect(W-(V?206:190)+i*32,y-(active?19+a*10:11),14,active?38+a*20:22,active?(light?'#046E6E':lime):mute,7)}
  }
}
function smallLabel(str,x,y,c=gray,align='left',s=33){txt(str,x,y,s,c,align,630)}
function introText(str,x,y,sz,c,align,t,w=1400){
 const f=ease(t/.28);save(()=>{g.globalAlpha=f;txt(str,x,y+(1-f)*37,sz,c,align,900,w)})
}
function dial(x,y,r,t,k){
  save(()=>{g.translate(x,y);let j=k==='guitar'?yellow:k==='caught'?red:mint;
    let p=mod(t,.6),amp=1+.015*Math.exp(-6*p);
    g.scale(amp,amp);
    circle(0,0,r,j+'19');ring(0,0,r,j+'55',2);ring(0,0,r*.925,j+'25',2);
    for(let i=0;i<60;i++){let u=i*tau/60+.053*t,a=i%5===0?1.054:1.030;
      line(Math.cos(u)*r*1.011,Math.sin(u)*r*1.011,Math.cos(u)*r*a,Math.sin(u)*r*a,j+(i%5===0?'A0':'48'),i%5===0?4:2)}
    for(let i=0;i<3;i++){let b=t*.26+i*2.095;ring(0,0,r*1.10,j+'AA',6,b,b+.18)}
  })
}
function note(x,y,size,c,rot){
 save(()=>{g.translate(x,y);g.rotate(rot);g.scale(size/70,size/70);line(-13,24,-13,-25,c,6);line(23,14,23,-34,c,6);line(-13,-24,23,-33,c,13);g.fillStyle=c;
  for(let [a,b] of [[-22,23],[14,13]]){g.beginPath();g.ellipse(a,b,13,9,-.36,0,tau);g.fill()}})
}
function hero(t,kind,img){
  const open=kind==='guitar',close=kind==='bye',hot=!open&&!close;
  const accent=open?yellow:hot?red:mint,origin=open?0:close?seconds-4:4,u=t-origin;
  bg(open?'warm':close?'cool':'pink');
  const cx=V?528:1378,cy=V?(hot?920:open?938:975):539;
  const size=(V?(open?1045:1000):(open?960:940))*(.93+.07*ease(u/.52)+.018*Math.sin(.96*u)+(hot?.043*env(u,.916,.10):0));
  dial(cx,cy-(V?12:0),V?400:393,u,kind);
  for(let i=0;i<7;i++){
    const a=i*2.39+.21+u*.055,d=(V?424:439)+26*Math.sin(u*2+i*5);
    const x=cx+Math.cos(a)*d,y=cy+Math.sin(a)*d;
    if(i%3===0)note(x,y,55+6*Math.sin(u*3+i),i%2?cream:accent,.1+.22*Math.sin(u*1.8+i));
    else star(x,y,10+11*(1+Math.cos(4*u+2*i))*.5,i%2?cream:accent,u*.4+i);
  }
  g.drawImage(img,cx-size*.5,cy-size*.5,size,size);
  if(hot&&u>.84&&u<1.65)save(()=>{g.globalAlpha=1-smooth((u-1.02)/.55);let a=ease((u-.82)/.31);for(let i=0;i<4;i++){
    const theta=-1.24+i*.41,x=cx+size*.20,y=cy-size*.251;
    line(x+Math.cos(theta)*size*.13,y+Math.sin(theta)*size*.13,x+Math.cos(theta)*size*(.135+.058*a),y+Math.sin(theta)*size*(.135+.058*a),yellow,9)
  }});
  let x=V?525:104,al=V?'center':'left',max=V?950:775;
  if(!close) signature(t);
  if(open){
    introText('这段我弹得',x,V?291:411,V?83:93,cream,al,u+.4,max);
    introText('稳得很。',x,V?462:620,V?156:172,yellow,al,u-.23,max);
    if(u>.95){let f=pop((u-.95)/.29);save(()=>{g.globalAlpha=clamp(f);capsule('100 BPM',V?527:243,(V?1540:766)+34*(1-f),yellow,navy,44,-.045)})}
    if(u>2.08)introText('连节拍器都追不上我。',x,V?1670:899,V?48:47,cream,al,u-2.08,max);
  }else if(hot){
    introText('等一下。',x,V?322:367,V?131:131,cream,al,u+.17,max);
    if(u>.77)introText('你先到了。',x,V?468:547,V?114:132,red,al,u-.77,max);
    if(u>1.25){
      const yy=V?1490:739,xx=V?525:105;
      introText('第 2 下，抢了 65 毫秒',xx,yy,V?63:59,cream,al,u-1.25,max);
      if(u>2.72)introText('拍子还在路上。',xx,yy+(V?113:101),V?58:54,yellow,al,u-2.72,max);
    }
    if(u>1.25)smallLabel('合成样例 A',V?525:107,V?1725:957,gray,al,28)
  }else{
    const off=ease(u/.3);
    let lx=V?525:111;
    save(()=>{g.globalAlpha=off;tagImage(assets.logo,V?467:111,V?148:171,116)});
    introText('BeatPeck',lx,V?431:464,V?130:130,mint,al,u-.08,max);
    introText('吉他节奏训练',lx,V?534:579,V?58:61,cream,al,u-.23,max);
    introText('你更容易',lx,V?1525:771,V?64:57,cream,al,u-.67,max);
    introText('抢拍，还是拖拍？',lx,V?1648:899,V?86:79,lime,al,u-.94,max);
  }
}

function ball(x,y,r,c){
  let grad=g.createRadialGradient(x-r*.29,y-r*.48,0,x,y,r);
  grad.addColorStop(0,'#FFFFED');grad.addColorStop(.35,c);grad.addColorStop(1,c==mint?'#13847B':c==yellow?'#C77024':'#B82B41');
  circle(x,y,r,grad);circle(x-r*.28,y-r*.39,r*.16,'#FFFFFFA0')
}
function lessonBeat(t){
  const u=t-9;bg('blue');signature(t,false,true);
  const mid=V?515:970,y0=V?678:384,step=V?298:190;
  const xs=V?143:385,xe=V?887:1555,k=V?3.42:5.67;
  const pts=[[-65,'偏早',red,9.535],[0,'准时',mint,11.40],[75,'偏晚',yellow,13.275]];
  introText('听，哪一下贴着拍子？',V?522:W/2,V?310:214,V?75:73,cream,'center',u+.17,V?940:1550);
  const ph=Math.exp(-mod(u,.6)*11);
  const tol=20*k;
  rect(mid-tol,y0-96,tol*2,step*2+192,'#74EFDD17',24);
  line(mid,y0-112,mid,y0+2*step+112,'#E1FFFF',3+3*ph);
  capsule('拍点',mid,y0-(V?154:100),cream,navy,V?35:29,0);
  for (let i=0;i<3;i++){
    const [delta,str,c,hit]=pts[i],y=y0+i*step,dt=t-hit;
    const x=mid+k*delta,a=clamp((dt+.43)/.43);
    line(xs,y,xe,y,'#6E859776',5);
    for(let n=-5;n<=5;n++)if(n)line(mid+n*20*k,y-9,mid+n*20*k,y+9,'#D4E5E485',3);
    if (dt>-.46){
      const xx=mix(xs,x,a),yy=y-(V?152:104)*4*a*(1-a)-(dt>0?28*Math.abs(Math.sin(14*dt))*Math.exp(-6*dt):0);
      for(let j=1;j<7;j++){
        const b=clamp(a-.035*j);
        if (dt<.01&&b>0)circle(mix(xs,x,b),y-(V?152:104)*4*b*(1-b),15-j*2,c+'55')
      }
      if(dt>=0&&dt<.5)save(()=>{g.globalAlpha=1-dt*2;ring(x,y,37+105*dt,c,4)});
      ball(xx,yy,36+(dt>0?12*env(dt,0,.07):0),c);
    }
    if(dt>=0){
      if(delta)arrow(mid+(delta>0?5:-5),y,x+(delta>0?-46:46),y,c,5);
      const f=pop(dt/.28);
      if(V){
        txt(str,xs-34,y+104+(1-f)*25,56,c,'left',900);
        txt((delta<0?'−':delta>0?'+':'')+Math.abs(delta)+' ms',xe+26,y+100+(1-f)*25,54,c,'right',870)
      } else {
        txt(str,131,y+20+(1-f)*25,62,c,'left',900);
        txt((delta<0?'−':delta>0?'+':'')+Math.abs(delta)+' ms',1800,y+19+(1-f)*25,56,c,'right',870)
      }
    }
  }
  txt('浅绿区域内，算准时。',V?525:960,V?1589:960,V?52:41,cream,'center',760);
  txt('本例判定范围  ±20 ms',V?525:960,V?1671:1020,V?36:29,mint,'center',680)
}
function shot(img,src,dest,rad=30){
  let [sx,sy,sw,sh]=src,[x,y,w,h]=dest;
  const scale=Math.max(w/sw,h/sh),ww=w/scale,hh=h/scale;
  sx+=(sw-ww)/2;sy+=(sh-hh)/2;
  save(()=>{cliprect(x,y,w,h,rad);g.imageSmoothingEnabled=true;g.imageSmoothingQuality='high';
    g.drawImage(img,sx,sy,ww,hh,x,y,w,h)});
  return (px,py)=>[x+(px-sx)*scale,y+(py-sy)*scale]
}
function border(x,y,w,h,c,width=5,r=22){g.beginPath();g.roundRect(x,y,w,h,r);g.strokeStyle=c;g.lineWidth=width;g.stroke()}
function focus(map,area,a,c='#EB573E'){
  const p=map(area[0],area[1]),q=map(area[2],area[3]);
  save(()=>{g.globalAlpha=ease(a/.22);border(...p,q[0]-p[0],q[1]-p[1],c,5,13);
    if(a<.68&&a>0){const j=18*ease(a/.68);g.globalAlpha*=1-a/.68;border(p[0]-j,p[1]-j,q[0]-p[0]+2*j,q[1]-p[1]+2*j,c,3,18)}
  })
}
function mouse(x,y,t){
  const s=.96-.19*env(t,0,.10);
  save(()=>{g.translate(x,y);g.scale(s,s);
    if(t>0&&t<.6){g.globalAlpha=1-t/.6;ring(0,0,20+55*ease(t/.6),'#F0654E',6);g.globalAlpha=1}
    g.rotate(-.29);g.beginPath();g.moveTo(0,-3);g.lineTo(-5,48);g.lineTo(7,39);g.lineTo(16,61);g.lineTo(27,57);g.lineTo(18,35);g.lineTo(34,34);g.closePath();g.fillStyle=navy;g.fill();g.strokeStyle=cream;g.lineJoin='round';g.lineWidth=3.5;g.stroke()
  })
}
function beats(t,x,y,n=4,dx=70,color=mint){
  const j=Math.floor(t/.6)%n,amp=Math.exp(-mod(t,.6)*9);
  for(let i=0;i<n;i++){
    const r=(i===j?12+amp*8:8);
    circle(x+i*dx,y,r,j===i?color:'#7096A0');
    if(i===j)ring(x+i*dx,y,r+9,color+'77',2)
  }
}
function wideHead(t,label,title,sub,details,accent=mint){
  const u=t;bg('cool');signature(t,false,true);
  const x=100;
  smallLabel(label,x,238,accent,'left',34);
  txt(title,x,391,86,cream,'left',900,680);
  txt(sub,x,512,83,accent,'left',900,672);
  for(let i=0;i<details.length;i++)txt(details[i],x,673+i*67,42,cream,'left',590,682);
  beats(u,119,924,4,65,accent)
}
function config(t){
  let u;
  if(t<21){
    u=t-15;wideHead(t,'01    /    节拍器','先定速度，','再定拍号。',['100 BPM，每拍 0.6 秒。','选 4/4，按四分音符练。']);
    if(u<1.65){
      let map=shot(assets[1],[1372,936,514,144],[821,388,1010,283],26);
      focus(map,[1476,1038,1685,1073],u-.52);
      let [x,y]=map(1592,1053);mouse(x+190*(1-ease((u-.1)/1.1)),y-150*(1-ease((u-.1)/1.1)),u-1.39);
    }else{
      const map=shot(assets[10],[662,247,596,586],[902,154,814,801],28);
      if(u<3.85)focus(map,[682,615,892,702],u-1.89);
      else{focus(map,[961,335,1237,394],u-3.85);focus(map,[962,610,1167,670],u-4.4)}
    }
  }else if(t<27){
    u=t-21;wideHead(t,'02    /    系统设置 → 时序','早一点，','也算准时？',['这次允许前后各 20 毫秒。','合成文件的延迟补偿设为 0。','接声卡时先做延迟校准。'],yellow);
    const map=shot(assets[11],[536,257,994,450],[799,306,1040,471],24);
    if(u<3.33)focus(map,[555,349,1512,424],u-.3);
    else focus(map,[555,458,1512,526],u-3.33);
    if(u>4.67){const [x,y]=map(1108,632);mouse(x+246*(1-ease((u-4.67)/.79)),y+145*(1-ease((u-4.67)/.79)),u-5.55)}
  }else{
    u=t-27;wideHead(t,'03    /    导入音频','录好的片段，','也能分析。',['导入样例 A，核对速度和拍号。','分割选「四分音符」，','再点「开始分析」。'],lime);
    if(u<1.7){
      const map=shot(assets[1],[1260,0,660,355],[831,294,980,527],22);
      const [x,y]=map(1836,74);mouse(x-390*(1-ease(u/1.14)),y+280*(1-ease(u/1.14)),u-1.23)
    }else{
      const map=shot(assets[9],[741,263,438,553],[1000,148,658,830],22);
      if(u>2.0 && u<4.37)focus(map,[762,362,1158,435],u-2.04);
      if(u>3.76){const [x,y]=map(1101,768);mouse(x-302*(1-ease((u-3.76)/1.35)),y-357*(1-ease((u-3.76)/1.35)),u-5.32)}
    }
  }
}
const manifest=JSON.parse(fs.readFileSync(path.join(base,'assets/audio/demo-manifest.json'),'utf8')).files;
const deltaColor=d=>d< -20?red:d>20?yellow:mint;
function scoreRibbon(t,b,x,y,w,u,scale=1){
  const data=manifest[+b].attacks,step=w/24;
  for(let i=0;i<data.length;i++){
    let q=pop((u-i*.083)/.25),d=data[i].delta_ms,c=deltaColor(d),cx=x+step*(i+.5);
    let h=(Math.abs(d)<20?43:68)*scale;
    rect(cx-step*.32,y-36*scale,step*.64,72*scale,'#335462',step*.23);
    if(q>0)rect(cx-step*.32,y-h*q*.5,step*.64,h*q,c,step*.22)
  }
}
function evidence(t,b){
  const start=V?(b?22:15):(b?41:33);
  const u=t-start,ac=b?mint:yellow,a=b?assets[8]:assets[5];
  bg(b?'cool':'blue');signature(t,false,true);
  const z=ease(u/.39),title=b?'同样的 100 BPM':'24 次击弦，',title2=b?'再看样例 B。':'几次准时？';
  if(V){
    introText(title,522,296,86,cream,'center',u+.05,951);
    introText(title2,522,439,115,ac,'center',u-.1,959);
    if(u<2.19){
      const map=shot(a,[348,104,944,918],[60,534+(1-z)*70,950,920],30);
      if(u>.33)focus(map,b?[456,167,509,234]:[447,168,491,234],u-.33);
      txt(b?'样例 B，同一判定范围':'样例 A，前后允许 20 毫秒',522,1580,45,cream,'center',650);
    }else{
      const slide=ease((u-2.19)/.29);
      const map=shot(a,[357,122,414,123],[66,540+(1-slide)*95,928,276],25);
      const show=u-2.20;
      if(show>.2)focus(map,b?[456,168,508,234]:[447,168,490,234],show-.2);
      number(b?'24':'12',260,1140,283,ac,'left',285);
      txt('/ 24',577,1130,98,cream,'left',800);
      scoreRibbon(t,b,77,1286,897,show-.1);
      txt(b?'全部落在准时范围内':'12 次准时，6 次早，6 次晚',525,1457,53,cream,'center',820,948);
      txt(b?'合成样例 B   ·   ±20 ms':'合成样例 A   ·   ±20 ms',528,1600,37,gray,'center',620)
    }
  }else{
    const x=96;
    smallLabel(b?'05    /    合成样例 B':'04    /    合成样例 A',x,211,ac,'left',34);
    introText(b?'换一段录音。':'24 次击弦，',x,349,80,cream,'left',u+.14,689);
    introText(b?'同一把尺。':'几次准时？',x,455,85,ac,'left',u-.08,689);
    if(u>.76){
      number(b?'24':'12',x,723,247,ac);
      txt('/ 24',361,716,80,cream,'left',750);
    }
    scoreRibbon(t,b,x-6,817,586,u-.52,.76);
    txt(b?'24 次都在 ±20 ms 内':'12 次准时，6 次早，6 次晚',x,945,42,cream,'left',720,671);
    const q=smooth((u-2.1)/1.3);
    const sx=mix(339,354,q),sy=mix(92,119,q),sw=mix(1226,653,q),sh=sw*.75;
    const map=shot(a,[sx,sy,sw,sh],[774,178+(1-z)*90,1072,804],26);
    if(u>.5&&u<4.5)focus(map,b?[456,167,507,234]:[447,168,490,234],u-.5);
    if(u>=4.5)focus(map,b?[678,168,753,234]:[495,168,587,234],u-4.5)
  }
}

const sounds=['before','after'].map(s=>fs.readFileSync(path.join(base,'assets/audio/demo_'+s+'.wav')));
function replay(t,b=false){
  const u=t-(V?29:b?56:49),clock=u-.4;
  bg('blue');signature(t,false,true);
  const x=V?76:111,w=V?894:1698,center=x+w/2;
  const cy=V?930:604;
  const src=sounds[+b],hits=manifest[+b].attacks;
  const current=hits.filter(h=>h.onset_ms/1000<=clock+1/60).at(-1);
  const n=hits.indexOf(current);
  let last=n>=0?current.delta_ms:0,ac=deltaColor(last);
  const timeAt=s=>center+(s-clock)*w/(V?2.10:3.00),left=clock-(V?1.05:1.50),right=2*clock-left;
  const title=V?'再听 A，哪里抢拍了？':b?'再听 B，拨弦和主拍重合。':'先听 A，第 2 下抢拍了。';
  introText(title,center,V?294:212,V?81:68,cream,'center',u+.1,W-178);
  txt('主拍声  +  样例 '+(b?'B':'A')+' 原声',center,V?408:291,V?42:34,gray,'center',640);
  let p=mod(clock,.6),pulse=clock>=0?Math.exp(-p*10):0;
  const hh=V?241:161;
  save(()=>{
    cliprect(x,cy-hh-96,w,2*hh+192,23);
    rect(x,cy-hh-96,w,2*hh+192,'#0B1F2F',23);
    for(let i=0;i<=14;i++){
      const xx=timeAt(i*.6);
      line(xx,cy-hh-70,xx,cy+hh+69,'#658899',2);
      if(i>0)txt(''+i,xx,cy-hh-25,31,cream,'center',750);
      circle(xx,cy+hh+38,7,i*.6<=clock?cream:'#688993');
    }
    for(let h of hits){
      let mt=timeAt(h.onset_ms/1000);
      if(mt<x-50||mt>x+w+35)continue;
      const c=deltaColor(h.delta_ms);
      rect(mt-2,cy-hh+8,4,hh*2-16,c+'79',2)
    }
    line(x,cy,x+w,cy,'#587089',2);
    // Draw a peak envelope from the very same PCM as the soundtrack.
    const sr=48000;const per=sr*(right-left)/w;
    for (let i=0;i<w;i+=3){
      let begin=Math.max(0,Math.floor((left*sr+i*per))),end=Math.floor(left*sr+(i+3)*per),a=0;
      for(let j=begin;j<end;j+=5)a=Math.max(a,Math.abs(src.readInt16LE(44+2*j)));
      if(a<50)continue;
      const sy=hh*.94*Math.pow(a/14744,.71),s=left+i*(right-left)/w;
      line(x+i,cy-sy,x+i,cy+sy,deltaColor(hits[clamp(Math.round(s/.6)-1,0,23)].delta_ms),3)
    }
    const gra=g.createLinearGradient(x,0,x+w,0);
    gra.addColorStop(0,'#0B1F2FEB');gra.addColorStop(.11,'#0B1F2F00');gra.addColorStop(.89,'#0B1F2F00');gra.addColorStop(1,'#0B1F2FEB');
    rect(x,cy-hh-96,w,hh*2+192,gra);
    line(center,cy-hh-96,center,cy+hh+96,cream,4+pulse*4);
    circle(center,cy-hh-84,12+10*pulse,cream);
  });
  const sy=V?1459:967;
  if(current){
    const f=env(clock,current.onset_ms/1000,.075);
    let desc='第 '+(n+1)+' 下     '+(last<0?'早了 '+(-last)+' ms':last>0?'晚了 '+last+' ms':'准时');
    txt(desc,center,sy, (V?80:68)+4*f,ac,'center',900,w);
  }else txt('听主拍，等第一下。',center,sy,V?61:54,gray,'center',820);
  if(V)txt('波形随原声移动   ·   100 BPM',center,1612,36,gray,'center',630)
}
function plan(t){
  const u=t-(V?36:72);
  if(V){
    bg('cool');signature(t,false,true);
    introText('明天，练哪段？',524,305,93,cream,'center',u+.09,944);
    const map=shot(assets[3],[340,47,557,559],[70,444+(1-ease(u/.4))*95,908,909],29);
    if(u>.9&&u<2.42)focus(map,[427,234,775,319],u-.9);
    if(u>=2.42)focus(map,[429,480,771,563],u-2.42);
    txt('把想练的节奏放进计划。',526,1524,58,mint,'center',850,935);
    txt('每天打开「今日练习」就能找到。',526,1620,42,cream,'center',640,935);
  }else{
    wideHead(t,'07    /    今日练习','排好计划，','到点开练。',['给条目设置速度和练习时长。','打开「今日练习」，','就能看到当天的安排。'],lime);
    const map=shot(assets[3],[340,43,755,550],[785,190,1048,764],23);
    if(u<3.6)focus(map,[430,237,789,324],u-.25);
    else if(u<5.6)focus(map,[433,479,787,566],u-3.6);
    else {let p=map(696,180);mouse(p[0]+189*(1-ease((u-5.6)/1.3)),p[1]+477*(1-ease((u-5.6)/1.3)),u-7.23)}
  }
}
function editor(t){
  const u=t-63;
  wideHead(t,'06    /    节奏编辑器','哪一小节难，','就单练它。',['选音符或休止符，','把节奏编进小节。','保存谱例后就能跟谱练。'],yellow);
  const z=smooth((u-1.06)/1.32),w=mix(1368,791,z);
  const map=shot(assets[7],[mix(276,548,z),mix(67,150,z),w,w*.706],[758,182,1085,766],25);
  if(u>2.3&&u<4.96)focus(map,[570,392,1130,508],u-2.30);
  if(u>4.96)focus(map,[585,535,1060,635],u-4.96)
}
function report(t){
  const u=t-80;bg('blue');signature(t,false,true);
  txt('一周练了多久？哪天最准？',W/2,135,65,cream,'center',900);
  const map=shot(assets[u<3.19?12:13],[344,49,1554,818],[238,179,1444,760],25);
  if(u<2.53)focus(map,[368,204,510,275],u-.32);
  if(u>1.73&&u<3.81){
    const [x,y]=map(542,355),q=1-ease((u-1.73)/1.32);
    mouse(x+260*q,y+110*q,u-3.05)
  }
  if(u>3.33)focus(map,[506,313,576,377],u-3.33);
  if(u>3.83)focus(map,[1684,521,1846,798],u-3.83);
  txt(u<3.19?'选「近 7 天」，查看总练习时长。':'切换到「精度」，对比每天的准时率。',W/2,1021,41,mint,'center',670)
}
function cut(t){
 const cuts=V?[4,9,15,22,29,36,41]:[4,9,15,21,27,33,41,49,56,63,72,80,86];
 for(const [i,c] of cuts.entries()){
   const d=t-c;
   if(Math.abs(d)>.167||c===4||c===9||c===56)continue;
   const q=(d+.167)/.334,m=H*.21,b=W+m+16;
   save(()=>{g.transform(1,0,-m/H,1,0,0);let x=-b+q*2*b;
     rect(x-35,0,b+75,H,i%2?yellow:mint);rect(x+6,0,b-15,H,navy)})
 }
}
function frameType(t){
  if(t<4)return ['guitar',t];if(t<9)return ['caught',t-4];
  if(t>=seconds-4)return ['bye',t-seconds+4];
}
async function frame(i){
 const t=i/fps,kind=frameType(t);
 g.reset();g.globalAlpha=1;
 if(kind){
   const [n,u]=kind,j=Math.round(u*fps)+1,fp=path.join(work,n,'shot-'+String(j).padStart(4,'0')+'.png');
   hero(t,n,await loadImage(fp));
 }else if(t<15)lessonBeat(t);
 else if(!V&&t<33)config(t);
 else if(t<(V?29:49))evidence(t,t>=(V?22:41));
 else if(t<(V?36:63))replay(t,!V&&t>=56);
 else if(!V&&t<72)editor(t);
 else if(V||t<80)plan(t);
 else report(t);
 cut(t)
}

async function preview(){
 const times=V?[.6,3.29,4.4,5.6,8.3,9.8,11.7,14.55,15.85,18.68,23.8,26.7,30.7,32,37.3,43.4]:[3.1,5.9,14.25,16.17,18.3,20.17,22.59,24.7,27.92,31.71,34.1,38.7,45.4,51.96,58.66,64.11,67.5,73.5,79.4,80.8,84.6,88.8];
 const cols=V?4:3,pw=V?270:512,ph=V?480:288;
 const copy=createCanvas(pw*cols,ph*Math.ceil(times.length/cols)),d=copy.getContext('2d');
 for(const [n,t] of times.entries()){
   await frame(Math.round(t*fps));
   d.drawImage(C,(n%cols)*pw,Math.floor(n/cols)*ph,pw,ph);
 }
 fs.writeFileSync(path.join(work,name+'-sheet.jpg'),copy.toBuffer('image/jpeg',93))
}
async function encode(){
 const output=path.join(out,name+'.mp4');
 const args=['-v','error','-y','-f','rawvideo','-pixel_format','rgba','-video_size',W+'x'+H,'-framerate','30','-i','pipe:0','-i',path.join(out,V?'music.wav':'lesson-music.wav'),'-map','0:v','-map','1:a','-vf','scale=out_color_matrix=bt709:out_range=tv,format=yuv420p','-c:v','libx264','-crf','16','-preset','veryfast','-threads','6','-g','60','-c:a','aac','-b:a','224k','-color_primaries','bt709','-colorspace','bt709','-color_trc','bt709','-movflags','+faststart','-metadata','title=BeatPeck · '+(V?'节奏巡逻员来查拍':'听得出抢拍和拖拍吗？'),'-metadata','comment=Original animation and synthesized music. BeatPeck screenshots use demonstration data.',output];
 const ff=spawn('ffmpeg',args,{stdio:['pipe','inherit','inherit'],windowsHide:true});
 const closed=once(ff,'close');
 try{
  for(let i=0;i<seconds*fps;i++){
   await frame(i);
   if(i%300===0)console.log(name,i/fps,'seconds',Math.round(process.memoryUsage().rss/1048576),'MiB');
   if(i%30===29)global.gc?.();
   if(!ff.stdin.write(C.data()))await once(ff.stdin,'drain')
  }
 }finally{ff.stdin.end()}
 const [code]=await closed;if(code)throw Error('ffmpeg exited '+code);
 console.log('Wrote '+output)
}
async function main(){
 await loadAssets();
 if(process.argv[3]==='cover')return require('./cover.cjs')({V,W,H,C,g,loadImage,work,out,path,fs,name,assets,bg,dial,star,note,tagImage,txt,capsule,rect,circle,line,save,cream,lime,mint,red,yellow,navy,gray});
 if(process.argv[3]==='preview')return preview();
 if(process.argv[3]==='still'){
   for(const time of process.argv.slice(4)){
    await frame(Math.round(+time*fps));
    fs.writeFileSync(path.join(work,name+'-'+time+'.png'),C.toBuffer('image/png'))
   }
   return;
 }
 return encode()
}
main().catch(e=>{console.error(e);process.exitCode=1});

