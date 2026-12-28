import * as U from './ui.js';
const {E,btn,field,textarea,check,table,form,fmt}=U;
const rpc=(api,org,action,data={})=>api.rpc('staff_trash',{p_org:org,p_action:action,p_data:data});
export async function staffTrashAction(act,s,h){
 const [cmd,oid,mid]=act.split(':');
 if(!['dev-staff-trash','dev-staff-trash-list','dev-staff-restore','dev-staff-trash-page'].includes(cmd))return false;
 if(s.org!==null||s.data?.regional)throw Error('Master Developer required');
 const {api,modal}=h;
 async function list(org,q='',after=''){
  const r=await rpc(api,org,'list',{q,after});
  s.dataState.staffTrash={org,q,rows:r.rows};
  const box=U.$('#staff-trash-results');if(!box)return;
  box.innerHTML=table(['Employee','Role','Removed (IST)','Action'],r.rows.map(m=>[E(m.employee_code+' · '+m.name),E(m.role),E(fmt(m.staff_trashed_at)),btn('Restore','dev-staff-restore:'+org+':'+m.id)]),'Trash is empty or no matching staff.')+(r.rows.length===50?btn('Next 50','dev-staff-trash-page:'+org):'')+(after?btn('First page','dev-staff-trash-list:'+org):'');
 }
 if(cmd==='dev-staff-trash-list'){
  modal('Staff Trash / Restore',form('<div class="notice">Removed staff cannot log into this company and do not appear in employee lists. Historical records remain intact. Restore returns the account as inactive; activate separately if needed.</div>'+field('Search Employee ID or name','q','search','','maxlength="100"')+'<div id="staff-trash-results">Loading…</div>','Search Trash'),async v=>{await list(oid,v.q);return false;});
  await list(oid);return true;
 }
 if(cmd==='dev-staff-trash-page'){const p=s.dataState.staffTrash;if(!p||p.org!==oid)throw Error('Open Staff Trash first');await list(oid,p.q,p.rows.at(-1)?.employee_code||'');return true;}
 const {member:m}=await rpc(api,oid,'get',{member_id:mid}),restore=cmd==='dev-staff-restore';
 if(restore!==!!m.staff_trashed_at)throw Error('Account state changed. Refresh first.');
 modal((restore?'Restore employee · ':'Delete to Trash · ')+m.name,form('<div class="notice warning">'+E(m.employee_code+' · '+m.name)+'<p>'+(restore?'Restore as inactive. Activate separately if needed.':'Hide from employee directory and block company access. Attendance, payroll, documents and account history remain. This does not delete access to other companies.')+'</p></div>'+field('Type exact Employee ID to confirm','employee_code','text','','required maxlength="60"')+textarea('Audit reason','reason','','required minlength="3" maxlength="1000"')+check(restore?'I confirm restore as inactive':'I confirm moving this employee to Trash','confirmed',false,'required'),restore?'Restore employee':'Delete to Trash'),async v=>{
  if(!v.confirmed||v.employee_code!==m.employee_code)throw Error('Confirmation and matching Employee ID required');
  await rpc(api,oid,restore?'restore':'trash',{member_id:mid,employee_code:v.employee_code,reason:v.reason,confirmed:true});
 });
 return true;
}
