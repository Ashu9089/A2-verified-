import * as U from './ui.js';
import {DEFAULT_TIMES,SHIFT_NAMES,CODE_OPTIONS,daysInMonth,parseRosterCsv,photoRows,buildEntries,detectRosterTitle,rosterTemplateTitle} from './roster-import-logic.js';
import {readExcelRoster,readPdfRoster} from './roster-file-import.js';
import {gridSpec,readRosterPhoto} from './roster-photo-ocr.js';
const {E,btn,field,select,check,form,table,empty,download,csv,today,toast}=U;
const rpc=(api,org,action,data={})=>api.rpc('roster_import',{p_org:org,p_action:action,p_data:data});
const departmentRpc=(api,org,action,data={})=>api.rpc('department_roster_import',{p_org:org,p_action:action,p_data:data});
const importRpc=(api,st,action,data)=>st.departmentMode?departmentRpc(api,st.org,action,{...data,...st.scope}):rpc(api,st.org,action,data);
const copyTimes=()=>Object.fromEntries(Object.entries(DEFAULT_TIMES).map(([k,v])=>[k,[...v]]));
export function canRosterImport(s){
 const a=s.data?.me,o=s.data?.org;
 return !!(s.org&&a&&o&&['owner','hr','admin','incharge'].includes(a.role)&&o.features?.includes('roster')&&o.calendar_features?.includes('roster')&&!a.developer_blocked_features?.includes('roster')&&(a.role==='owner'||(a.developer_management_permissions??o.role_permissions?.[a.role]??[]).includes('roster')));
}
export const canDepartmentRosterImport=s=>canRosterImport(s)&&(s.data.me.developer_matrix_reports||[]).includes('department_roster');
const active=(s,st)=>s.org===st.org&&s.data?.me?.id===st.actor&&s.dataState.rosterImport===st&&U.$('#dialog')?.open;
export function clearRosterImport(s){const st=s.dataState.rosterImport;if(st){st.cancelled=true;st.source=null;delete s.dataState.rosterImport;}}
function userForm(st){if(st.departmentMode)return '<div class="notice"><strong>Department roster template</strong><br>Download department staff as Excel or CSV. Enter duty place and shift codes, then upload Excel, CSV or PDF. Blank dates are skipped.</div>'+select('Department','department',[['','Select department'],...st.departments.map(d=>[d,d])],st.scope?.department||'','required')+field('Staff ID or name (optional)','staff_query','search','','maxlength="100"')+field('Roster month','month','month',st.month,'required')+'<div class="form-grid">'+field('From day (blank = 1)','from_day','number',st.scope?Number(st.scope.from.slice(-2)):'','min="1" max="31"')+field('To day (blank = month end)','to_day','number',st.scope?Number(st.scope.to.slice(-2)):'','min="1" max="31"')+'</div>'+field('Default duty place (optional)','place','text',st.place,'maxlength="150"')+'<div class="row">'+btn('Download Excel template','roster-template-xlsx','primary')+btn('Download CSV template','roster-template')+'</div><label>Upload roster file<input type="file" name="file" accept=".csv,.xlsx,.pdf,text/csv,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet,application/pdf"></label><details><summary>PDF page / scanned table</summary>'+field('PDF page','pdf_page','number','1','min="1" max="100"')+field('Employee rows on scanned page','pdf_rows','number','10','min="1" max="30"')+'<p class="muted">PDF is read locally. For scanned or unclear tables, align the grid and review every cell; you can enter ID and place manually.</p></details>';return '<div class="notice"><strong>Monthly roster import</strong><br>Select the roster month before downloading or uploading. CSV includes its month/year and rejects a mismatch. Use Employee ID and duty place. M = 8 AM–2 PM, E = 2 PM–8 PM, N = 8 PM–8 AM next day, G = 10 AM–7 PM, WO = Weekly Off. Review before publishing.</div>'+field('Roster month','month','month',st.month,'required')+field('Default duty place (e.g. General Ward)','place','text',st.place,'maxlength="150" placeholder="Required for working shifts"')+field('Template department filter (optional)','department','text','','maxlength="100"')+'<div class="row">'+btn('Download staff CSV template','roster-template','primary')+btn('Download blank CSV','roster-template-blank')+'</div><label>Upload CSV or roster photo<input type="file" name="file" accept=".csv,text/csv,image/jpeg,image/png,image/webp,image/*"></label><label>Or take photo with mobile camera<input type="file" name="camera" accept="image/*" capture="environment"></label><details open><summary>Photo grid only</summary><div class="form-grid">'+field('Number of employee rows','rows','number','10','min="1" max="30"')+field('First day shown','start','number','1','min="1" max="31"')+field('Number of day columns (blank = rest of month)','days','number','','min="1" max="31"')+'</div><p class="muted">Use a clear, straight photo with Employee ID and day columns. Photo recognition runs on this device; engine files may download on first use. CSV is faster and more accurate.</p></details>';}
export function departmentScope(v){const month=v.month,n=daysInMonth(month),dep=String(v.department||'');const from=v.from_day?Number(v.from_day):1,to=v.to_day?Number(v.to_day):n;if(!dep||!Number.isInteger(from)||!Number.isInteger(to)||from<1||to>n||from>to)throw Error('Select department and valid days in the month');return {department:dep,month,from:month+'-'+String(from).padStart(2,'0'),to:month+'-'+String(to).padStart(2,'0')};}
export function departmentTemplate(scope,staff,place=''){const first=Number(scope.from.slice(-2)),last=Number(scope.to.slice(-2)),days=Array.from({length:last-first+1},(_,i)=>first+i);return [[rosterTemplateTitle(scope.month)],['Department: '+scope.department+' | '+scope.from+' to '+scope.to],['Name','Emp ID','Department','Place',...days],...staff.map(m=>[m.name,m.employee_code,m.department,place,...days.map(()=> '')]),[],['M - Morning 8 AM–2 PM'],['E - Evening 2 PM–8 PM'],['N - Night 8 PM–8 AM next day'],['G - General 10 AM–7 PM'],['WO - Weekly off']];}
function showStart(s,st,h){
 st.stage='start';h.modal(st.departmentMode?'Department roster import':'Import roster · CSV / photo',form(userForm(st),'Read file'),async(v,f)=>{
  const cameraFile=f.querySelector('[name=camera]')?.files?.[0],file=cameraFile||f.querySelector('[name=file]')?.files?.[0];if(!file)throw Error(st.departmentMode?'Choose Excel, CSV or PDF':'Choose a CSV, photo or open the camera');
  if(st.departmentMode)st.scope=departmentScope(v);st.month=v.month;st.place=String(v.place||'').trim();const max=daysInMonth(st.month);
  if(st.departmentMode&&(/\.xlsx$/i.test(file.name||'')||file.type==='application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')){
   const parsed=parseRosterCsv(await readExcelRoster(file),st.month,st.place,file.name);if(!active(s,st))return false;if(!parsed.boundMonth)throw Error('Use a month-specific Excel template or save as CSV');st.rows=parsed.rows;st.place=parsed.place;st.boundMonth=parsed.boundMonth;st.hint='Excel roster confirmed for '+parsed.boundMonth;st.page=0;st.sourceKind='Excel';showReview(s,st,h);return false;
  }
  if(st.departmentMode&&(/\.pdf$/i.test(file.name||'')||file.type==='application/pdf')){
   const res=await readPdfRoster(file,st.scope,Number(v.pdf_page||1));if(!active(s,st))return false;
   st.sourceKind='PDF';st.hint='PDF page '+Number(v.pdf_page||1)+' of '+res.pages+' · check month, employee IDs, shifts and places against the original.';st.monthMismatch=!res.monthVerified;
   if(res.csv){const parsed=parseRosterCsv(res.csv,st.month,st.place);st.rows=parsed.rows;st.place=parsed.place;st.boundMonth=st.month;st.page=0;showReview(s,st,h);return false;}
   st.source=res.canvas;st.rowCount=Number(v.pdf_rows||10);st.start=Number(st.scope.from.slice(-2));st.dayCount=Number(st.scope.to.slice(-2))-st.start+1;st.points=[];
   if(!Number.isInteger(st.rowCount)||st.rowCount<1||st.rowCount>30)throw Error('Choose 1–30 employee rows per scanned page');showGrid(s,st,h);return false;
  }
  if(/\.csv$/i.test(file.name||'')||file.type==='text/csv'){
   if(file.size>1000000)throw Error('CSV must be under 1 MB');
   const parsed=parseRosterCsv(await file.text(),st.month,st.place,file.name);if(st.departmentMode&&!parsed.boundMonth)throw Error('Use the downloaded month-specific department template');st.rows=parsed.rows;st.place=parsed.place;st.boundMonth=parsed.boundMonth;st.hint=parsed.boundMonth?'CSV confirmed for '+parsed.boundMonth+'. Month cannot be changed in review.':'Confirm the selected month against the original CSV.';st.page=0;st.sourceKind='CSV';showReview(s,st,h);return false;
  }
  if(st.departmentMode)throw Error('Choose an Excel .xlsx, CSV or PDF file');
  if(!String(file.type||'').startsWith('image/')||file.size>15000000)throw Error('Choose a photo under 15 MB');
  st.rowCount=Number(v.rows);st.start=Number(v.start||1);st.dayCount=v.days?Number(v.days):max-st.start+1;
  if(!Number.isInteger(st.rowCount)||st.rowCount<1||st.rowCount>30||!Number.isInteger(st.start)||st.start<1||!Number.isInteger(st.dayCount)||st.dayCount<1||st.start+st.dayCount-1>max)throw Error('Check photo row count and day columns for the selected month');
  const bmp=await createImageBitmap(file);const scale=Math.min(1,3000/Math.max(bmp.width,bmp.height));const c=document.createElement('canvas');c.width=Math.round(bmp.width*scale);c.height=Math.round(bmp.height*scale);c.getContext('2d').drawImage(bmp,0,0,c.width,c.height);bmp.close?.();st.source=c;st.points=[];st.sourceKind='Photo';showGrid(s,st,h);return false;
 });
}
async function downloadTemplate(s,st,h,fetched,excel=false){
 const f=U.$('#modal-form');const v=f?U.values(f):{month:st.month,place:st.place};
 if(st.departmentMode){st.scope=departmentScope(v);st.month=st.scope.month;st.place=String(v.place||'').trim();const staff=[];let after='';do{const r=await departmentRpc(h.api,st.org,'template',{...st.scope,after,q:String(v.staff_query||'').trim()});if(!active(s,st))return;staff.push(...r.rows);after=r.next||'';if(staff.length>100)throw Error('More than 100 staff matched. Use the Staff ID or name filter and download smaller batches.');}while(after);if(!staff.length)throw Error('No employees in this department within your scope');const name='IN-LIST-Roster-'+st.month+'-department',rows=departmentTemplate(st.scope,staff,st.place);if(excel)U.xlsx(name,rows,{matrix:true,dates:Number(st.scope.to.slice(-2))-Number(st.scope.from.slice(-2))+1,times:false});else download(name+'.csv','\uFEFF'+csv(rows),'text/csv;charset=utf-8');toast('Department template downloaded. Fill place and shifts, then upload.');return;}
 const month=v.month||st.month,n=daysInMonth(month),place=String(v.place||'').trim(),headers=['STAFF NAME','EMP id','DUTY PLACE',...Array.from({length:n},(_,i)=>i+1)],rows=[];
 if(fetched){
  let after='';for(let page=0;page<15;page++){
   const r=await rpc(h.api,st.org,'template',{after,department:String(v.department||'').trim()});if(!active(s,st))return;
   for(const m of r.rows||[])rows.push([m.name,m.employee_code,place,...Array(n).fill('')]);
   if(!r.next)break;after=r.next;if(page===14)throw Error('Too many staff; filter by department to download a smaller template');
  }
  if(!rows.length)throw Error('No staff in your authorized roster scope');
 }else rows.push(['','',place,...Array(n).fill('')]);
 download('IN-LIST-Roster-'+month+'.csv','\uFEFF'+csv([[rosterTemplateTitle(month)],headers,...rows]),'text/csv;charset=utf-8');
 if(rows.length>100)toast('Template downloaded. Split by department or 100 employee rows per upload.');else toast('Roster template downloaded; fill shift codes in Excel and upload CSV.');
}
const prompts=['Tap the top-left of the FIRST EMPLOYEE ID cell (not the header).','Tap the top-right of the LAST DAY cell in the first employee row.','Tap the bottom-right of the last day cell in the LAST employee row.','Tap the bottom-left of the last employee ID cell.','Tap the top border between the Employee ID column and first day column.'];
function drawGrid(st){
 const canvas=U.$('#roster-photo-grid');if(!canvas||!st.source)return;const g=canvas.getContext('2d');g.clearRect(0,0,canvas.width,canvas.height);g.drawImage(st.source,0,0);g.strokeStyle='#ff2d55';g.lineWidth=Math.max(2,canvas.width/500);g.fillStyle='#ff2d55';
 if(st.points.length>=2){g.beginPath();g.moveTo(st.points[0].x,st.points[0].y);for(const p of st.points.slice(1,4))g.lineTo(p.x,p.y);if(st.points.length>=4)g.closePath();g.stroke();}
 if(st.points.length===5){try{const spec=gridSpec(st.points);g.strokeStyle='#04b26e';g.lineWidth=Math.max(1,canvas.width/900);for(let i=0;i<=st.dayCount;i++){const u=spec.idFraction+(1-spec.idFraction)*i/st.dayCount,a=spec.map(u,0),b=spec.map(u,1);g.beginPath();g.moveTo(a.x,a.y);g.lineTo(b.x,b.y);g.stroke();}for(let i=0;i<=st.rowCount;i++){const a=spec.map(0,i/st.rowCount),b=spec.map(1,i/st.rowCount);g.beginPath();g.moveTo(a.x,a.y);g.lineTo(b.x,b.y);g.stroke();}}catch{}}
 for(const [i,p] of st.points.entries()){g.fillStyle=i===4?'#04b26e':'#ff2d55';g.beginPath();g.arc(p.x,p.y,Math.max(4,canvas.width/230),0,Math.PI*2);g.fill();g.font=Math.max(12,canvas.width/65)+'px sans-serif';g.fillText(String(i+1),p.x+7,p.y-7);}
 const label=U.$('#roster-photo-prompt');if(label)label.textContent=prompts[st.points.length]||'Check the green lines align with the roster cells, then read photo.';
 const read=U.$('[data-act="roster-photo-read"]');if(read)read.disabled=st.points.length!==5||st.busy;
}
function showGrid(s,st,h){st.stage='grid';st.busy=false;
 h.modal('Photo roster · Align table', '<div class="notice" id="roster-photo-prompt"></div><p class="muted small">Select the ID column and shift grid only. Do not include the staff-name column, weekday/date headings or blank rows. Green lines must follow the printed table. Zoom to tap accurately.</p><label>Photo zoom<input type="range" min="100" max="250" value="100" id="roster-photo-zoom"></label><div class="roster-photo-scroll"><canvas id="roster-photo-grid" role="img" aria-label="Tap roster grid corners"></canvas></div><div id="roster-ocr-progress" role="status" class="muted"></div><div class="row">'+btn('Reset points','roster-photo-reset')+btn('Read photo','roster-photo-read','primary')+btn('Enter cells manually','roster-photo-manual')+btn('Choose another file','roster-import-start')+'</div>');
 const c=U.$('#roster-photo-grid');c.width=st.source.width;c.height=st.source.height;drawGrid(st);c.addEventListener('click',e=>{if(st.busy||st.points.length>=5)return;const b=c.getBoundingClientRect();st.points.push({x:(e.clientX-b.left)*c.width/b.width,y:(e.clientY-b.top)*c.height/b.height});drawGrid(st);});
 U.$('#roster-photo-zoom').oninput=e=>{c.style.width=e.target.value+'%';};
}
const reviewSize=8,previewSize=75;
function showReview(s,st,h){
 st.stage='review';const n=daysInMonth(st.month),page=st.page||0,rows=st.rows.slice(page*reviewSize,(page+1)*reviewSize);
 const timing=Object.keys(DEFAULT_TIMES).map(k=>'<div class="roster-timing"><strong>'+E(k+' · '+SHIFT_NAMES[k][1])+'</strong>'+field('Start (IST)','start_'+k,'time',st.times[k][0],'required data-roster-time="'+k+':0"')+field('End (IST)','end_'+k,'time',st.times[k][1],'required data-roster-time="'+k+':1"')+'</div>').join('');
 const grid='<div class="roster-review-scroll"><table><thead><tr><th>Employee ID</th><th>Duty place</th>'+Array.from({length:n},(_,i)=>'<th>'+E(i+1)+'</th>').join('')+'</tr></thead><tbody>'+rows.map((r,j)=>{const i=page*reviewSize+j;return '<tr><td>'+E(r.name||'Row '+(i+1))+'<input aria-label="Employee ID row '+(i+1)+'" data-roster-row="'+i+'" data-roster-field="employee_code" value="'+E(r.employee_code)+'" maxlength="60" placeholder="Exact ID"></td><td><input aria-label="Duty place row '+(i+1)+'" data-roster-row="'+i+'" data-roster-field="place" value="'+E(r.place)+'" maxlength="150" placeholder="Duty place"></td>'+r.cells.map((c,d)=>'<td class="'+(c==='?'?'roster-unclear':'')+'"><select aria-label="Row '+(i+1)+' date '+(d+1)+'" data-roster-row="'+i+'" data-roster-day="'+d+'" title="'+E(r.raw[d]||'Blank')+'">'+CODE_OPTIONS.map(([v,label])=>'<option value="'+E(v)+'" '+(c===v?'selected':'')+'>'+E(v==='?'?'?':v||'–')+'</option>').join('')+'</select></td>').join('')+'</tr>';}).join('')+'</tbody></table></div>';
 const unclear=st.rows.reduce((sum,r)=>sum+r.cells.filter(c=>c==='?').length,0);
 h.modal('Review '+st.sourceKind+' roster · '+st.month,form('<div class="notice">'+E(st.rows.length)+' employee rows. '+(st.departmentMode?E(st.scope.department+' · '+st.scope.from+' to '+st.scope.to)+'. ':'')+'Compare every cell to the original. Unclear (?) cells must be corrected or deliberately set to Blank / skip. Blank cells never erase an existing roster.'+(st.hint?'<br>'+E(st.hint):'')+'</div>'+field(st.boundMonth?'CSV roster month (from file)':'Confirm / correct roster month','review_month','month',st.month,st.boundMonth?'required readonly':'required')+(st.monthMismatch?check('I verified the selected month against the original photo','confirm_month',false,'required'):'')+(st.source?'<details><summary>Original photo (compare with the grid)</summary><div class="roster-photo-scroll"><canvas id="roster-review-photo"></canvas></div></details>':'')+timing+'<div class="row">'+field('Apply duty place to all rows','all_place','text',st.place,'maxlength="150"')+btn('Apply to all','roster-place-all')+'</div><div class="row space"><span class="muted small">Rows '+(page*reviewSize+1)+'–'+(page*reviewSize+rows.length)+' / '+st.rows.length+' · '+unclear+' unclear at last render</span><div class="row">'+(page?btn('Previous rows','roster-review-prev'):'')+(page*reviewSize+rows.length<st.rows.length?btn('Next rows','roster-review-next'):'')+'</div></div>'+grid+'<div class="row">'+(st.source?btn('Review photo grid again','roster-photo-back'):'')+btn('Start over','roster-import-start')+'</div><div id="roster-review-errors"></div>','Check staff & existing rosters'),async v=>{
  if(st.monthMismatch&&!v.confirm_month)throw Error('Verify selected duty month against the photo');
  const reviewMonth=v.review_month||st.month;if(st.boundMonth&&reviewMonth!==st.boundMonth)throw Error('CSV is for '+st.boundMonth+'. Download the correct month template.');if(reviewMonth!==st.month){const count=daysInMonth(reviewMonth);if(st.rows.some(r=>r.cells.slice(count).some(Boolean)))throw Error('New month has fewer days; clear extra duties or select correct month');st.month=reviewMonth;for(const r of st.rows){r.cells=Array.from({length:count},(_,i)=>r.cells[i]||'');r.raw=Array.from({length:count},(_,i)=>r.raw[i]||'');}}
  const result=buildEntries(st.rows,st.month,st.times),box=U.$('#roster-review-errors');if(result.errors.length){box.innerHTML='<div class="notice warning">'+result.errors.length+' cells need review.</div>'+table(['Row','Date','Issue'],result.errors.slice(0,30).map(x=>[E(x.row),E(x.date),E(x.error)]));return false;}
  if(!result.entries.length)throw Error('No duties selected');if(st.departmentMode&&result.entries.some(x=>x.date<st.scope.from||x.date>st.scope.to))throw Error('Remove duties outside the selected department template range.');
  st.entries=result.entries;st.preview=[];box.textContent='Checking exact employee IDs and existing rosters…';
  for(let i=0;i<st.entries.length;i+=500){const part=st.entries.slice(i,i+500),r=await importRpc(h.api,st,'preview',{rows:part});if(!active(s,st))return false;for(const x of r.rows||[])st.preview.push({...x,entry:part[x.index-1]});}
  if(st.preview.length!==st.entries.length)throw Error('Incomplete validation response; retry');
  st.previewPage=0;showPreview(s,st,h);return false;
 });
 const pc=U.$('#roster-review-photo');if(pc&&st.source){pc.width=st.source.width;pc.height=st.source.height;pc.getContext('2d').drawImage(st.source,0,0);}
 const f=U.$('#modal-form');const sync=e=>{
  const el=e.target,d=el.dataset;if(d.rosterTime){const [k,i]=d.rosterTime.split(':');st.times[k][Number(i)]=el.value;}
  if(d.rosterRow!==undefined&&d.rosterField){st.rows[Number(d.rosterRow)][d.rosterField]=el.value;}
  if(d.rosterRow!==undefined&&d.rosterDay!==undefined){st.rows[Number(d.rosterRow)].cells[Number(d.rosterDay)]=el.value;el.parentElement.classList.toggle('roster-unclear',el.value==='?');}
 };f?.addEventListener('input',sync);f?.addEventListener('change',sync);
}
function groupBatches(entries){const groups=new Map();for(const x of entries){if(!groups.has(x.employee_code))groups.set(x.employee_code,[]);groups.get(x.employee_code).push(x);}const batches=[];let b=[];for(const g of groups.values()){if(b.length+g.length>200){batches.push(b);b=[];}b.push(...g);}if(b.length)batches.push(b);return batches;}
function showPreview(s,st,h){st.stage='preview';const bad=st.preview.filter(r=>!r.ok),existing=st.preview.filter(r=>r.ok&&r.existing),ready=st.preview.filter(r=>r.ok&&!r.existing),page=st.previewPage,rows=st.preview.slice(page*previewSize,(page+1)*previewSize);
 h.modal('Confirm roster · '+st.month,form('<div class="notice"><strong>'+ready.length+' new · '+existing.length+' existing · '+bad.length+' invalid</strong><br>Review the matched staff names and dates. Existing rosters are skipped unless you explicitly allow replacement. No attendance punch will be edited. Approved Shift Swap entries can be changed only by the Owner or authorized Developer.</div>'+table(['Employee ID / name','Duty date','Shift','Place','Validation'],rows.map(r=>[E(r.entry.employee_code)+(r.name?'<div class="muted small">'+E(r.name)+'</div>':''),E(r.entry.date),E(r.shift_name||r.entry.code),E(r.entry.shift_blocks.map(x=>x.place).join(' / ')||'—'),r.ok?r.existing?'<span class="pill amber">Existing</span>':'<span class="pill green">New</span>':'<span class="pill red">'+E(r.error)+'</span>']))+'<div class="row space"><span class="muted small">Showing '+(page*previewSize+1)+'–'+(page*previewSize+rows.length)+' / '+st.preview.length+'</span><div class="row">'+(page?btn('Previous','roster-preview-prev'):'')+(page*previewSize+rows.length<st.preview.length?btn('Next','roster-preview-next'):'')+btn('Edit review','roster-review-back')+'</div></div>'+check('Replace existing rosters (preserve original in audit)','replace_existing',st.replace||false)+check('Publish to employee calendars (uncheck to save drafts)','published',st.published!==false)+check('I have checked all employee IDs, dates, shift times and duty places','confirmed',false,'required')+'<div id="roster-save-status" role="status" class="muted"></div>','Save reviewed roster'),async v=>{
  if(st.saving)return false;if(bad.length)throw Error('Fix invalid employee IDs or dates before publishing');if(!v.confirmed)throw Error('Confirm reviewed roster first');
  const eligible=st.preview.filter(r=>r.ok&&(!r.existing||v.replace_existing)).map(r=>({...r.entry,expected_version:r.version||null}));
  if(!eligible.length)throw Error('No new rosters; existing rows will be skipped');
  st.saving=true;let saved=0;const box=U.$('#roster-save-status');
  try{
   for(const rows of groupBatches(eligible)){if(box)box.textContent='Saved '+saved+' / '+eligible.length+' dates…';const res=await importRpc(h.api,st,'save',{rows,replace_existing:!!v.replace_existing,published:!!v.published,confirmed:true});saved+=res.saved;}
   clearRosterImport(s);toast(saved+' roster dates '+(v.published?'published':'saved as draft'));return true;
  }catch(e){if(box)box.textContent=saved+' dates already saved; remaining batch not saved. Return to review and recheck before retrying.';throw Error(saved+' dates saved. '+e.message);}finally{st.saving=false;}
 });
 const f=U.$('#modal-form');f?.addEventListener('change',e=>{if(e.target.name==='replace_existing')st.replace=e.target.checked;if(e.target.name==='published')st.published=e.target.checked;});
}
export async function rosterImportAction(act,s,h){
 const cmd=act.split(':')[0];if(!['department-roster-import','roster-import','roster-import-start','roster-template','roster-template-xlsx','roster-template-blank','roster-photo-reset','roster-photo-read','roster-photo-manual','roster-review-prev','roster-review-next','roster-place-all','roster-photo-back','roster-review-back','roster-preview-prev','roster-preview-next'].includes(cmd))return false;
 if(!canRosterImport(s))throw Error('Advanced roster management permission required');
 if(cmd==='department-roster-import'||cmd==='roster-import'||cmd==='roster-import-start'){
  const departmentMode=cmd==='department-roster-import'||cmd==='roster-import-start'&&s.dataState.rosterImport?.departmentMode;
  if(departmentMode&&!canDepartmentRosterImport(s))throw Error('Developer department roster import permission required');
  const org=s.org,actor=s.data.me.id;let departments=[];if(departmentMode){const r=await departmentRpc(h.api,org,'departments');if(s.org!==org||s.data.me.id!==actor)return true;departments=r.departments||[];}
  clearRosterImport(s);const st={org,actor,month:today().slice(0,7),place:'',times:copyTimes(),page:0,published:true,departmentMode,departments};s.dataState.rosterImport=st;showStart(s,st,h);return true;
 }
 const st=s.dataState.rosterImport;if(!st||!active(s,st)||st.saving)return true;if(st.departmentMode&&!canDepartmentRosterImport(s))throw Error('Department import permission required');
 if(cmd==='roster-template'||cmd==='roster-template-xlsx'||cmd==='roster-template-blank'){await downloadTemplate(s,st,h,cmd!=='roster-template-blank',cmd==='roster-template-xlsx');return true;}
 if(cmd==='roster-photo-reset'){if(!st.busy){st.points=[];drawGrid(st);}return true;}
 if(cmd==='roster-photo-manual'){if(st.busy)return true;st.rows=photoRows(Array(st.rowCount).fill(''),Array.from({length:st.rowCount},()=>Array(st.dayCount).fill('?')),st.month,st.start,st.place);st.page=0;showReview(s,st,h);return true;}
 if(cmd==='roster-photo-read'){
  if(st.busy||st.points.length!==5)return true;gridSpec(st.points);st.busy=true;drawGrid(st);
  try{const res=await readRosterPhoto(st.source,st.points,st.rowCount,st.dayCount,msg=>{if(active(s,st)){const el=U.$('#roster-ocr-progress');if(el)el.textContent=msg;}},()=>active(s,st));
   if(!active(s,st))return true;const hint=detectRosterTitle(res.heading);if(!st.place&&hint.place)st.place=hint.place;
   st.monthMismatch=st.departmentMode&&st.sourceKind==='PDF'?st.monthMismatch||!!(hint.month&&hint.month!==st.month):!!(hint.month&&hint.month!==st.month);st.hint=st.monthMismatch?'Photo may show '+hint.month+', but selected month is '+st.month+'. If different, start over with the correct month.':hint.month?'OCR title suggests '+hint.month+(hint.place?' · '+hint.place:'')+'. Confirm against photo.':'Verify month and duty place against the photo.';
   st.rows=photoRows(res.ids,res.values,st.month,st.start,st.place);st.page=0;showReview(s,st,h);
  }catch(err){if(active(s,st))throw err;}finally{st.busy=false;if(active(s,st)&&st.stage==='grid')drawGrid(st);}return true;
 }
 if(cmd==='roster-photo-back'){showGrid(s,st,h);return true;}
 if(cmd==='roster-review-prev'){st.page=Math.max(0,st.page-1);showReview(s,st,h);return true;}
 if(cmd==='roster-review-next'){st.page=Math.min(Math.ceil(st.rows.length/reviewSize)-1,st.page+1);showReview(s,st,h);return true;}
 if(cmd==='roster-place-all'){const place=U.$('[name=all_place]')?.value?.trim();if(!place)throw Error('Enter a duty place');st.place=place;st.rows.forEach(r=>r.place=place);showReview(s,st,h);return true;}
 if(cmd==='roster-review-back'){showReview(s,st,h);return true;}
 if(cmd==='roster-preview-prev'){st.previewPage=Math.max(0,st.previewPage-1);showPreview(s,st,h);return true;}
 if(cmd==='roster-preview-next'){st.previewPage=Math.min(Math.ceil(st.preview.length/previewSize)-1,st.previewPage+1);showPreview(s,st,h);return true;}
 return true;
}
