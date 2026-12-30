import * as U from './ui.js';
const {E,btn,form,check,textarea,pill,field,select,table}=U;
const rpc=(h,oid,action,data={})=>h.api.rpc('leave_handover_policy',{p_org:oid,p_action:action,p_data:data});
const master=(s,oid)=>{if(s.org!==null||s.data?.regional||!oid)throw Error('Master Developer required');};
const same=(s,st)=>s.org===null&&!s.data?.regional&&s.dataState.leaveHandoverPolicy===st;
const reason=()=>textarea('Audit reason','reason','','required minlength="3" maxlength="500"');
const mode=v=>v===true?'on':v===false?'off':'inherit';
export function leaveRangeDays(start,end){if(!/^\d{4}-\d{2}-\d{2}$/.test(start||'')||!/^\d{4}-\d{2}-\d{2}$/.test(end||''))return 0;const a=Date.parse(start+'T00:00:00Z'),b=Date.parse(end+'T00:00:00Z');return Number.isFinite(a)&&Number.isFinite(b)&&b>=a?Math.floor((b-a)/86400000)+1:0;}
export function handoverFields(r){return r?.required!==true?'':field('Find colleague by Employee ID or name','handover_search','search','','maxlength="100" placeholder="Search colleague"')+select('Handover colleague','partner_id',[['','Select colleague'],...(r.rows||[]).map(m=>[m.id,m.employee_code+' · '+m.name])],'','required')+'<p id="handover-search-status" class="muted small" aria-live="polite" '+(r.profile_ready&&(r.rows||[]).length?'hidden':'')+'>'+E(!r.profile_ready?'Ask your Owner to complete your profile.':(r.rows||[]).length?'':'No eligible colleagues.')+'</p>'+field('Handover details','handover','text','','maxlength="500" placeholder="Task handover"');}
async function list(s,h,st,after=''){
 const r=await rpc(h,st.oid,'staff',{q:st.q,after});if(!same(s,st))throw Error('Company changed');
 st.rows=r.rows||[];st.next=r.next;
 const el=U.$('#leave-handover-staff');if(el)el.innerHTML=table(['Employee','Effective handover','Individual setting','Action'],st.rows.map(m=>[E(m.employee_code+' · '+m.name)+'<br><small>'+E(m.role+' · '+(m.department||'—'))+'</small>',pill(m.required?'ON':'OFF'),E(mode(m.override)),btn('Set permission','leave-handover-staff:'+st.oid+':'+m.id)]),'No matching staff')+(after?btn('First page','leave-handover-page:'+st.oid+':first'):'')+(st.next?btn('Next page','leave-handover-page:'+st.oid+':next'):'');
}
async function center(s,h,oid,q=''){
 master(s,oid);const st=s.dataState.leaveHandoverPolicy={oid,q};const p=await rpc(h,oid,'status');if(!same(s,st))throw Error('Company changed');
 h.modal('Leave handover permissions',form('<div class="notice">Owner’s company setting is the default. Master Developer may explicitly turn handover ON or OFF for a staff member. Inherit follows the company setting. Existing leave requests and approvals do not change.</div><div class="row wrap">'+pill('Company default: '+(p.default_required?'ON':'OFF'))+btn('Company default','leave-handover-default:'+oid,'primary')+'</div>'+field('Search employee ID or name','q','search',q,'maxlength="100"')+'<div id="leave-handover-staff">Loading…</div>','Search staff'),async v=>{if(!same(s,st))throw Error('Company changed');st.q=v.q;await list(s,h,st);return false;});await list(s,h,st);
}
export async function leaveHandoverAction(act,s,h){
 const [cmd,oid,arg]=act.split(':');
 if(!['leave-handover-policy','leave-handover-page','leave-handover-default','leave-handover-staff'].includes(cmd))return false;
 master(s,oid);if(cmd==='leave-handover-policy'){await center(s,h,oid);return true;}
 const st=s.dataState.leaveHandoverPolicy;if(!st||oid!==st.oid||!same(s,st))throw Error('Open handover permissions');
 if(cmd==='leave-handover-page'){await list(s,h,st,arg==='next'?st.next||'':'');return true;}
 if(cmd==='leave-handover-default'){const p=await rpc(h,oid,'status');if(!same(s,st))throw Error('Company changed');h.modal('Company handover default',form(check('Require colleague handover for new leave requests','required',p.default_required===true)+reason(),'Save'),async v=>{if(!same(s,st)||typeof v.required!=='boolean')throw Error('Choose ON or OFF');await rpc(h,oid,'save_default',{required:v.required,reason:v.reason});await center(s,h,oid,st.q);return false;});return true;}
 const m=st.rows.find(x=>x.id===arg);if(!m)throw Error('Choose a listed employee');
 h.modal('Leave handover · '+m.name,form('<div class="row">'+E(m.employee_code)+' '+pill(m.required?'ON':'OFF')+'</div>'+select('Individual permission','mode',[['inherit','Inherit company default'],['on','ON — require handover'],['off','OFF — hide handover']],mode(m.override))+reason(),'Save'),async v=>{if(!same(s,st)||!['inherit','on','off'].includes(v.mode))throw Error('Choose permission');await rpc(h,oid,'save_staff',{member_id:m.id,mode:v.mode,reason:v.reason});await center(s,h,oid,st.q);return false;});return true;
}
