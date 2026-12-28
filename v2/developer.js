import {staffTrashAction} from './staff-trash.js';
import {regionalAllows} from './regional.js';
import * as U from './ui.js';
const {E,btn,field,select,textarea,check,pill,table,form,fmt,title,today,time}=U;
export const lockLabel=k=>({enabled:'Account status',branch_id:'Branch',manager_id:'Reporting manager',org_type:'Organization type',lat:'Latitude',lng:'Longitude',radius_m:'Attendance radius',ot_min:'Minimum overtime',ot_max_dates:'Maximum OT dates',ot_reporting:'OT reporting approval',handover_required:'Leave handover',owner_request_email:'Owner email copies',employee_calendar_features:'Employee calendar access',half_day_enabled:'Half-day rules',half_day_min_pct:'Half-day minimum %',full_day_min_pct:'Full-day minimum %',half_day_from:'Half-day effective date',approval_pdf_enabled:'Approval PDF',role_permissions:'Role permissions',edit_days:'Attendance edit window'}[k]||title(k));
export const isLocked=(object,k)=>(object?.developer_locked_fields||[]).includes(k);
export const lockTag=(obj,k)=>isLocked(obj,k)?' 🔒':'';
export const lockAttr=(obj,k)=>isLocked(obj,k)?'readonly aria-readonly="true"':'';
export const lockedNotice=obj=>obj?.developer_locked_fields?.length?'<div class="notice dev-lock-notice">🔒 Locked by developer: '+E(obj.developer_locked_fields.map(lockLabel).join(', '))+'</div>':'';
const locks=(keys,obj,readOnly=false)=>'<details class="dev-lock-panel" open><summary>🔒 Field access controls <span>'+E((obj.developer_locked_fields||[]).length)+' locked</span></summary><p class="muted">Checked fields can only be edited by an authorized developer. Changes are enforced by Supabase, including employee profile approvals. '+(readOnly?'Only Master Developer may change locks.':'')+'</p><div class="feature-grid">'+keys.map(k=>check(lockLabel(k),'lock_'+k,isLocked(obj,k),readOnly?'disabled':'')).join('')+'</div></details>';
const reason=()=>textarea('Audit reason','reason','','required minlength="3" maxlength="1000"');
const lockValues=(v,keys)=>keys.filter(k=>v['lock_'+k]);
const actions=(...x)=>'<div class="row wrap">'+x.join('')+'</div>';
const details=(rows)=>'<div class="dev-detail-grid">'+rows.map(([k,v])=>'<div><small>'+E(k)+'</small><strong>'+E(v??'—')+'</strong></div>').join('')+'</div>';
const rpc=(api,org,action,data={})=>api.rpc('developer_manage',{p_org:org,p_action:action,p_data:data});
const attendanceRpc=(api,org,action,data={})=>api.rpc('developer_attendance',{p_org:org,p_action:action,p_data:data});
export async function loadDeveloperCompany(api,id){const [overview,profile]=await Promise.all([api.rpc('console',{p_org:id,p_action:'overview',p_data:{}}),rpc(api,id,'company_get')]);return {...overview,company:{...overview.company,developer_workflow_email_enabled:profile.company?.developer_workflow_email_enabled??overview.company?.developer_workflow_email_enabled??false},profile};}
export function companyProfileCard(detail){
 const p=detail.profile;if(!p)return '';
 const o=p.company,c=p.counts;
 return '<section class="card dev-profile-panel"><div class="card-head"><div><span class="dev-tag">COMPANY PROFILE</span><h2>Identity & security</h2></div>'+btn('Edit & lock fields','dev-company-profile:'+o.id,'primary')+'</div>'+
 details([['Company code',o.code],['Organization type',o.org_type],['State / city',(o.developer_state||'—')+' / '+(o.developer_city||'—')],['Registered',fmt(o.created_at)],['Total accounts',c.total],['Joined accounts',c.joined],['Pending invitations',c.invited],['Locked fields',o.developer_locked_fields.length],['Branch creation by company',o.developer_branch_creation_locked?'Locked':'Allowed'],['Status',o.archived_at?'Trash':o.suspended_at?'Suspended':o.active?'Active':'Inactive']])+lockedNotice(o)+
 '<h3>Company owners</h3>'+table(['Name','Verified email / invitation','Phone','Account'],p.owners.map(m=>[E(m.name),E(m.email),E(m.phone||'—'),btn('Open owner','dev-staff-detail:'+m.id)]),'No owner accounts.')+
 '<h3>Branches & attendance locations</h3>'+table(['Branch','Location','Radius','Action'],p.branches.map(b=>[E(b.code+' · '+b.name)+(b.developer_locked_fields.length?' <span class="dev-tag">🔒 '+b.developer_locked_fields.length+'</span>':''),b.lat==null||b.lng==null?'Not configured':E(b.lat+', '+b.lng),E(b.radius_m+' m'),btn('Edit / lock','dev-branch-profile:'+b.id)]),'No branches.')+
 '<div class="dev-quick-row">'+btn('All staff · '+c.total,'control-staff:'+o.id,'primary')+btn('Branch creation lock','platform-branch-gate:'+o.id)+btn('Set company city','regional-city:'+o.id)+btn('Audit log','dev-audit:'+o.id)+btn('Delete / restore company','control-status:'+o.id)+'</div></section>';
}
export async function developerAction(act,s,h){
 if(await staffTrashAction(act,s,h))return true;
 const {modal,api}=h,[cmd,id,arg]=act.split(':');const rb=(label,target,cls='')=>regionalAllows(s,target)?btn(label,target,cls):'';const oid=s.dataState.controlOrg||s.dataState.companyDetail?.company.id;
 if(!['dev-company-profile','dev-branch-profile','dev-staff-profile','dev-staff-detail','dev-staff-permissions','dev-reset','dev-audit','dev-staff-audit','dev-attendance','dev-punch-edit'].includes(cmd))return false;
 if(s.org!==null)throw Error('Developer required');
 if(cmd==='dev-company-profile'){
  const p=await rpc(api,id,'company_get'),o=p.company;
  modal('Company profile · '+o.name,form('<div class="dev-modal-intro"><span class="dev-tag">COMPANY IDENTITY</span>'+details([['Company code',o.code],['Created',fmt(o.created_at)]])+'</div><div class="form-grid">'+field('Company name','name','text',o.name,'required maxlength="150"')+field('Organization type','org_type','text',o.org_type,'required maxlength="60"')+'</div>'+locks(p.lockable,o,!!s.data.regional)+reason(),'Save company'),v=>rpc(api,id,'company_save',{...v,locks:lockValues(v,p.lockable),version:p.version}));
  return true;
 }
 if(cmd==='dev-branch-profile'){
  if(!oid)throw Error('Open company first');
  const p=await rpc(api,oid,'branch_get',{branch_id:id}),b=p.branch;
  modal('Branch settings · '+b.name,form('<div class="form-grid">'+field('Branch name','name','text',b.name,'required maxlength="100"')+field('Branch code','code','text',b.code,'required maxlength="60"')+field('Latitude','lat','number',b.lat??'','min="-90" max="90" step="any"')+field('Longitude','lng','number',b.lng??'','min="-180" max="180" step="any"')+field('Attendance radius (m)','radius_m','number',b.radius_m,'required min="10" max="10000"')+'</div><p class="muted">Location changes affect future GPS attendance. Retained punches are not rewritten.</p>'+locks(p.lockable,b,!!s.data.regional)+reason(),'Save branch'),v=>rpc(api,oid,'branch_save',{...v,branch_id:id,locks:lockValues(v,p.lockable),version:p.version}));
  return true;
 }
 if(cmd==='dev-staff-detail'||cmd==='dev-staff-profile'||cmd==='dev-reset'||cmd==='dev-attendance'){
  if(!oid)throw Error('Open company first');
  const p=await rpc(api,oid,'member_get',{member_id:id}),m=p.member;
  s.dataState.controlRows=[...(s.dataState.controlRows||[]).filter(x=>x.id!==id),m];s.dataState.controlOrg=oid;
  const manager=p.managers.find(x=>x.id===m.manager_id),branch=p.branches.find(x=>x.id===m.branch_id),status=m.suspended?'suspended':m.enabled?'active':'inactive';
  if(cmd==='dev-staff-detail'){
   modal(m.name+' · '+m.employee_code,'<div class="dev-person-hero"><span class="company-avatar">'+E(m.name.slice(0,2).toUpperCase())+'</span><div><h2>'+E(m.name)+'</h2><p>'+E(m.employee_code)+' · '+E(m.designation||'Staff')+'</p>'+pill(m.role)+pill(status)+pill(m.joined?'joined':'invited')+'</div></div>'+
    details([['Email',m.email],['Phone',m.phone||'—'],['Department',m.department||'—'],['Designation',m.designation||'—'],['Branch',branch?branch.code+' · '+branch.name:'Unassigned'],['Reporting manager',manager?manager.name+' · '+manager.employee_code:'None'],['Address',m.personal_details?.address||'—'],['Emergency contact',m.personal_details?.emergency_contact||'—'],['Created',fmt(m.created_at)],['Locked fields',m.developer_locked_fields.length],['Attendance punches',p.counts.punches],['Roster days',p.counts.roster],['Requests',p.counts.requests],['Documents',p.counts.documents]])+lockedNotice(m)+
    '<h3>Account controls</h3>'+actions(rb('Edit profile, status & locks','dev-staff-profile:'+id,'primary'),rb('Digital identity card','idcard-view:'+oid+':'+id,'primary'),rb('Profile photo','photo-view:staff:'+oid+':'+id),rb('Edit salary','pay-edit:'+oid+':'+id),rb('Payslip permission','pay-access:'+oid+':'+id),rb('Appointment Letters','dev-appointment-list:'+oid+':'+id),rb('Notifications','dev-notice-list:'+oid+':'+id),rb('Individual permissions','dev-staff-permissions:'+id),rb('Company creation permission','registration-grant:'+encodeURIComponent(m.email)),rb('Reset password by email','dev-reset:'+id),rb('WhatsApp support','dev-staff-support:'+id),rb('Audit history','dev-staff-audit:'+id),!s.data.regional&&m.role!=='owner'&&!m.staff_trashed_at?btn('Delete to Trash','dev-staff-trash:'+oid+':'+id,'danger'):'')+
    '<h3>Workforce records</h3>'+actions(rb('Attendance & roster','dev-attendance:'+id,'primary'),rb('Add missed punch','control-punch:'+id),m.role!=='owner'?rb('Assign / edit roster','control-roster:'+id):'',rb('Attendance report','dev-report:attendance:'+id),rb('Roster report','dev-report:roster:'+id),rb('Leave report','dev-report:leave:'+id),rb('Overtime','dev-report:overtime:'+id))+'<div class="dev-quick-row">'+rb('← Staff directory','control-staff:'+oid)+'</div>');
   return true;
  }
  if(cmd==='dev-staff-profile'){
   const roleOpts=m.role==='owner'?['owner']:['employee','incharge','hr','admin'];
   const mgrOpts=[['','No reporting manager'],...p.managers.map(x=>[x.id,x.employee_code+' · '+x.name+' ('+title(x.role)+')'])];if(m.manager_id&&!mgrOpts.some(x=>x[0]===m.manager_id))mgrOpts.push([m.manager_id,'Current reporting manager (unchanged)']);
   modal('Edit employee · '+m.name,form('<div class="dev-modal-intro">'+pill(status)+pill(m.role)+'<p>Identity, reporting manager, branch, account state and lock controls.</p></div><div class="form-grid">'+field('Full name','name','text',m.name,'required maxlength="100"')+field('Employee ID','employee_code','text',m.employee_code,'required maxlength="60"')+field(m.joined?'Verified email (immutable here)':'Invitation email','email','email',m.email,'required maxlength="254" '+(m.joined?'readonly':''))+field('Phone','phone','tel',m.phone||'','maxlength="30"')+field('Department','department','text',m.department||'','maxlength="100"')+field('Designation','designation','text',m.designation||'','maxlength="100"')+select('Role','role',roleOpts,m.role)+select('Branch','branch_id',[['','Unassigned'],...p.branches.map(x=>[x.id,x.code+' · '+x.name])],m.branch_id||'')+select('Reporting manager','manager_id',mgrOpts,m.manager_id||'')+select('Account status','status',['active','inactive','suspended'],status)+'</div>'+textarea('Address','address',m.personal_details?.address||'','maxlength="500"')+field('Emergency contact','emergency_contact','text',m.personal_details?.emergency_contact||'','maxlength="100"')+'<div class="notice">Employee ID and branch determine biometric matching. Change them only if they match the assigned machine. Existing records remain attached to this profile. Verified login email must be changed through account verification.</div>'+locks(p.lockable,m,!!s.data.regional)+reason(),'Save employee'),v=>rpc(api,oid,'member_save',{...v,member_id:m.id,locks:lockValues(v,p.lockable),version:p.version}));
   return true;
  }
  if(cmd==='dev-reset'){
   modal('Password recovery · '+m.name,form('<div class="notice">Send a secure recovery message to the verified login email: <strong>'+E(m.email)+'</strong>. The employee sets their new password. The developer never sees their password or recovery token.</div>'+(!m.joined?'<p class="muted">Staff must first accept the invitation and verify their email.</p>':'')+reason(),'Request reset email'),async v=>{
    if(!m.joined)throw Error('This staff member has not joined yet');
    const x=await rpc(api,oid,'reset_prepare',{member_id:id,reason:v.reason});await api.recover(x.email);U.toast('Recovery request accepted by Auth; check registered email');return false;
   });return true;
  }
  if(cmd==='dev-attendance'){
   const from=today().slice(0,7)+'-01',to=today();
   const display=async v=>{const data=await attendanceRpc(api,oid,'list',{...v,member_id:id});s.dataState.devAttendance={oid,member:id,rows:data.rows,from:v.from,to:v.to};const box=U.$('#dev-attendance-result');if(!box)return;
    box.innerHTML='<div class="notice">'+data.rows.length+' recorded punches · '+data.roster.length+' roster days</div><h3>Paired attendance</h3>'+table(['Duty date','Actual time (IST)','Direction','Scans / review'],(data.effective_rows||[]).map(x=>[E(x.work_date),E(fmt(x.punch_at)),pill(x.direction)+(x.inferred?'<div class="muted small">Auto-paired · device: '+E(x.raw_direction)+'</div>':''),E(x.scan_count||1)+(x.needs_review?' · Review':'')]),'No paired punches.')+'<h3>Recorded attendance punches (including audited corrections)</h3>'+table(['Duty date','Actual time (IST)','Direction','Source','Action'],data.rows.map(x=>[E(x.work_date||U.dateOf(x.punch_at)),E(fmt(x.punch_at)),pill(x.direction),E(title(x.source))+(x.developer_corrected?' · Developer corrected':x.source==='manual'?(x.verified_manual?' · Verified correction':' · Unverified'):'') ,rb('Correct','dev-punch-edit:'+x.id)]),'No punches in selected dates.')+'<h3>Roster</h3>'+table(['Date','Shift','From','To','Status'],data.roster.map(x=>[E(x.work_date),E(x.is_weekly_off?'Weekly off':x.shift_name),E(x.is_weekly_off?'—':time(x.start_at)),E(x.is_weekly_off?'—':time(x.end_at)),pill(x.published?'published':'draft')]),'No published or draft shifts.');
   };
   modal('Attendance & roster · '+m.name,form('<div class="form-grid">'+field('Duty date from','from','date',from,'required')+field('Duty date to','to','date',to,'required')+'</div>'+actions(rb('Add missing punch','control-punch:'+id),m.role!=='owner'?rb('Edit roster','control-roster:'+id):'',rb('Back to employee','dev-staff-detail:'+id))+'<div id="dev-attendance-result">Loading…</div>','Load records'),async v=>{await display(v);return false;});await display({from,to});return true;
  }
 }
 if(cmd==='dev-staff-permissions'){
  if(!oid)throw Error('Open company first');
  const perm=(action,data={})=>api.rpc('developer_permissions',{p_org:oid,p_action:action,p_data:{member_id:id,...data}});
  const p=await perm('get'),delegated=['admin','hr','incharge'].includes(p.role),types=['Unpaid Leave','CL','PL','OL','CO Leave','Sick Leave','Other'];
  const current=p.override??p.role_default??[];
  modal('Individual permissions · '+p.name,form('<div class="dev-modal-intro">'+pill(p.role)+'<p>Account-specific settings override the default role, without bypassing company plans or branch/reporting scope. Unchecked modules are blocked for this account.</p></div><details class="dev-lock-panel" open><summary>Module access <span>'+p.blocked.length+' blocked</span></summary><div class="feature-grid">'+p.lockable.map(k=>check(title(k)+(p.available.includes(k)||k==='employees'?'':' (company disabled)'),'module_'+k,!p.blocked.includes(k))).join('')+'</div></details>'+(delegated?'<details class="dev-lock-panel" open><summary>Delegated management</summary>'+check('Use individual management permissions instead of role default','custom',p.override!==null)+'<p class="muted">Only allowed role/branch/reporting scopes are granted. Employee accounts cannot manage other staff.</p><div class="feature-grid">'+p.delegated.map(k=>check(title(k),'manage_'+k,current.includes(k))).join('')+'</div></details>':'<p class="muted">'+(p.role==='owner'?'Owner management is governed by company access and selected module blocks.':'Employee accounts have personal access only, not staff-management authority.')+'</p>')+'<details class="dev-lock-panel" open><summary>Individual entitlements</summary>'+check('Payslip view / print','payslip_access',p.payslip_access)+check('Appointment letter view / print','appointment_access',p.appointment_access)+'<h3>Leave entitlements</h3><div class="feature-grid">'+types.map(k=>check(k,'leave_'+k,(p.leave_types||[]).includes(k))).join('')+'</div></details>'+reason(),'Save account permissions'),v=>perm('save',{version:p.version,blocked:p.lockable.filter(k=>!v['module_'+k]),override:delegated&&v.custom?p.delegated.filter(k=>v['manage_'+k]):null,payslip_access:v.payslip_access,appointment_access:v.appointment_access,leave_types:types.filter(k=>v['leave_'+k]),reason:v.reason}));
  return true;
 }
 if(cmd==='dev-punch-edit'){
  const st=s.dataState.devAttendance,x=st?.rows.find(x=>x.id===id);if(!x||st.oid!==oid)throw Error('Open attendance records first');
  const date=U.dateOf(x.punch_at);const t=new Intl.DateTimeFormat('en-GB',{timeZone:'Asia/Kolkata',hour:'2-digit',minute:'2-digit',second:'2-digit',hourCycle:'h23'}).format(new Date(x.punch_at));
  modal('Correct attendance punch',form('<div class="notice">Original: '+E(date+' '+t+' IST · '+title(x.direction)+' · '+title(x.source))+'. A secured before/after audit record is retained. A biometric correction remains biometric; a manual record remains manual. Direction-only correction never changes the original seconds.</div>'+select('Correction mode','edit_mode',[['direction_only','Direction only (keep exact date and time)'],['date_time','Change actual date/time and direction']],'direction_only','id="punch-edit-mode"')+select('Direction','direction',['in','out'],x.direction)+'<div id="punch-time-edit" hidden>'+field('Actual date','date','date',date,'required disabled max="'+today()+'"')+field('Actual time (IST, including seconds)','time','time',t,'required disabled step="1"')+'</div>'+reason(),'Save correction'),v=>{
   const mode=v.edit_mode||'direction_only',payload={member_id:st.member,punch_id:id,version:x.version,direction:v.direction,reason:v.reason,edit_mode:mode};
   if(mode==='date_time'){
    if(!/^\d{4}-\d{2}-\d{2}$/.test(v.date||'')||!/^([01]\d|2[0-3]):[0-5]\d(?::[0-5]\d)?$/.test(v.time||''))throw Error('Choose the actual date and time');
    payload.punch_at=v.date+'T'+v.time+(v.time.length===5?':00':'')+'+05:30';
   }else if(mode!=='direction_only')throw Error('Invalid correction mode');
   return attendanceRpc(api,oid,'edit',payload);
  });
  const mode=U.$('#punch-edit-mode'), fields=U.$('#punch-time-edit');
  if(mode?.addEventListener&&fields?.querySelectorAll)mode.addEventListener('change',()=>{const edit=mode.value==='date_time';fields.hidden=!edit;for(const f of fields.querySelectorAll('input'))f.disabled=!edit;});
  return true;
 }
 if(cmd==='dev-audit'||cmd==='dev-staff-audit'){
  const dest=cmd==='dev-audit'?id:oid;if(!dest)throw Error('Open company first');
  const r=await rpc(api,dest,'audit',cmd==='dev-staff-audit'?{member_id:id}:{});
  modal('Audit history','<div class="notice">Latest 100 server-recorded actions. Sensitive contact values are not copied into the audit feed.</div>'+table(['Time (IST)','Action','Changed fields','Locks','Reason'],r.rows.map(a=>[E(fmt(a.created_at)),E(a.action),E((a.changed_fields||[]).map(lockLabel).join(', ')||'—'),E((a.locked_fields||[]).map(lockLabel).join(', ')||'—'),E(a.reason||'—')]),'No audit records.'));return true;
 }
 return false;
}
