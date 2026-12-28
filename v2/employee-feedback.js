import * as U from './ui.js';
const {E,btn,field,textarea,select,check,form,table}=U;
const categories=['complaint','suggestion','appreciation','other'];
const statuses=['pending','in_progress','resolved'];
const title=x=>x==='in_progress'?'In progress':U.title(x);
const privacy='Only you and the company owner can access this report through IN-LIST. Anonymous to company means your name and employee ID are hidden in the owner view, but account linkage is retained privately for your tracking and abuse prevention. Database administrators may access stored records; details you type may identify you. No absolute anonymity is promised. Confidential feedback is excluded from company downloads; platform database backup and recovery are separate. Do not include patient data, passwords, OTPs, or identifying details if you wish to remain anonymous.';
const rpc=(api,org,action,data={})=>api.rpc('employee_feedback',{p_org:org,p_action:action,p_data:data});
const canMember=s=>!!s.org&&!!s.data?.me?.id&&s.data.me.enabled!==false&&!s.data.me.suspended&&!s.data.me.staff_trashed_at;
const validUuid=v=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);
const row=(...xs)=>'<div class="row wrap">'+xs.join('')+'</div>';
const statusPill=v=>'<span class="pill '+(v==='pending'?'amber':v==='resolved'?'green':'')+'">'+E(title(v))+'</span>';
const name=r=>r.anonymous?'Anonymous to company':E(r.author_name||'Named staff')+(r.author_code?'<br><small>'+E(r.author_code)+'</small>':'');
export function employeeFeedbackCard(s){return canMember(s)?U.card('Employee Feedback','<p>Submit confidential suggestions or complaints and view the owner response.</p>','third',btn('Open feedback','employee-feedback-open','primary')):'';}
function same(s,st){return s.dataState.employeeFeedback===st&&canMember(s)&&s.org===st.org&&s.data.me.id===st.member;}
function guard(s,st){if(!same(s,st))throw Error('Workspace changed; reopen Employee Feedback');}
async function list(s,h,st){guard(s,st);const res=await rpc(h.api,st.org,'list',{status:st.status,page:st.page});if(!same(s,st))return;const rows=res.rows||[],c=res.counts||{};st.next=rows.length===50;st.owner=res.owner===true;
 h.modal('Employee Feedback · '+res.company,form('<div class="notice">'+E(privacy)+'</div><p>'+statusPill('pending')+' '+E(c.pending||0)+' · '+statusPill('in_progress')+' '+E(c.in_progress||0)+' · '+statusPill('resolved')+' '+E(c.resolved||0)+'</p>'+row(!st.owner?btn('New feedback','employee-feedback-new','primary'):'',btn('Refresh','employee-feedback-refresh'),st.page>1?btn('Previous','employee-feedback-prev'):'',st.next?btn('Next','employee-feedback-next'):'')+select('Filter status','status',[['all','All'],...statuses.map(x=>[x,title(x)])],st.status)+table(['Report / Subject','Author','Category','Status','Date (IST)','Action'],rows.map(r=>['<strong>'+E(r.subject)+'</strong><br><small>'+E(r.id.slice(0,8))+'</small>',name(r),E(title(r.category)),statusPill(r.status),E(r.created_day),btn('Open','employee-feedback-detail:'+r.id)]),'No feedback yet.'),'Filter'),async v=>{guard(s,st);st.status=v.status;st.page=1;await list(s,h,st);return false;});
}
async function detail(s,h,st,id){guard(s,st);const res=await rpc(h.api,st.org,'get',{id});if(!same(s,st))return;const f=res.feedback;st.owner=res.owner===true;
 const body=row(btn('Back to feedback','employee-feedback-refresh'))+'<div class="notice">'+statusPill(f.status)+' · '+E(title(f.category))+' · '+E(f.created_day)+'<p>'+name(f)+'</p></div><h3>Message</h3><div style="white-space:pre-wrap;overflow-wrap:anywhere">'+E(f.description)+'</div><h3>Owner response</h3><p style="white-space:pre-wrap;overflow-wrap:anywhere">'+E(f.owner_response||'Awaiting owner response.')+'</p>';
 if(!st.owner){h.modal('Feedback · '+f.subject,body);return;}
 h.modal('Feedback · '+f.subject,form(body+'<p class="muted">Your saved response replaces the previous response and will be visible only to the report author. It does not send an external message.</p>'+select('Status','status',statuses.map(x=>[x,title(x)]),f.status,'required')+textarea('Response','response',f.owner_response||'','required maxlength="4000"'),'Save response'),async v=>{guard(s,st);await rpc(h.api,st.org,'respond',{id,status:v.status,response:v.response});if(same(s,st))await detail(s,h,st,id);return false;});
}
export async function employeeFeedbackAction(act,s,h){const [cmd,id]=act.split(':');if(!['employee-feedback-open','employee-feedback-refresh','employee-feedback-prev','employee-feedback-next','employee-feedback-detail','employee-feedback-new'].includes(cmd))return false;
 if(cmd==='employee-feedback-open'){if(!canMember(s))throw Error('Company sign in required');const st={org:s.org,member:s.data.me.id,status:'all',page:1,next:false};s.dataState.employeeFeedback=st;await list(s,h,st);return true;}
 const st=s.dataState.employeeFeedback;if(!st)throw Error('Open Employee Feedback first');guard(s,st);
 if(cmd==='employee-feedback-refresh'){st.page=1;await list(s,h,st);return true;}
 if(cmd==='employee-feedback-prev'){st.page=Math.max(1,st.page-1);await list(s,h,st);return true;}
 if(cmd==='employee-feedback-next'){if(st.next){st.page++;await list(s,h,st);}return true;}
 if(cmd==='employee-feedback-detail'){if(!validUuid(id))throw Error('Invalid feedback');await detail(s,h,st,id);return true;}
 if(st.owner)throw Error('Company owner can review feedback, not create a staff report');
 h.modal('New confidential feedback',form('<div class="notice">'+E(privacy)+'</div>'+field('Subject','subject','text','','required minlength="3" maxlength="120"')+select('Category','category',categories.map(x=>[x,title(x)]),'suggestion','required')+textarea('Message','description','','required minlength="5" maxlength="4000"')+check('Hide my name and employee ID from the company owner','anonymous',true)+check('I understand who can read this report and the limits of anonymity','confirmed',false,'required'),'Submit feedback'),async v=>{guard(s,st);if(v.confirmed!==true)throw Error('Confirm privacy choice first');const result=await rpc(h.api,st.org,'create',{subject:v.subject,category:v.category,description:v.description,anonymous:v.anonymous===true,confirmed:true});if(same(s,st))await detail(s,h,st,result.id);return false;});return true;
}
export function clearEmployeeFeedbackState(s){if(s?.dataState)delete s.dataState.employeeFeedback;}
