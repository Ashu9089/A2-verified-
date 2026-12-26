import * as U from './ui.js';
import {HOSPITAL_TERMS,GENERAL_TERMS} from './appointment-terms.js';
import {letterHtml,downloadAppointmentPdf,acceptanceStatement,dateName} from './appointment-pdf.js';
const {E,btn,field,check,select,textarea,form,card,table,pill,today,fmt,toast}=U;
const row=(...xs)=>'<div class="row">'+xs.join('')+'</div>';
const rpc=(api,oid,p_action,p_data={})=>api.rpc('appointment_center',{p_org:oid,p_action,p_data});
export function canAppointment(s){
 const m=s?.me,o=s?.org;
 return !!(m&&o&&o.features?.includes('appointment')&&!m.developer_blocked_features?.includes('appointment')&&(m.role==='owner'||o.appointment_center_enabled&&m.appointment_access));
}
const key=s=>s.org+':'+s.data?.me?.id;
const owner=s=>s.data?.me?.role==='owner';
const status=l=>l.state==='accepted'?'Received / accepted':l.state==='issued'?'Awaiting signature':l.state==='draft'?'Draft':'Revoked';
const badge=l=>'<span class="pill '+(l.state==='accepted'?'green':l.state==='revoked'?'red':'amber')+'">'+E(status(l))+'</span>';
export function clearAppointmentTransient(s){delete s.dataState.apptPad;}
export async function ensureAppointmentHome(s,api,render){
 if(s.page!=='appointments'||!s.org||!canAppointment(s.data))return;
 const k=key(s);if(s.dataState.apptHome?.key===k)return;
 const c={key:k,loading:true};s.dataState.apptHome=c;
 try{const caps=await rpc(api,s.org,'capabilities');const r=caps.owner||caps.view?await rpc(api,s.org,'list',{}):{rows:[]};
  if(s.dataState.apptHome!==c||key(s)!==k)return;Object.assign(c,{caps,rows:r.rows?.slice(0,10)||[],loading:false});
 }catch(e){if(s.dataState.apptHome!==c)return;Object.assign(c,{error:e.message,loading:false});}
 if(s.page==='appointments'&&key(s)===k)render();
}
function listTable(rows,own){
 return table(own?['Employee','Reference','Position','Effective date','Receipt','Action']:['Reference','Position','Effective date','Receipt','Action'],
 rows.map(l=>[...(own?[E(l.employee_code)+'<div class="muted small">'+E(l.name)+'</div>']:[]),E(l.reference),E(l.position||'—'),E(dateName(l.effective_date)),
 badge(l)+(l.accepted_at?'<div class="muted small">'+E(fmt(l.accepted_at))+'</div>':''),row(btn(l.state==='draft'?'View draft':'View letter','appt-view:'+l.id,'primary'),l.state==='accepted'?btn('PDF','appt-pdf:'+l.id):'')]),'No appointment letters.');
}
export function appointmentScreen(s){
 const c=s.dataState.apptHome?.key===key(s)?s.dataState.apptHome:null,own=owner(s),enabled=c?.caps?.enabled??s.data.org.appointment_center_enabled;
 return '<div class="topline"><div><div class="crumb">IN-LIST / APPOINTMENT</div><h1>'+E(own?'Appointment Letter Center':'My Appointment Letters')+'</h1><p class="subtitle">Private employment documents · verified receipt signature</p></div>'+row(btn('Refresh','appt-refresh'),own?btn('Staff & new letter','appt-staff','primary'):'',own?btn('Center settings','appt-settings'):'',btn('All letters','appt-list'))+'</div><div class="grid">'+
 (own?card('Company Appointment Center','<div class="notice">'+(enabled?'Enabled. Issue a reviewed letter and grant the employee permission. Staff must acknowledge the exact version before downloading.':'Disabled. Prepare drafts or enable the Center in settings before issuing letters.')+'</div>'+row(btn('Create / grant staff access','appt-staff','primary'),btn(enabled?'Disable or change settings':'Enable Center','appt-settings')),'half'):'')+
 (own?card('Received signatures','<p class="muted">Accepted letters show the employee’s drawn signature, date/time and unique receipt hash. Issued letters cannot be silently edited; issue a new letter to change terms.</p>'+btn('View received letters','appt-list-received','primary'),'half'):'')+
 card(own?'Recent issued letters and drafts':'Your letters',!c||c.loading?'<p class="muted">Loading authorized letters…</p>':c.error?'<div class="notice warning">'+E(c.error)+'</div>':listTable(c.rows||[],own),'',btn('All letters','appt-list'))+
 '</div>';
}
function stateFor(s){const k=key(s);if(s.dataState.apptStudio?.key!==k)s.dataState.apptStudio={key:k,staffQ:'',staffAfter:'',staffHistory:[],listQ:'',listStatus:'all',listHistory:[]};return s.dataState.apptStudio;}
async function staffPage(s,h,st){
 const res=await rpc(h.api,s.org,'staff',{q:st.staffQ,after:st.staffAfter||''});
 if(key(s)!==st.key||s.dataState.apptStudio!==st)return;
 st.staffNext=res.next;const el=U.$('#appt-staff-results');if(!el)return;
 el.innerHTML=table(['Employee ID / name','Department','Designation','Letter access','Action'],(res.rows||[]).map(x=>[E(x.employee_code)+'<div class="muted small">'+E(x.name)+'</div>',E(x.department||'—'),E(x.designation||'—'),pill(x.appointment_access?'enabled':'disabled'),row(x.enabled&&!x.suspended?btn('Create letter','appt-new:'+x.id,'primary'):'',btn('Permission','appt-permission:'+x.id))]),'No matching employees.')+row(st.staffHistory.length?btn('Previous','appt-staff-prev'):'',st.staffNext?btn('Next 50','appt-staff-next','primary'):'');
}
function openStaff(s,h,st){
 h.modal('Appointment staff · search by ID',form(field('Employee ID / name / department','q','search',st.staffQ||'','maxlength="100"')+'<div id="appt-staff-results"><p>Loading staff…</p></div>','Search staff'),async v=>{st.staffQ=String(v.q||'').trim();st.staffAfter='';st.staffHistory=[];await staffPage(s,h,st);return false;});
 return staffPage(s,h,st);
}
async function listPage(s,h,st){
 const res=await rpc(h.api,s.org,'list',{q:st.listQ,status:st.listStatus,after_at:st.listAfter?.at||'',after_id:st.listAfter?.id||''});if(key(s)!==st.key||s.dataState.apptStudio!==st)return;
 st.listNext=res.next;const el=U.$('#appt-list-results');if(!el)return;el.innerHTML=listTable(res.rows||[],owner(s))+row(st.listHistory.length?btn('Previous','appt-list-prev'):'',st.listNext?btn('Next 50','appt-list-next','primary'):'');
}
function openList(s,h,st){
 const opts=owner(s)?[['all','All statuses'],['draft','Draft'],['issued','Awaiting signature'],['accepted','Received'],['revoked','Revoked']]:[['all','All issued'],['issued','Awaiting signature'],['accepted','Received']];
 h.modal('Appointment Letter archive',form(field('Search employee or reference','q','search',st.listQ||'','maxlength="100"')+select('Status','status',opts,st.listStatus||'all')+'<div id="appt-list-results">Loading…</div>','Search'),async v=>{st.listQ=v.q;st.listStatus=v.status;st.listAfter=null;st.listHistory=[];await listPage(s,h,st);return false;});return listPage(s,h,st);
}
function draftForm(staff,letter){
 const d=letter?.payload||{},hospital=/hospital|clinic|medical/i.test(staff.company_type||'');
 return '<div class="notice"><strong>'+E(staff.employee_code+' · '+staff.name)+'</strong><br>Employee ID and name come from the current staff record. '+E(staff.gross?'Monthly gross is prefilled from Payroll. Editing it here changes this letter only.':'Payroll salary is not set. Enter the agreed monthly gross salary for this letter.')+'</div><div class="form-grid">'+
 field('Reference no. (blank = auto)','reference','text',letter?.reference||'','maxlength="100"')+field('Letter date','letter_date','date',d.letter_date||today(),'required')+field('Appointment / joining date','effective_date','date',d.effective_date||today(),'required')+
 field('Company / legal name','company','text',d.company||staff.company,'required maxlength="180"')+field('Company address / city','company_address','text',d.company_address||staff.city||'','maxlength="400"')+
 field('Parent / father name','parent_name','text',d.parent_name||staff.parent_name||'','maxlength="150"')+
 field('Designation / position','position','text',d.position||staff.designation||'','required maxlength="150"')+field('Department','department','text',d.department||staff.department||'','maxlength="120"')+
 field('Place of posting / branch / ward','posting','text',d.posting||staff.branch||'','required maxlength="180"')+field('Reporting manager / authority','reporting_manager','text',d.reporting_manager||staff.manager||'','maxlength="150"')+
 field('Monthly gross remuneration ₹','monthly_gross','number',d.monthly_gross??staff.gross??'','required min="1" max="100000000" step="0.01"')+
 field('Authorized signatory name','signatory_name','text',d.signatory_name||staff.signatory||'','required maxlength="120"')+field('Signatory designation','signatory_role','text',d.signatory_role||'Company Owner','required maxlength="120"')+
 field('Documents verified by','documents_verified_by','text',d.documents_verified_by||'','maxlength="150"')+field('HR representative','hr_representative','text',d.hr_representative||'','maxlength="150"')+'</div>'+
 textarea('Residential address','residential_address',d.residential_address||staff.address||'','maxlength="600"')+
 '<h3>Editable terms and conditions (sections 3–16)</h3><p class="muted small">The supplied hospital letter is the default format for hospital companies. Sections 1–2 use the date, posting and salary above. Section 17 and Employee Acceptance are added automatically. Review terms for your organization before issuing.</p>'+
 textarea('Terms of appointment','terms',d.terms|| (hospital?HOSPITAL_TERMS:GENERAL_TERMS),'required maxlength="24000" rows="14"');
}
async function refreshAfter(s,h){delete s.dataState.apptHome;if(h.render)h.render();}
async function viewLetter(s,h,id){const oid=s.org,l=await rpc(h.api,oid,'get',{id});if(s.org!==oid)return;const own=owner(s);
 const acts=row(own&&l.state==='draft'?btn('Edit draft','appt-edit:'+id):'',own&&l.state==='draft'?btn('Issue reviewed letter','appt-issue:'+id,'primary'):'',own&&['draft','issued'].includes(l.state)?btn('Revoke unsigned letter','appt-revoke:'+id,'danger'):'',own||l.state==='accepted'?btn(l.state==='accepted'?'Download signed PDF':'Download copy','appt-pdf:'+id,'primary'):'',!own&&l.state==='issued'?btn('Read & acknowledge with signature','appt-sign:'+id,'primary'):'');
 h.modal('Appointment · '+l.reference,(own?acts:'')+letterHtml(l)+acts);
}
function attachPad(canvas){
 const strokes=[];let drawing=null,pointer=null,points=0;
 const g=canvas.getContext('2d');g.lineWidth=5;g.strokeStyle='#14223f';g.lineCap='round';g.lineJoin='round';
 const redraw=()=>{g.clearRect(0,0,1000,400);for(const st of strokes){if(st.length<2)continue;g.beginPath();st.forEach(([x,y],i)=>i?g.lineTo(x,y):g.moveTo(x,y));g.stroke();}};
 const pos=e=>{const b=canvas.getBoundingClientRect();return [Math.round(Math.max(0,Math.min(1000,(e.clientX-b.left)*1000/b.width))),Math.round(Math.max(0,Math.min(400,(e.clientY-b.top)*400/b.height)))];};
 canvas.addEventListener('pointerdown',e=>{if(pointer!==null||strokes.length>=40||points>=2900)return;e.preventDefault();pointer=e.pointerId;canvas.setPointerCapture?.(pointer);drawing=[pos(e)];strokes.push(drawing);points++;});
 canvas.addEventListener('pointermove',e=>{if(e.pointerId!==pointer||!drawing||points>=2900||drawing.length>=1499)return;e.preventDefault();const p=pos(e),last=drawing.at(-1);if(Math.hypot(p[0]-last[0],p[1]-last[1])>=2){drawing.push(p);points++;redraw();}});
 const end=e=>{if(e.pointerId!==pointer)return;if(drawing?.length<2){strokes.pop();points--;}drawing=null;pointer=null;redraw();};
 canvas.addEventListener('pointerup',end);canvas.addEventListener('pointercancel',end);canvas.addEventListener('lostpointercapture',end);
 return {strokes,clear(){strokes.length=0;points=0;drawing=null;pointer=null;redraw();}};
}
export async function appointmentAction(act,s,h){
 const [cmd,id]=act.split(':');if(!cmd.startsWith('appt-'))return false;
 if(!s.org||!canAppointment(s.data))throw Error('Appointment Center permission required');
 const oid=s.org,own=owner(s);
 if(cmd==='appt-refresh'){delete s.dataState.apptHome;h.render();return true;}
 if(cmd==='appt-settings'){
  if(!own)throw Error('Owner required');const c=await rpc(h.api,oid,'capabilities');
  h.modal('Company Appointment Center',form('<div class="notice">Developer has enabled the Appointment module. Turn on the company Center and separately grant individual staff viewing permission. Disabling stops employee access but keeps every issued letter and signed receipt.</div>'+check('Enable Appointment Letter Center','enabled',c.enabled),'Save settings'),async v=>{await rpc(h.api,oid,'settings',{enabled:v.enabled});delete s.dataState.apptHome;});return true;
 }
 if(cmd==='appt-staff'||cmd==='appt-staff-prev'||cmd==='appt-staff-next'){
  if(!own)throw Error('Owner required');const st=stateFor(s,oid);
  if(cmd==='appt-staff'){st.staffAfter='';st.staffHistory=[];await openStaff(s,h,st);}
  else{if(cmd==='appt-staff-next'&&st.staffNext){st.staffHistory.push(st.staffAfter);st.staffAfter=st.staffNext;}if(cmd==='appt-staff-prev'&&st.staffHistory.length)st.staffAfter=st.staffHistory.pop();await staffPage(s,h,st);}return true;
 }
 if(cmd==='appt-list'||cmd==='appt-list-received'||cmd==='appt-list-prev'||cmd==='appt-list-next'){
  const st=stateFor(s,oid);if(cmd==='appt-list'||cmd==='appt-list-received'){st.listStatus=cmd==='appt-list-received'?'accepted':'all';st.listAfter=null;st.listHistory=[];await openList(s,h,st);}
  else{if(cmd==='appt-list-next'&&st.listNext){st.listHistory.push(st.listAfter);st.listAfter=st.listNext;}if(cmd==='appt-list-prev'&&st.listHistory.length)st.listAfter=st.listHistory.pop();await listPage(s,h,st);}return true;
 }
 if(cmd==='appt-permission'){
  if(!own)throw Error('Owner required');const x=await rpc(h.api,oid,'staff_detail',{member_id:id});
  h.modal('Appointment permission · '+x.name,form('<div class="notice">This grants viewing of an issued appointment letter only when the company Center is enabled. PDF stays locked until the employee signs.</div>'+check('Allow this employee to view appointment letters','enabled',x.appointment_access),'Save permission'),async v=>{await rpc(h.api,oid,'permission',{member_id:id,enabled:v.enabled});delete s.dataState.apptHome;});return true;
 }
 if(cmd==='appt-new'||cmd==='appt-edit'){
  if(!own)throw Error('Owner required');let l=null;if(cmd==='appt-edit')l=await rpc(h.api,oid,'get',{id});
  const staff=await rpc(h.api,oid,'staff_detail',{member_id:l?.member_id||id});
  h.modal('Prepare appointment letter · '+staff.name,form(draftForm(staff,l),'Save draft & review'),async v=>{
   const r=await rpc(h.api,oid,'draft_save',{...v,member_id:staff.id,...(l?{id:l.id,version:l.version}:{})});
   await refreshAfter(s,h);await viewLetter(s,h,r.id);return false;
  });return true;
 }
 if(cmd==='appt-view'){await viewLetter(s,h,id);return true;}
 if(cmd==='appt-pdf'){const l=await rpc(h.api,oid,'pdf',{id});await downloadAppointmentPdf(l);return true;}
 if(cmd==='appt-issue'){
  if(!own)throw Error('Owner required');const l=await rpc(h.api,oid,'get',{id});
  h.modal('Issue appointment · '+l.reference,form('<div class="notice">Issue this reviewed version to '+E(l.payload.employee_name+' ('+l.payload.employee_code+')')+'. Issued terms cannot be edited; a replacement requires a new letter. No payment or payroll change is made.</div>'+check('Enable viewing permission for this employee now','enable_staff',false)+check('I have reviewed the complete letter, salary, posting and authorized signatory','confirmed',false,'required'),'Issue letter'),async v=>{
   if(!v.confirmed)throw Error('Review and confirm letter first');
   await rpc(h.api,oid,'issue',{id,version:l.version,confirmed:true,enable_staff:v.enable_staff});await refreshAfter(s,h);await viewLetter(s,h,id);return false;
  });return true;
 }
 if(cmd==='appt-revoke'){
  if(!own)throw Error('Owner required');h.modal('Revoke unsigned letter',form('<div class="notice warning">This hides an unsigned letter and preserves the record. An accepted receipt cannot be overwritten.</div>'+textarea('Reason','reason','','required minlength="3" maxlength="500"'),'Revoke letter'),async v=>{await rpc(h.api,oid,'revoke',{id,reason:v.reason});delete s.dataState.apptHome;});return true;
 }
 if(cmd==='appt-sign'){
  if(own)throw Error('Only the intended employee signs the receipt');const l=await rpc(h.api,oid,'get',{id});
  if(l.state!=='issued')throw Error('This letter is no longer awaiting acceptance');
  h.modal('Acknowledge appointment · '+l.reference,form('<div class="notice"><strong>'+E(l.payload.employee_name+' · '+l.payload.employee_code)+'</strong><br>Read the issued letter before signing. '+E(l.payload.acceptance_text||acceptanceStatement)+'</div><p class="muted">Draw your own signature with finger, mouse or stylus. We store your drawn acknowledgment, verified login, exact letter version and server receipt time. This is not a certificate-backed eSign.</p><canvas width="1000" height="400" id="appt-sign-pad" aria-label="Draw your signature"></canvas>'+row(btn('Clear signature','appt-clear-sign'))+check('I confirm this is my own signature, and I accept and acknowledge this exact letter','confirmed',false,'required'),'Sign & accept receipt'),async v=>{
   const pad=s.dataState.apptPad;if(!pad||pad.id!==id||!v.confirmed||pad.strokes.reduce((n,x)=>n+x.length,0)<5)throw Error('Draw and confirm your signature first');
   await rpc(h.api,oid,'accept',{id,letter_hash:l.letter_hash,signature:pad.strokes,confirmed:true});clearAppointmentTransient(s);await refreshAfter(s,h);toast('Receipt sent to your company owner');await viewLetter(s,h,id);return false;
  });
  const canvas=U.$('#appt-sign-pad');if(!canvas)throw Error('Signature pad unavailable');s.dataState.apptPad={...attachPad(canvas),id};return true;
 }
 if(cmd==='appt-clear-sign'){s.dataState.apptPad?.clear();return true;}
 return false;
}
