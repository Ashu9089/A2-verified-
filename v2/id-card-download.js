import {drawQR} from './qr.js';
import {cardShareUrl} from './id-card-render.js';
const W=900,margin=44;
const font=(n,bold=false)=>`${bold?'700':'500'} ${n}px Arial,sans-serif`;
const accent=v=>/^#[0-9a-f]{6}$/i.test(v||'')?v:'#8e182b';
const safeImage=v=>typeof v==='string'&&v.length<=200000&&/^[a-z0-9+/]+={0,2}$/i.test(v);
const getImage=v=>new Promise(resolve=>{if(!safeImage(v)){resolve(null);return;}const im=new Image();im.onload=()=>resolve(im);im.onerror=()=>resolve(null);im.src='data:image/jpeg;base64,'+v;});
const initials=s=>String(s||'IN').trim().split(/\s+/).slice(0,2).map(x=>x[0]||'').join('').toUpperCase();
const fmtDate=s=>s?new Intl.DateTimeFormat('en-IN',{day:'2-digit',month:'short',year:'numeric',timeZone:'Asia/Kolkata'}).format(new Date(s+'T12:00:00+05:30')):'';
function lines(ctx,text,maxWidth,size,bold=false){
 ctx.font=font(size,bold);
 const out=[];let line='';
 for(const word of String(text??'').split(/\s+/)){
  if(!word)continue;
  if(line&&ctx.measureText(line+' '+word).width<=maxWidth){line+=' '+word;continue;}
  if(line){out.push(line);line='';}
  for(const ch of word){if(line&&ctx.measureText(line+ch).width>maxWidth){out.push(line);line='';}line+=ch;}
 }
 if(line)out.push(line);return out;
}
function blocks(ctx,text,x,y,maxWidth,size,color,bold=false){
 const ls=Array.isArray(text)?text:lines(ctx,text,maxWidth,size,bold);ctx.font=font(size,bold);ctx.fillStyle=color;ctx.textAlign='left';ctx.textBaseline='top';
 for(const l of ls){ctx.fillText(l,x,y);y+=Math.ceil(size*1.25);}return y;
}
function avatar(ctx,img,x,y,w,h,label,fit,fg){
 ctx.save();ctx.beginPath();ctx.roundRect?ctx.roundRect(x,y,w,h,fit==='contain'?Math.min(w,h)/2:16):ctx.rect(x,y,w,h);ctx.clip();
 ctx.fillStyle=fit==='contain'?'#fff':'#e2edf0';ctx.fillRect(x,y,w,h);
 if(img){const ratio=fit==='contain'?Math.min(w/img.width,h/img.height):Math.max(w/img.width,h/img.height),iw=img.width*ratio,ih=img.height*ratio;ctx.drawImage(img,x+(w-iw)/2,y+(h-ih)/2,iw,ih);}
 else{ctx.font=font(Math.min(w,h)*.32,true);ctx.fillStyle=fg;ctx.textAlign='center';ctx.textBaseline='middle';ctx.fillText(initials(label),x+w/2,y+h/2);}
 ctx.restore();
}
export async function makeIdCardPng(card,token){
 if(!card||!card.name||!card.company)throw Error('Card details unavailable');
 const [logo,photo]=await Promise.all([getImage(card.logo),getImage(card.photo)]);
 const canvas=document.createElement('canvas');canvas.width=W;canvas.height=1600;let ctx=canvas.getContext('2d');
 const c=accent(card.accent),heading=card.role==='owner'?'OWNER IDENTITY CARD':'EMPLOYEE IDENTITY CARD';
 const companyLines=lines(ctx,card.company.toUpperCase(),W-250,43,true),locationLines=lines(ctx,card.location,W-250,24),subtitleLines=lines(ctx,card.subtitle,W-250,22);
 const headerH=Math.max(210,36+companyLines.length*54+locationLines.length*30+subtitleLines.length*28+18);
 const rowDefs=[['Name',card.name,36,true],['Designation',card.designation,29,false],['Department',card.department,29,false],['Emp ID',card.employee_code,32,true],['Blood group',card.blood_group,29,false],['Date of issue',fmtDate(card.issued_on),29,false],['Valid till',fmtDate(card.valid_until),29,false]].filter(x=>x[1]);
 const rows=rowDefs.map(([label,value,size,bold])=>({label,ls:lines(ctx,String(value),W-2*margin-242,size,bold),size,bold}));
 const expired=card.valid_until&&card.valid_until<new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Kolkata',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const inactive=!card.active||expired;
 const contacts=[['EMAIL',card.email],['MOBILE',card.mobile]].filter(x=>x[1]).map(([label,value])=>({label,ls:lines(ctx,value,W-2*margin-260,26,true)}));
 const contactH=contacts.reduce((v,r)=>v+31+r.ls.length*33+10,0)+80;
 const portraitY=headerH+84, detailsY=portraitY+322+(inactive?58:0);
 const rowH=rows.reduce((v,r)=>v+Math.max(42,r.ls.length*Math.ceil(r.size*1.25))+12,0);
 const footerY=detailsY+rowH+22;
 const h=Math.ceil(footerY+Math.max(255,contactH)+margin);canvas.height=h;ctx=canvas.getContext('2d');ctx.fillStyle='#fff';ctx.fillRect(0,0,W,h);
 ctx.fillStyle=c;ctx.fillRect(0,0,W,headerH+67+210);
 avatar(ctx,logo,35,35,156,156,card.company,'contain',c);
 let y=blocks(ctx,companyLines,220,35,W-250,43,'#fff',true);y=blocks(ctx,locationLines,220,y+4,W-250,24,'#fff');blocks(ctx,subtitleLines,220,y+2,W-250,22,'#fff');
 ctx.fillStyle='#0004';ctx.fillRect(0,headerH,W,67);ctx.font=font(33,true);ctx.fillStyle='#fff';ctx.textAlign='center';ctx.textBaseline='middle';ctx.fillText(heading,W/2,headerH+33.5);
 ctx.fillStyle='#fff';ctx.fillRect((W-282)/2-7,portraitY-7,296,320);avatar(ctx,photo,(W-282)/2,portraitY,282,306,card.name,'cover','#2e5c6c');
 if(inactive){ctx.fillStyle='#ffd8d8';ctx.fillRect(margin,detailsY-52,W-2*margin,40);blocks(ctx,!card.active?'INACTIVE IDENTITY CARD':'EXPIRED IDENTITY CARD',margin+12,detailsY-47,W-2*margin-24,24,'#891222',true);}
 y=detailsY;
 for(const r of rows){blocks(ctx,r.label,margin,y,220,26,'#38323c',true);blocks(ctx,':',margin+218,y,22,28,'#827984');blocks(ctx,r.ls,margin+242,y,W-2*margin-242,r.size,r.label==='Name'?c:'#17151a',r.bold);y+=Math.max(42,r.ls.length*Math.ceil(r.size*1.25))+12;}
 ctx.fillStyle='#e7e2e6';ctx.fillRect(margin,footerY,W-2*margin,2);y=footerY+17;
 for(const r of contacts){y=blocks(ctx,r.label,margin,y,550,21,'#6a626b',true)+4;y=blocks(ctx,r.ls,margin,y,W-2*margin-260,26,'#25212a',true)+10;}
 y=blocks(ctx,'IN-LIST Digital Identity',margin,y,W-2*margin-260,23,c,true)+5;blocks(ctx,'Identity information only; not an access or attendance credential.',margin,y,W-2*margin-260,18,'#68636b');
 const link=cardShareUrl(token),qx=W-margin-222,qy=footerY+18;
 if(link){const qr=document.createElement('canvas');qr.width=222;qr.height=222;drawQR(qr,link);ctx.drawImage(qr,qx,qy);blocks(ctx,'Scan to view card',qx,qy+225,222,16,'#68636b');}
 else{ctx.strokeStyle='#ddd';ctx.strokeRect(qx,qy,222,170);blocks(ctx,'QR available after sharing',qx+15,qy+54,192,22,'#706873');}
 const blob=await new Promise(resolve=>canvas.toBlob(resolve,'image/png'));if(!blob)throw Error('ID card image could not be created');return blob;
}
