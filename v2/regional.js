import {biometricHealthCard} from './biometric-health.js';
import * as U from './ui.js';
const {E,btn,field,textarea,check,pill,table,form,fmt,title,metric,card}=U;
const rpc=(api,action,data={})=>api.rpc('regional_admin',{p_action:action,p_data:data});
const actions=(...x)=>'<div class="row wrap">'+x.join('')+'</div>';
const reason=()=>textarea('Audit reason','reason','','required minlength="3" maxlength="1000"');
export const REGIONAL_LABELS={
 company_profile:'Company details / profile edit',company_status:'Company activation, suspension & Trash',branches:'Branch create and edit',staff:'Staff invite, profile, manager & status',staff_access:'Individual employee permissions',recovery:'Verified password recovery',attendance:'Attendance view & correction',roster:'Roster view & assignment',approvals:'Request approval review & eligible override',reports:'Company reports and export',documents:'Profile / document reviews & branding',chat:'Audited chat moderation',company_settings:'Company modules, subscriptions & workflow',support:'WhatsApp support controls',audit:'Company / staff audit history',biometric_monitor:'Biometric sync diagnostics',backups:'Configuration backup / restore with settings access',payroll:'Confidential payroll calculations, salary and payslips',appointment:'Appointment Letter Trash / Restore',workflow_email:'Company workflow email permission'
};
export const regionalHas=(s,k)=>!s.data?.regional||(s.data.regional_permissions||[]).includes(k);
export function regionalAllows(s,act){
 if(!s.data?.regional)return true;
 const [cmd,id,arg]=act.split(':');const any=(...ks)=>ks.some(k=>regionalHas(s,k));
 if(['dev-company','dev-back','refresh','platform-center'].includes(cmd))return true;
 if(cmd==='platform-workflow-email')return regionalHas(s,'workflow_email');
 if(cmd==='employee-code-correction')return regionalHas(s,'staff')&&regionalHas(s,'attendance');
 if(cmd.startsWith('leave-center-'))return regionalHas(s,'company_settings')&&regionalHas(s,'approvals');
 if(cmd.startsWith('swap-center-'))return regionalHas(s,'company_settings')&&regionalHas(s,'roster');
 if(cmd==='idcard-branding')return regionalHas(s,'company_profile');
 if(cmd==='idcard-view'||cmd==='idcard-back')return regionalHas(s,'staff');
 if(cmd==='idcard-edit'||cmd==='idcard-revoke')return regionalHas(s,'staff')&&regionalHas(s,'staff_access');
 if(cmd.startsWith('pay-'))return regionalHas(s,'payroll');
 if(cmd.startsWith('dev-appointment-'))return regionalHas(s,'appointment');
 if(cmd.startsWith('photo-'))return id==='company'?regionalHas(s,'company_profile'):regionalHas(s,'staff');
 if(cmd==='platform-pick'){
  if(['all','active','inactive','suspended','invited','owners','no_manager','no_branch','locked','profile'].includes(arg))return regionalHas(s,'staff');
  if(arg==='permissions')return regionalHas(s,'staff_access');
  if(arg==='reset')return regionalHas(s,'recovery');
  if(arg==='support')return regionalHas(s,'support');
  if(arg==='audit')return regionalHas(s,'audit');
  if(arg==='attendance')return any('attendance','roster');
  if(arg==='missing')return regionalHas(s,'attendance');
  if(arg==='roster')return regionalHas(s,'roster');
  return false;
 }
 if(['platform-staff-select','platform-staff-page'].includes(cmd)){const p=s.dataState?.platformPick;return !!p&&regionalAllows(s,'platform-pick:'+p.oid+':'+p.mode)}
 if(['platform-invite','dev-staff-detail','dev-staff-profile','control-staff','control-first','control-next'].includes(cmd))return regionalHas(s,'staff');
 if(['dev-staff-permissions','control-permissions'].includes(cmd))return regionalHas(s,'staff_access');
 if(cmd==='dev-reset')return regionalHas(s,'recovery');
 if(['dev-staff-support','control-support'].includes(cmd))return regionalHas(s,'support');
 if(['dev-audit','dev-staff-audit'].includes(cmd))return regionalHas(s,'audit');
 if(cmd==='dev-attendance')return any('attendance','roster');
 if(['dev-punch-edit','dev-punch-add','control-punch'].includes(cmd))return regionalHas(s,'attendance');
 if(cmd==='control-roster')return regionalHas(s,'roster');
 if(['control-swap-approvals','control-swap-page','control-swap-approve'].includes(cmd))return regionalHas(s,'approvals')&&regionalHas(s,'roster');
 if(['control-requests','control-override'].includes(cmd))return regionalHas(s,'approvals');
 if(cmd==='dev-report')return regionalHas(s,'reports');
 if(['dev-brand','review-list','review-detail','approved-pdf','print-payslip'].includes(cmd))return regionalHas(s,'documents');
 if(['control-chats','control-chat-read','control-chat-restore'].includes(cmd))return regionalHas(s,'chat');
 if(['platform-branches','platform-branch-add','dev-branch-profile'].includes(cmd))return regionalHas(s,'branches');
 if(cmd==='dev-company-profile')return regionalHas(s,'company_profile');
 if(['platform-state','control-status'].includes(cmd))return regionalHas(s,'company_status');
 if(cmd==='platform-health'||cmd==='bio-health')return regionalHas(s,'biometric_monitor');
 if(['platform-policy','platform-feature','dev-role-permissions','dev-report-access','dev-owner-email'].includes(cmd))return cmd==='platform-policy'&&arg==='support_enabled'?regionalHas(s,'support'):regionalHas(s,'company_settings');
 if(['dev-backups','dev-backup-create'].includes(cmd))return regionalHas(s,'backups');
 if(cmd==='dev-backup-restore')return regionalHas(s,'backups')&&regionalHas(s,'company_settings');
 // Master-only: team management, registration grants, city reassignment, cross-company device mapping, global email delivery, branch lock and company creation.
 return false;
}
export function regionalView(s){
 const rows=s.data.organizations||[],d=s.dataState.companyDetail,features=s.data.regional_permissions||[];
 const permissions='<div class="feature-chips row">'+features.map(k=>'<span class="pill">'+E(REGIONAL_LABELS[k]||title(k))+'</span>').join('')+'</div>';
 if(s.page==='organizations'&&d){
  const o=d.profile?.company||d.company,c=d.counts||{},id=o.id;
  const quick=[['Staff directory','platform-pick:'+id+':all'],['Attendance & roster','platform-pick:'+id+':attendance'],['Individual permissions','platform-pick:'+id+':permissions'],['Branch directory','platform-branches:'+id],['Company details','dev-company-profile:'+id],['Company logo','photo-view:company:'+id],['Payroll Center','pay-center:'+id],['Appointment Letters','dev-appointment-list:'+id],['Workflow email permission','platform-workflow-email:'+id],['Company audit','dev-audit:'+id],['Biometric health','platform-health:'+id],['Reports','dev-report:attendance'],['Review requests','control-requests:'+id],['Shift Swap approvals','control-swap-approvals:'+id],['Secure recovery','platform-pick:'+id+':reset']].filter(x=>regionalAllows(s,x[1]));
  return '<div class="topline"><div><div class="crumb">IN-LIST / Regional Developer / Assigned company</div><h1>'+E(o.name)+'</h1><p class="subtitle">'+E(o.code)+' · '+E(o.developer_city||'Unassigned city')+' / '+E(o.developer_state||'Unassigned state')+'</p></div>'+actions(btn('← Companies','dev-back'),btn('Refresh','dev-company:'+id))+'</div><div class="grid">'+
   '<section class="card platform-command-card"><div><span class="dev-tag">REGIONAL WORKSPACE</span><h2>Assigned controls</h2><p>Only the Master Developer’s delegated features are available for this company.</p>'+btn('Open assigned controls','platform-center:'+id,'primary')+'</div><div class="platform-command-count"><strong>'+features.length+'</strong><span>permission groups</span></div></section>'+
   metric('Active staff',c.active||0,'♙')+metric('Branches',d.branches?.length||0,'▦')+metric('Inactive staff',c.inactive||0,'−')+metric('Suspended staff',c.suspended||0,'!')+
   biometricHealthCard(s)+card('Available company controls',actions(...quick.map(x=>btn(x[0],x[1],'primary'))))+card('Delegated permissions',permissions||'<p>No permissions delegated.</p>')+'</div>';
 }
 return '<div class="topline"><div><div class="crumb">IN-LIST / Regional Developer</div><h1>'+E(s.data.regional_name||'Regional Developer')+'</h1><p class="subtitle">Master-controlled location and feature access.</p></div>'+btn('Refresh','refresh')+'</div><div class="grid">'+
 '<section class="card platform-command-card"><div><span class="dev-tag">CITY / REGIONAL ACCESS</span><h2>Assigned company directory</h2><p>Only explicitly assigned companies and cities are visible. Global platform controls remain with the Master Developer.</p><p>'+E((s.data.regional_cities||[]).map(x=>x.replace('|',' / ')).join(' · ')||'Explicit company assignments')+'</p></div><div class="platform-command-count"><strong>'+rows.length+'</strong><span>assigned companies</span></div></section>'+
 biometricHealthCard(s)+card('Your permission groups',permissions||'<p class="muted">No features assigned yet.</p>')+
 '<section class="card dev-list-head"><div class="row space"><h2>Companies</h2><input id="search" type="search" placeholder="Search assigned companies"></div></section>'+
 (rows.map(o=>'<section class="card third company-card" data-search-row><div class="row space"><span class="company-avatar">'+E(o.name.slice(0,2).toUpperCase())+'</span>'+pill(o.active?'active':o.archived_at?'archived':o.suspended_at?'suspended':'inactive')+'</div><h2>'+E(o.name)+'</h2><p>'+E(o.code+' · '+(o.developer_city||'City unassigned'))+'</p><div class="row space company-mini"><div><small>Staff</small><strong>'+E(o.staff_count)+'</strong></div><div><small>Branches</small><strong>'+E(o.branch_count)+'</strong></div></div>'+btn('Open assigned company','dev-company:'+o.id,'primary wide')+'</section>').join('')||card('No assigned companies','<p class="muted">Ask the Master Developer to assign a city or specific company.</p>'))+'</div>';
}
export async function regionalAction(act,s,h){
 const [cmd,id]=act.split(':');if(!cmd.startsWith('regional-'))return false;if(s.org!==null||s.data?.regional)throw Error('Master Developer required');
 const {api,modal}=h;
 if(cmd==='regional-team'){
  const r=await rpc(api,'list');s.dataState.regionalTeam=r;
  modal('Master Developer · Team management','<div class="platform-header"><strong>Master Developer</strong>'+pill('Full platform access')+'</div><div class="notice">Create separate verified-email developer accounts. Assign cities or specific companies, grant only selected feature groups, and deactivate access instantly. A regional account is never a master account.</div>'+actions(btn('Add regional developer','regional-edit','primary'),btn('Team audit','regional-audit'))+table(['Developer','Location / assignments','Permissions','Status','Action'],r.developers.map(x=>[E(x.name)+'<br><small>'+E(x.email)+'</small>',E(x.city_scopes.map(y=>y.replace('|',' / ')).join(', ')||'No city')+'<br><small>'+E(x.company_ids.length+' explicit companies')+'</small>',E(x.permissions.length+' groups'),pill(x.enabled?'active':'inactive'),actions(btn('Manage','regional-edit:'+encodeURIComponent(x.email)),btn('Audit','regional-audit:'+encodeURIComponent(x.email)))]),'No regional developers yet.')+'<h3>Company location setup</h3>'+table(['Company','State / City','Action'],r.companies.map(o=>[E(o.name+' · '+o.code),E((o.state||'—')+' / '+(o.city||'—')),btn('Assign city','regional-city:'+o.id)]),'No companies registered.'));
  return true;
 }
 if(cmd==='regional-edit'){
  const r=await rpc(api,'list'),em=id?decodeURIComponent(id):'',x=r.developers.find(x=>x.email===em);
  if(id&&!x)throw Error('Regional developer not found');const valid=r.permission_keys||Object.keys(REGIONAL_LABELS);
  modal(x?'Manage regional developer · '+x.name:'Add regional developer',form('<div class="notice">The exact verified email identifies this regional developer. They create and verify their own password through normal IN-LIST sign-up. Existing master accounts cannot be changed here. City and company assignments grant access only within that scope.</div><div class="form-grid">'+field('Developer name','name','text',x?.name||'','required maxlength="100"')+field('Login email','email','email',x?.email||'','required maxlength="254" '+(x?'readonly':''))+'</div>'+check('Enable developer account','enabled',x?x.enabled:true)+textarea('City access (one State | City per line)','city_scopes',(x?.city_scopes||[]).map(y=>y.replace('|',' | ')).join('\n'),'placeholder="Uttar Pradesh | Varanasi\nUttar Pradesh | Prayagraj"')+'<div class="notice">Only companies whose Master-assigned state/city match exactly will be included. Explicit company assignments below also grant access.</div><details class="dev-lock-panel"><summary>Explicit company assignments</summary><div class="feature-grid">'+r.companies.map(c=>check(c.name+' · '+c.code+(c.city?' · '+c.city:''),'company_'+c.id,(x?.company_ids||[]).includes(c.id))).join('')+'</div></details><details class="dev-lock-panel" open><summary>Allowed feature groups</summary><p class="muted">Unchecked features are blocked server-side. Master-only controls include developer team, company registration grants, master location assignment, and cross-company biometric remapping.</p><div class="feature-grid">'+valid.map(k=>check(REGIONAL_LABELS[k]||title(k),'perm_'+k,(x?.permissions||[]).includes(k))).join('')+'</div></details>'+reason(),'Save regional developer'),v=>rpc(api,'save',{email:v.email,name:v.name,enabled:v.enabled,city_scopes:v.city_scopes.split(/\r?\n/).map(x=>x.trim()).filter(Boolean),company_ids:r.companies.filter(c=>v['company_'+c.id]).map(c=>c.id),permissions:valid.filter(k=>v['perm_'+k]),reason:v.reason}));
  return true;
 }
 if(cmd==='regional-city'){
  const r=await rpc(api,'list'),o=r.companies.find(o=>o.id===id);if(!o)throw Error('Company not found');
  modal('Company developer location · '+o.name,form('<div class="notice">Master sets the official state/city used to match regional developers. This does not change GPS branch coordinates or attendance. Changing the city may change which regional developers can see the company.</div>'+field('State','state','text',o.state||'','maxlength="100" placeholder="Uttar Pradesh"')+field('City','city','text',o.city||'','maxlength="100" placeholder="Varanasi"')+reason(),'Save company location'),v=>rpc(api,'city_set',{org_id:id,state:v.state,city:v.city,reason:v.reason}));
  return true;
 }
 if(cmd==='regional-audit'){
  const em=id?decodeURIComponent(id):'',r=await rpc(api,'audit',{email:em});
  modal('Master Developer audit'+(em?' · '+em:''),table(['Time','Action','Account','Reason'],r.rows.map(x=>[E(fmt(x.created_at)),E(x.action),E(x.target_email||'Company location'),E(x.reason)]),'No audit records')+actions(btn('Back to team','regional-team')));
  return true;
 }
 throw Error('Unknown regional developer control');
}
