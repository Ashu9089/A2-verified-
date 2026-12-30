import * as U from './ui.js';
import {regionalAllows} from './regional.js';
import {swapRequestPreviewHtml} from './swap-center.js';
const {E,btn,field,select,check,form,textarea,table,pill,fmt}=U;
const rpc=(h,oid,action,data)=>h.api.rpc('developer_swap_approval',{p_org:oid,p_action:action,p_data:data});
export function developerSwapButton(s,r){
 if(r.kind!=='swap')return '';
 if(r.status==='approved'&&(r.developer_final_approved||r.details?.developer_final_approved))return '<span class="pill green">Developer approved</span>';
 if(!['pending','manager_approved'].includes(r.status))return '';
 if(!(r.partner_accepted??r.details?.partner_accepted))return '<span class="muted small">Waiting for colleague to Accept</span>';
 return regionalAllows(s,'control-swap-approve:'+r.id)?btn('Final Approve','control-swap-approve:'+r.id,'primary'):'Roster + approvals permission required';
}
async function showList(s,h,st){
 const {rows,more}=await rpc(h,st.oid,'list',{q:st.q,status:st.status,page:st.page});
 if(s.org!==null||s.dataState.developerSwapReview!==st)return;
 h.modal('Developer Shift Swap approvals',form(
 '<div class="notice">Only colleague-accepted swaps can receive final Developer approval. Both published roster entries will exchange and lock. No company approval setting is changed.</div>'+
 field('Search requester or colleague ID / name','q','search',st.q,'maxlength="100"')+
 select('Status','status',[['pending','Pending (including manager-approved)'],['approved','Approved'],['all','All requests']],st.status)+
 table(['Requester','Colleague','Duty date','Status','Action'],rows.map(r=>[E(r.employee_code+' · '+r.name),E((r.partner_code||'')+' · '+(r.partner_name||'Unknown colleague')),E(r.start_date),pill(r.status),developerSwapButton(s,r)]),'No shift swap requests found.')+
 '<div class="row wrap">'+(st.page?btn('Previous','control-swap-page:prev'):'')+(more?btn('Next 50','control-swap-page:next'):'')+'</div>','Search requests'),
 async v=>{st.q=v.q;st.status=v.status;st.page=0;await showList(s,h,st);return false;});
}
export async function developerSwapApprovalAction(act,s,h){
 const [cmd,id]=act.split(':');
 if(!['control-swap-approvals','control-swap-page','control-swap-approve'].includes(cmd))return false;
 if(s.org!==null||!regionalAllows(s,act))throw Error('Developer roster and approvals permission required');
 if(cmd==='control-swap-approvals'){
  const st={oid:id,q:'',status:'pending',page:0};s.dataState.developerSwapReview=st;s.dataState.controlOrg=id;
  await showList(s,h,st);return true;
 }
 if(cmd==='control-swap-page'){
  const st=s.dataState.developerSwapReview;if(!st)throw Error('Open Shift Swap approvals first');
  st.page=Math.max(0,st.page+(id==='next'?1:-1));await showList(s,h,st);return true;
 }
 const oid=s.dataState.controlOrg;if(!oid)throw Error('Open the company approval review first');
 const p=await rpc(h,oid,'preview',{id});
 if(s.org!==null||s.dataState.controlOrg!==oid)return true;
 const requester=p.requester.employee_code+' · '+p.requester.name,colleague=p.colleague.employee_code+' · '+p.colleague.name;
 const places=d=>Array.isArray(d.shift_blocks)?d.shift_blocks.map(b=>b.place||'Not specified').join(' / ')||'Not specified':'Not specified';
 h.modal('Final Approve Shift Swap',form(
 '<div class="notice"><strong>'+E(requester)+'</strong><br>⇄ '+E(colleague)+'<br>'+E(p.date)+' · colleague accepted ✓</div>'+
 swapRequestPreviewHtml({start_date:p.date,details:{own_roster:p.own,partner_roster:p.partner,cutoff:p.cutoff,approval_mode:p.approval_mode}})+
 '<div class="notice">Requester duty place: '+E(places(p.own))+' → '+E(places(p.partner))+'<br>Colleague duty place: '+E(places(p.partner))+' → '+E(places(p.own))+'</div>'+
 '<div class="notice warning">Final Developer approval replaces any remaining manager/Owner approval for this request only. Both shifts are exchanged and protected. The original history is audited.</div>'+
 '<p class="muted">Staff reason: '+E(p.reason||'—')+'</p>'+
 textarea('Developer approval reason','reason','','required minlength="3" maxlength="1000"')+
 check('I confirm both employees, the date and the roster exchange','confirmed',false,'required'),'Final Approve & Swap'),async v=>{
  if(!v.confirmed||v.reason.trim().length<3)throw Error('Confirm both rosters and enter a reason');
  if(s.org!==null||s.dataState.controlOrg!==oid)throw Error('Company changed; reopen approval');
  const r=await rpc(h,oid,'approve',{id,version:p.version,reason:v.reason,confirmed:true});
  if(!r.ok)throw Error('Approval not confirmed');
  U.toast('Shift swap approved; both roster entries locked');
  // Re-query rather than reusing stale request rows.
  const st={oid,q:'',status:'pending',page:0};s.dataState.developerSwapReview=st;await showList(s,h,st);return false;
 });
 return true;
}
