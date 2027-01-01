import * as U from './ui.js';
const {E,btn,check,form,fmt,mins}=U;
export const isCalculatedBoundary=p=>p?.source==='continuous_boundary';
export const hasContinuousBoundary=punches=>(punches||[]).some(isCalculatedBoundary);
const duration=(a,b)=>mins(Math.max(0,Math.floor((Date.parse(b)-Date.parse(a))/60000)));
export function continuousDutyPreviewHtml(result){
 const c=result.candidate;
 if(!c)return '<div class="notice warning">No complete continuous-duty candidate. A real arrival and departure scan close to two adjacent published shifts are required. An 8 AM exit/entry, extra scan, leave, or other ambiguity keeps normal attendance correction.</div>';
 return '<div class="notice"><strong>Actual biometric IN: '+E(fmt(c.first_at))+'</strong><br>Actual biometric OUT: '+E(fmt(c.last_at))+'<br>Continuous elapsed time: '+E(duration(c.first_at,c.last_at))+'<br>Roster split: '+E(fmt(c.boundary))+' (calculated, not a machine scan)</div>'+
 '<div class="form-grid" style="margin-top:12px"><div class="notice"><strong>'+E(c.first_date)+'</strong><br>'+E(fmt(c.first_at))+' → '+E(fmt(c.boundary))+'<br>'+E(duration(c.first_at,c.boundary))+'</div><div class="notice"><strong>'+E(U.nextDay(c.first_date))+'</strong><br>'+E(fmt(c.boundary))+' → '+E(fmt(c.last_at))+'<br>'+E(duration(c.boundary,c.last_at))+'</div></div>'+
 '<p class="muted small">Confirm continuous presence across both shifts, including any required breaks and safe staffing. This does not add a biometric scan or modify roster, publish salary, or approve overtime. Company attendance/payroll rules still apply.</p>';
}
const reasonField='<label>Verification reason<textarea name="reason" required minlength="3" maxlength="1000" rows="3" placeholder="Confirm how the full continuous duty was verified"></textarea></label>';
export async function openContinuousDutyReview(h,{org,member,date,stillValid,afterSave}){
 if(!stillValid())throw Error('Attendance workspace changed');
 const call=(action,data)=>h.api.rpc('continuous_duty',{p_org:org,p_action:action,p_data:{member_id:member,date,...data}});
 const result=await call('preview',{});
 if(!stillValid())return;
 const c=result.candidate;
 if(result.approved){
  h.modal('Continuous duty approval',form(continuousDutyPreviewHtml(result)+'<div class="notice '+(result.stale?'warning':'success')+'">'+(result.stale?'Approval no longer matches current punches or roster. It is not applied.':'Approved; both duty dates use the calculated boundary.')+'</div>'+check('Confirm revoke this allocation','confirmed',false)+reasonField,'Revoke approval'),async v=>{
    if(!stillValid())throw Error('Attendance workspace changed');
    if(v.confirmed!==true&&v.confirmed!=='on')throw Error('Confirm revocation first');
    await call('revoke',{date:result.first_date,approval_id:result.approval_id,confirmed:true,reason:v.reason});
    await afterSave();return false;
  });return;
 }
 if(!c||result.can_approve===false){h.modal('Continuous duty review',continuousDutyPreviewHtml(result)+(c?'<div class="notice warning">Review window has expired.</div>':''));return;}
 h.modal('Confirm continuous duty',form(continuousDutyPreviewHtml(result)+check('I verified the staff worked continuously across both roster dates','confirmed',false)+reasonField,'Approve continuous duty'),async v=>{
  if(!stillValid())throw Error('Attendance workspace changed');
  if(v.confirmed!==true&&v.confirmed!=='on')throw Error('Confirm verified continuous duty first');
  await call('approve',{date:result.first_date,fingerprint:c.fingerprint,confirmed:true,reason:v.reason});
  await afterSave();return false;
 });
}
