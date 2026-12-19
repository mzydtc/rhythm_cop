// BeatPeck | 准不准？ A vertical comedy timed to a two-character Mandarin soundtrack.
'use strict';
const fs=require('node:fs'),path=require('node:path'),os=require('node:os'),{spawn}=require('node:child_process'),{once}=require('node:events');
const runtime=path.join(os.homedir(),'.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/@napi-rs/canvas');
const {createCanvas,GlobalFonts,loadImage}=require(fs.existsSync(runtime)?runtime:'@napi-rs/canvas');
const root=path.resolve(__dirname,'../../..'),work=path.join(root,'build/skit'),out=path.join(root,'docs/promo/skit');
const name='BeatPeck-Teacher',W=1080,H=1920,F=30,C=createCanvas(W,H),g=C.getContext('2d');
fs.mkdirSync(out,{recursive:true});
GlobalFonts.registerFromPath(path.join(root,'assets/fonts/NotoSansSC-Variable.ttf'),'Hans');
GlobalFonts.registerFromPath('C:/Windows/Fonts/ariblk.ttf','Strong');
GlobalFonts.registerFromPath('C:/Windows/Fonts/impact.ttf','Tall');
const pi=Math.PI,paper='#fff6df',black='#1c1526',sun='#ffda4e',pink='#ff513d',mint='#67f7cd';
const clamp=(n,a=0,b=1)=>Math.min(b,Math.max(a,n)),smooth=x=>{x=clamp(x);return x*x*(3-2*x)},ease=t=>1-(1-clamp(t))**3;
function pop(t){t=clamp(t)-1;return 1+2.98*t**3+1.98*t*t}
function gauss(t,w=.12){return Math.exp(-((t/w)**2))}
function save(f){g.save();f();g.restore()}
function rect(x,y,w,h,c,r=0){g.beginPath();g.roundRect(x,y,w,h,r);g.fillStyle=c;g.fill()}
function ellipse(x,y,w,h,c){g.beginPath();g.ellipse(x,y,w,h,0,0,pi*2);g.fillStyle=c;g.fill()}
function line(p,q,c,w){g.strokeStyle=c;g.lineWidth=w;g.lineCap='round';g.beginPath();g.moveTo(...p);g.lineTo(...q);g.stroke()}
function poly(pts,c,stroke=null,width=1){
 g.beginPath();pts.forEach(([x,y],j)=>j?g.lineTo(x,y):g.moveTo(x,y));g.closePath();
 if(stroke){g.strokeStyle=stroke;g.lineWidth=width;g.stroke()}g.fillStyle=c;g.fill()
}
function font(size,face='Hans',weight=900){g.font=weight+' '+size.toFixed(2)+'px '+face;g.fontVariationSettings='"wght" '+weight}
function word(s,x,y,size,c=paper,edge=0,max=1000,angle=0,face='Hans',outline=black,shadow=true){
 save(()=>{
   g.translate(x,y);g.rotate(angle);font(size,face,face==='Tall'?400:900);
   const wid=g.measureText(s).width;if(wid>max){size*=max/wid;font(size,face,face==='Tall'?400:900)}
   g.textBaseline='middle';g.textAlign='center';g.lineJoin='round';
   if(edge){g.lineWidth=edge*2;g.strokeStyle=outline;
     if(shadow){g.strokeText(s,2,edge*.7);g.fillStyle=outline;g.fillText(s,2,edge*.7)}
     g.strokeText(s,0,0)}
   g.fillStyle=c;g.fillText(s,0,0)
 })
}
function badge(s,x,y,sz,fill=black,col=paper,angle=0){
 save(()=>{g.translate(x,y);g.rotate(angle);font(sz);let w=g.measureText(s).width+sz*1.25;
 rect(-w/2,-sz*.86,w,sz*1.72,fill,sz*.43);word(s,0,-sz*.02,sz,col)})
}
function star(x,y,r,c,t=0,n=4){
 poly(Array.from({length:n*2},(_,i)=>{let a=t+pi*i/n,rr=r*(i%2?.32:1);return [x+rr*Math.cos(a),y+rr*Math.sin(a)]}),c)
}
function speed(t,a=1,rage=false){
 save(()=>{
  for(let i=0;i<94;i++){
   const angle=2*pi*i/94+.018*Math.sin(i*43),x=Math.cos(angle)*615,y=Math.sin(angle)*1120;
   const d=.55+.38*(.5+.5*Math.sin(i*57+t*21)),m=(i%5===0?.029:.009)*(1.05-d);
   const c=i%3===0?(rage?'#ff562e':'#ffe065'):'#fff6d3';
   g.globalAlpha=a*(i%6===0?.82:.43);
   poly([[541+x*d,872+y*d],[541+x*1.34+y*m,872+y*1.34-x*m],[541+x*1.34-y*m,872+y*1.34+x*m]],c)
  }
 })
}
function sticker(s,x,y,sz,col,t=1,angle=0,max=938){
 let q=.65+.35*pop(t/.145);save(()=>{g.globalAlpha=ease(t/.075);g.translate(x,y);g.rotate(angle+.036*(1-ease(t/.19)));g.scale(q,q);
 word(s,0,0,sz,col,Math.min(18,sz*.093),max)})
}
function clock(t,str){
 let ww=305,hh=73;save(()=>{g.translate(60,123-90*(1-ease(t/.18)));
 rect(0,-hh/2,ww,hh,'#161526E8',19);ellipse(32,0,9,9,sun);word(str,ww*.547,0,39,paper,0,ww-61)})
}
function shades(amt=.8){
 const grad=g.createLinearGradient(0,1230,0,H);grad.addColorStop(0,'#100D2100');grad.addColorStop(1,'#150F23');
 save(()=>{g.globalAlpha=amt;rect(0,1230,W,H-1230,grad)})
}
function angry(x,y,r,rot,t){
 save(()=>{g.translate(x,y);g.rotate(rot);let h=r*(1+.082*Math.sin(t*32));
 for(let i=0;i<4;i++){
   for(let [c,w] of [[black,23],[pink,13]]){g.beginPath();g.moveTo(h,.19*h);g.quadraticCurveTo(h*.28,.18*h,h*.19,h);g.strokeStyle=c;g.lineWidth=w;g.lineCap='round';g.stroke()}
   g.rotate(pi/2)
 }})
}
const assets={};
const cache=new Map();
async function imageAt(id,source='film'){
 const key=source+'/'+id;
 if(cache.has(key))return cache.get(key);
 let p=await loadImage(path.join(work,source,'shot-'+String(id+1).padStart(4,'0')+'.png'));
 if(cache.size>=5)cache.delete(cache.keys().next().value);
 cache.set(key,p);return p
}
async function assetsIn(){
 assets.logo=await loadImage(path.join(root,'assets/branding/beatpeck.png'));
 assets.report=await loadImage(path.join(root,'build/astra/ui/05_waveform_review.png'));
}
function coat(x,y,size){save(()=>{g.beginPath();g.roundRect(x,y,size,size,size*.225);g.clip();g.drawImage(assets.logo,x,y,size,size)})}
function plate(pic,z=1,x=0,y=0){
 g.drawImage(pic,(1-z)*W/2+x,(1-z)*H/2+y,W*z,H*z)
}
function caption(s,person,t,size=91,angle=0,yy=1496){
 sticker(s,523,yy+28*(1-ease(t/.16)),size,person==='boy'?sun:person==='man'?paper:mint,t+.019,angle,951)
}
function effect(s,x,y,t,col=sun,r=-.12,size=179){
 save(()=>{g.translate(x,y);g.rotate(r);
 const v=pop(t/.136)*.83+.17;g.scale(v,v);g.globalAlpha=ease(t/.089);
 word(s,0,0,size,col,13,966,0,'Hans',black);})
}
function phoneIcon(x,y,p){
 save(()=>{g.translate(x,y);g.rotate(.8+.11*Math.sin(p*30));ellipse(0,0,73,73,'#2db67c');
   g.beginPath();g.moveTo(-10,-42);g.bezierCurveTo(-33,-18,-30,30,-10,41);g.lineWidth=19;g.lineCap='round';g.strokeStyle='white';g.stroke();
   rect(-15,-49,29,23,'white',7);rect(-15,26,29,23,'white',7)
 })
}
async function phone(t,id,top){
 const elapsed=t-12;
 if(t<13.2){
   plate(top,1.01,3*Math.sin(26*t));shades();clock(elapsed,'23:58  来电');
   const p=1+.09*Math.sin(t*18);
   word('吉他课学员',540,305,93,paper,10);word('来电中…',540,420,47,paper,5);
   for(let i=0;i<2;i++){const d=((elapsed*1.9+i*.5)%1);
    save(()=>{g.globalAlpha=.33*(1-d);ellipse(540,1450,80+d*160,80+d*160,'#69ff9f')})}
   phoneIcon(540,1450,t)
 }else if(t<16){
   const child=await imageAt(id,'call'),q=ease((t-13.2)/.22);
   const middle=H-(H-925)*q;
   g.drawImage(top,0,-425*q,W,H);
   save(()=>{poly([[0,middle+84],[W,middle-84],[W,H],[0,H]],black);g.clip();g.drawImage(child,0,middle-336,W,H)});
   line([0,middle+84],[1080,middle-84],black,26);
   line([0,middle+84],[1080,middle-84],sun,13);
   if(q>.89){
     const u=t-13.5;
     if(u>=0){sticker(t<14.14?'老师。':'我弹得准不准？',540,924,94,sun,t<14.14?u:t-14.14+.03,-.117,936)}
   }
 }else{
   const u=t-16;plate(top,1.03+.071*gauss(u-.1),9*Math.sin(46*t),10*Math.cos(t*54));
   speed(t,.72,true);shades(.74);angry(815,453,81,.15,u);
   if(t<17.13)caption('大半夜了！','man',u,128,-.043);
   else caption('让我睡觉！','man',t-17.13,143,.032)
 }
}
const lyric=[
 [1.1,1.82,'老师！'],[1.82,3.67,'我弹得准不准？'],[3.92,4.55,'准！'],[4.55,5.81,'有天赋！'],
 [6.91,7.49,'老师！'],[7.49,9.36,'刚才那下准不准？'],[9.53,10.32,'准。'],[10.32,11.85,'我下班也很准。'],
 [13.51,14.14,'老师。'],[14.14,15.96,'我弹得准不准？'],[16.02,17.13,'大半夜了！'],[17.13,18.4,'让我睡觉！'],
 [25.59,26.52,'老师。'],[26.52,28.6,'我弹得准不准？'],[28.89,29.55,'啊！'],[29.55,31.1,'我的门哪！'],[31.1,32.26,'以后练琴，'],[32.26,33.43,'问它！'],
 [36.98,37.48,'老师。'],[37.48,38.75,'它说我抢拍。'],[38.75,39.73,'它准不准？'],[39.88,41.34,'啊——！']
];
function dialogue(t){
 const i=lyric.findIndex(w=>w[0]<=t&&t<w[1]);if(i<0)return;
 const [begin,end,text]=lyric[i],u=t-begin;
 if([0,4,12,18].includes(i))caption(text,'boy',u,114,-.047);
 if([1,5,13,19,20].includes(i)){
   const accent=[1,5,13,20].includes(i),k=i===20?1.13:1;
   if(i===20)speed(t,.61);
   caption(text,'boy',u,(accent?111:95)*k,i===20?-.067:-.019,1475);
   const start=i===1?3.17:i===5?8.93:i===13?27.91:39.05;
   if(accent&&t>start){effect('?',835,383+16*Math.sin(12*t),t-start,sun,.249,161*k)}
 }
 if([2,3,6,7].includes(i)){
   caption(text,'man',u,i===2?153:i===3?126:i===6?120:109,.017);
   if(i===3){star(851,545,53,sun,t*3);star(888,603,21,paper,-t*2)}
   if(i===7)clock(1,'17:00  整点')
 }
 if([14,15,16,17,21].includes(i)){
   if(i===21){if(t<41.1)sticker('啊啊啊啊！',538,1460+11*Math.sin(40*t),158,pink,u+.04,-.07,979)}
   else if(i===15||i===17){
    const x=i===17?415:534;
    sticker(text,x,1447+18*Math.sin(t*29),i===17?198:155,i===17?mint:sun,u+.04,-.065,i===17?760:939)
   }else caption(text,'man',u,127,-.02)
 }
}

function lesson(t){
  const u=t-34.24,gr=g.createLinearGradient(0,0,W,H);gr.addColorStop(0,'#102737');gr.addColorStop(.65,'#162034');gr.addColorStop(1,'#144345');
  rect(0,0,W,H,gr);for(let y=15;y<H;y+=38)for(let x=y%2*16;x<W;x+=38)ellipse(x,y,2,2,'#71cfd91c');
  const times=[34.52,35.055,35.72,36.395],c=[mint,'#FF8268',mint,sun],p=Math.max(...times.map(s=>gauss(t-s,.091)));
  save(()=>{g.translate(0,76*(1-ease(u/.16)));
   coat(187,250,138);word('BeatPeck',625,320,103,paper,0,542,0,'Strong');
   word('吉他节奏训练',535,481,53,mint);
   save(()=>{g.beginPath();g.roundRect(53,593,969,291,31);g.clip();
    g.drawImage(assets.report,355,121,414,124,53,593,969,291)});
   word('电脑端分析  ·  合成样例',540,956,38,'#b4c9ce');
   const x=158,w=227,cy=1185;
   rect(56,1032,961,302,'#081726',39);line([105,cy],[978,cy],'#425672',3);
   for(let j=0;j<4;j++){
     const center=x+w*j,mt=center+[0,-65,0,75][j]*.87,active=t>=times[j]-.017;
     line([center,1087],[center,1262],'#8ca1ae',4);
     word(''+(j+1),center,1295,39,active?paper:'#718298');
     if(active){
       let h=1+.27*gauss(t-times[j],.076);
       for(let z=0;z<60;z+=4){
        let a=95*h*Math.exp(-.05*z)*(.93+.07*Math.cos(z));line([mt+z,cy-a],[mt+z,cy+a],c[j],5)
       }
       if(j===1){line([mt,1060],[center,1060],c[j],6)}
     }
   }
   if(t<35.06)sticker('让它听听。',535,1498,98,paper,u,-.03);
   else {
     sticker('第 2 下，抢拍了！',535,1467,91,'#FF886E',t-35.055,-.027,950);
     word('早了 65 毫秒',533,1611,71,paper,0,922)
   }
  })
}
function end(t){
  const d=t-41.09;let q=ease(d/.147);
  save(()=>{g.translate(0,251*(1-q));g.globalAlpha=q;
    rect(121,1323,838,277,black,42);coat(193,1374,153);word('BeatPeck',628,1416,97,mint,0,492,0,'Strong');
    word('吉他节奏训练',620,1510,50,paper)
  })
}
function night(t){
  if(t<20.8){
    const d=t-18.5;clock(d,'02:59  凌晨');
    for(let j=0;j<3;j++){
     let age=d-.12-.33*j;
     if(age>0){let u=age%1.41;
       save(()=>{g.globalAlpha=Math.min(1,3*u)*Math.min(1,(1.41-u)*3);
         word('Z',501+153*u+17*Math.sin(u*4),692-235*u,50+37*u,paper,5,200,-.21+.14*Math.sin(j+u*3),'Strong')})
     }
    }
  }else if(t<24.4){
    const d=t-20.8;clock(d,'03:00  家门口');
    for(const [j,start] of [21.3,21.86].entries()){
      let v=t-start;
      if(v>=0&&v<.5){
        save(()=>{g.globalAlpha=1-smooth((v-.23)/.27);sticker('咚！',j?804:303,684-131*v,188+j*41,sun,v+.02,j?.19:-.19)})
      }
    }
    if(t>=22.5&&t<23.45){
      const u=t-22.5;speed(t,1-smooth((u-.55)/.4));
      save(()=>{g.globalAlpha=.59*gauss(u,.078);rect(0,0,W,H,'#fff1c9')});
      save(()=>{g.globalAlpha=1-smooth((u-.6)/.35);sticker('轰！',542,463-175*u,288,sun,u+.043,-.143)})
    }
    if(t>=23.63&&t<24.37)sticker('？',823,527,151,sun,t-23.63,.22)
  }else if(t<28.89){
    if(t<25.5)clock(t-24.4,'03:00  床边');
    if(t>=26.29&&t<26.53){speed(t,.71);effect('!!',468,445,t-26.29,sun,-.11,168)}
    if(t>=27.8&&t<28.65){effect('?!',367,398,t-27.8,paper,-.17,147)}
  }
}
async function frame(i){
 const t=i/F,id=Math.floor(i/2);
 g.reset();g.imageSmoothingEnabled=true;g.imageSmoothingQuality='high';
 if(t>=34.24&&t<36.87){
   lesson(t)
 }else{
   const pic=(t>=20.8&&t<24.4)?await imageAt(id-312,'door'):await imageAt(id);
   if(t>=12&&t<18.5){await phone(t,id,pic);return}
   let furious=(t>=28.86&&t<32.13)||(t>=39.73&&t<41.09);
   let shake=Math.max(gauss(t-22.53,.295),gauss(t-26.37,.12),gauss(t-16.07,.20),gauss(t-39.89,.17),gauss(t-28.96,.33),gauss(t-32.55,.22));
   let punch=Math.max(gauss(t-3.95,.19),gauss(t-9.57,.18),gauss(t-33.82,.14),gauss(t-38.86,.13));
   let z=1+.091*shake+.053*punch;
   plate(pic,z,23*shake*Math.sin(71*t),24*shake*Math.cos(52*t));
   if(t<12.01||t>=24.4)shades(.68);
   if(t<1.1){
     clock(1,'16:30  吉他课');
     sticker('老师，我弹得',534,1452,96,paper,.2,-.029);
     sticker('准不准？',539,1601,136,sun,t+.055,-.042);
     if(t>.35){word('♫',882,569-125*(t-.35),101,paper,7,150,.17)}
   }else if(t>=6&&t<7.94)clock(t-6,'17:00  下课');
   else if(t>=18.5&&t<28.87)night(t);
   if(t>=33.22&&t<34.24){
     const u=t-33.22,X=514+u*41;
     save(()=>{g.globalAlpha=ease(u/.13);g.translate(X,1440+37*(1-ease(u/.22)));g.rotate(-.055);
      rect(-348,-90,696,180,black,36);coat(-302,-61,122);word('BeatPeck',63,-3,92,mint,0,463,0,'Strong')})
   }
   if(furious){
     speed(t,.8,true);
     if(t>29&&t<31.08||t>=40)angry(803+21*Math.sin(18*t),429+50*Math.cos(t*8),87,-.17,t)
   }
   if(t>=41.09)end(t);
   if(t>=33.22&&t<33.43)return;
   dialogue(t)
 }
}
function subtitles(){
 let desc=[[.01,1.08,'［吉他弹了三下］'],[6,6.89,'［下课铃响］'],[12,13.49,'［深夜来电］'],
 [18.57,20.77,'［凌晨，被窝里传来鼾声］'],[20.81,22.48,'［咚！咚！］'],[22.5,24.39,'［大门碎裂，脚步声越来越近］'],[24.4,25.56,'［学生走到老师床边］'],
 [33.48,35.04,'［学生接住手机］\nBeatPeck 吉他节奏训练'],[35.055,36.87,'［四次拨弦与主拍声］\n第 2 下早了 65 毫秒。']];
 let time=s=>new Date(Math.round(s*1000)).toISOString().slice(11,23).replace('.',',');
 const lines=lyric.map(([l,r,s],i)=>[l,r,([0,1,4,5,8,9,12,13,18,19,20].includes(i)?'学生　':'老师　')+s]);
 fs.writeFileSync(path.join(out,name+'.srt'),[...desc,...lines].sort((a,b)=>a[0]-b[0]).map(([l,r,s],i)=>(i+1)+'\n'+time(l)+' --> '+time(r)+'\n'+s+'\n').join('\n'))
}
async function encode(){
 const ff=spawn('ffmpeg',['-y','-v','error','-f','rawvideo','-pixel_format','rgba','-video_size',W+'x'+H,'-framerate','30','-i','pipe:0','-i',path.join(work,'mix.wav'),'-map','0:v','-map','1:a','-vf','scale=out_color_matrix=bt709:out_range=tv,format=yuv420p','-c:v','libx264','-crf','16','-preset','veryfast','-threads','6','-g','60','-c:a','aac','-b:a','224k','-color_primaries','bt709','-colorspace','bt709','-color_trc','bt709','-movflags','+faststart','-metadata','title=老师，我弹得准不准？ | BeatPeck','-metadata','comment=Original 3D animation, synthetic voices and synthetic demo data.',path.join(out,name+'.mp4')],{windowsHide:true,stdio:['pipe','inherit','inherit']});
 const finished=once(ff,'close');
 try{
  for(let i=0;i<1260;i++){
    await frame(i);
    if(!ff.stdin.write(C.data()))await once(ff.stdin,'drain');
    if(i%90===89){global.gc?.();console.log((i+1)/30,'s')}
  }
 }finally{ff.stdin.end()}
 if((await finished)[0])throw Error('encoder failed')
}
async function main(){
 await assetsIn();subtitles();
 if(process.argv[2]==='still'){
   for(let s of process.argv.slice(3)){await frame(Math.round(+s*30));fs.writeFileSync(path.join(work,'look-'+(+s).toFixed(2).padStart(5,'0')+'.jpg'),C.toBuffer('image/jpeg',93))}return
 }
 if(process.argv[2]==='cover')return cover();
 return encode()
}
main().catch(e=>{console.error(e);process.exitCode=1})

async function cover(){
 const key=await loadImage(path.join(work,'poster.png'));
 for (const compact of [false,true]){
   const h=compact?1440:H,offset=compact?236:0;
   g.reset();g.translate(0,-offset);plate(key);
   const grad=g.createLinearGradient(0,offset,0,offset+470);
   grad.addColorStop(0,'#100D21DA');grad.addColorStop(1,'#100D2100');rect(0,offset,W,470,grad);
   const titlebase=compact?353:278;
   save(()=>{g.translate(532,titlebase);g.rotate(-.067);
    word('老师，准不准？',6,0,154,sun,16,995)
   })
   if(!compact)badge('凌晨 3 点的吉他课',526,104,48,pink,paper,-.066);
   else badge('凌晨 3 点',865,509,54,pink,paper,.065);
   angry(616,553,69,.29,.304);sticker('?',947,777,151,sun,.8,.172);
   star(61,541,36,paper,.22);
   save(()=>{g.translate(306,compact?1437:1519);g.rotate(-.067);
     rect(-232,-64,464,128,black,32);coat(-211,-47,94);word('BeatPeck',55,-1,59,paper,0,292,0,'Strong')});
   const render=createCanvas(W,h);render.getContext('2d').drawImage(C,0,0);
   fs.writeFileSync(path.join(out,name+(compact?'-3x4':'')+'-cover.jpg'),render.toBuffer('image/jpeg',95))
 }
}

