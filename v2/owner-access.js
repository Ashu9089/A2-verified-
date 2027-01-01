import {E,btn,check,pill,form,title,table} from './ui.js';

const ROLES=['admin','hr','incharge'];
const label=f=>({hr:'HR',qr:'QR',geo:'GPS / location',employees:'Employee management',roster_view:'Staff roster · view published',duty_places:'Live staff duty places'}[f]||title(f));
export const rolePermissionLabel=f=>f==='roster'?'Roster · assign / edit (includes view)':label(f);
export const permissionsForRole=(permissions,role)=>permissions.filter(f=>!['roster_view','duty_places'].includes(f)||['admin','hr'].includes(role));
const featureRequirements=f=>f==='roster_view'?['roster']:f==='duty_places'?['attendance','roster']:[f];
export function managerDutyPlacesAllowed(data){
 const a=data?.me,o=data?.org;
 return !!(a&&o&&['admin','hr'].includes(a.role)&&a.branch_id&&a.enabled!==false&&!a.suspended&&!a.staff_trashed_at
 &&featureRequirements('duty_places').every(f=>o.features?.includes(f)&&!a.developer_blocked_features?.includes(f))
 &&(a.developer_management_permissions??o.role_permissions?.[a.role]??[]).includes('duty_places'));
}
export function teamRosterViewAllowed(data){
 const a=data?.me,o=data?.org;
 return !!(a&&o&&['admin','hr'].includes(a.role)&&a.enabled!==false&&!a.suspended&&!a.staff_trashed_at
 &&o.features?.includes('roster')&&o.calendar_features?.includes('roster')&&!a.developer_blocked_features?.includes('roster')
 &&(a.developer_management_permissions??o.role_permissions?.[a.role]??[]).includes('roster_view'));
}
const featureEnabled=(company,f)=>f==='employees'||(featureRequirements(f).every(k=>(company.features||[]).includes(k))&&(f!=='roster_view'||company.calendar_features?.includes('roster')));
const locked=(company)=>(company.developer_locked_fields||[]).includes('role_permissions');
// The role switches are defaults for management; they are not workspace feature enablement.
function available(company,actor,f){
 if(!featureEnabled(company,f))return false;
 return featureRequirements(f).every(k=>!(actor.developer_blocked_features||[]).includes(k));
}
export function ownerFeatureStatus(company,actor,features){
 const enabled=features.filter(f=>featureEnabled(company,f));
 return '<p class="muted small"><strong>'+enabled.length+' of '+features.length+' company features enabled by Developer.</strong> Your company features and the delegated role permissions below are separate. Employee management is a core workspace control.</p>'+
 '<div class="row">'+[...features,'employees'].map(f=>pill(label(f)+' · '+(!featureEnabled(company,f)?'disabled by Developer':!available(company,actor,f)?'blocked for your account':f==='employees'?'core available':'enabled'))).join('')+'</div>';
}
export function ownerRoleSummary(company,actor,permissions){
 return table(['Role','Selected management permissions','Unavailable selections'],ROLES.map(r=>{
 const set=(company.role_permissions?.[r]||[]).filter(f=>permissions.includes(f));
 return [pill(label(r)),E(set.filter(f=>available(company,actor,f)).map(rolePermissionLabel).join(', ')||'None'),E(set.filter(f=>!available(company,actor,f)).map(rolePermissionLabel).join(', ')||'—')];
 }));
}
export function ownerAccessForm(company,actor,features,permissions){
 const roleLocked=locked(company);
 const body='<div class="notice"><strong>Company access ≠ delegated role management.</strong><br>Developer enables the company modules. The Owner controls default management permissions for Admin, HR and Incharge, within their branch/reporting scope. Unchecked boxes do not mean the company module is disabled. Account-specific Developer restrictions and owner-only actions still apply. For Admin and HR: live duty places, published roster view and roster editing are separate. Editing includes viewing; the view-only switch never grants editing.</div>'+
 '<h3>Developer-granted company features</h3>'+ownerFeatureStatus(company,actor,features)+
 '<p class="muted small">Attendance, Roster and Notifications open from the main navigation, not More. Employee calendars, payslip and appointment visibility require their own settings/permissions.</p>'+
 (roleLocked?'<div class="notice warning">Developer has locked role permission editing.</div>':'')+
 ROLES.map(r=>'<h3>'+E(label(r))+' · delegated management</h3><div class="feature-grid">'+permissionsForRole(permissions,r).map(f=>{
 const can=available(company,actor,f),selected=(company.role_permissions?.[r]||[]).includes(f);
 return check(rolePermissionLabel(f)+(!featureEnabled(company,f)?' · Developer disabled':!can?' · Account locked':''),r+'_'+f,selected,(!can||roleLocked)?'disabled':'');
 }).join('')+'</div>').join('');
 return roleLocked?'<div class="form-stack">'+body+'<div class="row end">'+btn('Close','close-dialog')+'</div></div>':form(body,'Save delegated permissions');
}
export function ownerAccessPayload(company,actor,permissions,values){
 if(actor.role!=='owner'||locked(company))throw Error('Role permission editing is not available');
 // Keep unavailable existing selections unchanged. This panel does not enable company modules.
 return {role_permissions:Object.fromEntries(ROLES.map(r=>[r,permissionsForRole(permissions,r).filter(f=>available(company,actor,f)?values[r+'_'+f]===true:(company.role_permissions?.[r]||[]).includes(f))]))};
}
