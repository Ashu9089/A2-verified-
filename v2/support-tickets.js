import {supportAllowed} from './support-access.js';
import * as U from './ui.js';
const {E,btn,field,textarea,select,check,form,table,pill,fmt}=U;
const cats=['attendance','biometric','roster','leave','payroll','account','permissions','other'];
const priorities=['low','normal','high','urgent'];
const statuses=['pending','in_progress','resolved'];
const rpc=(api,org,action,data={})=>api.rpc('support_tickets',{p_org:org,p_action:action,p_data:data});
const row=(...xs)=>'<div class="row wrap">'+xs.join('')+'</div>';
const validUuid=v=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);
const canMember=s=>!!s.org&&!!s.data?.me?.id&&s.data.me.enabled!==false&&!s.data.me.suspended&&!s.data.me.staff_trashed_at;
export function supportTicketCard(s){return supportAllowed(s,'ticket')?U.card('Support Ticket Center','<p>Report an IN-LIST issue, attach an optional screenshot, and track replies and progress. Available with Developer permission.</p>','third',btn('Open tickets','support-open','primary')):'';}
export function developerSupportTicketButton(s,org){return s.org===null&&!s.data?.regional&&validUuid(org)?btn('Support tickets','support-open:'+org,'primary'):'';}
const MAX=153600;
function jpegBlob(c,q){return new Promise((resolve,reject)=>c.toBlob(b=>b?resolve(b):reject(Error('Unable to compress image')),'image/jpeg',q));}
export async function compressSupportScreenshot(file){
 if(!file||!file.size)return null;
 if(!['image/jpeg','image/png','image/webp'].includes(file.type)||file.size>10*1024*1024)throw Error('Choose JPG, PNG or WebP under 10 MB');
 let img,url;try{
  if(globalThis.createImageBitmap){try{img=await createImageBitmap(file,{imageOrientation:'from-image'});}catch{}}
  if(!img){url=URL.createObjectURL(file);img=await new Promise((resolve,reject)=>{const x=new Image();x.onload=()=>resolve(x);x.onerror=()=>reject(Error('Invalid screenshot'));x.src=url;});}
  const w=img.width,h=img.height;if(!w||!h||w*h>40000000)throw Error('Image dimensions too large');
  for(const size of [1400,1150,900,700,500]){
   const scale=Math.min(1,size/Math.max(w,h)),c=document.createElement('canvas');c.width=Math.max(1,Math.round(w*scale));c.height=Math.max(1,Math.round(h*scale));const ctx=c.getContext('2d');if(!ctx)throw Error('Image compression unavailable');ctx.fillStyle='#fff';ctx.fillRect(0,0,c.width,c.height);ctx.drawImage(img,0,0,c.width,c.height);
   for(const q of [.83,.70,.55,.4]){const b=await jpegBlob(c,q);if(b.size<=MAX){const a=new Uint8Array(await b.arrayBuffer());let str='';for(let i=0;i<a.length;i+=8192)str+=String.fromCharCode(...a.subarray(i,i+8192));return btoa(str);}}
  }
  throw Error('Unable to compress screenshot under 150 KB');
 }finally{img?.close?.();if(url)URL.revokeObjectURL(url);}
}
function same(s,st){return s.dataState.supportTickets===st&&(st.dev?s.org===null&&!s.data?.regional:s.org===st.org&&s.data?.me?.id===st.member);}
function guard(s,st){if(!st.dev&&!supportAllowed(s,'ticket'))throw Error('Support Tickets disabled by Developer');if(!same(s,st))throw Error('Workspace changed; reopen Support Tickets');}
const statusText=v=>v==='in_progress'?'In Progress':U.title(v);
function statusPill(v){return '<span class="pill '+(v==='pending'?'amber':v==='resolved'?'green':'')+'">'+E(statusText(v))+'</span>';}
async function loadList(s,h,st){guard(s,st);const after=st.cursors.at(-1)||{},res=await rpc(h.api,st.org,'list',{status:st.status,...after});if(!same(s,st))return;st.next=res.rows?.length===50?{before_time:res.rows.at(-1).updated_at,before_id:res.rows.at(-1).id}:null;const rows=res.rows||[],c=res.counts||{};
 h.modal('Support tickets · '+res.company,form('<div class="notice">Private in-app tickets only. Company Owner and Master Developer can read tickets and screenshots; coworkers cannot see your ticket. Never attach passwords, OTPs, or patient data. No external email is sent.</div><div class="row wrap">'+statusPill('pending')+' '+E(c.pending||0)+' · '+statusPill('in_progress')+' '+E(c.in_progress||0)+' · '+statusPill('resolved')+' '+E(c.resolved||0)+'</div>'+row(!st.dev?btn('New ticket','support-new','primary'):'',btn('Refresh','support-refresh'),st.cursors.length?btn('Previous','support-prev'):'',st.next?btn('Next','support-next'):'')+select('Filter status','status',[['all','All'],...statuses.map(x=>[x,statusText(x)])],st.status)+table(['Ticket / Subject','Requester','Category','Priority','Status','Updated','Action'],rows.map(r=>['<strong>'+E(r.subject)+'</strong><br><small>'+E(r.id.slice(0,8))+'</small>',E(r.requester_name)+'<br><small>'+E(r.requester_code)+'</small>',E(U.title(r.category)),pill(r.priority),statusPill(r.status),E(fmt(r.updated_at)),btn('Open','support-ticket:'+r.id)]),'No tickets yet.'),'Filter'),async v=>{guard(s,st);st.status=v.status;st.cursors=[];await loadList(s,h,st);return false;});
}
function screenshotHtml(v){return typeof v==='string'&&v.length<=204800&&/^[A-Za-z0-9+/]+={0,2}$/.test(v)?'<img alt="Private ticket screenshot" src="data:image/jpeg;base64,'+E(v)+'" style="max-width:100%;height:auto;border:1px solid var(--line,#ddd);border-radius:12px">':'';}
async function loadDetail(s,h,st,id){guard(s,st);const r=await rpc(h.api,st.org,'get',{id});if(!same(s,st))return;const t=r.ticket,replies=r.replies||[];h.modal('Ticket · '+t.subject,form(row(btn('Back to tickets','support-list'),btn('Refresh','support-ticket:'+id))+ '<div class="notice"><strong>Ticket '+E(t.id.slice(0,8))+'</strong> · '+statusPill(t.status)+' · '+E(U.title(t.priority))+' priority<br>'+E(t.requester_name)+' · '+E(t.requester_code)+' · '+E(U.title(t.category))+' · '+E(fmt(t.created_at))+'</div><div style="white-space:pre-wrap;overflow-wrap:anywhere">'+E(t.description)+'</div>'+screenshotHtml(t.screenshot_b64)+'<h3>Conversation</h3>'+ (replies.map(x=>'<div class="card"><small>'+E(x.author_name)+' · '+E(fmt(x.created_at))+'</small>'+(x.old_status!==x.new_status?'<p>'+E(statusText(x.old_status))+' → '+E(statusText(x.new_status))+'</p>':'')+'<div style="white-space:pre-wrap;overflow-wrap:anywhere">'+E(x.message)+'</div></div>').join('')||U.empty('No replies yet.'))+textarea('Reply','message','','required maxlength="4000"')+(st.dev?select('Progress status','status',statuses.map(x=>[x,statusText(x)]),t.status,'required'):t.status==='resolved'?'<p class="muted">Replying will reopen this ticket as Pending.</p>':''),'Send reply'),async v=>{guard(s,st);const data={id,message:v.message};if(st.dev)data.status=v.status;await rpc(h.api,st.org,'reply',data);if(same(s,st))await loadDetail(s,h,st,id);return false;});}
export async function supportTicketAction(act,s,h){const [cmd,id]=act.split(':');if(!['support-open','support-new','support-refresh','support-list','support-prev','support-next','support-ticket'].includes(cmd))return false;
 if(cmd==='support-open'){const dev=s.org===null;if(dev&&s.data?.regional)throw Error('Master Developer required');if(!dev&&!supportAllowed(s,'ticket'))throw Error('Support Tickets disabled by Developer');const org=dev?id:s.org;if(!validUuid(org))throw Error('Open a company first');const st={org,dev,member:s.data?.me?.id,status:'all',cursors:[],next:null};s.dataState.supportTickets=st;await loadList(s,h,st);return true;}
 const st=s.dataState.supportTickets;if(!st)throw Error('Open Support Tickets first');guard(s,st);
 if(cmd==='support-list'||cmd==='support-refresh'){st.cursors=[];await loadList(s,h,st);return true;}
 if(cmd==='support-prev'){st.cursors.pop();await loadList(s,h,st);return true;}
 if(cmd==='support-next'){if(st.next)st.cursors.push(st.next);await loadList(s,h,st);return true;}
 if(cmd==='support-ticket'){if(!validUuid(id))throw Error('Invalid ticket');await loadDetail(s,h,st,id);return true;}
 if(st.dev)throw Error('Use company member view to create a ticket');
 h.modal('New support ticket',form('<div class="notice">Explain the issue clearly. Optional screenshot is compressed locally to a private JPEG under 150 KB. Company Owner and Master Developer can see it; coworkers cannot. Do not include passwords, OTPs, patient or confidential data.</div>'+field('Subject','subject','text','','required minlength="3" maxlength="120"')+select('Category','category',cats,'other','required')+select('Priority','priority',priorities,'normal','required')+textarea('Description','description','','required minlength="5" maxlength="4000"')+'<label>Optional screenshot<input type="file" name="screenshot" accept="image/jpeg,image/png,image/webp"><small>JPG, PNG, WebP; original max 10 MB.</small></label>'+check('I have checked that this report contains no passwords, OTPs or patient data','confirmed',false,'required'),'Create ticket'),async(v,f)=>{guard(s,st);if(v.confirmed!==true)throw Error('Confirm the report is safe to share with the developer');const screenshot=await compressSupportScreenshot(f?.querySelector('[name="screenshot"]')?.files?.[0]);guard(s,st);const r=await rpc(h.api,st.org,'create',{subject:v.subject,category:v.category,priority:v.priority,description:v.description,screenshot_b64:screenshot});if(same(s,st))await loadDetail(s,h,st,r.id);return false;});return true;
}
export function clearSupportTicketState(s){if(!s?.dataState)return;delete s.dataState.supportTickets;}
