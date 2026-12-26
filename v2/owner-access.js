import {E,btn,check,pill,form,title,table} from './ui.js';

const ROLES=['admin','hr','incharge'];
const label=f=>({hr:'HR',qr:'QR',geo:'GPS / location',employees:'Employee management'}[f]||title(f));
const featureEnabled=(company,f)=>f==='employees'||(company.features||[]).includes(f);
const locked=(company)=>(company.developer_locked_fields||[]).includes('role_permissions');
// The role switches are defaults for management; they are not workspace feature enablement.
function available(company,actor,f){
 if(!featureEnabled(company,f))return false;
 return !(actor.developer_blocked_features||[]).includes(f);
}
export function ownerFeatureStatus(company,actor,features){
 const enabled=features.filter(f=>featureEnabled(company,f));
 return '<p class="muted small"><strong>'+enabled.length+' of '+features.length+' company features enabled by Developer.</strong> Your company features and the delegated role permissions below are separate. Employee management is a core workspace control.</p>'+
 '<div class="row">'+[...features,'employees'].map(f=>pill(label(f)+' · '+(!featureEnabled(company,f)?'disabled by Developer':!available(company,actor,f)?'blocked for your account':f==='employees'?'core available':'enabled'))).join('')+'</div>';
}
export function ownerRoleSummary(company,actor,permissions){
 return table(['Role','Selected management permissions','Unavailable selections'],ROLES.map(r=>{
 const set=(company.role_permissions?.[r]||[]).filter(f=>permissions.includes(f));
 return [pill(label(r)),E(set.filter(f=>available(company,actor,f)).map(label).join(', ')||'None'),E(set.filter(f=>!available(company,actor,f)).map(label).join(', ')||'—')];
 }));
}
export function ownerAccessForm(company,actor,features,permissions){
 const roleLocked=locked(company);
 const body='<div class="notice"><strong>Company access ≠ delegated role management.</strong><br>Developer enables the company modules. The Owner controls default management permissions for Admin, HR and Incharge, within their branch/reporting scope. Unchecked boxes do not mean the company module is disabled. Account-specific Developer restrictions and owner-only actions still apply.</div>'+
 '<h3>Developer-granted company features</h3>'+ownerFeatureStatus(company,actor,features)+
 '<p class="muted small">Attendance, Roster and Notifications open from the main navigation, not More. Employee calendars, payslip and appointment visibility require their own settings/permissions.</p>'+
 (roleLocked?'<div class="notice warning">Developer has locked role permission editing.</div>':'')+
 ROLES.map(r=>'<h3>'+E(label(r))+' · delegated management</h3><div class="feature-grid">'+permissions.map(f=>{
 const can=available(company,actor,f),selected=(company.role_permissions?.[r]||[]).includes(f);
 return check(label(f)+(!featureEnabled(company,f)?' · Developer disabled':!can?' · Account locked':''),r+'_'+f,selected,(!can||roleLocked)?'disabled':'');
 }).join('')+'</div>').join('');
 return roleLocked?'<div class="form-stack">'+body+'<div class="row end">'+btn('Close','close-dialog')+'</div></div>':form(body,'Save delegated permissions');
}
export function ownerAccessPayload(company,actor,permissions,values){
 if(actor.role!=='owner'||locked(company))throw Error('Role permission editing is not available');
 // Keep unavailable existing selections unchanged. This panel does not enable company modules.
 return {role_permissions:Object.fromEntries(ROLES.map(r=>[r,permissions.filter(f=>available(company,actor,f)?values[r+'_'+f]===true:(company.role_permissions?.[r]||[]).includes(f))]))};
}
