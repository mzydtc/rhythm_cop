'use strict';

// Poster layout in the same design system as the live titles.
module.exports = async function({V,W,H,C,g,loadImage,work,out,path,fs,name,assets,
  bg,dial,star,note,tagImage,txt,capsule,rect,circle,line,save,cream,lime,mint,red,yellow,navy,gray}){
  const [player,officer]=await Promise.all(['guitar/shot-0065.png','caught/shot-0054.png']
    .map(s=>loadImage(path.join(work,s))));

  bg(V?'pink':'cool');
  const cx=V?519:1318,cy=V?1035:530;
  const light=g.createRadialGradient(cx,cy,25,cx,cy,V?812:785);
  light.addColorStop(0,V?'#FFAF56AA':'#4ECABC9C');
  light.addColorStop(1,'#FFB35400');
  rect(0,0,W,H,light);
  dial(cx,cy,V?452:430,2.3,'guitar');

  function logo(x,y) {
    tagImage(assets.logo,x,y,75);
    txt('BeatPeck',x+94,y+56,52,cream,'left',900,350,'Strong');
  }
  function punch(s,x,y,size,c,align,w) {
    txt(s,x+4,y+12,size,'#0B1324A5',align,900,w);
    txt(s,x,y,size,c,align,900,w);
  }
  function prop(img,x,y,s){
    save(()=>{
      g.shadowColor='#0706167D';
      g.shadowOffsetY=18;
      g.shadowBlur=38;
      g.drawImage(img,x,y,s,s);
    });
  }
  function rays(x,y){
    for(const [dx,dy] of [[6,-54],[41,-44],[56,-4]]){
      line(x+dx*1.5,y+dy*1.5,x+dx*2.4,y+dy*2.4,yellow,12);
    }
  }

  if(V){
    logo(73,110);
    note(948,151,84,yellow,.20);
    save(()=>{
      g.translate(550,464);
      g.rotate(-.054);
      punch('我没抢拍！',0,0,187,cream,'center',935);
    });
    star(116,633,31,yellow,.25);
    star(160,694,14,cream,.25);
    note(796,684,98,mint,.26);
    prop(player,-85,460,1030);
    prop(officer,367,956,700);
    rays(892,1115);
    capsule('早了 65 毫秒',540,1662,yellow,navy,92,-.057);
    star(140,1715,36,mint,-.14);
    star(938,1597,33,cream,.12);
  }else{
    logo(91,91);
    save(()=>{
      g.translate(85,440);
      g.rotate(-.039);
      punch('抢拍 65 毫秒',0,0,132,yellow,'left',754);
      punch('听得出吗？',0,222,161,cream,'left',810);
    });
    capsule('吉他节奏训练  /  90 秒演示',412,844,mint,navy,44,-.03);
    prop(player,691,43,935);
    prop(officer,1250,374,688);
    rays(1748,525);
    star(886,220,35,mint,.17);
    star(929,261,13,cream,.17);
    note(1568,192,96,yellow,.29);
    star(1779,260,27,cream,-.36);
  }
  fs.writeFileSync(path.join(out,name+'-cover.jpg'),C.toBuffer('image/jpeg',95));
};
