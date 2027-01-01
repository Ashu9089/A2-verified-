import {regionalAllows} from './regional.js';
import * as U from './ui.js';
const {E,btn,field,select,textarea,check,pill,table,form,fmt,title,today}=U;
const rpc=(api,org,action,data={})=>api.rpc('developer_platform',{p_org:org,p_action:action,p_data:data});
const getCompany=(api,org)=>api.rpc('developer_manage',{p_org:org,p_action:'company_get',p_data:{}});
const auditReason=()=>textarea('Audit reason','reason','','required minlength="3" maxlength="1000"');
const bar=(...x)=>'<div class="row wrap">'+x.join('')+'</div>';
const c=(label,description,act,badge='')=>({label,description,act,badge});
const features=['attendance','roster','leave','overtime','approvals','chat','documents','profile','payroll','appointment','policies','holidays','directory','notifications','reports','geo','qr','biometric'];
const policies={
 plan:{label:'Subscription plan',type:'select',options:['free','paid'],hint:'Choose free or paid. Existing attendance remains intact.'},
 expires_on:{label:'Subscription expiry',type:'date',hint:'Empty date removes expiry.'},
 max_staff:{label:'Maximum staff accounts',type:'number',min:1,max:2000000,hint:'Sets capacity for new invitations and activation; does not delete existing staff.'},
 max_branches:{label:'Maximum branches',type:'number',min:1,max:1000,hint:'Branch creation also requires the company branch gate to be unlocked.'},
 edit_days:{label:'Attendance correction window',type:'number',min:0,max:365,hint:'Maximum days company managers can correct attendance.'},
 owner_edit_window:{label:'Owner can change correction window',type:'boolean',hint:'Allow the owner to edit the correction period.'},
 ot_min:{label:'Minimum overtime minutes',type:'number',min:0,max:1440,hint:'Minimum duration required for an overtime request.'},
 ot_max_dates:{label:'Maximum OT dates per request',type:'number',min:1,max:31,hint:'Maximum number of dates staff can select.'},
 ot_reporting:{label:'Reporting manager OT approval',type:'boolean',hint:'Require reporting manager approval before final review.'},
 handover_required:{label:'Leave handover permissions',type:'boolean',hint:'Company default and individual employee handover ON/OFF.'},
 owner_request_email:{label:'Owner request email copy',type:'boolean',hint:'Allow owner copies in the app; email requires the independent developer email permission.'},
 support_enabled:{label:'Company WhatsApp support visibility',type:'boolean',hint:'Show or hide the developer support contact.'},
 half_day:{label:'Half-day attendance policy',type:'halfday',hint:'Set worked-hours percentages and effective date.'}
};
const picks={
 all:{label:'All staff',status:'all',target:'dev-staff-detail'},
 active:{label:'Active staff',status:'active',target:'dev-staff-detail'},
 inactive:{label:'Inactive staff',status:'inactive',target:'dev-staff-detail'},
 suspended:{label:'Suspended staff',status:'suspended',target:'dev-staff-detail'},
 invited:{label:'Pending invitations',status:'invited',target:'dev-staff-detail'},
 owners:{label:'Company owners',status:'owners',target:'dev-staff-detail'},
 no_manager:{label:'Unassigned reporting managers',status:'no_manager',target:'dev-staff-profile'},
 no_branch:{label:'Staff without a branch',status:'no_branch',target:'dev-staff-profile'},
 locked:{label:'Profiles with locked fields',status:'locked',target:'dev-staff-profile'},
 profile:{label:'Profile edit & account status',status:'all',target:'dev-staff-profile'},
 permissions:{label:'Individual access and entitlements',status:'all',target:'dev-staff-permissions'},
 reset:{label:'Password recovery',status:'all',target:'dev-reset'},
 support:{label:'Individual WhatsApp visibility',status:'all',target:'dev-staff-support'},
 audit:{label:'Employee audit trail',status:'all',target:'dev-staff-audit'},
 attendance:{label:'Employee attendance and roster',status:'all',target:'dev-attendance'},
 missing:{label:'Add a missing punch',status:'all',target:'control-punch'},
 roster:{label:'Assign or edit roster',status:'all',target:'control-roster'}
};
export function platformCatalog(o){
 const id=o.id;const policy=k=>c(policies[k].label,policies[k].hint,'platform-policy:'+id+':'+k);
 const staff=k=>c(picks[k].label,k==='invited'?'Verified email invitations waiting for account join.':k==='locked'?'Inspect staff fields locked by developer.':'Find an employee and open this control.','platform-pick:'+id+':'+k);
 return [
 ['Company & branches','◈',[
  c('Business identity & field locks','Edit company information and protect editable fields.','dev-company-profile:'+id),
  c('Digital ID card branding','Company subtitle and card header colour.','idcard-branding:'+id),
  c('ID Card & Download · All Staff','Set ID card and download ON/OFF separately for the entire company.','idcard-company:'+id),
  staff('owners'),
  c('GPS & QR punch permissions','Set all-staff defaults and individual GPS / QR redemption permissions independently. Biometric devices are unaffected.','platform-geo-punch:'+id),
  c('Face Scan pilot permissions','Separate staff permissions and Owner enrollment grant. Pilot only.','face-pilot-master:'+id),
  c('Branch directory & geofences','Inspect location, radius and field locks for each branch.','platform-branches:'+id),
  c('Create a new branch','Developer can add a branch even when owner creation is locked.','platform-branch-add:'+id),
  c('Lock new branch creation','Block or permit company owners to create further branches.','platform-branch-gate:'+id,o.developer_branch_creation_locked?'LOCKED':'OPEN'),
  policy('max_branches'),policy('max_staff'),
  c('Company diagnostics','Company capacity, account issues, GPS and biometric health.','platform-health:'+id)
 ]],
 ['Lifecycle & subscription','▦',[
  policy('plan'),policy('expires_on'),
  c('Workforce module permissions','Enable recruitment, branch transfer, employee feedback and smart roster.','hr-extensions:'+id),
  c('Subscription & Billing Center','New billing defaults FREE; paid invoice and report-download gate are optional.','billing-open:'+id),
  c('Activate / restore company','Re-enable a company from inactive, suspended or Trash.','platform-state:'+id+':active'),
  c('Deactivate company','Temporarily disable company sign-ins without deleting history.','platform-state:'+id+':inactive'),
  c('Suspend company','Put the workspace in suspended status.','platform-state:'+id+':suspended'),
  c('Delete to Trash','Hide company from the normal directory; restore is available.','platform-state:'+id+':archived'),
  c('Report download permission','Allow free/paid export or explicitly block owner exports.','dev-report-access:'+id),
  c('Company role permission templates','Set HR, Admin and Incharge default responsibilities.','dev-role-permissions:'+id)
 ]],
 ['Staff management & security','♙',[
  staff('all'),staff('active'),staff('inactive'),staff('suspended'),staff('invited'),
  c('Staff Trash / Restore','Master Developer only. Restore removed employees without deleting history.','dev-staff-trash-list:'+id),
  c('Employee Onboarding & Exit','Joining, checklist, exit, manual settlement and reporting manager handover.','lifecycle-open:'+id),
  c('Invite employee / HR / Admin','Create staff membership with a verified-email invitation.','platform-invite:'+id),
  staff('no_manager'),staff('no_branch'),staff('locked'),staff('profile'),staff('permissions'),staff('reset'),staff('support'),staff('audit')
 ]],
 ['Attendance, roster & approvals','◷',[
  staff('attendance'),staff('missing'),staff('roster'),
  c('Upcoming Staff permission','Allow selected Owner to view next scheduled shift.','dev-upcoming-staff:'+id),c('Date-wise dashboard permission','Allow Owner historical dashboard and eligible punch reports.','dev-dashboard-history:'+id),c('Company approval review','Review requests; audited override for eligible leave and OT.','control-requests:'+id),c('Shift Swap approvals','Final approve colleague-accepted swaps, with atomic protected roster exchange.','control-swap-approvals:'+id),
  c('Leave Policy & Balance Center','Tenure credits, verified CO, staff balances and delegated manager access.','leave-center-policy:'+id),
  c('Shift Swap permissions & limits','Developer permission, monthly staff cap and advance date limit.','swap-center-policy:'+id),
  c('Biometric device mapping','Map active devices to a company and branch.','bio-map'),
  c('Biometric sync diagnostics','Active devices, last sync and unmatched machine punches.','platform-health:'+id+':biometric'),
  c('Biometric health alerts','Developer-only device upload, cloud sync and matching warnings.','bio-health:'+id),
  policy('edit_days'),policy('owner_edit_window'),policy('ot_min'),policy('ot_max_dates'),policy('ot_reporting'),policy('handover_required'),policy('half_day')
 ]],
 ['Independent module switches','⚙',features.map(k=>c(title(k)+' access','Change company-wide availability of '+title(k)+'.','platform-feature:'+id+':'+k,(o.features||[]).includes(k)?'ON':'OFF'))],
 ['Reports, records & communications','▤',[
  ...[['attendance','Attendance punches'],['roster','Roster report'],['late','Late arrivals'],['staff','Employee list report'],['leave','Leave report'],['overtime','Overtime report'],['swap','Shift swap report'],['correction','Missed punch report']].map(([k,l])=>c(l,'View live records or download with date and staff filters.','dev-report:'+k)),
  c('Profile and document reviews','Review employee profile changes and uploaded records.','review-list:'+id),
  c('Branding & approval PDF','Manage company logo, authorized signature and approval PDF controls.','dev-brand:'+id),
  c('Chat moderation','Review audited conversation records and restore eligible messages.','control-chats:'+id),
  c('Support Ticket Center','Private company tickets, screenshots, progress and replies.','support-open:'+id),
  c('Notification management','Master-only permanent removal of selected owner and staff alerts.','dev-notice-list:'+id),
  c('Workflow email permission','All Staff default and individual ON/OFF overrides for verified recipients. In-app alerts and login emails are separate.','platform-workflow-email:'+id,o.developer_workflow_email_enabled?'Default ON':'Default OFF'),policy('owner_request_email'),c('Support Ticket & WhatsApp permissions','Independent all-staff and individual access; searchable staff list.','control-support:'+id),
  c('Email delivery status','Check queue, sent and failed email statuses.','platform-email:'+id),
  c('Full company backup','Master-only encrypted export of all company operational data.','dev-full-backup:'+id),
  c('Backup recovery preview','Check saved file integrity, references and company identity locally.','dev-verify-backup:'+id),
  c('Create configuration backup','Back up company configuration without altering staff history.','dev-backup-create:'+id),
  c('Restore configuration backup','Restore saved settings with a pre-restore snapshot.','dev-backups:'+id),
  c('Company audit trail','Inspect up to 100 recent audited actions.','dev-audit:'+id)
 ]]
 ];
}
export function platformCount(o){return platformCatalog(o).reduce((n,x)=>n+x[2].length,0)}
export function commandCenterCard(detail){
 const o=detail.profile?.company||detail.company;return '<section class="card platform-command-card"><div><span class="dev-tag">PLATFORM ULTRA • CONTROL CENTER</span><h2>'+platformCount(o)+' developer controls</h2><p>Company, accounts, permissions, workforce, live diagnostics, modules and reports in one searchable panel.</p>'+bar(btn('Open all controls','platform-center:'+o.id,'primary'),btn('Company diagnostics','platform-health:'+o.id),btn(o.developer_branch_creation_locked?'Branch creation locked':'Lock branch creation','platform-branch-gate:'+o.id))+'</div><div class="platform-command-count"><strong>'+platformCount(o)+'</strong><span>functional controls</span>'+pill(o.developer_branch_creation_locked?'locked':'open')+'</div></section>';
}
export function platformSearch(value){
 const q=value.trim().toLowerCase();for(const group of U.all('[data-platform-group]')){let n=0;for(const x of U.all('[data-platform-control]',group)){x.hidden=Boolean(q&&!x.textContent.toLowerCase().includes(q));if(!x.hidden)n++;}group.hidden=n===0;if(q&&n)group.open=true;}
}
async function showPick(api,s,query){
 const p=s.dataState.platformPick;if(!p)throw Error('Open a staff picker first');
 const r=await rpc(api,p.oid,'staff_find',query);p.query=query;p.rows=r.rows;s.dataState.controlOrg=p.oid;s.dataState.controlRows=r.rows;
 const box=U.$('#platform-staff-results');if(!box)return;
 box.innerHTML='<div class="notice">'+r.rows.length+' accounts shown · '+E(title(query.status))+'</div>'+table(['Employee','Role','Account','Action'],r.rows.map(m=>[E(m.employee_code+' · '+m.name),pill(m.role),pill(m.suspended?'suspended':m.enabled?'active':'inactive')+(m.joined?'':' · Invited'),btn('Open','platform-staff-select:'+m.id,'primary')]),'No matching staff.')+bar(btn('First page','platform-staff-page:first'),r.rows.length===50?btn('Next 50','platform-staff-page:next'):'');
}
const orgType=['Hospital','Clinic','School','College','Company','Factory','Warehouse','Hotel','Other'];
export async function platformAction(act,s,h,dispatch){
 const [cmd,id,arg]=act.split(':');if(!cmd.startsWith('platform-'))return false;if(s.org!==null)throw Error('Developer required');const {modal,api}=h;
 if(cmd==='platform-center'){
  const p=await getCompany(api,id),o=p.company;const groups=platformCatalog(o).map(([label,icon,items])=>[label,icon,items.filter(x=>regionalAllows(s,x.act))]).filter(x=>x[2].length);const permittedCount=groups.reduce((n,x)=>n+x[2].length,0);
  modal((s.data.regional?'Assigned control center · ':'Ultra control center · ')+o.name,'<div class="platform-header"><strong>'+permittedCount+' controls</strong><span>'+E(o.code)+'</span>'+pill(o.developer_branch_creation_locked?'Branch creation locked':'Branch creation open')+'</div>'+field('Search controls','platform_search','search','','id="platform-search" placeholder="e.g. payroll, branch, attendance"')+groups.map(([heading,icon,items],i)=>'<details class="platform-group" data-platform-group '+(i===0?'open':'')+'><summary>'+E(icon+' '+heading)+'<span>'+items.length+'</span></summary><div class="platform-grid">'+items.map(x=>'<button type="button" class="platform-control" data-platform-control data-act="'+E(x.act)+'"><strong>'+E(x.label)+'</strong>'+(x.badge?'<span class="dev-tag">'+E(x.badge)+'</span>':'')+'<small>'+E(x.description)+'</small></button>').join('')+'</div></details>').join(''));
  return true;
 }
 if(cmd==='platform-pick'){
  if(!picks[arg])throw Error('Unknown staff control');const spec=picks[arg];s.dataState.platformPick={oid:id,mode:arg,query:{status:spec.status,q:'',after:''},rows:[]};
  modal(spec.label,form(field('Employee ID or name','q','search','','maxlength="100"')+select('Account filter','status',['all','active','inactive','suspended','invited','owners','no_manager','no_branch','locked'],spec.status)+'<div id="platform-staff-results">Loading staff…</div>','Search staff'),async v=>{await showPick(api,s,{...v,after:''});return false});
  await showPick(api,s,s.dataState.platformPick.query);return true;
 }
 if(cmd==='platform-staff-page'){const p=s.dataState.platformPick;if(!p)throw Error('Open staff first');await showPick(api,s,{...p.query,after:id==='first'?'':p.rows.at(-1)?.employee_code||''});return true}
 if(cmd==='platform-staff-select'){
  const p=s.dataState.platformPick,m=p?.rows.find(m=>m.id===id);if(!m||!picks[p.mode])throw Error('Choose a listed employee');s.dataState.controlOrg=p.oid;s.dataState.controlRows=p.rows;
  if(p.mode==='roster'&&m.role==='owner')throw Error('Choose a non-owner staff account for roster assignment');
  await dispatch(picks[p.mode].target+':'+id);return true;
 }
 if(cmd==='platform-workflow-email'){
  if(!regionalAllows(s,act))throw Error('Developer workflow email permission required');
  const mailRpc=(action,data={})=>api.rpc('workflow_email',{p_org:id,p_action:action,p_data:data});
  if(arg==='staff'||arg==='next'||arg==='first'){
   let state=s.dataState.workflowEmailPicker;
   if(arg==='staff'||state?.oid!==id){state={oid:id,q:'',after:'',rows:[],next:null};s.dataState.workflowEmailPicker=state;}
   const show=async(q,after)=>{
    const result=await mailRpc('staff_list',{q,after});
    if(s.dataState.workflowEmailPicker!==state)return;
    Object.assign(state,{q,after,rows:result.rows||[],next:result.next||null,enabled:!!result.enabled});
    const rows=state.rows.map(m=>[E(m.employee_code+' · '+m.name),pill(m.role),E(m.mode==='inherit'?'Company default':m.mode==='allow'?'Individual ON':'Individual OFF')+' · '+pill(m.allowed?'ON':'OFF')+(m.active?'':' · Inactive')+(m.joined?'':' · Invited'),btn('Edit','platform-workflow-email:'+id+':edit-'+m.id,'primary')]);
    modal('Individual email permissions · '+result.company,form('<div class="notice">Company default: '+pill(result.enabled?'ON':'OFF')+'<p>Individual ON/OFF applies to the selected recipient only. Verified email and normal workflow access are still required.</p></div>'+field('Employee ID or name','q','search',q,'maxlength="100"')+table(['Employee','Role','Email permission','Action'],rows,'No matching staff.')+bar(state.after?btn('First 50','platform-workflow-email:'+id+':first'):'',state.next?btn('Next 50','platform-workflow-email:'+id+':next'):'',btn('All Staff','platform-workflow-email:'+id)),'Search'),async v=>{await show(String(v.q||'').trim(),'');return false});
   };
   if(arg==='next'&&!state.next)throw Error('No further staff');
   await show(state.q,arg==='next'?state.next:'');return true;
  }
  if(arg?.startsWith('edit-')){
   const state=s.dataState.workflowEmailPicker,memberId=arg.slice(5),member=state?.oid===id&&state.rows.find(m=>m.id===memberId);
   if(!member)throw Error('Choose a listed employee');
   modal('Email permission · '+member.employee_code+' · '+member.name,form('<div class="notice">Current effective permission: '+pill(member.allowed?'ON':'OFF')+'</div>'+select('Workflow email permission','mode',[['inherit','Use company default'],['allow','Individual ON'],['deny','Individual OFF']],member.mode,'required')+auditReason()+'<p class="muted small">OFF cancels pending unsent workflow emails for this staff member. App notifications, verification OTP and password reset remain available. Previously suppressed emails are not resent.</p>'+bar(btn('Back to staff','platform-workflow-email:'+id+':staff')),'Save individual permission'),async v=>await mailRpc('staff_set',{member_id:member.id,mode:v.mode,expected:member.mode,reason:v.reason}));
   return true;
  }
  if(arg)throw Error('Unknown workflow email control');
  const current=await mailRpc('get');
  modal('Workflow email permission · '+current.company,form('<div class="notice">'+pill(current.enabled?'Company default ON':'Disabled by developer · default OFF')+'<p>Roster, leave, overtime, shift swap, missed punch and other workflow emails. Verified recipients only; Brevo budget applies. OTP, password reset and in-app alerts are separate.</p></div>'+bar(btn('Individual staff permissions','platform-workflow-email:'+id+':staff','primary'))+'<h3>All Staff ON / OFF</h3>'+check('Allow workflow emails to all verified company staff and managers','enabled',current.enabled)+auditReason()+'<p class="muted small">Save All Staff clears '+E(current.overrides??0)+' individual overrides for existing and future staff. OFF cancels pending emails. Old or already sent messages are not replayed or recalled.</p>','Save All Staff email permission'),async v=>await mailRpc('set',{enabled:v.enabled,reason:v.reason}));
  return true;
 }
 if(cmd==='platform-email'){U.$('#dialog')?.close();await h.go('email');return true;}
 if(cmd==='platform-create-company'){
  modal('Register company & owner invitation',form('<div class="notice">Create a real workspace with a MAIN branch and owner invitation. The owner must verify the exact email and join with their own password. No email is sent automatically.</div>'+field('Company name','name','text','','required maxlength="150"')+select('Organization type','org_type',orgType,'Hospital')+field('Owner full name','owner_name','text','','required maxlength="100"')+field('Owner verified email','owner_email','email','','required maxlength="254"')+field('Maximum staff','max_staff','number',25,'required min="1" max="2000000"')+field('Maximum branches','max_branches','number',1,'required min="1" max="1000"')+check('Lock owner branch creation after MAIN is created','branch_lock',true)+auditReason(),'Create company'),async v=>{const r=await rpc(api,null,'company_create',v);U.toast('Company '+r.code+' created; owner invitation ready');});return true;
 }
 if(cmd==='platform-health'){
  const r=await rpc(api,id,'health'),o=r.company,st=r.staff,b=r.branches,bi=r.biometric;
  modal('Company diagnostics · '+o.name,'<div class="platform-header"><strong>'+E(o.code)+'</strong>'+pill(o.active?'active':'inactive')+'</div>'+table(['Capacity / account check','Current'],[['Staff accounts',E(st.total+' / '+o.max_staff)],['Active / inactive / suspended',E(st.active+' / '+st.inactive+' / '+st.suspended)],['Unjoined invitations',E(st.invited)],['No branch',E(st.no_branch)],['No reporting manager',E(st.no_manager)],['Locked profiles',E(st.locked)],['Individual permission overrides',E(st.individual_permissions)],['Branches',E(b.total+' / '+o.max_branches)],['Owner new branch creation',pill(o.developer_branch_creation_locked?'locked':'open')],['Branches missing GPS',E(b.geo_missing)],['Subscription expiry',E(o.expires_on||'No expiry')]])+'<h3>Biometric</h3>'+table(['Metric','Live count'],[['Active devices',E(bi.devices)],['Last sync',E(fmt(bi.last_sync))],['Received records',E(bi.inbox)],['Awaiting match',E(bi.unmatched)]])+'<h3>Pending requests</h3>'+table(['Category','Count'],Object.entries(r.requests).map(([k,v])=>[E(title(k)),E(v)]))+bar(btn('Missing manager','platform-pick:'+id+':no_manager'),btn('Branches','platform-branches:'+id),btn('Biometric mapping','bio-map'),btn('Back to controls','platform-center:'+id)));return true;
 }
 const p=await getCompany(api,id),o=p.company;
 if(cmd==='platform-branch-gate'){
  modal('New branch creation · '+o.name,form('<div class="notice">When locked, company owners cannot add another branch even if their plan has spare capacity. Existing branch edits, attendance and roster are unaffected. A verified developer can still add a branch within capacity.</div>'+check('Lock new branch creation for company', 'locked',!!o.developer_branch_creation_locked)+auditReason(),'Save branch lock'),v=>rpc(api,id,'branch_gate',{locked:v.locked,reason:v.reason}));return true;
 }
 if(cmd==='platform-branches'){
  s.dataState.controlOrg=id;modal('Branches · '+o.name,'<div class="notice">'+p.branches.length+' / '+o.max_branches+' branches · owner creation '+(o.developer_branch_creation_locked?'locked':'open')+'</div>'+table(['Code','Name','GPS','Radius','Action'],p.branches.map(b=>[E(b.code),E(b.name),E(b.lat==null||b.lng==null?'Not configured':b.lat+', '+b.lng),E(b.radius_m+' m'),btn('Edit / lock','dev-branch-profile:'+b.id)]),'No branches')+bar(btn('Add branch as developer','platform-branch-add:'+id,'primary'),regionalAllows(s,'platform-branch-gate:'+id)?btn('Owner creation lock','platform-branch-gate:'+id):'',regionalAllows(s,'platform-policy:'+id+':max_branches')?btn('Branch limit','platform-policy:'+id+':max_branches'):''));return true;
 }
 if(cmd==='platform-branch-add'){
  modal('Create branch · '+o.name,form('<div class="notice">Developer creation is allowed even when the owner branch lock is enabled. Maximum branch capacity still applies.</div>'+field('Branch code','code','text','','required maxlength="60"')+field('Branch name','name','text','','required maxlength="100"')+field('Latitude','lat','number','','step="any" min="-90" max="90"')+field('Longitude','lng','number','','step="any" min="-180" max="180"')+field('Attendance radius (m)','radius_m','number',100,'required min="10" max="10000"')+auditReason(),'Create branch'),v=>rpc(api,id,'branch_create',v));return true;
 }
 if(cmd==='platform-invite'){
  modal('Invite staff · '+o.name,form('<div class="notice">Create employee account invitation. Staff verifies their own email and joins; this does not create a password or send an email automatically.</div><div class="form-grid">'+field('Name','name','text','','required maxlength="100"')+field('Employee ID','employee_code','text','','required maxlength="60"')+field('Email','email','email','','required maxlength="254"')+select('Role','role',['employee','incharge','hr','admin'],'employee')+select('Branch','branch_id',p.branches.map(x=>[x.id,x.code+' · '+x.name]),'','required')+select('Reporting manager (optional)','manager_id',[['','Assign later'],...p.owners.filter(x=>x.enabled&&!x.suspended).map(x=>[x.id,x.name+' · Owner'])],'')+field('Department','department','text','')+field('Designation','designation','text','')+field('Phone','phone','tel','')+'</div>'+auditReason(),'Create staff invitation'),v=>rpc(api,id,'staff_invite',v));return true;
 }
 if(cmd==='platform-state'){
  if(!['active','inactive','suspended','archived'].includes(arg))throw Error('Invalid company status');
  modal('Company status · '+o.name,form('<div class="notice warning">Set status to <strong>'+E(title(arg))+'</strong>. Existing workforce and biometric history are retained. Trash hides the company from the normal list.</div>'+check('Confirm selected status','confirm',false,'required')+auditReason(),'Apply '+title(arg)),async v=>{if(!v.confirm)throw Error('Confirm status');await api.rpc('console',{p_org:id,p_action:'state',p_data:{status:arg,reason:v.reason}});if(arg==='archived'){delete s.dataState.companyDetail;delete s.dataState.controlOrg;delete s.dataState.controlRows;}});return true;
 }
 if(cmd==='platform-feature'){
  if(!features.includes(arg))throw Error('Unknown module');modal(title(arg)+' access · '+o.name,form('<div class="notice">Company-wide access changes affect all staff. Individual account permissions can restrict access further; retained records are not deleted.</div>'+check('Enable '+title(arg),'enabled',o.features.includes(arg))+auditReason(),'Save module access'),v=>rpc(api,id,'feature',{feature:arg,enabled:v.enabled,reason:v.reason}));return true;
 }
 if(cmd==='platform-policy'){
  const cfg=policies[arg];if(!cfg)throw Error('Unknown policy');let fields='';
  if(cfg.type==='boolean')fields=check(cfg.label,'value',Boolean(o[arg]));
  else if(cfg.type==='select')fields=select(cfg.label,'value',cfg.options,o[arg]);
  else if(cfg.type==='halfday')fields=check('Enable work-hours half-day calculation','enabled',o.half_day_enabled)+field('Half-day minimum %','min','number',o.half_day_min_pct,'required min="0" max="99"')+field('Full-day minimum %','full','number',o.full_day_min_pct,'required min="1" max="100"')+field('Effective date','from','date',o.half_day_from||today(),'required');
  else fields=field(cfg.label,'value',cfg.type,o[arg]??'',cfg.type==='number'?'required min="'+cfg.min+'" max="'+cfg.max+'"':'');
  modal(cfg.label+' · '+o.name,form('<div class="notice">'+E(cfg.hint)+'</div>'+fields+auditReason(),'Save setting'),v=>rpc(api,id,'policy',{...v,key:arg}));return true;
 }
 return false;
}
