import * as U from './ui.js';
const {E,btn,field,select,textarea,check,table,form,fmt}=U;
const call=(api,org,act,data={})=>api.rpc('branch_transfer',{p_org:org,p_action:act,p_data:data});
const route=(cmd,o,m='')=>cmd+':'+o+(m?':'+m:'');
export async function branchTransferAction(act,s,h){
 const [cmd,oid,mid]=act.split(':');
 if(!['branch-transfer','branch-transfer-page'].includes(cmd))return false;
 if(!oid||s.org===null&&s.ctx?.developer_master!==true||s.org!==null&&(s.org!==oid||s.data?.me?.role!=='owner'))throw Error('Company Owner or Master Developer required');
 const {api,modal}=h;
 const session=cmd==='branch-transfer-page'?s.dataState.branchTransferSession:{oid,mid};if(!session||session.oid!==oid)throw Error('Open branch transfer first');s.dataState.branchTransferSession=session;
 const valid=()=>s.dataState.branchTransferSession===session&&(s.org===null?s.ctx?.developer_master===true:s.org===oid&&s.data?.me?.role==='owner');
 const guard=()=>{if(!valid())throw Error('Workspace changed; reopen branch transfer');};
 if(cmd==='branch-transfer-page'){
  const st=s.dataState.branchTransferList;if(st?.oid!==oid)throw Error('Open branch transfer first');await list(st.q,st.rows.at(-1)?.employee_code||'');return true;
 }
 async function list(q='',after=''){
  guard();const r=await call(api,oid,'list',{q,after});if(!valid())return;s.dataState.branchTransferList={oid,q,rows:r.rows};const el=U.$('#branch-transfer-results');if(!el)return;
  el.innerHTML=table(['Employee','Role','Action'],r.rows.map(m=>[E(m.employee_code+' · '+m.name),E(m.role),btn('Review transfer',route('branch-transfer',oid,m.id),'primary')]),'No active staff found')+(r.rows.length===50?btn('Next 50',route('branch-transfer-page',oid)):'')+(after?btn('First page',route('branch-transfer',oid)):'');
 }
 if(!mid){
  modal('Branch Transfer Center',form('<div class="notice">Move an active staff member to another branch of the same company, keeping Employee ID and account history. Only current clean duty boundaries are supported; never move between companies.</div>'+field('Search Employee ID or name','q','search','','maxlength="100"')+'<div id="branch-transfer-results">Loading…</div>','Search staff'),async v=>{await list(v.q);return false;});await list();return true;
 }
 guard();const x=await call(api,oid,'get',{member_id:mid});if(!valid())return true;
 const branches=x.branches.map(b=>[b.id,b.code+' · '+b.name]);
 const managers=[['','No reporting manager'],...x.managers.map(m=>[m.id,m.employee_code+' · '+m.name+' ('+m.role+' · '+(x.branches.find(b=>b.id===m.branch_id)?.code||'current/other branch')+')'])];
 const intro='<div class="notice"><strong>'+E(x.employee_code+' · '+x.name)+'</strong><p>Current branch: '+E(x.branch||'Not assigned')+'. Current-day transfer only; existing and future roster and requests must first be resolved. No biometric device mapping changes; prepare destination device independently.</p></div>';
 const history='<h3>Branch transfer history</h3>'+table(['Effective time (IST)','From','To','Reason'],x.history.map(t=>[E(fmt(t.effective_at)),E(t.source),E(t.destination),E(t.reason)]),'No branch transfer recorded');
 const back=btn('Back to staff list',route('branch-transfer',oid));
 if(!branches.length){modal('Branch Transfer · '+x.name,intro+'<p>Add a second branch first.</p>'+history+back);return true;}
 function choose(){
  modal('Branch Transfer · '+x.name,form(intro+select('Destination branch','branch_id',branches,branches[0][0])+select('New reporting manager (same destination or company Owner)','manager_id',managers,'')+'<p class="muted small">Manager options are verified against the selected branch during preview. Selecting none removes the reporting manager.</p>'+history+back,'Preview transfer'),async v=>{
   guard();const payload={member_id:mid,branch_id:v.branch_id,manager_id:v.manager_id};const a=await call(api,oid,'preview',payload);if(!valid())return false;
   const summary='<div class="notice"><strong>'+E(a.employee_code+' · '+a.name)+'</strong><p>'+E(a.from_branch)+' → '+E(a.to_branch)+' · '+E(a.effective_date)+' IST · New manager: '+E(a.manager||'Not available')+'</p></div>';
   const warnings='<h3>Review before transfer</h3>'+a.warnings.map(w=>'<p class="muted small">'+E(w)+'</p>').join('');
   if(a.blockers.length){modal('Transfer cannot proceed',summary+a.blockers.map(b=>'<div class="notice warning">'+E(b)+'</div>').join('')+warnings+btn('Choose again / refresh',route('branch-transfer',oid,mid),'primary'));return false;}
   modal('Confirm immediate branch transfer',form(summary+warnings+field('Type exact Employee ID','employee_code','text','','required maxlength="60"')+textarea('Transfer reason','reason','','required minlength="3" maxlength="1000"')+check('I confirm this branch and manager change, checked both biometric devices, and understand it takes effect immediately','confirmed',false,'required')+btn('Cancel / choose again',route('branch-transfer',oid,mid)),'Transfer now'),async c=>{
    guard();if(!c.confirmed||c.employee_code!==a.employee_code)throw Error('Confirm exact Employee ID');
    await call(api,oid,'commit',{...payload,version:a.version,employee_code:c.employee_code,reason:c.reason,confirmed:true});U.toast('Branch transfer recorded. Employee ID and historical rows preserved.');return true;
   });return false;
  });
 }
 choose();return true;
}
