import * as U from './ui.js';
const {E,btn,field,textarea,check,form,table,pill,fmt,toast}=U;
const rpc=(api,st,action,data={})=>api.rpc('developer_notification',{p_org:st.oid,p_action:action,p_data:{member_id:st.member||null,...data}});
const row=(...xs)=>'<div class="row wrap">'+xs.join('')+'</div>';
function rowsHtml(st){
 return '<p class="muted small">'+E(st.company||'')+(st.memberName?' · '+E(st.memberName):' · All accounts including owners')+'</p>'+
 row(btn('Select page','dev-notice-select'),btn('Clear selection','dev-notice-clear'),btn('Delete selected permanently','dev-notice-delete-selected','danger'))+
 table(['Select','Account','Notification','Date / status','Action'],st.rows.map(n=>[
 check('Select','notice_'+n.id,false,'data-notice-select'),
 E(n.employee_code)+'<div>'+E(n.name)+'</div>'+pill(n.role),
 '<strong>'+E(n.title)+'</strong><details><summary>Details</summary><div style="white-space:pre-wrap;overflow-wrap:anywhere">'+E(n.body)+'</div></details>',
 E(fmt(n.created_at))+'<br>'+pill(n.read_at?'Read':'Unread'),
 btn('Delete permanently','dev-notice-delete:'+n.id,'danger')
 ]),'No matching notifications.')+
 row(st.history.length?btn('Previous','dev-notice-prev'):'',st.next?btn('Next 30','dev-notice-next','primary'):'');
}
async function load(s,h,st){
 const r=await rpc(h.api,st,'list',{q:st.q,month:st.month,before_at:st.after?.at||'',before_id:st.after?.id||''});
 if(s.org!==null||s.data?.regional||s.dataState.devNotices!==st)return;
 st.rows=r.rows||[];st.next=r.next||null;st.company=r.company;st.memberName=r.member;
 const el=U.$('#dev-notice-rows');if(el)el.innerHTML=rowsHtml(st);
}
async function open(s,h,st){
 h.modal('Developer · Notifications',form('<div class="notice warning">Master Developer only. Permanently remove selected in-app notifications, including unread ones. No Trash or restore. Pending workflow emails are cancelled; delivered emails cannot be recalled. Attendance, requests, payroll and other source records stay unchanged.</div><div class="form-grid">'+field('Employee ID / name','q','search',st.q,'maxlength="100"')+field('Month (optional)','month','month',st.month)+'</div><div id="dev-notice-rows">Loading…</div>','Search'),async v=>{st.q=v.q||'';st.month=v.month||'';st.after=null;st.history=[];await load(s,h,st);return false;});
 await load(s,h,st);
}
export async function developerNotificationAction(act,s,h){
 const [cmd,id,member]=act.split(':');if(!cmd.startsWith('dev-notice-'))return false;
 if(s.org!==null||s.data?.regional)throw Error('Master Developer required');
 if(cmd==='dev-notice-list'){
  if(!id)throw Error('Open a company first');
  const st={oid:id,member:member||'',q:'',month:'',after:null,history:[],rows:[]};s.dataState.devNotices=st;await open(s,h,st);return true;
 }
 const st=s.dataState.devNotices;if(!st)throw Error('Open the notification list first');
 if(cmd==='dev-notice-prev'){if(st.history.length){st.after=st.history.pop();await load(s,h,st);}return true;}
 if(cmd==='dev-notice-next'){if(st.next){st.history.push(st.after);st.after=st.next;await load(s,h,st);}return true;}
 const boxes=()=>Array.from(document.querySelectorAll('#dev-notice-rows [data-notice-select]'));
 if(cmd==='dev-notice-select'||cmd==='dev-notice-clear'){boxes().forEach(b=>b.checked=cmd==='dev-notice-select');return true;}
 if(cmd==='dev-notice-delete'||cmd==='dev-notice-delete-selected'){
  const ids=cmd==='dev-notice-delete'?[id]:boxes().filter(b=>b.checked).map(b=>b.name.slice(7));
  const selected=st.rows.filter(n=>ids.includes(n.id));
  if(!selected.length||selected.length!==ids.length)throw Error('Select notifications on this page');
  h.modal('Permanently delete '+selected.length+' notification(s)',form('<div class="notice warning"><strong>'+E(st.company||'')+'</strong><p>This action cannot be undone. Delivered emails cannot be recalled.</p></div>'+table(['Account','Notification'],selected.map(n=>[E(n.employee_code+' · '+n.name),E(n.title)]))+textarea('Audit reason','reason','','required minlength="3" maxlength="500"')+check('I confirm permanent deletion of only these notifications','confirmed',false,'required')+row(btn('Cancel','dev-notice-back')),'Delete permanently'),async v=>{
   if(!v.confirmed)throw Error('Confirmation required');
   const r=await rpc(h.api,st,'delete',{ids:selected.map(n=>n.id),reason:v.reason,confirmed:true});toast(r.deleted+' notification(s) permanently deleted');
   st.after=null;st.history=[];await open(s,h,st);return false;
  });return true;
 }
 if(cmd==='dev-notice-back'){await open(s,h,st);return true;}
 throw Error('Unknown developer notification control');
}
