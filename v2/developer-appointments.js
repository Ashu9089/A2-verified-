import * as U from './ui.js';
import {regionalAllows} from './regional.js';
const {E,btn,field,select,textarea,check,form,table,pill,fmt,toast}=U;
const rpc=(api,org,action,data={})=>api.rpc('developer_appointment',{p_org:org,p_action:action,p_data:data});
const row=(...xs)=>'<div class="row">'+xs.join('')+'</div>';
const stateText=x=>{const t=x.state==='accepted'?'Received':U.title(x.state);return x.deleted_at?'Trash · '+t:t;};
function rowsHtml(st){
 return table(['Employee ID / name','Reference','Position / joining date','Status','Receipt','Removed on / reason','Action'],st.rows.map(x=>[
 E(x.employee_code)+'<div class="muted small">'+E(x.name)+'</div>',E(x.reference),E(x.position||'—')+'<div class="muted small">'+E(x.effective_date||'—')+'</div>',
 pill(stateText(x))+'<div class="muted small">'+E(x.deleted_at?'Access OFF':x.view_enabled||x.state==='accepted'?'View ON':'View OFF')+'</div>',x.accepted_at?E(fmt(x.accepted_at)):'Pending',x.deleted_at?E(fmt(x.deleted_at))+'<div class="muted small">'+E(x.delete_reason||'')+'</div>':'—',
 x.deleted_at?btn('Restore','dev-appointment-restore:'+x.id,'primary'):btn('Delete to Trash / Access OFF','dev-appointment-trash:'+x.id,'danger')
 ]),'No matching appointment letters.')+row(st.history.length?btn('Previous','dev-appointment-prev'):'',st.next?btn('Next 50','dev-appointment-next','primary'):'');
}
async function load(s,h,st){
 const r=await rpc(h.api,st.oid,'list',{category:st.category,q:st.q,member_id:st.member||null,after_at:st.after?.at||'',after_id:st.after?.id||''});
 if(s.org!==null||s.dataState.devAppointments!==st)return;st.rows=r.rows||[];st.next=r.next||null;
 const el=U.$('#dev-appointment-rows');if(el)el.innerHTML=rowsHtml(st);
}
function open(s,h,st){
 h.modal('Developer · Appointment Letters',form('<div class="notice">Delete to Trash turns that letter’s access OFF, hides it from Owner/employee and stops new PDF downloads. Original terms, signed receipts and audit history remain protected. Restore returns the exact original letter.</div><div class="form-grid">'+field('Search employee ID / name / reference','q','search',st.q,'maxlength="100"')+select('List','category',[['active','Not deleted'],['trash','Trash'],['all','All letters']],st.category)+'</div><div id="dev-appointment-rows">Loading…</div>','Search'),async v=>{st.q=v.q||'';st.category=v.category;st.after=null;st.history=[];await load(s,h,st);return false;});
 return load(s,h,st);
}
export async function developerAppointmentAction(act,s,h){
 const [cmd,id,member]=act.split(':');
 if(!cmd.startsWith('dev-appointment-'))return false;
 if(s.org!==null||!regionalAllows(s,act))throw Error('Developer appointment permission required');
 if(cmd==='dev-appointment-list'){
  if(!id)throw Error('Open a company first');
  const st={oid:id,member:member||'',category:'active',q:'',history:[],after:null,rows:[]};s.dataState.devAppointments=st;await open(s,h,st);return true;
 }
 const st=s.dataState.devAppointments;if(!st)throw Error('Open the company appointment list first');
 if(cmd==='dev-appointment-next'){if(st.next){st.history.push(st.after);st.after=st.next;await load(s,h,st);}return true;}
 if(cmd==='dev-appointment-prev'){if(st.history.length){st.after=st.history.pop();await load(s,h,st);}return true;}
 if(cmd==='dev-appointment-trash'||cmd==='dev-appointment-restore'){
  const x=st.rows.find(y=>y.id===id);if(!x)throw Error('Refresh appointment list');
  const trash=cmd.endsWith('trash');if(trash===!!x.deleted_at)throw Error('Refresh appointment list');
  h.modal((trash?'Delete to Trash':'Restore')+' · '+x.reference,form('<div class="notice '+(trash?'warning':'')+'"><strong>'+E(x.employee_code+' · '+x.name)+'</strong><br>'+E(trash?'This turns OFF this appointment letter and hides it from Owner/employee. If no other accessible letters remain, staff permission turns OFF. Existing signed acknowledgment and exact issued version stay in the private audit. Previously downloaded copies cannot be recalled.':'Restore the original letter with its previous receipt and state. Normal company and employee permissions still apply.')+'</div>'+textarea('Audit reason','reason','','required minlength="3" maxlength="500"')+check(trash?'Confirm move this letter to Trash':'Confirm restore this exact letter','confirmed',false,'required'),trash?'Delete to Trash':'Restore letter'),async v=>{
   if(!v.confirmed)throw Error('Confirmation required');
   await rpc(h.api,st.oid,trash?'trash':'restore',{id:x.id,row_version:x.row_version,reason:v.reason,confirmed:true});
   toast(trash?'Appointment letter moved to Trash':'Appointment letter restored');st.after=null;st.history=[];await open(s,h,st);return false;
  });return true;
 }
 throw Error('Unknown developer appointment control');
}
