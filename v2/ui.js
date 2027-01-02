export const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
export const E=esc;
export const $=(s,root=document)=>root.querySelector(s);
export const all=(s,root=document)=>[...root.querySelectorAll(s)];
export const title=s=>String(s||'').replaceAll('_',' ').replace(/\b\w/g,c=>c.toUpperCase());
// Intl constructors are expensive on mobile; reuse the same locale/time-zone formatters.
const dayFormatter=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Kolkata',year:'numeric',month:'2-digit',day:'2-digit'});
const stampFormatter=new Intl.DateTimeFormat('en-IN',{dateStyle:'medium',timeStyle:'short',hour12:true,timeZone:'Asia/Kolkata'});
const clockFormatter=new Intl.DateTimeFormat('en-IN',{hour:'2-digit',minute:'2-digit',hour12:true,timeZone:'Asia/Kolkata'});
const currencyFormatter=new Intl.NumberFormat('en-IN',{style:'currency',currency:'INR'});
export const today=()=>dayFormatter.format(new Date());
export const dateOf=v=>v?dayFormatter.format(new Date(v)):'';
export const fmt=v=>v?stampFormatter.format(new Date(v)):'—';
export const time=v=>v?clockFormatter.format(new Date(v)):'—';
export const money=v=>currencyFormatter.format(Number(v)||0);
export const mins=v=>Math.floor((Number(v)||0)/60)+'h '+((Number(v)||0)%60)+'m';
export const brand=()=>'<div class="brand"><span class="brand-mark">IN</span><div>IN-LIST<small>WORKFORCE MANAGEMENT</small></div></div>';
export const btn=(label,action,cls='')=>'<button type="button" class="btn '+E(cls)+'" data-act="'+E(action)+'">'+E(label)+'</button>';
const passwordIcon=hidden=>'<svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7S2 12 2 12z"/><circle cx="12" cy="12" r="3"/>'+(hidden?'':'<path d="M3 3l18 18"/>')+'</svg>';
export const field=(label,name,type='text',value='',extra='')=>type==='password'
 ?'<div class="password-field"><label>'+E(label)+'<input data-password-field name="'+E(name)+'" type="password" value="" autocapitalize="none" spellcheck="false" autocorrect="off" '+extra+'></label><button type="button" class="password-toggle" data-act="password-toggle" data-password-label="'+E(String(label).toLowerCase())+'" aria-label="Show '+E(String(label).toLowerCase())+'" title="Show '+E(String(label).toLowerCase())+'" aria-pressed="false">'+passwordIcon(true)+'</button></div>'
 :'<label>'+E(label)+'<input name="'+E(name)+'" type="'+E(type)+'" value="'+E(value)+'" '+extra+'></label>';
function setPasswordVisibility(input,button,show){
 if(!input?.hasAttribute('data-password-field')||!button)return false;
 const focused=globalThis.document?.activeElement===input,start=input.selectionStart,end=input.selectionEnd;
 input.type=show?'text':'password';
 const label=(show?'Hide ':'Show ')+(button.dataset.passwordLabel||'password');
 button.setAttribute('aria-label',label);button.setAttribute('title',label);button.setAttribute('aria-pressed',String(show));
 button.innerHTML=passwordIcon(!show);
 if(focused&&start!==null&&end!==null)try{input.setSelectionRange(start,end)}catch{}
 return true;
}
export function togglePassword(button){
 const field=button?.closest('.password-field'),input=field?.querySelector('input[data-password-field]');
 return setPasswordVisibility(input,button,input?.type==='password');
}
export function maskPasswordFields(root=globalThis.document,{clear=false}={}){
 for(const input of root?.querySelectorAll?.('input[data-password-field]')||[]){
  if(clear)input.value='';
  if(input.type!=='password')setPasswordVisibility(input,input.closest('.password-field')?.querySelector('.password-toggle'),false);
 }
}
export const select=(label,name,opts,value='',extra='')=>'<label>'+E(label)+'<select name="'+E(name)+'" '+extra+'>'+opts.map(o=>{const [v,t]=Array.isArray(o)?o:[o,title(o)];return '<option value="'+E(v)+'" '+(String(v)===String(value)?'selected':'')+'>'+E(t)+'</option>'}).join('')+'</select></label>';
export const textarea=(label,name,value='',extra='')=>'<label>'+E(label)+'<textarea name="'+E(name)+'" '+extra+'>'+E(value)+'</textarea></label>';
export const check=(label,name,checked=false,extra='')=>'<label class="check"><input type="checkbox" name="'+E(name)+'" '+(checked?'checked':'')+' '+extra+'>'+E(label)+'</label>';
export const pill=(v)=>'<span class="pill '+(/inactive|suspended|archived|rejected|disabled|blocked|^out$|failed|cancelled/i.test(v)?'red':/pending|requested|draft|sending/i.test(v)?'amber':/approved|^active$|accepted|published|^in$|enabled|^sent$/i.test(v)?'green':'')+'">'+E(title(v))+'</span>';
export const empty=(msg='No records yet.')=>'<div class="empty">'+E(msg)+'</div>';
export const table=(heads,rows,none)=>rows.length?'<div class="table-scroll"><table><thead><tr>'+heads.map(h=>'<th>'+E(h)+'</th>').join('')+'</tr></thead><tbody>'+rows.map(row=>'<tr>'+row.map(c=>'<td>'+c+'</td>').join('')+'</tr>').join('')+'</tbody></table></div>':empty(none);
export const card=(heading,body,size='',act='')=>'<section class="card '+E(size)+'"><div class="card-head"><h2>'+E(heading)+'</h2>'+act+'</div>'+body+'</section>';
export const metric=(label,value,icon='•',sub='')=>'<section class="card quarter metric"><div class="row space"><span class="metric-label">'+E(label)+'</span><span class="metric-icon">'+E(icon)+'</span></div><strong>'+E(value)+'</strong><span class="muted small">'+E(sub)+'</span></section>';
export const form=(body,submit='Save changes')=>'<form id="modal-form" class="form-stack">'+body+'<div class="row end">'+btn('Cancel','close-dialog')+'<button class="btn primary" type="submit">'+E(submit)+'</button></div></form>';
export function values(form){const d=Object.fromEntries(new FormData(form));for(const c of all('input[type=checkbox]',form))d[c.name]=c.checked;return d;}
export function isodate(d,t){return d+'T'+t+':00+05:30'}
export function nextDay(d){let dt=new Date(d+'T12:00:00Z');dt.setUTCDate(dt.getUTCDate()+1);return dt.toISOString().slice(0,10)}
export async function fileData(f,limit=5e6){if(!f||!f.size)return null;if(f.size>limit)throw new Error('File too large');if(!['application/pdf','image/jpeg','image/png','image/webp'].includes(f.type))throw new Error('Choose PDF, JPG, PNG or WebP');const data=await new Promise((resolve,reject)=>{const r=new FileReader();r.onload=()=>resolve(r.result);r.onerror=reject;r.readAsDataURL(f)});return {name:f.name,mime:f.type,content:data.split(',')[1]}}
export function download(name,body,type='text/csv'){const blob=new Blob([body],{type});const url=URL.createObjectURL(blob);const a=document.createElement('a');a.href=url;a.download=name;a.click();setTimeout(()=>URL.revokeObjectURL(url),3000)}
export const csv=(rows)=>rows.map(r=>r.map(v=>'"'+String(v??'').replace(/^[=+\-@]/,"'$&").replaceAll('"','""')+'"').join(',')).join('\r\n')
export const geo=()=>new Promise((resolve,reject)=>navigator.geolocation?navigator.geolocation.getCurrentPosition(p=>resolve({lat:p.coords.latitude,lng:p.coords.longitude,accuracy:p.coords.accuracy,consent:true}),e=>reject(new Error(e.message)),{enableHighAccuracy:true,timeout:15000,maximumAge:0}):reject(new Error('Use HTTPS or localhost with location permission')));
export function toast(message,error=false){let el=$('#toast');el.textContent=message;el.className=error?'error':'';el.style.display='block';clearTimeout(toast.t);toast.t=setTimeout(()=>el.style.display='none',6500)}
// Minimal standards-based .xlsx export (uncompressed ZIP / inline string cells, no formula injection).
export function xlsx(name,rows,opts={}){
 const enc=new TextEncoder(), xml=s=>String(s??'').replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F]/g,'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&apos;'}[c]));
 const matrix=opts.matrix===true,cols=matrix?'<sheetViews><sheetView workbookViewId="0"><pane xSplit="4" ySplit="3" topLeftCell="E4" activePane="bottomRight" state="frozen"/></sheetView></sheetViews><cols><col min="1" max="1" width="24" customWidth="1"/><col min="2" max="2" width="12" customWidth="1"/><col min="3" max="4" width="21" customWidth="1"/><col min="5" max="'+(4+opts.dates)+'" width="'+(opts.times?28:14)+'" customWidth="1"/></cols>':'';
 const sheet='<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'+cols+'<sheetData>'+rows.map((r,i)=>'<row r="'+(i+1)+'"'+(matrix&&i>=3&&r.length>4?' ht="'+Math.min(409,Math.max(18,Math.max(...r.map(v=>String(v??'').split('\n').length))*15+4))+'" customHeight="1"':'')+'>'+r.map(v=>{const style=matrix?' s="'+(i===2?2:r.length>4?1:0)+'"':'';return typeof v==='number'&&Number.isFinite(v)?'<c'+style+' t="n"><v>'+v+'</v></c>':'<c'+style+' t="inlineStr"><is><t xml:space="preserve">'+xml(v)+'</t></is></c>';}).join('')+'</row>').join('')+'</sheetData></worksheet>';

 const files={
 '[Content_Types].xml':'<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>',
 '_rels/.rels':'<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>',
 'xl/workbook.xml':'<?xml version="1.0"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="IN-LIST Report" sheetId="1" r:id="rId1"/></sheets></workbook>',
 'xl/_rels/workbook.xml.rels':'<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>',
 'xl/worksheets/sheet1.xml':sheet};
 if(matrix){
 files['[Content_Types].xml']=files['[Content_Types].xml'].replace('</Types>','<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/></Types>');
 files['xl/_rels/workbook.xml.rels']=files['xl/_rels/workbook.xml.rels'].replace('</Relationships>','<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>');
 files['xl/styles.xml']='<?xml version="1.0" encoding="UTF-8"?><styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font></fonts><fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FF55318B"/><bgColor indexed="64"/></patternFill></fill></fills><borders count="2"><border><left/><right/><top/><bottom/><diagonal/></border><border><left style="thin"/><right style="thin"/><top style="thin"/><bottom style="thin"/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="3"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyBorder="1" applyAlignment="1"><alignment wrapText="1" vertical="center"/></xf><xf numFmtId="0" fontId="1" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment wrapText="1" vertical="center"/></xf></cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>';
 }
 const crc=b=>{let c=0xffffffff;for(const v of b){c^=v;for(let i=0;i<8;i++)c=(c>>>1)^((c&1)?0xedb88320:0)}return (c^0xffffffff)>>>0};
 const header=n=>{let a=new Uint8Array(n),d=new DataView(a.buffer);return [a,(i,v)=>d.setUint16(i,v,true),(i,v)=>d.setUint32(i,v,true)]};
 let parts=[],central=[],offset=0;
 for(const [path,content] of Object.entries(files)){const p=enc.encode(path),b=enc.encode(content),checksum=crc(b);let [h,w,ww]=header(30);ww(0,0x04034b50);w(4,20);ww(14,checksum);ww(18,b.length);ww(22,b.length);w(26,p.length);parts.push(h,p,b);let [c,cw,cww]=header(46);cww(0,0x02014b50);cw(4,20);cw(6,20);cww(16,checksum);cww(20,b.length);cww(24,b.length);cw(28,p.length);cww(42,offset);central.push(c,p);offset+=h.length+p.length+b.length;}
 const size=central.reduce((a,b)=>a+b.length,0),[e,w,ww]=header(22);ww(0,0x06054b50);w(8,Object.keys(files).length);w(10,Object.keys(files).length);ww(12,size);ww(16,offset);
 const blob=new Blob([...parts,...central,e],{type:'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'}),url=URL.createObjectURL(blob),a=document.createElement('a');a.href=url;a.download=name+'.xlsx';a.click();setTimeout(()=>URL.revokeObjectURL(url),3000);
}

// Direct multipage PDF download using rendered text (including Unicode names).
// Raster pages guarantee that the user's browser font is embedded visually.
export async function pdfReport(filename,heading,subtitle,headers,rows,sections=null){
 if(rows.length>1500)throw Error('PDF supports up to 1,500 rows per file. Narrow the date or staff filter, or use Excel/CSV.');
 const W=1684,H=1191,M=58, usable=W-M*2, bottom=H-80, font='19px Arial, sans-serif',hf='bold 19px Arial, sans-serif';
 const enc=new TextEncoder(), str=x=>enc.encode(x),pages=[];
 let weights=headers.map(h=>/reason|name|duty place|email/i.test(h)?1.55:/date|time|submitted|updated|designation|department/i.test(h)?1.18:1);
 let total=weights.reduce((a,b)=>a+b,0), widths=weights.map(w=>usable*w/total);
 let canvas,ctx,y,page=0;
 function wrap(v,w){const lines=[];for(const line of String(v??'').split(/\r?\n/)){let buf='';for(const token of line.split(/(\s+)/)){if(ctx.measureText(buf+token).width<=w){buf+=token;continue;}if(buf.trim()){lines.push(buf.trim());buf='';}if(ctx.measureText(token).width<=w){buf=token.trimStart();continue;}for(const ch of token){if(ctx.measureText(buf+ch).width>w&&buf){lines.push(buf);buf='';}buf+=ch;}}lines.push(buf.trim());}return lines.length?lines:[''];}
 function row(lines,height,header=false,idx=0){let x=M;ctx.fillStyle=header?'#55318b':idx%2?'#f3eff9':'#ffffff';ctx.fillRect(M,y,usable,height);ctx.strokeStyle='#ded6ea';ctx.lineWidth=1;ctx.strokeRect(M,y,usable,height);ctx.fillStyle=header?'#ffffff':'#231834';ctx.font=header?hf:font;for(let i=0;i<lines.length;i++){if(i){ctx.beginPath();ctx.moveTo(x,y);ctx.lineTo(x,y+height);ctx.stroke();}lines[i].forEach((t,j)=>ctx.fillText(t,x+9,y+26+j*24));x+=widths[i];}y+=height;}
 function start(){canvas=document.createElement('canvas');canvas.width=W;canvas.height=H;ctx=canvas.getContext('2d');ctx.fillStyle='#fff';ctx.fillRect(0,0,W,H);ctx.fillStyle='#55318b';ctx.fillRect(0,0,W,13);ctx.font='bold 34px Arial, sans-serif';ctx.fillText(heading,M,65);ctx.font='21px Arial, sans-serif';ctx.fillStyle='#685975';ctx.fillText(subtitle,M,100);y=128;ctx.font=hf;const h= headers.map((v,i)=>wrap(v,widths[i]-18));row(h,Math.max(...h.map(x=>x.length))*24+16,true);}
 async function finish(){ctx.fillStyle='#685975';ctx.font='18px Arial, sans-serif';ctx.fillText('IN-LIST  •  '+rows.length+' records',M,H-36);ctx.fillText('Page '+(++page),W-150,H-36);const b=await new Promise(resolve=>canvas.toBlob(resolve,'image/jpeg',.91));if(!b)throw Error('Could not generate PDF page');pages.push(new Uint8Array(await b.arrayBuffer()));}
 const groups=sections||[{headers,rows,subtitle}];
 for(const section of groups){headers=section.headers;rows=section.rows;subtitle=section.subtitle;weights=headers.map((h,i)=>sections&&headers.length>1?(i===0?2.2:i<4?1.6:1):/reason|name|duty place|email/i.test(h)?1.55:/date|time|submitted|updated|designation|department/i.test(h)?1.18:1);total=weights.reduce((a,b)=>a+b,0);widths=weights.map(w=>usable*w/total);
 start();let ix=0;
 for(const values of rows){ctx.font=font;let cells=headers.map((_,i)=>wrap(values[i],widths[i]-18));let n=Math.max(...cells.map(l=>l.length));while(n){let room=Math.floor((bottom-y-16)/24);if(room<1){await finish();start();room=Math.floor((bottom-y-16)/24);}if(n>room&&n<=Math.floor((bottom-220)/24)&&y>260){await finish();start();continue;}const take=Math.min(n,room);row(cells.map(c=>c.splice(0,take)),take*24+16,false,ix);n=Math.max(...cells.map(c=>c.length));}ix++;}
 if(!rows.length){ctx.font=font;ctx.fillStyle='#685975';ctx.fillText('No records for selected filters.',M,y+34);}await finish();}
 const parts=[],offsets=[0];let size=0;const add=x=>{const b=typeof x==='string'?str(x):x;parts.push(b);size+=b.length;};const obj=(n,content)=>{offsets[n]=size;add(n+' 0 obj\n');content();add('\nendobj\n');};
 add('%PDF-1.4\n%INLIST\n');obj(1,()=>add('<< /Type /Catalog /Pages 2 0 R >>'));obj(2,()=>add('<< /Type /Pages /Count '+pages.length+' /Kids ['+pages.map((_,i)=>(3+i*3)+' 0 R').join(' ')+'] >>'));
 for(let i=0;i<pages.length;i++){const p=3+i*3,im=p+1,co=p+2,img=pages[i];obj(p,()=>add('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 841.89 595.28] /Resources << /XObject << /Im0 '+im+' 0 R >> >> /Contents '+co+' 0 R >>'));obj(im,()=>{add('<< /Type /XObject /Subtype /Image /Width '+W+' /Height '+H+' /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length '+img.length+' >>\nstream\n');add(img);add('\nendstream');});const content='q\n841.89 0 0 595.28 0 0 cm\n/Im0 Do\nQ\n';obj(co,()=>add('<< /Length '+str(content).length+' >>\nstream\n'+content+'endstream'));}
 const xref=size;add('xref\n0 '+offsets.length+'\n0000000000 65535 f \n');for(let i=1;i<offsets.length;i++)add(String(offsets[i]).padStart(10,'0')+' 00000 n \n');add('trailer\n<< /Size '+offsets.length+' /Root 1 0 R >>\nstartxref\n'+xref+'\n%%EOF\n');download(filename+'.pdf',new Blob(parts,{type:'application/pdf'}),'application/pdf');
}
