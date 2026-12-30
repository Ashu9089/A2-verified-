import * as U from './ui.js';
import {regionalAllows} from './regional.js';
const {E,btn,field,textarea,check,form,table}=U;
export const codeCorrectionButton=(s,m,oid)=>m&&m.role!=='owner'&&!m.staff_trashed_at&&
 (s.org===null?regionalAllows(s,'employee-code-correction:'+oid+':'+m.id):
 s.data?.me?.role==='owner'&&!(m.developer_locked_fields||[]).includes('employee_code'))?
 btn('Correct Employee ID','employee-code-correction:'+oid+':'+m.id,'primary'):'';
export async function employeeCodeCorrectionAction(act,s,h){
 const [cmd,oid,mid]=act.split(':');if(cmd!=='employee-code-correction')return false;
 const dev=s.org===null;if(!oid||!mid||!dev&&s.org!==oid||dev&&!regionalAllows(s,act)||!dev&&s.data?.me?.role!=='owner')throw Error('Authorized company owner or developer required');
 const call=(action,data)=>h.api.rpc('employee_code_correction',{p_org:oid,p_action:action,p_data:{...data,member_id:mid,developer:dev}});
 const m=(s.data?.members||[]).find(x=>x.id===mid)||(s.dataState?.controlRows||[]).find(x=>x.id===mid);
 h.modal('Correct Employee ID',form('<div class="notice">Use this only when an employee was assigned the wrong biometric ID. Do not use it for a legitimate machine renumbering of the same person without reviewing historical records.</div>'+
 (m?'<p>'+E(m.name)+' · Current ID: '+E(m.employee_code)+'</p>':'')+field('Correct machine Employee ID','new_code','text','','required maxlength="60"'),'Review biometric mapping'),async v=>{
  const p=await call('preview',{new_code:v.new_code});
  const summary='<div class="notice">Current ID: <strong>'+E(p.old_code)+'</strong><br>Correct ID: <strong>'+E(p.new_code)+'</strong><br>Wrongly attached raw scans to unlink: <strong>'+E(p.wrong_scans)+'</strong><br>Correct ID scans awaiting next sync: '+E(p.correct_pending)+'</div>'+
    table(['Other machine ID','Scans'],(p.wrong_codes||[]).map(x=>[E(x.employee_code),E(x.scans)]),'No wrong linked scans.')+
    '<p>Original machine records and audit evidence remain safe. Leave, roster and published payroll are not rewritten. Unlinked scans can map to the correct employee when registered.</p>';
  if(p.blocker){h.modal('Correction requires review',summary+'<div class="notice">'+E(p.blocker)+'</div>');return false;}
  h.modal('Confirm ID correction',form(summary+check('I verified the other machine IDs do NOT belong to this staff member','confirmed',false,'required')+field('Type the correct Employee ID again','confirm_code','text','','required maxlength="60"')+textarea('Audit reason','reason','','required minlength="3" maxlength="1000"'),'Correct ID and biometric mapping'),async v2=>{
   if(!v2.confirmed||String(v2.confirm_code).trim().toUpperCase()!==p.new_code)throw Error('Confirm the exact correct machine ID');
   await call('apply',{new_code:p.new_code,version:p.version,...v2});return true;
  });return false;
 });return true;
}
