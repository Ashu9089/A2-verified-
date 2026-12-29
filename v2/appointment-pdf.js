import * as U from './ui.js';
const {E}=U;
export const dateName=d=>{if(!d)return '—';const t=new Date(d.length===10?d+'T12:00:00+05:30':d);return Number.isFinite(+t)?new Intl.DateTimeFormat('en-IN',{timeZone:'Asia/Kolkata',day:'2-digit',month:'short',year:'numeric'}).format(t):String(d);};
const stamp=d=>d?new Intl.DateTimeFormat('en-IN',{timeZone:'Asia/Kolkata',dateStyle:'medium',timeStyle:'short'}).format(new Date(d))+' IST':'—';
const rupees=x=>new Intl.NumberFormat('en-IN',{style:'currency',currency:'INR',minimumFractionDigits:2}).format(Number(x)||0);
export function letterBlocks(letter){
 const d=letter.payload||{},blocks=[];
 const meta=(text,kind='body')=>blocks.push({kind,text:String(text)});
 meta(d.company||'Organization','company');if(d.company_address)meta(d.company_address,'center');
 meta('APPOINTMENT LETTER','title');meta('Reference No.: '+letter.reference+'     Date: '+dateName(d.letter_date),'bold');
 meta('To,');meta(d.employee_name+' (Employee ID: '+d.employee_code+')','bold');
 if(d.parent_name)meta("Parent / Father's Name: "+d.parent_name);
 if(d.residential_address)meta('Residential Address: '+d.residential_address);
 meta('Subject: Appointment for the Position of '+d.position,'bold');
 meta('Dear '+d.employee_name+',');
 meta('With reference to your application and subsequent selection process, we are pleased to appoint you to the position of '+d.position+(d.department?' in '+d.department:'')+' at '+d.company+', subject to the following terms and conditions:');
 meta('1. DATE OF APPOINTMENT','heading');
 meta('Your appointment shall be effective from '+dateName(d.effective_date)+'. Your place of posting is '+d.posting+(d.department?', Department: '+d.department:'')+'.'+(d.reporting_manager?' You shall report to '+d.reporting_manager+'.':' You shall report to the designated reporting authority.'));
 meta('2. DESIGNATION AND COMPENSATION','heading');
 meta('a. Your designation shall be '+d.position+'.');
 meta('b. Your monthly gross remuneration shall be '+rupees(d.monthly_gross)+'.');
 meta('c. Detailed salary structure, applicable allowances and deductions shall be provided separately wherever applicable.');
 meta('d. Salary shall be paid in accordance with the prevailing payroll policy and applicable statutory provisions.');
 for(const line of String(d.terms||'').split(/\r?\n/).map(x=>x.trim()).filter(Boolean))meta(line,/^\d+\.\s+[A-Z][A-Z\s&,/-]+$/.test(line)?'heading':'body');
 meta(receiptOnly(letter)?'17. ACKNOWLEDGMENT OF RECEIPT':'17. ACCEPTANCE OF APPOINTMENT','heading');
 meta(receiptOnly(letter)?'You are requested to acknowledge delivery of this exact letter through your verified IN-LIST account. The drawn signature records receipt only, not agreement to unread terms.':'You are requested to acknowledge and accept this appointment letter through your own verified IN-LIST account and draw your signature as confirmation of receipt and acceptance.');
 meta('We welcome you to '+d.company+' and wish you a successful association with the organization.');
 meta('For '+d.company,'bold');
 meta('Authorized Signatory: '+d.signatory_name+' | '+d.signatory_role,'bold');
 meta('Letter date: '+dateName(d.letter_date)+(letter.issued_at?' · Issued in IN-LIST: '+stamp(letter.issued_at):' · Draft / not issued'));
 return blocks;
}
function safeSignature(signature){
 return Array.isArray(signature)?signature.slice(0,40).map(st=>Array.isArray(st)?st.slice(0,1500).filter(p=>Array.isArray(p)&&p.length===2&&p.every(Number.isFinite)&&p[0]>=0&&p[0]<=1000&&p[1]>=0&&p[1]<=400):[]).filter(x=>x.length>=2):[];
}
export function signatureSvg(signature){
 return '<svg class="appointment-signature" viewBox="0 0 1000 400" role="img" aria-label="Employee drawn receipt signature"><rect width="1000" height="400" fill="#fff"/>'+safeSignature(signature).map(st=>'<polyline points="'+st.map(p=>p.join(',')).join(' ')+'" fill="none" stroke="#14223f" stroke-width="5" stroke-linecap="round" stroke-linejoin="round"/>').join('')+'</svg>';
}
export const acceptanceStatement='I have read, understood and accepted the terms and conditions of this appointment letter. I acknowledge receipt of this exact issued version and agree to comply with the applicable organization policies and lawful instructions.';
export const receiptStatement='I acknowledge delivery of this exact issued appointment letter and confirm this is my own drawn signature. This acknowledges receipt only; it does not express acceptance of unread terms.';
export const receiptOnly=letter=>letter.receipt_kind==='receipt_only'||letter.state!=='accepted';
const receiptHeading=letter=>receiptOnly(letter)?'EMPLOYEE ACKNOWLEDGMENT OF RECEIPT':'EMPLOYEE ACCEPTANCE';
const receiptText=letter=>receiptOnly(letter)?receiptStatement:(letter.payload?.acceptance_text||acceptanceStatement);
export function receiptLines(letter){
 const d=letter.payload||{},accepted=letter.state==='accepted';
 return [
 ['Employee name',d.employee_name],['Employee ID',d.employee_code],['Department',d.department||'—'],['Designation',d.position],['Place of posting',d.posting],['Date of joining',dateName(d.effective_date)],['Reporting manager',d.reporting_manager||'—'],['Documents verified by',d.documents_verified_by||'—'],['HR representative',d.hr_representative||'—'],
 ['Acknowledgment status',accepted?(receiptOnly(letter)?'Received (delivery acknowledged)':'Received and accepted'):'Awaiting employee acknowledgment'],[receiptOnly(letter)?'Received on':'Accepted on',accepted?stamp(letter.accepted_at):'—'],['Letter reference',letter.reference],['Issued version',String(letter.version||1)],['Issued letter SHA-256',letter.letter_hash||'Not issued'],['Receipt SHA-256',letter.receipt_hash||'Not accepted']
 ];
}
function legacyLetterHtml(letter){
 const d=letter.payload||{},body=letterBlocks(letter).map(x=>'<p class="appt-'+E(x.kind)+'">'+E(x.text)+'</p>').join('');
 return '<article class="appointment-paper">'+(letter.state==='draft'?'<div class="notice warning">DRAFT — not issued to employee</div>':letter.state==='revoked'?'<div class="notice warning">REVOKED — not an active appointment</div>':'')+body+'<section class="appointment-receipt"><h3>'+E(receiptHeading(letter))+'</h3><p>'+E(receiptText(letter))+'</p>'+(letter.state==='accepted'?signatureSvg(letter.signature):'<p class="muted">Employee signature: pending</p>')+'<h3>HR DEPARTMENT – OFFICE RECORD</h3>'+U.table(['Field','Details'],receiptLines(letter).map(([k,v])=>[E(k),E(v)]))+'<p class="muted small">Drawn in-app signature and verified-account timestamp acknowledge receipt of this specific letter. This is not a certificate-backed digital signature.</p></section></article>';
}
// Portrait A4 raster PDF, no external font network requests. Exact snapshot and receipt are rendered on the device.
async function legacyAppointmentPdf(letter,canvasFactory=()=>document.createElement('canvas')){
 const W=1240,H=1754,M=125,BOTTOM=H-120,usable=W-2*M;
 const pages=[];let canvas,ctx,y,page=0;
 const serif='"Times New Roman", Georgia, serif',body='25px '+serif,bold='bold 25px '+serif;
 function pageStart(){canvas=canvasFactory();canvas.width=W;canvas.height=H;ctx=canvas.getContext('2d');ctx.fillStyle='#fff';ctx.fillRect(0,0,W,H);ctx.textBaseline='alphabetic';y=M;ctx.fillStyle='#191919';if(page){ctx.font='20px '+serif;ctx.fillText('Appointment Letter  |  '+letter.reference,M,65);ctx.strokeStyle='#b9b9b9';ctx.beginPath();ctx.moveTo(M,78);ctx.lineTo(W-M,78);ctx.stroke();}}
 function wrap(text,font,width=usable){ctx.font=font;const lines=[];for(const para of String(text??'').split(/\r?\n/)){let buf='';for(const token of para.split(/(\s+)/)){if(ctx.measureText(buf+token).width<=width){buf+=token;continue;}if(buf.trim()){lines.push(buf.trim());buf='';}if(ctx.measureText(token).width<=width){buf=token.trimStart();continue;}for(const ch of token){if(buf&&ctx.measureText(buf+ch).width>width){lines.push(buf);buf='';}buf+=ch;}}lines.push(buf.trim());}return lines;}
 async function finish(){ctx.fillStyle='#555';ctx.font='19px '+serif;ctx.strokeStyle='#ccc';ctx.beginPath();ctx.moveTo(M,H-96);ctx.lineTo(W-M,H-96);ctx.stroke();ctx.fillText(letter.reference+'  |  '+(letter.state==='draft'?'DRAFT':letter.state.toUpperCase()),M,H-65);ctx.textAlign='right';ctx.fillText('Page '+(++page),W-M,H-65);ctx.textAlign='left';const b=await new Promise(resolve=>canvas.toBlob(resolve,'image/jpeg',.91));if(!b)throw Error('PDF page rendering failed');pages.push(new Uint8Array(await b.arrayBuffer()));}
 async function ensure(n){if(y+n>BOTTOM){await finish();pageStart();}}
 async function paragraph(text,kind='body'){
  const font=kind==='company'?'bold 37px '+serif:kind==='title'?'bold 33px '+serif:kind==='heading'?'bold 25px '+serif:kind==='bold'?bold:kind==='center'?'23px '+serif:body;
  const lineH=kind==='company'?48:kind==='title'?44:32,gap=kind==='heading'?10:kind==='company'?5:10,center=['company','center','title'].includes(kind);const lines=wrap(text,font);
  if(kind==='heading')await ensure(lineH*(lines.length+2)+gap);
  if(lines.length*lineH+gap<=BOTTOM-M&&y+lines.length*lineH+gap>BOTTOM)await ensure(lines.length*lineH+gap);
  for(const line of lines){await ensure(lineH);ctx.font=font;ctx.fillStyle='#171717';ctx.textAlign=center?'center':'left';ctx.fillText(line,center?W/2:M,y+lineH-7);ctx.textAlign='left';y+=lineH;}
  y+=gap;
 }
 pageStart();
 if(letter.state==='draft'||letter.state==='revoked')await paragraph(letter.state==='draft'?'DRAFT — NOT ISSUED':'REVOKED — NOT ACTIVE','center');
 for(const b of letterBlocks(letter))await paragraph(b.text,b.kind);
 // Dedicated receipt page, preserving the signatory and employee acceptance blocks.
 await finish();pageStart();
 await paragraph(receiptHeading(letter),'title');await paragraph(receiptText(letter));
 await ensure(220);ctx.strokeStyle='#bbb';ctx.strokeRect(M,y,520,190);ctx.font='21px '+serif;ctx.fillStyle='#555';
 if(letter.state==='accepted'){
  ctx.save();ctx.strokeStyle='#14223f';ctx.lineWidth=3.2;ctx.lineCap='round';ctx.lineJoin='round';
  for(const st of safeSignature(letter.signature)){ctx.beginPath();st.forEach(([x,z],i)=>i?ctx.lineTo(M+12+x*.495,y+10+z*.43):ctx.moveTo(M+12+x*.495,y+10+z*.43));ctx.stroke();}ctx.restore();
 }else ctx.fillText('Employee signature pending',M+15,y+90);
 y+=202;await paragraph('Employee Signature / Receipt','bold');
 await paragraph('HR DEPARTMENT – OFFICE RECORD','heading');
 for(const [k,v] of receiptLines(letter))await paragraph(k+': '+v);
 await paragraph('Drawn in-app signature and verified-account timestamp acknowledge receipt of this exact issued version. This is not a certificate-backed digital signature.','center');
 await finish();
 const enc=new TextEncoder(),parts=[],offsets=[0];let size=0;const add=x=>{const b=typeof x==='string'?enc.encode(x):x;parts.push(b);size+=b.length;};const obj=(n,fn)=>{offsets[n]=size;add(n+' 0 obj\n');fn();add('\nendobj\n');};
 add('%PDF-1.4\n%INLIST\n');obj(1,()=>add('<< /Type /Catalog /Pages 2 0 R >>'));obj(2,()=>add('<< /Type /Pages /Count '+pages.length+' /Kids ['+pages.map((_,i)=>(3+i*3)+' 0 R').join(' ')+'] >>'));
 for(let i=0;i<pages.length;i++){const p=3+i*3,im=p+1,co=p+2,img=pages[i];obj(p,()=>add('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595.28 841.89] /Resources << /XObject << /Im0 '+im+' 0 R >> >> /Contents '+co+' 0 R >>'));obj(im,()=>{add('<< /Type /XObject /Subtype /Image /Width '+W+' /Height '+H+' /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length '+img.length+' >>\nstream\n');add(img);add('\nendstream');});const content='q\n595.28 0 0 841.89 0 0 cm\n/Im0 Do\nQ\n';obj(co,()=>add('<< /Length '+enc.encode(content).length+' >>\nstream\n'+content+'endstream'));}
 const xref=size;add('xref\n0 '+offsets.length+'\n0000000000 65535 f \n');for(let i=1;i<offsets.length;i++)add(String(offsets[i]).padStart(10,'0')+' 00000 n \n');add('trailer\n<< /Size '+offsets.length+' /Root 1 0 R >>\nstartxref\n'+xref+'\n%%EOF\n');return new Blob(parts,{type:'application/pdf'});
}
// Letterhead decoration is part of the immutable issued payload for new letters.
export const hasLetterhead=letter=>letter.payload?.letterhead_version===1;
const MAROON='#812d3c', GOLD='#b68b50';
export const safeLetterheadLogo=logo=>typeof logo==='string'&&logo.length<=200000&&/^[A-Za-z0-9+/]+={0,2}$/.test(logo)?'data:image/jpeg;base64,'+logo:'';
const companyName=letter=>String(letter.payload?.company||'Organization');
const initials=letter=>companyName(letter).trim().split(/\s+/).filter(Boolean).slice(0,2).map(x=>Array.from(x)[0]).join('').toUpperCase()||'•';
const companySubtitle=letter=>String(letter.payload?.letterhead_subtitle||'').trim();
const footerLeft=letter=>String(letter.payload?.letterhead_footer||'').trim()||'PRIVATE EMPLOYMENT RECORD';
const footerRight=letter=>String(letter.payload?.letterhead_tagline||'').trim()||companyName(letter);
const headerDetails=letter=>{const lines=String(letter.payload?.company_address||'').split(/\r?\n/).map(x=>x.trim()).filter(Boolean);return lines.join(lines.length>12?', ':'\n');};
const bodyBlocks=letter=>letterBlocks(letter).filter((x,i)=>i>0&&!(i===1&&x.kind==='center'));
export function letterHtml(letter){
 if(!hasLetterhead(letter))return legacyLetterHtml(letter);
 const logo=safeLetterheadLogo(letter.payload.letterhead_logo),body=bodyBlocks(letter).map(x=>'<p class="appt-'+E(x.kind)+'">'+E(x.text)+'</p>').join('');
 const subtitle=companySubtitle(letter),details=headerDetails(letter);
 return '<article class="appointment-paper appt-letterhead">'+(logo?'<img class="appt-paper-watermark" src="'+E(logo)+'" alt="">':'')+
 '<header class="appt-letterhead-header"><div class="appt-letterhead-identity">'+(logo?'<img class="appt-letterhead-logo" src="'+E(logo)+'" alt="Company logo">':'<span class="appt-letterhead-mark" aria-hidden="true">'+E(initials(letter))+'</span>')+'<div><h2>'+E(companyName(letter))+'</h2>'+(subtitle?'<p>'+E(subtitle)+'</p>':'')+'</div></div>'+
 (details?'<div class="appt-letterhead-contact">'+E(details)+'</div>':'')+'</header>'+
 '<div class="appt-letterhead-content">'+(letter.state==='draft'?'<div class="notice warning">DRAFT — not issued to employee</div>':letter.state==='revoked'?'<div class="notice warning">REVOKED — not an active appointment</div>':'')+body+'<section class="appointment-receipt"><h3>'+E(receiptHeading(letter))+'</h3><p>'+E(receiptText(letter))+'</p>'+(letter.state==='accepted'?signatureSvg(letter.signature):'<p class="muted">Employee signature: pending</p>')+'<h3>HR DEPARTMENT – OFFICE RECORD</h3>'+U.table(['Field','Details'],receiptLines(letter).map(([k,v])=>[E(k),E(v)]))+'<p class="muted small">Drawn in-app signature and verified-account timestamp acknowledge receipt of this specific letter. This is not a certificate-backed digital signature.</p></section></div>'+
 '<footer class="appt-letterhead-footer"><span>'+E(footerLeft(letter))+'</span><span>'+E(footerRight(letter))+'</span></footer></article>';
}
async function decodeLogo(letter){
 const src=safeLetterheadLogo(letter.payload?.letterhead_logo);if(!src||typeof Image==='undefined')return null;
 try{return await new Promise((resolve,reject)=>{const image=new Image();image.onload=()=>resolve(image);image.onerror=reject;image.src=src;});}catch{return null;}
}
// Portrait A4 raster PDF, no external font network requests. Exact snapshot and receipt are rendered on the device.
export async function makeAppointmentPdf(letter,canvasFactory=()=>document.createElement('canvas')){
 if(!hasLetterhead(letter))return legacyAppointmentPdf(letter,canvasFactory);
 const W=1240,H=1754,M=100,BOTTOM=H-125,usable=W-2*M;
 const pages=[];let canvas,ctx,y,page=0,contentTop;
 const serif='"Times New Roman", Georgia, serif',sans='Arial, sans-serif',body='25px '+serif,bold='bold 25px '+serif;
 const logo=await decodeLogo(letter);
 function wrap(text,font,width=usable){ctx.font=font;const lines=[];for(const para of String(text??'').split(/\r?\n/)){let buf='';for(const token of para.split(/(\s+)/)){if(ctx.measureText(buf+token).width<=width){buf+=token;continue;}if(buf.trim()){lines.push(buf.trim());buf='';}if(ctx.measureText(token).width<=width){buf=token.trimStart();continue;}for(const ch of token){if(buf&&ctx.measureText(buf+ch).width>width){lines.push(buf);buf='';}buf+=ch;}}lines.push(buf.trim());}return lines;}
 function fitImage(image,x,z,w,h){const iw=image.naturalWidth||image.width,ih=image.naturalHeight||image.height;if(!iw||!ih)return;const scale=Math.min(w/iw,h/ih);ctx.drawImage(image,x+(w-iw*scale)/2,z+(h-ih*scale)/2,iw*scale,ih*scale);}
 function pageStart(){
  canvas=canvasFactory();canvas.width=W;canvas.height=H;ctx=canvas.getContext('2d');ctx.fillStyle='#fff';ctx.fillRect(0,0,W,H);ctx.textBaseline='alphabetic';
  // A large, faint company mark behind body text, clipped naturally to the sheet.
  ctx.save();ctx.globalAlpha=.095;
  if(logo)fitImage(logo,W-555,H-720,690,690);
  else{ctx.fillStyle=MAROON;ctx.font='bold 220px '+serif;ctx.textAlign='center';ctx.fillText(initials(letter),W-225,H-335);}
  ctx.restore();ctx.textAlign='left';
  // Every A4 page repeats the company letterhead, including the receipt.
  const top=64,logoSize=145,split=720,identityX=M+logoSize+22,rightX=split+30;
  if(logo)fitImage(logo,M,top,logoSize,logoSize);
  else{ctx.strokeStyle=MAROON;ctx.lineWidth=4;ctx.beginPath();ctx.arc(M+logoSize/2,top+logoSize/2,logoSize/2-5,0,Math.PI*2);ctx.stroke();ctx.font='bold 47px '+serif;ctx.fillStyle=MAROON;ctx.textAlign='center';ctx.fillText(initials(letter),M+logoSize/2,top+logoSize/2+15);ctx.textAlign='left';}
  let nameFont='bold 43px '+serif,nameLines=wrap(companyName(letter),nameFont,split-identityX-24);
  if(nameLines.length>3){nameFont='bold 32px '+serif;nameLines=wrap(companyName(letter),nameFont,split-identityX-24);}
  const nameLH=nameFont.startsWith('bold 43')?48:37;
  let a=top+nameLH;ctx.font=nameFont;ctx.fillStyle=MAROON;for(const line of nameLines){ctx.fillText(line,identityX,a);a+=nameLH;}
  const sub=companySubtitle(letter);if(sub){ctx.font='23px '+sans;ctx.fillStyle='#414141';for(const line of wrap(sub,ctx.font,split-identityX-24)){ctx.fillText(line,identityX,a);a+=28;}}
  let r=top+25;
  if(headerDetails(letter)){const contactFont='23px '+sans;const lines=wrap(headerDetails(letter),contactFont,W-M-rightX);ctx.font=contactFont;ctx.fillStyle='#333';for(const line of lines){ctx.fillText(line,rightX,r);r+=29;}}
  const headerBottom=Math.max(top+logoSize,a-10,r-7);
  if(headerDetails(letter)){ctx.strokeStyle=GOLD;ctx.lineWidth=2;ctx.beginPath();ctx.moveTo(split,top);ctx.lineTo(split,headerBottom);ctx.stroke();}
  ctx.fillStyle=GOLD;ctx.fillRect(M,headerBottom+19,usable,3);ctx.fillStyle=MAROON;ctx.fillRect(M,headerBottom+19,usable*.27,5);
  contentTop=headerBottom+52;y=contentTop;
  if(contentTop>BOTTOM-350)throw Error('Company letterhead details are too long. Shorten the company name/address.');
 }
 async function finish(){
  // Footer uses the reference and page number, not an invented company slogan.
  ctx.fillStyle='#cfaa72';ctx.fillRect(0,H-48,W*.58,48);ctx.fillStyle=MAROON;ctx.fillRect(W*.58,H-48,W*.42,48);
  const foot=(str,x,w,color)=>{let f=17;while(f>10){ctx.font='bold '+f+'px '+sans;if(ctx.measureText(str).width<=w)break;f--;}ctx.font='bold '+f+'px '+sans;ctx.fillStyle=color;let lines=wrap(str,ctx.font,w);if(lines.length>2)lines=lines.slice(0,2);for(let i=0;i<lines.length;i++)ctx.fillText(lines[i],x,H-(lines.length===1?17:29-i*15));};
  foot(footerLeft(letter),M-15,W*.58-M, '#322315');
  foot(footerRight(letter),W*.58+18,W*.42-35,'#fff');
  let ref=String(letter.reference||'');ctx.font='16px '+sans;
  while(ref.length&&ctx.measureText(ref).width>usable-12)ref=ref.slice(0,-1);
  ctx.fillStyle='#555';ctx.fillText(ref===String(letter.reference||'')?ref:ref+'…',M,H-78);ctx.textAlign='right';ctx.fillText('Page '+(++page)+'  |  '+String(letter.state||'').toUpperCase(),W-M,H-58);ctx.textAlign='left';
  const b=await new Promise(resolve=>canvas.toBlob(resolve,'image/jpeg',.91));if(!b)throw Error('PDF page rendering failed');pages.push(new Uint8Array(await b.arrayBuffer()));
 }
 async function ensure(n){if(y+n>BOTTOM){await finish();pageStart();}}
 async function paragraph(text,kind='body'){
  const font=kind==='title'?'bold 33px '+serif:kind==='heading'?'bold 25px '+serif:kind==='bold'?bold:kind==='center'?'23px '+serif:body;
  const lineH=kind==='title'?44:32,gap=kind==='heading'?10:10,center=['center','title'].includes(kind);const lines=wrap(text,font);
  if(kind==='heading')await ensure(lineH*(lines.length+2)+gap);
  if(lines.length*lineH+gap<=BOTTOM-contentTop&&y+lines.length*lineH+gap>BOTTOM)await ensure(lines.length*lineH+gap);
  for(const line of lines){await ensure(lineH);ctx.font=font;ctx.fillStyle=kind==='title'?MAROON:'#171717';ctx.textAlign=center?'center':'left';ctx.fillText(line,center?W/2:M,y+lineH-7);ctx.textAlign='left';y+=lineH;}
  y+=gap;
 }
 pageStart();
 if(letter.state==='draft'||letter.state==='revoked')await paragraph(letter.state==='draft'?'DRAFT — NOT ISSUED':'REVOKED — NOT ACTIVE','center');
 for(const b of bodyBlocks(letter))await paragraph(b.text,b.kind);
 // Dedicated receipt page, preserving the signatory and employee acceptance blocks.
 await finish();pageStart();
 await paragraph(receiptHeading(letter),'title');await paragraph(receiptText(letter));
 await ensure(220);ctx.strokeStyle='#bbb';ctx.strokeRect(M,y,520,190);ctx.font='21px '+serif;ctx.fillStyle='#555';
 if(letter.state==='accepted'){
  ctx.save();ctx.strokeStyle='#14223f';ctx.lineWidth=3.2;ctx.lineCap='round';ctx.lineJoin='round';
  for(const st of safeSignature(letter.signature)){ctx.beginPath();st.forEach(([x,z],i)=>i?ctx.lineTo(M+12+x*.495,y+10+z*.43):ctx.moveTo(M+12+x*.495,y+10+z*.43));ctx.stroke();}ctx.restore();
 }else ctx.fillText('Employee signature pending',M+15,y+90);
 y+=202;await paragraph('Employee Signature / Receipt','bold');
 await paragraph('HR DEPARTMENT – OFFICE RECORD','heading');
 for(const [k,v] of receiptLines(letter))await paragraph(k+': '+v);
 await paragraph('Drawn in-app signature and verified-account timestamp acknowledge receipt of this exact issued version. This is not a certificate-backed digital signature.','center');
 await finish();
 const enc=new TextEncoder(),parts=[],offsets=[0];let size=0;const add=x=>{const b=typeof x==='string'?enc.encode(x):x;parts.push(b);size+=b.length;};const obj=(n,fn)=>{offsets[n]=size;add(n+' 0 obj\n');fn();add('\nendobj\n');};
 add('%PDF-1.4\n%INLIST\n');obj(1,()=>add('<< /Type /Catalog /Pages 2 0 R >>'));obj(2,()=>add('<< /Type /Pages /Count '+pages.length+' /Kids ['+pages.map((_,i)=>(3+i*3)+' 0 R').join(' ')+'] >>'));
 for(let i=0;i<pages.length;i++){const p=3+i*3,im=p+1,co=p+2,img=pages[i];obj(p,()=>add('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595.28 841.89] /Resources << /XObject << /Im0 '+im+' 0 R >> >> /Contents '+co+' 0 R >>'));obj(im,()=>{add('<< /Type /XObject /Subtype /Image /Width '+W+' /Height '+H+' /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length '+img.length+' >>\nstream\n');add(img);add('\nendstream');});const content='q\n595.28 0 0 841.89 0 0 cm\n/Im0 Do\nQ\n';obj(co,()=>add('<< /Length '+enc.encode(content).length+' >>\nstream\n'+content+'endstream'));}
 const xref=size;add('xref\n0 '+offsets.length+'\n0000000000 65535 f \n');for(let i=1;i<offsets.length;i++)add(String(offsets[i]).padStart(10,'0')+' 00000 n \n');add('trailer\n<< /Size '+offsets.length+' /Root 1 0 R >>\nstartxref\n'+xref+'\n%%EOF\n');return new Blob(parts,{type:'application/pdf'});
}
export async function downloadAppointmentPdf(letter){
 const blob=await makeAppointmentPdf(letter),name=('IN-LIST_Appointment_'+(letter.payload?.employee_code||'staff')+'_'+letter.reference).replace(/[^A-Za-z0-9_.-]/g,'_')+'.pdf';
 U.download(name,blob,'application/pdf');
}
