import * as U from './ui.js';
const {E,btn,field,select,textarea,check,form,table,pill,today}=U;
export const LEAVE_TYPES=['CL','PL','OL','CO Leave','Sick Leave','Other'];
const typeOptions=LEAVE_TYPES.map(x=>[x,x]);
const call=(h,oid,dev,p_action,p_data={})=>h.api.rpc('leave_center',{p_org:oid,p_action,p_data:{...p_data,developer:!!dev}});
const reason=()=>textarea('Audit reason','reason','','required minlength="3" maxlength="1000"');
const act=(cmd,id)=>cmd+(id?':'+id:'');
export function managedLeaveOptions(b){
 const paid=(b?.balances||[]).filter(x=>x.available>0).map(x=>[x.type,x.type+' · '+x.available+' available']);
 return [...paid,...(!b?.locked||!paid.length?[['Unpaid Leave','Loss of Pay (LOP)']]:[])];
}
export function leaveBalanceHtml(b){
 return '<div class="notice"><strong>'+E(b.managed?'Leave balances are managed by company policy':'Legacy leave permission mode')+'</strong><br>Joining date: '+E(b.joining_date||'Not set')+'<br>'+E(b.locked?'Unpaid leave is available only when paid leave is exhausted.':'Unpaid leave is allowed.')+'</div>'+
 table(['Leave type','Available','Reserved / used','Credited','Expired / deducted'],(b.balances||[]).map(x=>[E(x.type),'<strong>'+E(x.available)+'</strong>',E(x.reserved),E(x.credited),E((x.expired||0)+(x.deducted||0))]));
}
const row=(i,r={})=>'<div class="card form-stack" data-leave-rule="'+i+'">'+select('Leave type / remove rule','rule_type_'+i,[['','Skip / remove this rule'],...typeOptions],r.type||'')+field('Minimum completed service (months)','rule_months_'+i,'number',r.months??0,'min="0" max="600" step="1"')+select('Credit frequency','rule_cadence_'+i,[['monthly','Every calendar month'],['yearly','Every calendar year']],r.cadence||'monthly')+field('Days credited','rule_days_'+i,'number',r.days??1,'min="1" max="366" step="1"')+check('Carry unused balance forward','rule_carry_'+i,r.carry!==false)+'</div>';
export function collectLeaveRules(v){
 const rules=Object.keys(v).filter(k=>k.startsWith('rule_type_')&&v[k]).map(k=>{const i=k.slice(10);return {type:v[k],months:Number(v['rule_months_'+i]),cadence:v['rule_cadence_'+i],days:Number(v['rule_days_'+i]),carry:!!v['rule_carry_'+i]};});
 if(rules.length>36||rules.some(r=>!LEAVE_TYPES.includes(r.type)||!Number.isInteger(r.months)||r.months<0||r.months>600||!Number.isInteger(r.days)||r.days<1||r.days>366||!['monthly','yearly'].includes(r.cadence)))throw Error('Check every tenure rule');
 if(new Set(rules.map(r=>r.type+':'+r.cadence+':'+r.months)).size!==rules.length)throw Error('Duplicate leave tenure tier');
 return rules;
}
async function showPolicy(s,h,oid,dev){
 const result=await call(h,oid,dev,'policy'),p=result.policy;const st=s.dataState.leaveCenter={oid,dev,manager:true,canEdit:result.can_edit};
 const staffButton='<div class="row">'+btn('Staff balances / grants / manager access',act('leave-center-staff',oid),'primary')+'</div>';
 const intro='<div class="notice">Leave balance management is opt-in. No historic leave or payroll records are changed. Set actual joining dates before tenure rules can grant credit. Highest eligible tier per leave type and frequency credits once per period; new rules apply prospectively.</div>';
 if(!result.can_edit){h.modal('Leave policy (Developer locked)',intro+staffButton+'<p>Company policy editing is locked by Developer.</p>'+table(['Leave type','Service months','Frequency','Days'],(p.rules||[]).map(r=>[E(r.type),E(r.months),E(r.cadence),E(r.days)])));return;}
 h.modal('Leave policy & balance center',form(intro+staffButton+
 check('Enable managed leave credits and approval balance checks','enabled',!!p.enabled)+
 '<h3>Automatic compensatory off (CO)</h3>'+check('Credit 1 CO for completed biometric duty on published weekly off or company holiday','co_automatic',!!p.co_automatic)+
 field('Minimum verified duty minutes (0 = any valid completed IN–OUT)','co_min_minutes','number',p.co_min_minutes??0,'required min="0" max="1440"')+
 field('Unused CO expiry deduction per month (0 = no deduction)','co_lapse_days','number',p.co_lapse_days??0,'required min="0" max="31"')+
 field('Extra full months before lapse (0 = month-end)','co_grace_months','number',p.co_grace_months??0,'required min="0" max="12"')+
 '<p class="muted small">Example: 4 CO earned in December, grace 0 and deduction 2: if no approved CO is taken in December, 2 unused CO lapse at January start (2 remain). Grace 1 waits until February. Minimum minutes 0 credits any valid complete biometric duty pair; missing or ambiguous punches never earn CO. Reserved leave is protected. New punch pairs are prioritized for automatic reconciliation.</p>'+
 check('Allow unpaid leave only after paid leave balances are exhausted','unpaid_when_empty',!!p.unpaid_when_empty)+
 (dev?check('Allow Owner and delegated managers to edit leave entitlements','owner_edit',p.owner_edit!==false):'')+
 '<h3>Service / tenure-based leave rules</h3><p class="muted small">Example: CL, 3 months, monthly, 2 days; PL, 12 months, yearly, 6 days. Choose skip to remove a rule. Changes do not remove already credited or used leave.</p><div id="leave-rule-list">'+(p.rules||[]).map((r,i)=>row(i,r)).join('')+'</div><button type="button" class="btn" id="leave-rule-add">+ Add tenure rule</button>'+reason(),'Save leave policy'),async v=>{
 const rules=collectLeaveRules(v);await call(h,oid,dev,'policy_save',{...v,rules,expected_updated_at:p.updated_at||null});await showPolicy(s,h,oid,dev);U.toast('Leave policy saved');return false;
 });
 let n=(p.rules||[]).length;U.$('#leave-rule-add').onclick=()=>{if(n>=36)return U.toast('Maximum 36 rules',true);U.$('#leave-rule-list').insertAdjacentHTML('beforeend',row(n++));};
}
async function showStaff(s,h,st,q='',after=''){
 const r=await call(h,st.oid,st.dev,'staff',{q,after});st.rows=r.rows;st.q=q;st.after=after;st.next=r.next;
 h.modal('Leave staff balances',form((st.manager?'<p class="muted">Search staff, grant leave, set joining date, or authorize a reporting manager. Only authorized direct reports are shown for delegated managers.</p>':'')+
 field('Employee ID or name','q','search',q,'maxlength="100"')+
 table(['Staff','Joining date','Status','Actions'],r.rows.map(m=>[E(m.employee_code+' · '+m.name)+(m.department?'<br><small>'+E(m.department)+'</small>':''),E(m.joining_date||'Not set'),pill(m.enabled&&!m.suspended?'active':'inactive'),
 btn('Open balance',act('leave-center-person',m.id),'primary')+(st.manager&&st.canEdit&&(m.report_count>0||m.manager_permission)?btn(m.manager_permission?'Manager access ON':'Grant manager access',act('leave-center-delegate',m.id)):'')] ),'No matching staff')+
 '<div class="row">'+(after?btn('First page','leave-center-first'):'')+(r.next?btn('Next 50','leave-center-next'):'')+(st.manager?btn('Policy',act('leave-center-policy',st.oid)):'')+'</div>','Search'),async v=>{await showStaff(s,h,st,v.q,'');return false;});
}
async function showPerson(s,h,st,mid,self=false){
 const b=await call(h,st.oid,st.dev,'balance',self?{}:{member_id:mid});st.person=mid;st.balance=b;st.canEditPerson=b.can_edit;
 const m=(st.rows||[]).find(x=>x.id===mid);
 h.modal(self?'My leave balance':'Leave balance · '+(m?m.employee_code+' · '+m.name:'Employee'),leaveBalanceHtml(b)+
 (b.can_edit&&!self?'<div class="row">'+btn('Set joining date','leave-center-joining','primary')+btn('Grant leave days','leave-center-grant','primary')+btn('Deduct unused days','leave-center-deduct')+'</div>':'')+
 (self&&b.can_manage_team?'<div class="row">'+btn('Manage my reporting staff',act('leave-center-staff',st.oid),'primary')+'</div>':'')+
 (!self?'<div class="row">'+btn('← Staff balances',act('leave-center-staff',st.oid))+'</div>':'')+
 ((b.lapses||[]).length?'<h3>CO expiry history</h3>'+table(['Month with no CO use','CO lapsed'],b.lapses.map(x=>[E(x.period?.slice(0,7)),E(x.amount)])):'')+'<h3>Recent credit history</h3>'+table(['Type / source','Earned on','Days','Expiry','Reason'],(b.history||[]).map(x=>[E(x.leave_type)+'<br><small>'+E(x.source)+'</small>',E(x.earned_on),E(x.amount)+' ('+E(x.available)+' unused)',E(x.expires_on||'Carry forward'),E(x.reason||'—')]),'No leave credits yet'));
}
export async function openMyLeaveBalance(s,h){
 const st=s.dataState.leaveCenter={oid:s.org,dev:false,manager:false,canEdit:false};
 await showPerson(s,h,st,s.data.me.id,true);
}
export async function leaveCenterAction(action,s,h){
 const [cmd,id]=action.split(':');if(!cmd.startsWith('leave-center-'))return false;
 const dev=s.org===null,oid=dev?(id||s.dataState.leaveCenter?.oid):s.org;
 if(cmd==='leave-center-my'){if(dev)throw Error('Employee workspace required');await openMyLeaveBalance(s,h);return true;}
 if(cmd==='leave-center-policy'){await showPolicy(s,h,oid,dev);return true;}
 let st=s.dataState.leaveCenter;
 if(cmd==='leave-center-staff'&&(!st||st.oid!==oid||st.dev!==dev)){
  if(dev||s.data.me.role==='owner'){const p=await call(h,oid,dev,'policy');st=s.dataState.leaveCenter={oid,dev,manager:true,canEdit:p.can_edit};}
  else st=s.dataState.leaveCenter={oid,dev:false,manager:false,canEdit:false};
 }
 if(!st||st.dev!==dev||(!dev&&st.oid!==s.org))throw Error('Open leave center first');
 if(cmd==='leave-center-staff'){await showStaff(s,h,st,st.q||'','');return true;}
 if(cmd==='leave-center-next'||cmd==='leave-center-first'){await showStaff(s,h,st,st.q||'',cmd==='leave-center-next'?st.next:'');return true;}
 if(cmd==='leave-center-person'){if(!(st.rows||[]).some(x=>x.id===id))throw Error('Select staff first');await showPerson(s,h,st,id);return true;}
 if(cmd==='leave-center-delegate'){
  if(!st.manager||!st.canEdit)throw Error('Owner or Developer permission required');const m=st.rows.find(x=>x.id===id);if(!m)throw Error('Select reporting manager');
  h.modal('Reporting manager leave access · '+m.name,form('<div class="notice">This grants permission only for active direct reports: view their balances, set actual joining date, grant or deduct unused leave. It does not grant company-wide policy editing or self-credit.</div>'+check('Allow Leave Balance Management','enabled',!!m.manager_permission)+reason(),'Save manager access'),async v=>{await call(h,st.oid,st.dev,'delegate',{member_id:id,...v});await showStaff(s,h,st,st.q||'',st.after||'');return false;});return true;
 }
 if(['leave-center-joining','leave-center-grant','leave-center-deduct'].includes(cmd)){
  if(!st.person||!st.canEditPerson)throw Error('Leave entitlement editing unavailable');
  const operation=cmd.split('-').at(-1),mid=st.person,b=st.balance,operation_id=globalThis.crypto.randomUUID();
  if(operation!=='joining'&&!b.managed)throw Error('Enable company leave policy first');
  h.modal(operation==='joining'?'Actual joining date':operation==='grant'?'Credit leave days':'Deduct unused leave',form((operation==='joining'?field('Actual employment joining date','joining_date','date',b.joining_date||'','required max="'+today()+'"'):select('Leave type','type',typeOptions,'CL')+field('Number of days','days','number',1,'required min="1" max="366" step="1"')+(operation==='grant'?field('Expiry date (optional)','expires_on','date','','min="'+today()+'"'):''))+reason(),'Save audited change'),async v=>{await call(h,st.oid,st.dev,operation,{member_id:mid,...v,operation_id});await showPerson(s,h,st,mid);return false;});return true;
 }
 throw Error('Unknown leave center action');
}
export const getLeaveApplicationBalance=(s,h,forDate)=>call(h,s.org,false,'balance',forDate?{for_date:forDate}:{});
