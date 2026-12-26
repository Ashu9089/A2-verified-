// The image is read in the browser. Vendored Tesseract runs in a local Web Worker;
// only version-pinned engine/language assets are downloaded, never the photo.
export const TILE_W=104,TILE_H=82,ID_W=222;
const engineURL='https://cdn.jsdelivr.net/npm/tesseract.js-core@6.0.0';
const languageURL='https://cdn.jsdelivr.net/npm/@tesseract.js-data/eng@1.0.0/4.0.0_best_int';
let loader;
async function engine(){
 if(globalThis.Tesseract)return globalThis.Tesseract;
 if(!loader)loader=new Promise((resolve,reject)=>{
  const s=document.createElement('script');s.src=new URL('./vendor/tesseract-6.0.1.min.js',import.meta.url).href;s.async=true;
  s.onload=()=>globalThis.Tesseract?resolve(globalThis.Tesseract):reject(Error('OCR engine did not load'));s.onerror=()=>reject(Error('OCR engine unavailable; use CSV or retry'));document.head.append(s);
 }).catch(e=>{loader=null;throw e;});
 return loader;
}
export function homography(points){
 if(points.length<4)throw Error('Select the four grid corners');
 const [a,b,c,d]=points,dx1=b.x-c.x,dx2=d.x-c.x,dx3=a.x-b.x+c.x-d.x,dy1=b.y-c.y,dy2=d.y-c.y,dy3=a.y-b.y+c.y-d.y;
 const det=dx1*dy2-dx2*dy1;
 if(!Number.isFinite(det)||Math.abs(det)<0.0001)throw Error('Grid corners overlap; reset and select again');
 const g=(dx3*dy2-dx2*dy3)/det,h=(dx1*dy3-dx3*dy1)/det;
 const ax=b.x-a.x+g*b.x,bx=d.x-a.x+h*d.x,ay=b.y-a.y+g*b.y,by=d.y-a.y+h*d.y;
 return (u,v)=>{const z=g*u+h*v+1;return {x:(ax*u+bx*v+a.x)/z,y:(ay*u+by*v+a.y)/z};};
}
export function gridSpec(points){
 if(points.length!==5)throw Error('Select four corners and then the first day boundary');
 const [a,b,c,d,p]=points, cross=(a,b,c)=>(b.x-a.x)*(c.y-b.y)-(b.y-a.y)*(c.x-b.x);
 if([cross(a,b,c),cross(b,c,d),cross(c,d,a),cross(d,a,b)].some(x=>x<=4))throw Error('Choose corners clockwise: top-left, top-right, bottom-right, bottom-left');
 const map=homography(points);
 let lo=0,hi=1;const dx=b.x-a.x,dy=b.y-a.y,den=dx*dx+dy*dy,proj=q=>((q.x-a.x)*dx+(q.y-a.y)*dy)/den,target=proj(p);
 if(target<=0||target>=1)throw Error('First-day point must be on top edge, between corners');
 for(let i=0;i<28;i++){const m=(lo+hi)/2;if(proj(map(m,0))<target)lo=m;else hi=m;}
 const idFraction=(lo+hi)/2;
 if(idFraction<.015||idFraction>.75)throw Error('Select the border between Employee ID and day 1 / first day');
 return {map,idFraction};
}
function grayAt(src,x,y){
 if(x<0||y<0||x>=src.width-1||y>=src.height-1)return 255;
 const xx=Math.floor(x),yy=Math.floor(y),fx=x-xx,fy=y-yy,base=(yy*src.width+xx)*4;
 const g=i=>src.data[i]*.299+src.data[i+1]*.587+src.data[i+2]*.114;
 return (g(base)*(1-fx)+g(base+4)*fx)*(1-fy)+(g(base+src.width*4)*(1-fx)+g(base+src.width*4+4)*fx)*fy;
}
// Refine evenly spaced guides against the printed ruling lines near each expected edge.
 // Only small local adjustments are accepted; uncertain photos still use the visible guide.
export function refineGrid(src,spec,rows,days){
 const u=[0,spec.idFraction],v=[0],du=(1-spec.idFraction)/days,dv=1/rows;
 const score=(at,vertical)=>{
  let s=0;
  for(let i=0;i<120;i++){
   const pos=(i+.5)/120,p=vertical?spec.map(at,pos):spec.map(pos,at);
   const p1=vertical?spec.map(at-.0018,pos):spec.map(pos,at-.0025),p2=vertical?spec.map(at+.0018,pos):spec.map(pos,at+.0025);
   s+=Math.max(0,(grayAt(src,p1.x,p1.y)+grayAt(src,p2.x,p2.y))/2-grayAt(src,p.x,p.y));
  }
  return s/120;
 };
 const refine=(guess,step,vertical)=>{
  let best=guess,quality=score(guess,vertical);
  const delta=step*.33;
  for(let i=0;i<=28;i++){const a=guess-delta+2*delta*i/28;if(a<=0||a>=1)continue;const q=score(a,vertical)-Math.abs(a-guess)/step*3;if(q>quality){quality=q;best=a;}}
  return best;
 };
 for(let i=1;i<days;i++)u.push(refine(spec.idFraction+i*du,du,true));u.push(1);
 for(let i=1;i<rows;i++)v.push(refine(i*dv,dv,false));v.push(1);
 return {...spec,u,v};
}
function tilePixels(src,map,u0,u1,v0,v1,w,h){
 const pixels=new Uint8Array(w*h),hist=new Uint32Array(256);
 // Trim ruling lines, leaving the cell interior. Each cell is contrast-normalized separately.
 for(let y=0;y<h;y++)for(let x=0;x<w;x++){
  const u=u0+(u1-u0)*(.09+(x+.5)/w*.82),v=v0+(v1-v0)*(.10+(y+.5)/h*.80),pt=map(u,v),z=Math.round(grayAt(src,pt.x,pt.y));pixels[y*w+x]=z;hist[z]++;
 }
 const percentile=f=>{let sum=0;for(let i=0;i<256;i++){sum+=hist[i];if(sum>=pixels.length*f)return i;}return 255;};
 const low=percentile(.04),high=percentile(.80),range=high-low;
 if(range<18)return pixels.fill(255);
 // Clean paper/phone-screen background, preserve dark letter strokes.
 for(let i=0;i<pixels.length;i++){let z=(pixels[i]-low)/range;pixels[i]=z>.76?255:z<.23?0:Math.round((z-.23)/.53*255);}
 // Remove long ruling lines left after the perspective crop.
 const dark=(x,y)=>pixels[y*w+x]<160;
 for(let y=0;y<h;y++){let n=0;for(let x=0;x<w;x++)if(dark(x,y))n++;if(n>=w*.60)pixels.fill(255,y*w,(y+1)*w);}
 for(let x=0;x<w;x++){let n=0;for(let y=0;y<h;y++)if(dark(x,y))n++;if(n>=h*.79)for(let y=0;y<h;y++)pixels[y*w+x]=255;}
 return pixels;
}
export function montagePixels(src,spec,rowCount,dayCount,startRow,number,ids=false){
 const width=ids?ID_W:dayCount*TILE_W,height=number*TILE_H,img=new Uint8ClampedArray(width*height*4).fill(255);
 const cols=ids?1:dayCount,w=ids?ID_W:TILE_W,padX=ids?12:15,padY=10,innerW=w-2*padX,innerH=TILE_H-2*padY;
 for(let y=0;y<number;y++)for(let x=0;x<cols;x++){
  const u0=ids?0:(spec.u?.[x+1]??spec.idFraction+(1-spec.idFraction)*x/dayCount),u1=ids?spec.idFraction:(spec.u?.[x+2]??spec.idFraction+(1-spec.idFraction)*(x+1)/dayCount);
  const v0=spec.v?.[startRow+y]??(startRow+y)/rowCount,v1=spec.v?.[startRow+y+1]??(startRow+y+1)/rowCount,px=tilePixels(src,spec.map,u0,u1,v0,v1,innerW,innerH);
  for(let i=0;i<innerH;i++)for(let j=0;j<innerW;j++){const val=px[i*innerW+j],off=((y*TILE_H+padY+i)*width+x*w+padX+j)*4;img[off]=img[off+1]=img[off+2]=val;}
 }
 return {width,height,data:img};
}
function canvasOf(pic){const c=document.createElement('canvas');c.width=pic.width;c.height=pic.height;c.getContext('2d').putImageData(new ImageData(pic.data,pic.width,pic.height),0,0);return c;}
export function parseTsv(tsv,rows,cols,tileW,ids=false){
 const out=Array.from({length:rows},()=>Array(cols).fill('?')),tokens=new Map();
 for(const line of String(tsv||'').split(/\r?\n/).slice(1)){
  const fields=line.split('\t');if(fields.length<12||fields[0]!=='5')continue;
  const [x,y,w,h,conf]=fields.slice(6,11).map(Number),str=fields.slice(11).join('\t').trim().toUpperCase();
  if(!str||!Number.isFinite(conf)||conf<(ids?40:35))continue;
  const row=Math.floor((y+h/2)/TILE_H),col=Math.floor((x+w/2)/tileW);
  if(row<0||row>=rows||col<0||col>=cols||Math.floor((x+1)/tileW)!==Math.floor((x+w-1)/tileW)||Math.floor((y+1)/TILE_H)!==Math.floor((y+h-1)/TILE_H))continue;
  const k=row+':'+col;
  if(tokens.has(k)){out[row][col]='?';continue;}
  tokens.set(k,true);
  const v=str.replace(/\s/g,'');
  if(ids?/^[A-Z0-9_-]{1,60}$/.test(v):/^(?:M|E|N|G|WO|M\+E|E\+N|M\+N)$/.test(v))out[row][col]=v;
 }
 return out;
}
export async function readRosterPhoto(canvas,points,rows,days,progress=()=>{},shouldContinue=()=>true){
 if(rows<1||rows>30||days<1||days>31)throw Error('Photo supports 1–30 rows and 1–31 duty dates');
 const src=canvas.getContext('2d',{willReadFrequently:true}).getImageData(0,0,canvas.width,canvas.height),spec=refineGrid(src,gridSpec(points),rows,days),Tesseract=await engine();
 let worker;
 try{
  progress('Loading local OCR model (first use may take a minute)…');
  worker=await Tesseract.createWorker('eng',1,{workerPath:new URL('./vendor/tesseract-worker-6.0.1.min.js',import.meta.url).href,workerBlobURL:false,corePath:engineURL,langPath:languageURL,logger:m=>{if(m.status!=='recognizing text')progress(m.status+' '+Math.round((m.progress||0)*100)+'%');}});
  const ids=[],values=[];let heading='';
  // Read only a narrow band just above the selected grid to suggest a printed title.
  const y=Math.max(0,Math.min(points[0].y,points[1].y)),top=Math.max(0,Math.floor(y-canvas.height*.18)),height=Math.max(1,Math.floor(y-top));
  if(height>12){const h=document.createElement('canvas');h.width=canvas.width;h.height=height;h.getContext('2d').drawImage(canvas,0,top,canvas.width,height,0,0,h.width,h.height);await worker.setParameters({tessedit_pageseg_mode:'6',tessedit_char_whitelist:''});heading=(await worker.recognize(h)).data.text||'';}
  // Read each cell independently, rather than trusting OCR word order in a 31-column grid.
  // A blurry cell is marked '?' and never shifted into its neighbour's date.
  function cropped(pic,col,row,w){const c=document.createElement('canvas');c.width=w*2;c.height=TILE_H*2;const g=c.getContext('2d');g.fillStyle='white';g.fillRect(0,0,c.width,c.height);g.drawImage(pic,col*w,row*TILE_H,w,TILE_H,0,0,c.width,c.height);return c;}
  const total=rows*days;let done=0;
  for(let offset=0;offset<rows;offset+=6){
   const count=Math.min(6,rows-offset),idpic=canvasOf(montagePixels(src,spec,rows,days,offset,count,true));
   await worker.setParameters({tessedit_pageseg_mode:'7',tessedit_char_whitelist:'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_'});
   for(let i=0;i<count;i++){
    if(!shouldContinue())throw Error('Photo reading cancelled');
    progress('Reading employee ID '+(offset+i+1)+' / '+rows);
    const r=await worker.recognize(cropped(idpic,0,i,ID_W));const v=String(r.data.text||'').trim().toUpperCase().replace(/\s/g,'');
    ids.push(r.data.confidence>=40&&/^[A-Z0-9_-]{1,60}$/.test(v)?v:'');
   }
   const pic=canvasOf(montagePixels(src,spec,rows,days,offset,count));
   await worker.setParameters({tessedit_pageseg_mode:'10',tessedit_char_whitelist:'MENWGO+'});
   for(let i=0;i<count;i++){const row=[];for(let j=0;j<days;j++){
    if(!shouldContinue())throw Error('Photo reading cancelled');
    if(done%6===0)progress('Reading shift cells '+done+' / '+total+' · photo stays on this device');
    const r=await worker.recognize(cropped(pic,j,i,TILE_W));const v=String(r.data.text||'').trim().toUpperCase().replace(/\s/g,'');
    row.push(r.data.confidence>=40&&/^(?:M|E|N|G|WO|M\+E|E\+N|M\+N)$/.test(v)?v:'?');done++;
   }values.push(row);}
  }
  progress('Read '+total+' shift positions. Check unclear cells and employee IDs.');
  return {ids,values,heading};
 }finally{if(worker)await worker.terminate().catch(()=>{});}
}
