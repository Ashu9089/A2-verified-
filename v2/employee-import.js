import * as U from './ui.js';
const {E,field,check,form,table,pill,toast,btn}=U;
export const COLUMNS=['name','email','employee_code','role','branch_code','department','designation'];
const required=COLUMNS.slice(0,5);
const NOTES={
 invalid_name:'Enter a name (1–100 characters).',invalid_email:'Enter a unique valid email (up to 254 characters).',
 invalid_code:'Enter the exact eSSL employee ID (1–60 characters; keep leading zeros).',
 invalid_role:'Role not allowed. Check company role permissions.',branch_invalid_or_denied:'Invalid or unauthorized branch code.',
 department_too_long:'Department exceeds 100 characters.',designation_too_long:'Designation exceeds 100 characters.',
 csv_duplicate_code:'Employee ID repeats among selected CSV rows.',csv_duplicate_email:'Email repeats among selected CSV rows.',
 already_exists:'Same account already exists; keep the original invitation/account.',
 existing_pair_check_name:'ID and email already exist. Name differs; confirm identity with Owner/HR before making any change.',
 existing_code_conflict:'This employee ID is already used in this company. Check the original employee; do not invent a new biometric ID.',
 existing_email_conflict:'This email is already used in this company. Confirm the correct employee/email.',
 shape:'Column count differs from the header. Correct the source CSV and upload again, or explicitly exclude this row.'
};
// RFC-style quoted commas/newlines and doubled quote support; preserve physical CSV line
// numbers and the exact text of employee codes, including leading zeros.
export function parseEmployeeCsv(text){
 const src=String(text).replace(/^\uFEFF/,'').replace(/\r\n/g,'\n').replace(/\r/g,'\n');
 let records=[],cells=[],cell='',quoted=false,closed=false,line=1,start=1;
 const flushCell=()=>{cells.push(cell);cell='';closed=false;};
 const flushRow=()=>{flushCell();if(cells.some(x=>x.trim()))records.push({line:start,cells});cells=[];start=line+1;};
 for(let i=0;i<src.length;i++){
  const c=src[i];
  if(quoted){if(c==='"'){if(src[i+1]==='"'){cell+='"';i++;}else{quoted=false;closed=true;}}else{cell+=c;if(c==='\n')line++;}continue;}
  if(c===','){flushCell();continue;}
  if(c==='\n'){flushRow();line++;continue;}
  if(closed){if(c===' '||c==='\t')continue;throw Error('Invalid text after closing quote at CSV line '+line);}
  if(c==='"'){if(cell.trim()!=='')throw Error('Unexpected quotation mark at CSV line '+line);cell='';quoted=true;continue;}
  cell+=c;
 }
 if(quoted)throw Error('Unclosed CSV quote starting near row '+start);
 if(cell||closed||cells.length)flushRow();
 if(!records.length)throw Error('CSV is empty');
 const hdr=records.shift().cells.map(x=>x.trim().toLowerCase());
 if(new Set(hdr).size!==hdr.length)throw Error('CSV has duplicate column headers');
 if(required.some(x=>!hdr.includes(x)))throw Error('Required columns: '+required.join(', '));
 if(!records.length||records.length>100)throw Error('Import 1–100 employee rows per CSV');
 return records.map((r,i)=>({key:i,line:r.line,include:true,shape:r.cells.length!==hdr.length,values:Object.fromEntries(COLUMNS.map(k=>[k,(r.cells[hdr.indexOf(k)]??'').trim()])),status:'unreviewed',issues:[]}));
}
const selected=rows=>rows.filter(r=>r.include);
function normalized(r){return Object.fromEntries(COLUMNS.map(k=>[k,String(r.values[k]??'').trim()]));}
export function applyPreview(rows,preview,initial=false){
 const active=selected(rows);
 if(!Array.isArray(preview?.rows)||preview.rows.length!==active.length||preview.rows.some((x,i)=>x.index!==i+1))throw Error('Incomplete preview; retry before importing');
 for(const r of rows){r.status=r.include?'unreviewed':'excluded';if(!r.include)r.issues=[];}
 preview.rows.forEach((x,i)=>{
  const r=active[i];r.status=x.status;r.issues=(x.issues||[]).slice();
  if(r.shape){r.status='error';r.issues.push('shape');}
  if(initial&&r.status==='existing')r.include=false;
 });
 return rows;
}
function rowCard(r){
 const status=r.include?r.status:r.status==='existing'?'existing':'excluded';
 const label=status==='ready'?'Ready':status==='existing'?'Existing account':status==='excluded'?'Excluded':status==='error'?'Needs correction':'Check again';
 const issues=r.issues.map(x=>NOTES[x]||'Check this row.').map(x=>'<div>'+E(x)+'</div>').join('');
 return '<section class="card" style="margin:8px 0"><div class="row space"><strong>CSV row '+E(r.line)+' · '+E(r.values.employee_code||'Missing ID')+' · '+E(r.values.name||'Missing name')+'</strong>'+pill(label)+'</div>'+
 check('Include this row','include_'+r.key,r.include)+
 (issues?'<div class="notice '+(status==='error'?'warning':'')+'">'+issues+'</div>':'')+
 '<details '+(status==='error'?'open':'')+'><summary>Review / correct fields</summary><div class="form-grid">'+
 COLUMNS.map(k=>field({name:'Name',email:'Email',employee_code:'Employee ID (text)',role:'Role',branch_code:'Branch code',department:'Department',designation:'Designation'}[k],k+'_'+r.key,'text',r.values[k],'autocomplete="off"')).join('')+'</div></details></section>';
}
function readRows(rows,values){
 for(const r of rows){r.include=!!values['include_'+r.key];for(const k of COLUMNS)r.values[k]=String(values[k+'_'+r.key]??'').trim();}
}
function checkScope(s,org){if(s.org!==org||!org)throw Error('Workspace changed. Open Employee Import again.');}
async function rpc(s,h,st,mode){checkScope(s,st.org);const result=await h.api.rpc('employee_import',{p_org:st.org,p_mode:mode,p_rows:selected(st.rows).map(normalized)});checkScope(s,st.org);return result;}
const closed=f=>f?.isConnected===false||f?.closest?.('dialog')?.open===false;
function capacityNote(st){const a=selected(st.rows).length;return '<p class="muted">Selected: '+a+' / '+st.rows.length+' · Available staff slots: '+E(st.remaining??'—')+(st.branches?.length?' · Allowed branch codes: '+E(st.branches.join(', ')):'')+'</p>';}
function renderReview(s,h,st){
 h.modal('Employee CSV · Review all rows',form('<div class="notice">No invitations created yet. Correct rows or uncheck rows you do not want to import. Existing accounts are automatically unchecked on the first preview; never change an employee code merely to avoid a duplicate. Use the real biometric ID.</div>'+capacityNote(st)+
 (st.message?'<div class="notice warning">'+E(st.message)+'</div>':'')+
 st.rows.map(rowCard).join('')+'<p class="muted">The next screen verifies selected rows again before asking for final confirmation.</p>','Validate selected rows'),async(v,f)=>{
  readRows(st.rows,v);
  if(!selected(st.rows).length){st.message='Select at least one new row.';renderReview(s,h,st);return false;}
  const result=await rpc(s,h,st,'preview');if(closed(f))return false;applyPreview(st.rows,result);st.remaining=result.remaining;
  const active=selected(st.rows);
  if(active.some(x=>x.status!=='ready')||active.length>result.remaining){st.message=active.length>result.remaining?'Not enough staff slots. Reduce selection or request a higher limit.':'Fix or exclude rows marked Needs correction / Existing account.';renderReview(s,h,st);return false;}
  st.message='';renderConfirm(s,h,st);return false;
 });
}
function renderConfirm(s,h,st){
 const active=selected(st.rows),excluded=st.rows.length-active.length;
 h.modal('Confirm '+active.length+' new employee invitation(s)',form('<div class="notice"><p>'+active.length+' new staff records will be created. '+excluded+' CSV rows will be excluded. Existing accounts, attendance, roster and payroll are not changed. No automatic email is sent.</p></div>'+table(['CSV row','Employee ID','Name','Email','Role','Branch'],active.map(r=>[E(r.line),E(r.values.employee_code),E(r.values.name),E(r.values.email),E(r.values.role),E(r.values.branch_code)]))+
 check('I checked the employee IDs against the biometric machine and confirm this exact selection','confirmed',false,'required')+btn('Back to correction','employee-import-back'),'Import confirmed rows'),async(v,f)=>{
  if(!v.confirmed)throw Error('Confirm selected employee records first');
  const result=await rpc(s,h,st,'commit');if(closed(f))return false;
  if(result.needs_review){if(result.rows)applyPreview(st.rows,result);st.remaining=result.remaining??st.remaining;st.message=result.reason||'Directory or capacity changed. Nothing was imported. Validate again.';renderReview(s,h,st);return false;}
  if(result.imported!==active.length)throw Error('Unexpected import result. Refresh employee directory before retrying.');
  delete s.dataState.employeeImport;toast(result.imported+' new staff invitations created. '+excluded+' rows excluded.');return true;
 });
}
export async function employeeImportAction(act,s,h){
 if(act==='employee-import-back'){const st=s.dataState.employeeImport;if(!st)throw Error('Open Employee Import first');checkScope(s,st.org);renderReview(s,h,st);return true;}
 if(act!=='member-import')return false;
 if(!s.org)throw Error('Open company Employee Management first');
 const org=s.org;
 h.modal('Import employees from CSV',form('<div class="notice">Preview before importing. Required columns: '+required.join(', ')+'. Optional: department, designation. Up to 100 rows. Keep employee codes as text in Excel so leading zeros are not lost. For Main Branch use MAIN.</div><label>CSV file<input type="file" name="staff_csv" accept=".csv,text/csv" required></label>','Preview CSV'),async(v,f)=>{
  checkScope(s,org);const file=f.querySelector('[name=staff_csv]').files[0];if(!file||file.size>500000)throw Error('Choose a CSV under 500 KB');
  const st={org,rows:parseEmployeeCsv(await file.text()),message:'',branches:(s.data?.branches||[]).filter(b=>s.data?.me?.role==='owner'||b.id===s.data?.me?.branch_id).map(b=>b.code)};
  const result=await rpc(s,h,st,'preview');if(closed(f))return false;applyPreview(st.rows,result,true);st.remaining=result.remaining;s.dataState.employeeImport=st;renderReview(s,h,st);return false;
 });return true;
}
export function clearEmployeeImport(s){if(s?.dataState)delete s.dataState.employeeImport;}
