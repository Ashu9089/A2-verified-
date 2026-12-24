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
