import * as U from './ui.js';
const {E,btn,check,textarea,form,card}=U;
const entries=[
 ['recruitment','Recruitment Center','Vacancies, candidates, interviews and joining'],
 ['branch_transfer','Multi-branch Transfer','Authorized staff transfer and history'],
 ['employee_feedback','Employee Feedback','Confidential complaints and suggestions'],
 ['smart_roster','Smart Roster','Review automatic duty suggestions before saving'],
 ['staff_lifecycle','Employee Onboarding & Exit Center','Control company access to joining checklist, exit clearance, manual settlement and reporting handover. Master retains access.'],
 ['duty_shortage','Duty Shortage Alerts','Show scheduled staffing gaps and let the Owner configure minimums. Existing staffing rules are preserved when OFF.']
];
const rpc=(api,org,action='get',data={})=>api.rpc('hr_extension_permissions',{p_org:org,p_action:action,p_data:data});
const uuid=v=>typeof v==='string'&&/^[0-9a-f-]{36}$/i.test(v);
export const hrFlags=(s,org=s.org)=>s.dataState?.hrExtensionFlags?.org===org?s.dataState.hrExtensionFlags.flags:{};
export const hrEnabled=(s,key,org=s.org)=>hrFlags(s,org)?.[key]===true;
export function clearHRExtensionFlags(s){delete s.dataState.hrExtensionFlags;}
export function ensureHRExtensions(s,api,refresh){
 const org=s.org??(s.page==='organizations'?s.dataState.companyDetail?.company?.id:null);
 if(!uuid(org)||s.data?.regional||(!s.org&&s.page!=='organizations')||(s.org&&!(['more','employees','roster'].includes(s.page)||(s.page==='dashboard'&&['owner','incharge'].includes(s.data?.me?.role)))))return;
 const member=s.data?.me?.id??'master',prev=s.dataState.hrExtensionFlags;
 if(prev?.org===org&&prev.member===member&&(prev.busy||Date.now()-prev.at<30000))return;
 const st={org,member,busy:true,at:Date.now(),flags:prev?.org===org&&prev.member===member?prev.flags:{}};
 s.dataState.hrExtensionFlags=st;
 rpc(api,org).then(r=>{
  if(s.dataState.hrExtensionFlags!==st)return;
  const changed=JSON.stringify(st.flags)!==JSON.stringify(r.flags);
  st.flags=r.flags||{};st.busy=false;st.at=Date.now();
  if(changed)refresh();
 }).catch(()=>{if(s.dataState.hrExtensionFlags===st){const changed=Object.values(st.flags).some(Boolean);st.flags={};st.busy=false;st.at=Date.now();if(changed)refresh();}});
}
export function hrDeveloperCard(s,org){return !s.data?.regional&&s.org===null?card('Workforce module permissions','<p>Manage each optional module separately. All free; existing employee management, attendance, payroll and biometric sync are unaffected.</p>'+entries.map(([k,l])=>'<div class="listitem"><span>'+E(l)+'</span>'+U.pill(typeof hrFlags(s,org)[k]!=='boolean'?'loading':hrEnabled(s,k,org)?'enabled':'disabled')+'</div>').join(''),'half',btn('Manage permissions','hr-extensions:'+org,'primary')):'';}
export async function hrExtensionAction(act,s,h){
 const [cmd,org]=act.split(':');if(cmd!=='hr-extensions')return false;
 if(s.org!==null||s.data?.regional||!uuid(org)||s.dataState.companyDetail?.company?.id!==org)throw Error('Open a company in Master Developer Console');
 const r=await rpc(h.api,org);
 const valid=()=>s.org===null&&!s.data?.regional&&s.dataState.companyDetail?.company?.id===org;
 if(!valid())return true;
 h.modal('Workforce permissions · '+r.company,form('<div class="notice">Recruitment, Transfer, Feedback and Smart Roster are OFF by default. Onboarding & Exit and Duty Shortage Alerts stay ON until you turn them OFF. Turning OFF blocks company access and preserves saved records. Master Developer can still manage Onboarding & Exit. Employee management, attendance, payroll, roster and biometric sync are unaffected.</div>'+entries.map(([key,label,desc])=>check(label,key,r.flags[key]===true)+'<p class="muted small">'+E(desc)+'</p>').join('')+textarea('Audit reason','reason','','required minlength="3" maxlength="500"'),'Save permissions'),async v=>{
  if(!valid())throw Error('Company changed; reopen permissions');
  const flags=Object.fromEntries(entries.map(([k])=>[k,v[k]===true]));
  await rpc(h.api,org,'set',{expected:r.flags,flags,reason:v.reason});
  clearHRExtensionFlags(s);
 });return true;
}
