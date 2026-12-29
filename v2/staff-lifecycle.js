import * as U from './ui.js';
import {hrEnabled} from './hr-extensions.js';
const {E,btn,card,field,select,check,textarea,form,table,pill,today,money}=U;
const onItems={identity:'Identity documents verified',address:'Address / contact documents',qualification:'Qualification / experience documents',bank:'Bank details checked',tax:'Tax / statutory documents checked',orientation:'Induction / orientation completed',policy:'Company policies received',biometric:'Attendance / biometric setup checked'};
const exItems={notice:'Notice / resignation reviewed',handover:'Work and duties handed over',assets:'Company property returned',documents:'Exit documents prepared',accounts:'Accounts clearance',relieving:'Relieving / experience letter recorded'};
const settlementLabels={not_started:'Not started',estimate:'Manual estimate',reviewed:'Reviewed (no payment)',recorded_externally:'Externally recorded (not paid by IN-LIST)'};
const rx=(api,org,dev,action,data={})=>api.rpc('staff_lifecycle',{p_org:org,p_action:action,p_data:{...data,developer:dev}});
const auditReason=()=>textarea('Audit reason','reason','','required minlength="3" maxlength="500"');
const action=(cmd,st,id='')=>[cmd,st.org,id].filter(Boolean).join(':');
const checklist=(map,vals={})=>Object.entries(map).map(([k,label])=>check(label,'ck_'+k,vals[k]===true)).join('');
const checks=(map,v)=>Object.fromEntries(Object.keys(map).map(k=>[k,v['ck_'+k]===true]));
const mask=v=>v===null||v===undefined?'Not available to this account':v===true?'Configured':v===false?'Not set':U.title(v);
export function lifecycleVisible(s){
 if(s.org===null)return !s.data?.regional;
 const a=s.data?.me,o=s.data?.org;
 return !!s.org&&hrEnabled(s,'staff_lifecycle')&&!!a&&!a.suspended&&['owner','admin','hr'].includes(a.role)&&!(a.developer_blocked_features||[]).includes('employees')&&(a.role==='owner'||(a.developer_management_permissions??o?.role_permissions?.[a.role]??[]).includes('employees'));
}
export function lifecycleCard(s,org=s.org){if(!lifecycleVisible(s)||!org)return '';return card('Employee Onboarding & Exit Center','<p class="muted">Track joining, document checklist, salary and appointment readiness, exit clearance, manual final settlement and safe reporting-manager handovers.</p>','half',btn('Open lifecycle center','lifecycle-open:'+org,'primary'));}
function context(s,h,oid){
 const dev=s.org===null;
 if(!lifecycleVisible(s)||!oid||(!dev&&oid!==s.org))throw Error('Employee management access required');
 const pin=s.dataState.lifecycle;
 if(pin&&pin.org===oid&&pin.dev===dev&&pin.actor===s.data?.me?.id)return pin;
 return s.dataState.lifecycle={org:oid,dev,actor:s.data?.me?.id,q:'',status:'all',after:'',rows:[]};
}
const still=(s,st)=>s.dataState.lifecycle===st&&(st.dev?s.org===null&&!s.data?.regional:s.org===st.org&&s.data?.me?.id===st.actor&&lifecycleVisible(s));
const ensure=(s,st)=>{if(!still(s,st))throw Error('Workspace changed; reopen lifecycle center');};
function listHTML(st){return table(['Staff','Joining','Checklist','Exit date','Action'],st.rows.map(m=>[E(m.employee_code+' · '+m.name)+'<br><small>'+E(m.department||'—')+' · '+E(m.role)+' · '+E(m.branch||'Unassigned')+'</small>',E(m.joining_date||'Not set'),E(m.processed||0)+' / 8',E(m.exit_date||'—')+'<br>'+pill(m.enabled&&!m.suspended?'Active':'Inactive'),btn('Open',action('lifecycle-detail',st,m.id),'primary')]),'No matching staff.')+ '<div class="row">'+(st.rows.length===50?btn('Next 50',action('lifecycle-next',st)):'')+(st.after?btn('First page',action('lifecycle-open',st)):'')+'</div>';}
async function list(s,h,st,q='',status='all',after=''){
 const r=await rx(h.api,st.org,st.dev,'list',{q,status,after});
 ensure(s,st);Object.assign(st,{q,status,after,rows:r.rows||[]});
 const box=U.$('#lifecycle-results');if(box)box.innerHTML=listHTML(st);
}
async function showList(s,h,st){
 st.after='';
 h.modal('Employee Onboarding & Exit Center',form('<div class="notice">Tracking only. This center will not deactivate users, delete records, generate or publish payroll, issue appointment letters, or make payments. Existing salary, attendance and appointments remain in their current modules.</div>'+field('Search employee ID, name or department','q','search',st.q,'maxlength="100"')+select('Filter','status',[['all','All staff'],['active','Active'],['inactive','Inactive'],['exit','Exit record started'],['onboarding','Onboarding incomplete']],st.status)+'<div id="lifecycle-results">Loading…</div>','Search staff'),async v=>{await list(s,h,st,v.q,v.status);return false;});
 await list(s,h,st,st.q,st.status);
}
const settlementSummary=(r)=>{const p=r.settlement||{};return '<p>'+E(settlementLabels[p.state]||settlementLabels.not_started)+'</p>'+(r.can_pay&&p.net_estimate!==undefined?'<p><strong>Manual balance: '+E(money(p.net_estimate))+'</strong><br><small>Earnings + other dues − deductions. Not an IN-LIST payment or payroll calculation.</small></p>':'');};
function detailHtml(st,r){const m=r.member,d=r.documents;
 return '<div class="notice"><strong>'+E(m.employee_code+' · '+m.name)+'</strong><br>'+E(m.department||'—')+' · '+E(m.designation||m.role)+' · '+pill(m.enabled&&!m.suspended?'Active':'Inactive')+'<br>Scope: '+(st.dev?'Master Developer company':'Company staff management')+'</div>'+
 '<h3>Onboarding checklist</h3><p>Actual joining date: <strong>'+E(r.joining_date||'Not set')+'</strong> '+E(r.canonical_joining?'(Leave Center)':r.joining_date?'(existing staff profile)':'')+'</p>'+
 (r.can_join&&!r.joining_date?btn('Record joining date',action('lifecycle-join',st,m.id),'primary'):'')+
 '<p class="muted small">Existing joining dates are not replaced here. Use Leave Center for an authorized correction.</p>'+
 table(['Readiness','Status'],[[E('Document uploads'),E(d?d.approved+' approved · '+d.pending+' pending':'Restricted')],[E('Salary setup'),E(mask(r.salary_setup))],[E('Appointment letter'),E(mask(r.appointment_state))],...Object.entries(onItems).map(([k,label])=>[E(label),pill(r.onboarding?.[k]?'Checked':'Pending')])])+
 btn('Update onboarding checklist',action('lifecycle-onboard',st,m.id))+
 '<h3>Exit and clearance</h3><p>Exit date: <strong>'+E(r.exit_date||'Not recorded')+'</strong><br>'+E(r.exit_reason||'—')+'</p>'+
 table(['Clearance','Status'],Object.entries(exItems).map(([k,label])=>[E(label),pill(r.exit_checklist?.[k]?'Checked':'Pending')]))+
 btn('Record / update exit',action('lifecycle-exit',st,m.id),'primary')+
 '<h3>Final settlement tracking</h3>'+settlementSummary(r)+(r.can_pay?btn('Manual settlement record',action('lifecycle-settlement',st,m.id)):'<p class="muted">Payroll management permission required to view or edit financial amounts.</p>')+
 (m.role!=='employee'?'<h3>Reporting handover</h3><p>'+E(m.reports||0)+' visible active direct reports. Reassign only with a separate preview and confirmation. Pending historical requests are unchanged.</p>'+btn('Preview reporting reassignment',action('lifecycle-manager',st,m.id)):'')+
 '<div class="row">'+btn('Back to staff',action('lifecycle-open',st))+'</div>';
}
async function detail(s,h,st,mid){const r=await rx(h.api,st.org,st.dev,'get',{member_id:mid});ensure(s,st);h.modal('Employee lifecycle · '+r.member.name,detailHtml(st,r));}
async function edit(s,h,st,mid,op){
 const r=await rx(h.api,st.org,st.dev,'get',{member_id:mid});ensure(s,st);
 const m=r.member,base={member_id:mid,version:r.version};
 let html,title;
 if(op==='join'){
  if(!r.can_join||r.joining_date)throw Error('Joining date is already set or permission is restricted');
  title='Record actual joining date';html='<div class="notice">This records the single actual joining date used by Leave Center. It may affect future leave entitlement calculations. Existing joining dates cannot be overwritten here.</div>'+field('Actual joining date','joining_date','date','','required max="'+today()+'"')+check('I verified the actual employment joining date','confirmed',false,'required');
 }else if(op==='onboard'){
  title='Onboarding checklist';html='<div class="notice">Tick only items you verified outside or inside IN-LIST. Checks do not upload documents or change salary/appointment records.</div><div class="feature-grid">'+checklist(onItems,r.onboarding)+'</div>'+textarea('Note (optional)','note',r.onboarding_note||'','maxlength="1000"');
 }else if(op==='exit'){
  title='Exit clearance record';html='<div class="notice warning">This is an HR record only. It does not end employment, disable access, modify employment status, or change attendance or payroll.</div>'+field('Last working / exit date','exit_date','date',r.exit_date||today(),'required')+textarea('Exit reason','exit_reason',r.exit_reason||'','required minlength="3" maxlength="500"')+'<div class="feature-grid">'+checklist(exItems,r.exit_checklist)+'</div>';
 }else{
  if(!r.can_pay)throw Error('Payroll management permission required');if(!r.exit_date)throw Error('Record exit date first');
  title='Manual final settlement record';const p=r.settlement||{};
  html='<div class="notice warning">Manual HR estimate or reference only. Enter independently verified amounts, not an automatic full-and-final calculation. No salary/payslip is published, no ledger or payment is created. Use external records to verify a recorded settlement.</div>'+field('Earnings due (₹)','earnings','number',p.earnings??0,'required min="0" max="100000000" step="0.01"')+field('Other dues (₹)','other_due','number',p.other_due??0,'required min="0" max="100000000" step="0.01"')+field('Total deductions (₹)','deductions','number',p.deductions??0,'required min="0" max="100000000" step="0.01"')+select('State','state',[['estimate','Manual estimate'],['reviewed','Reviewed (not paid)'],['recorded_externally','Recorded externally (reference required)']],p.state==='not_started'?'estimate':p.state||'estimate')+textarea('External reference / note','reference',p.reference||'','maxlength="500"')+check('I confirm this is a manual record, not a payroll or payment instruction','confirmed',false,'required');
 }
 h.modal(title+' · '+m.name,form(html+auditReason(),'Save audited record'),async v=>{
  ensure(s,st);const d={...base,...v};
  if(op==='onboard')d.checklist=checks(onItems,v);if(op==='exit')d.checklist=checks(exItems,v);
  await rx(h.api,st.org,st.dev,op,d);await detail(s,h,st,mid);return false;
 });
}
async function managerList(s,h,st,from,q='',after=''){
 const res=await rx(h.api,st.org,st.dev,'manager_choices',{from_id:from,q,after});ensure(s,st);
 st.manager={from,q,after,rows:res.rows||[]};const box=U.$('#lifecycle-manager-results');if(box)box.innerHTML=table(['New manager','Branch','Action'],st.manager.rows.map(m=>[E(m.employee_code+' · '+m.name)+'<br><small>'+E(m.role)+'</small>',E(m.branch||'—'),btn('Preview reassignment',action('lifecycle-manager-preview',st,from+':'+m.id),'primary')]),'No active matching managers.')+(st.manager.rows.length===50?btn('Next 50',action('lifecycle-manager-next',st)):'');
}
async function showManager(s,h,st,from){
 const r=await rx(h.api,st.org,st.dev,'get',{member_id:from});ensure(s,st);
 if(r.member.role==='employee')throw Error('Select a reporting manager');
 h.modal('Reporting handover · '+r.member.name,form('<div class="notice">Choose an active replacement manager. Only eligible direct reports in your authorization scope will be selected. Developer-locked, inactive, incompatible branches and circular relationships are skipped. No historical approval records are changed.</div>'+field('Search new manager ID or name','q','search','','maxlength="100"')+'<div id="lifecycle-manager-results">Loading…</div>','Find manager'),async v=>{await managerList(s,h,st,from,v.q);return false;});
 await managerList(s,h,st,from);
}
async function previewManager(s,h,st,from,to){
 const p=await rx(h.api,st.org,st.dev,'manager_preview',{from_id:from,to_id:to});ensure(s,st);
 h.modal('Confirm reporting reassignment',form('<div class="notice warning"><strong>'+E(p.source.employee_code+' · '+p.source.name)+' → '+E(p.destination.employee_code+' · '+p.destination.name)+'</strong><br>'+E(p.count)+' employees in this batch. '+E(p.blocked)+' visible reports skipped. '+E(p.more)+' more eligible after this batch (repeat preview if needed). No membership, payroll, attendance, or previous approval records change.</div>'+table(['Selected employee','Role'],(p.rows||[]).map(m=>[E(m.employee_code+' · '+m.name),E(m.role)]),'No eligible reports.')+(p.count?auditReason()+check('I reviewed this exact list and confirm changing these reporting managers','confirmed',false,'required'):'<p class="muted">Nothing will be changed.</p>')+btn('Choose again',action('lifecycle-manager',st,from)),'Apply reviewed reassignment'),async v=>{
  if(!p.count||!v.confirmed)throw Error('Explicit confirmation required');
  ensure(s,st);const res=await rx(h.api,st.org,st.dev,'manager_apply',{from_id:from,to_id:to,version:p.version,reason:v.reason,confirmed:true});
  h.modal('Reporting handover complete','<div class="notice"><strong>'+E(res.count)+' reporting managers updated.</strong> '+E(res.blocked)+' visible reports skipped; '+E(res.more)+' more eligible remain. Historical records unchanged.</div>'+btn('Review remaining reports',action('lifecycle-manager',st,from))+btn('Back to staff',action('lifecycle-open',st)));return false;
 });
}
export async function lifecycleAction(act,s,h){
 const [cmd,oid,...rest]=act.split(':');const cmds=['lifecycle-open','lifecycle-next','lifecycle-detail','lifecycle-join','lifecycle-onboard','lifecycle-exit','lifecycle-settlement','lifecycle-manager','lifecycle-manager-next','lifecycle-manager-preview'];
 if(!cmds.includes(cmd))return false;const st=context(s,h,oid||s.org),mid=rest[0];
 if(cmd==='lifecycle-open'){await showList(s,h,st);return true;}
 if(cmd==='lifecycle-next'){await list(s,h,st,st.q,st.status,st.rows.at(-1)?.employee_code||'');return true;}
 if(cmd==='lifecycle-detail'){await detail(s,h,st,mid);return true;}
 if(cmd==='lifecycle-manager'){await showManager(s,h,st,mid);return true;}
 if(cmd==='lifecycle-manager-next'){const m=st.manager;if(!m)throw Error('Open reporting handover first');await managerList(s,h,st,m.from,m.q,m.rows.at(-1)?.employee_code||'');return true;}
 if(cmd==='lifecycle-manager-preview'){await previewManager(s,h,st,mid,rest[1]);return true;}
 await edit(s,h,st,mid,cmd.slice('lifecycle-'.length));return true;
}
