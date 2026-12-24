export const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
export const E=esc;
export const $=(s,root=document)=>root.querySelector(s);
export const all=(s,root=document)=>[...root.querySelectorAll(s)];
export const title=s=>String(s||'').replaceAll('_',' ').replace(/\b\w/g,c=>c.toUpperCase());
export const today=()=>new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Kolkata',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
export const dateOf=v=>v?new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Kolkata',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date(v)):'';
export const fmt=v=>v?new Intl.DateTimeFormat('en-IN',{dateStyle:'medium',timeStyle:'short',timeZone:'Asia/Kolkata'}).format(new Date(v)):'—';
export const time=v=>v?new Intl.DateTimeFormat('en-IN',{hour:'2-digit',minute:'2-digit',timeZone:'Asia/Kolkata'}).format(new Date(v)):'—';
export const money=v=>new Intl.NumberFormat('en-IN',{style:'currency',currency:'INR'}).format(Number(v)||0);
export const mins=v=>Math.floor((Number(v)||0)/60)+'h '+((Number(v)||0)%60)+'m';
export const brand=()=>'<div class="brand"><span class="brand-mark">IN</span><div>IN-LIST<small>WORKFORCE MANAGEMENT</small></div></div>';
export const btn=(label,action,cls='')=>'<button type="button" class="btn '+E(cls)+'" data-act="'+E(action)+'">'+E(label)+'</button>';
export const field=(label,name,type='text',value='',extra='')=>'<label>'+E(label)+'<input name="'+E(name)+'" type="'+E(type)+'" value="'+E(value)+'" '+extra+'></label>';
export const select=(label,name,opts,value='',extra='')=>'<label>'+E(label)+'<select name="'+E(name)+'" '+extra+'>'+opts.map(o=>{const [v,t]=Array.isArray(o)?o:[o,title(o)];return '<option value="'+E(v)+'" '+(String(v)===String(value)?'selected':'')+'>'+E(t)+'</option>'}).join('')+'</select></label>';
export const textarea=(label,name,value='',extra='')=>'<label>'+E(label)+'<textarea name="'+E(name)+'" '+extra+'>'+E(value)+'</textarea></label>';
export const check=(label,name,checked=false,extra='')=>'<label class="check"><input type="checkbox" name="'+E(name)+'" '+(checked?'checked':'')+' '+extra+'>'+E(label)+'</label>';
export const pill=(v)=>'<span class="pill '+(/approved|active|accepted|published|in$|enabled|sent/i.test(v)?'green':/rejected|disabled|blocked|out$|failed|cancelled/i.test(v)?'red':/pending|requested|draft/i.test(v)?'amber':'')+'">'+E(title(v))+'</span>';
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
export function xlsx(name,rows){
 const enc=new TextEncoder(), xml=s=>String(s??'').replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F]/g,'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&apos;'}[c]));
 const sheet='<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>'+rows.map((r,i)=>'<row r="'+(i+1)+'">'+r.map(v=>'<c t="inlineStr"><is><t xml:space="preserve">'+xml(v)+'</t></is></c>').join('')+'</row>').join('')+'</sheetData></worksheet>';
 const files={
 '[Content_Types].xml':'<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>',
 '_rels/.rels':'<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>',
 'xl/workbook.xml':'<?xml version="1.0"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="IN-LIST Report" sheetId="1" r:id="rId1"/></sheets></workbook>',
 'xl/_rels/workbook.xml.rels':'<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>',
 'xl/worksheets/sheet1.xml':sheet};
 const crc=b=>{let c=0xffffffff;for(const v of b){c^=v;for(let i=0;i<8;i++)c=(c>>>1)^((c&1)?0xedb88320:0)}return (c^0xffffffff)>>>0};
 const header=n=>{let a=new Uint8Array(n),d=new DataView(a.buffer);return [a,(i,v)=>d.setUint16(i,v,true),(i,v)=>d.setUint32(i,v,true)]};
 let parts=[],central=[],offset=0;
 for(const [path,content] of Object.entries(files)){const p=enc.encode(path),b=enc.encode(content),checksum=crc(b);let [h,w,ww]=header(30);ww(0,0x04034b50);w(4,20);ww(14,checksum);ww(18,b.length);ww(22,b.length);w(26,p.length);parts.push(h,p,b);let [c,cw,cww]=header(46);cww(0,0x02014b50);cw(4,20);cw(6,20);cww(16,checksum);cww(20,b.length);cww(24,b.length);cw(28,p.length);cww(42,offset);central.push(c,p);offset+=h.length+p.length+b.length;}
 const size=central.reduce((a,b)=>a+b.length,0),[e,w,ww]=header(22);ww(0,0x06054b50);w(8,Object.keys(files).length);w(10,Object.keys(files).length);ww(12,size);ww(16,offset);
 const blob=new Blob([...parts,...central,e],{type:'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'}),url=URL.createObjectURL(blob),a=document.createElement('a');a.href=url;a.download=name+'.xlsx';a.click();setTimeout(()=>URL.revokeObjectURL(url),3000);
}
