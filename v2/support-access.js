import * as U from './ui.js';
const {E,btn,form,check,textarea,pill,field,select,table}=U;
const rpc=(h,oid,action,data={})=>h.api.rpc('support_access',{p_org:oid,p_action:action,p_data:data});
export const supportAllowed=(s,method)=>!!s.org&&!!s.data?.me?.id&&s.data.me.enabled!==false&&!s.data.me.suspended&&!s.data.me.staff_trashed_at&&s.data?.support_permissions?.[method]===true;
const master=(s,oid)=>{if(s.org!==null||s.data?.regional||!oid)throw Error('Master Developer required');};
const names={ticket:'Support Ticket',whatsapp:'WhatsApp'};
const reason=()=>textarea('Audit reason','reason','','required minlength="3" maxlength="500"');
const choice=v=>v===true?'allow':v===false?'deny':'inherit';
const same=(s,st)=>s.org===null&&!s.data?.regional&&s.dataState.supportAccess===st;
async function list(s,h,st,after=''){
 const r=await rpc(h,st.oid,'staff',{q:st.q,after});if(!same(s,st))throw Error('Company changed; reopen Support permissions');
 st.rows=r.rows||[];st.next=r.next;
 const el=U.$('#support-access-staff');if(el)el.innerHTML=table(['Employee','Ticket access','WhatsApp access','Action'],st.rows.map(m=>[E(m.employee_code+' · '+m.name)+'<br><small>'+E(m.role+' · '+(m.department||'—'))+'</small>',pill(m.ticket?'Enabled':'Disabled')+'<br><small>'+E(choice(m.ticket_override))+'</small>',pill(m.whatsapp?'Enabled':'Disabled')+'<br><small>'+E(choice(m.whatsapp_override))+'</small>',btn('Ticket','support-access-staff:'+st.oid+':'+m.id+':ticket')+btn('WhatsApp','support-access-staff:'+st.oid+':'+m.id+':whatsapp')]),'No matching staff')+(after?btn('First page','support-access-page:'+st.oid+':first'):'')+(st.next?btn('Next page','support-access-page:'+st.oid+':next'):'');
}
async function center(s,h,oid,q=''){
 master(s,oid);const st=s.dataState.supportAccess={oid,q};const p=await rpc(h,oid,'status');if(!same(s,st))throw Error('Company changed');
 h.modal('Support access permissions',form('<div class="notice">Set Support Ticket and WhatsApp separately. Individual Allow works even if the company default is OFF. All Staff changes reset only that method’s individual permissions. Ticket history and attendance are preserved; Master Developer retains ticket access. WhatsApp controls visibility in the app, not contacts already saved elsewhere.</div>'+Object.entries(names).map(([m,label])=>'<div class="row wrap">'+pill(label+': '+(p[m+'_all']?'ON':'OFF'))+btn(label+' · All staff','support-access-all:'+oid+':'+m,'primary')+'</div>').join('')+field('Search employee ID or name','q','search',q,'maxlength="100"')+'<div id="support-access-staff">Loading…</div>','Search staff'),async v=>{if(!same(s,st))throw Error('Company changed');st.q=v.q;await list(s,h,st);return false;});await list(s,h,st);
}
export async function supportAccessAction(act,s,h){
 const [cmd,oid,arg,method]=act.split(':');if(!['support-access','support-access-page','support-access-all','support-access-staff'].includes(cmd))return false;
 master(s,oid);
 if(cmd==='support-access'){await center(s,h,oid);return true;}
 const st=s.dataState.supportAccess;if(!st||st.oid!==oid||!same(s,st))throw Error('Open Support permissions first');
 if(cmd==='support-access-page'){await list(s,h,st,arg==='next'?st.next||'':'');return true;}
 const mth=cmd==='support-access-all'?arg:method;if(!names[mth])throw Error('Choose support type');
 if(cmd==='support-access-all'){
  const p=await rpc(h,oid,'status');if(!same(s,st))throw Error('Company changed');
  h.modal(names[mth]+' · All staff',form('<div class="notice warning">This replaces all individual overrides for this method only. Existing tickets and staff records remain unchanged.</div>'+check('Enable for all staff and owner','enabled',p[mth+'_all']===true)+check('Confirm replacing individual overrides','confirmed',false,'required')+reason(),'Save'),async v=>{if(!same(s,st)||v.confirmed!==true||typeof v.enabled!=='boolean')throw Error('Confirm all staff setting');await rpc(h,oid,'save_all',{method:mth,enabled:v.enabled,confirmed:true,reason:v.reason});await center(s,h,oid,st.q);return false;});return true;
 }
 const m=st.rows.find(x=>x.id===arg);if(!m)throw Error('Choose a listed employee');
 h.modal(names[mth]+' · '+m.name,form('<div class="notice">'+E(m.employee_code)+' · '+E(m.name)+' — '+pill(m[mth]?'Enabled':'Disabled')+'</div>'+select('Individual permission','mode',[['inherit','Inherit company default'],['allow','Allow'],['deny','Deny']],choice(m[mth+'_override']))+reason(),'Save'),async v=>{if(!same(s,st)||!['inherit','allow','deny'].includes(v.mode))throw Error('Choose permission');await rpc(h,oid,'save_staff',{method:mth,member_id:m.id,mode:v.mode,reason:v.reason});await center(s,h,oid,st.q);return false;});return true;
}
