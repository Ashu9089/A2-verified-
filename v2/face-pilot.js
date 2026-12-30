import * as U from './ui.js';
import {checkScanLocation} from './staff-qr-scanner.js';
const {E,btn,field,table,form,check,select,textarea,pill,card}=U;
const rpc=(h,org,action,data={})=>h.api.rpc('face_pilot',{p_org:org,p_action:action,p_data:data});
export const facePilotVisible=s=>Boolean(s?.org&&s.data?.face_pilot?.allowed&&s.data?.face_pilot?.ready&&s.data?.me?.enabled!==false&&!s.data?.me?.suspended);
const icon='<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M8 3H5a2 2 0 0 0-2 2v3m13-5h3a2 2 0 0 1 2 2v3M3 16v3a2 2 0 0 0 2 2h3m13-5v3a2 2 0 0 1-2 2h-3M12 7a3 3 0 1 1 0 6 3 3 0 0 1 0-6zm-5 11c0-2.4 2.2-4 5-4s5 1.6 5 4"/></svg>';
export const floatingFacePilot=s=>facePilotVisible(s)?'<button class="staff-face-pilot" type="button" data-act="face-pilot-scan" aria-label="Face Scan pilot"><span>'+icon+'</span><strong>Face Scan</strong><small>Pilot</small></button>':'';
export function facePilotCard(s){
 const f=s.data?.face_pilot;if(!s.org||!f)return '';
 const ownerTools=f.enroller?'<p>Enroll consenting eligible employees in person. Delegate enrollment only to authorized managers.</p>'+btn('Employee face enrollment','face-pilot-enroll','primary'):'';
 const selfTools=f.allowed||f.enrolled||f.consented?'<p>'+E(f.ready?'Face verification pilot only. Existing attendance methods remain available.':'Face AI pilot is not active yet. No attendance will be changed.')+'</p>'+(f.ready&&f.allowed?btn('Face Scan pilot','face-pilot-scan','primary'):'')+(f.consented?btn('Withdraw consent & delete template','face-pilot-revoke'):''):'';
 return ownerTools||selfTools?card('Face Scan pilot',ownerTools+selfTools):'';
}
const reason=()=>textarea('Audit reason','reason','','required minlength="3" maxlength="500"');
const stateCurrent=(s,st)=>s.org===st.org&&s.data?.me?.id===st.actor&&s.dataState.facePilot===st;
const masterCurrent=(s,st)=>s.org===null&&!s.data?.regional&&s.dataState.facePilot===st;
const requireCurrent=(s,st)=>{if(st.master?!masterCurrent(s,st):!stateCurrent(s,st))throw Error('Workspace changed. Reopen Face Scan pilot.');};
async function showRows(s,h,st,q='',after=''){
 requireCurrent(s,st);
 const r=await rpc(h,st.org,st.master?'master_list':'enrollment_list',{q,after});
 requireCurrent(s,st);Object.assign(st,{q,after,rows:r.rows||[],next:r.next});
 const output=U.$('#face-pilot-rows');if(!output)return;
 output.innerHTML=table(['Employee','Face access','Action'],st.rows.map(m=>[E(m.employee_code+' · '+m.name)+'<br><small>'+E(m.role||'')+' · '+E(m.department||'')+'</small>',
 st.master?pill(m.allowed?'Allowed':'Disabled')+'<br><small>'+E(m.override===true?'Individual allow':m.override===false?'Individual deny':'Company default')+'</small>':
 pill(m.enrolled?'Enrolled':m.consented?'Consented':'Consent needed'),
 st.master?btn('Permission','face-pilot-staff:'+m.id)+(m.enrolled?btn('Delete template','face-pilot-delete:'+m.id):''):
 (m.may_delegate?btn(m.delegated?'Remove enrollment access':'Grant enrollment access','face-pilot-delegate:'+m.id):'')+
 (m.may_enroll&&m.consented&&!m.enrolled?btn('Scan face','face-pilot-register:'+m.id,'primary'):'')+(s.data?.me?.role==='owner'&&m.enrolled?btn('Delete template','face-pilot-delete:'+m.id):'')]),'No eligible employees')+
 '<div class="row">'+(after?btn('First page','face-pilot-first'):'')+(st.next?btn('Next page','face-pilot-next'):'')+'</div>';
}
async function center(s,h,master,org,q=''){
 const st=s.dataState.facePilot={master,org,actor:s.data?.me?.id,q};requireCurrent(s,st);
 const f=await rpc(h,org,master?'master_status':'status');requireCurrent(s,st);
 if(!master&&!f.enroller)throw Error('Enrollment permission required');
 const intro=master?'<p class="notice">Pilot only. No attendance or payroll mutation. All staff resets individual overrides for Face Scan only. AI remains unavailable until a separate server operator enables a verified pilot.</p><div class="row">'+pill(f.service_ready?'Verifier ready':'Verifier not ready')+btn(f.all_staff?'All staff: ON':'All staff: OFF','face-pilot-all','primary')+btn(f.owner_enrollment?'Owner enrollment: ON':'Owner enrollment: OFF','face-pilot-owner','primary')+'</div>':
 '<p class="notice">Pilot only. Staff must accept the notice personally. Check their employee ID in person before scanning. Camera images are processed briefly and are not saved; only an encrypted face template is stored. Do not re-enroll a person without their explicit revocation and renewed consent.</p>';
 h.modal(master?'Face Scan pilot permissions':'Face enrollment & manager delegation',form(intro+field('Search employee name or ID','q','search',q,'maxlength="100"')+'<div id="face-pilot-rows">Loading…</div>','Search'),async v=>{await showRows(s,h,st,v.q);return false;});
 await showRows(s,h,st,q);
}
const notice='<div class="notice">Optional face verification pilot. A camera sequence and branch location are used to compare your live face with your enrolled template. A private server processes the camera frames; only an encrypted template is saved. No attendance or salary will be updated by this pilot. You may use normal attendance methods instead, and may withdraw consent and delete your template at any time.</div>';
async function consentModal(s,h){
 const org=s.org,actor=s.data.me.id;
 h.modal('Face Scan pilot consent',form(notice+check('I choose to participate in this pilot and allow face template processing.','accepted',false,'required'),'Accept pilot consent'),async v=>{
 if(!v.accepted||s.org!==org||s.data?.me?.id!==actor)throw Error('Consent or workspace changed');
 await rpc(h,org,'consent',{accepted:true,notice_version:'pilot-1'});
 U.$('#dialog')?.close();await h.reload();U.toast('Consent recorded. Ask your authorized manager to enroll your face.');return false;
 });
}
const pause=ms=>new Promise(r=>setTimeout(r,ms));
async function cameraSession(s,h,operation,target){
 const org=s.org,actor=s.data.me.id;
 if(!org||!actor)throw Error('Sign in required');
 // No background recording and no gallery upload. Visible consent/identity confirmation comes first.
 h.modal(operation==='enroll'?'Supervised face enrollment pilot':'Face Scan pilot','<section class="face-pilot-scan" id="face-pilot-scan"><p role="status" class="face-pilot-status">Checking permission…</p><div class="face-pilot-video" hidden><video playsinline muted autoplay></video><i aria-hidden="true"></i></div><p class="muted small">Keep one face in the oval. Follow the head-turn prompts. Pilot only: no attendance is recorded.</p></section>');
 const dlg=U.$('#dialog'),panel=dlg.querySelector('#face-pilot-scan'),status=panel.querySelector('.face-pilot-status'),view=panel.querySelector('.face-pilot-video'),video=view.querySelector('video');
 let stopped=false,stream,frames=[];
 const active=()=>!stopped&&dlg.open&&panel.isConnected&&s.org===org&&s.data?.me?.id===actor&&!document.hidden;
 const release=()=>{stream?.getTracks().forEach(t=>t.stop());stream=null;video.srcObject=null;view.hidden=true;};
 const clean=()=>{if(stopped)return;stopped=true;release();frames=[];document.removeEventListener('visibilitychange',hidden);window.removeEventListener('pagehide',clean);dlg.removeEventListener('close',clean);};
 const hidden=()=>{if(document.hidden)clean();};dlg.addEventListener('close',clean,{once:true});document.addEventListener('visibilitychange',hidden);window.addEventListener('pagehide',clean,{once:true});
 try{
  const f=await rpc(h,org,'status');if(!active())return;
  if(!f.ready||(operation==='verify'?!f.allowed:!f.enroller))throw Error('Face pilot unavailable');
  let data={operation,member_id:target};
  if(operation==='verify'){
   if(!f.consented||!f.enrolled)throw Error('Consent and supervised enrollment are required');
   status.textContent='Checking branch location…';
   const location=checkScanLocation(s,await U.geo());if(!active())return;
   data={...data,lat:location.lat,lng:location.lng,accuracy:location.accuracy,location_consent:true};
  }
  const session=await rpc(h,org,'begin',data);if(!active())return;
  if(!session.pilot_only||!session.attempt_id||!['left-right','right-left'].includes(session.challenge))throw Error('Invalid pilot session');
  status.textContent='Opening camera…';
  const incoming=await navigator.mediaDevices.getUserMedia({video:{facingMode:{ideal:'user'},width:{ideal:640},height:{ideal:480}},audio:false});
  if(!active()){incoming.getTracks().forEach(t=>t.stop());return;}
  stream=incoming;video.srcObject=stream;view.hidden=false;await video.play();
  const canvas=document.createElement('canvas'),ctx=canvas.getContext('2d');if(!ctx)throw Error('Camera capture unavailable');
  const first=session.challenge==='left-right'?'left':'right',last=first==='left'?'right':'left';
  for(const prompt of ['Look straight','Turn your head '+first,'Look straight','Turn your head '+last,'Look straight']){
   if(!active())return;status.textContent=prompt;await pause(2100);if(!active())return;
   if(!video.videoWidth||!video.videoHeight)throw Error('Camera is not ready');
   const scale=Math.min(1,640/Math.max(video.videoWidth,video.videoHeight));canvas.width=Math.round(video.videoWidth*scale);canvas.height=Math.round(video.videoHeight*scale);
   ctx.drawImage(video,0,0,canvas.width,canvas.height);const frame=canvas.toDataURL('image/jpeg',.72).split(',')[1];if(!frame||frame.length>240000)throw Error('Camera image too large');frames.push(frame);
  }
  release();if(!active())return;
  status.textContent='Checking face on private AI server…';
  const result=await h.api.facePilotScan({attempt_id:session.attempt_id,frames});frames=[];
  if(!active())return;
  if(!result.pilot_only||result.attendance_recorded!==false)throw Error('Unexpected pilot result');
  status.textContent=result.ok?(operation==='enroll'?'Pilot enrollment saved. No attendance recorded.':'Pilot face verification passed. No attendance recorded.'):'Face or liveness check failed. Please retry or use another attendance method.';
  if(result.ok)U.toast(status.textContent);else U.toast(status.textContent,true);
 }catch(e){if(active())status.textContent=e.message||'Face Scan unavailable';}
 finally{clean();}
}
export async function facePilotAction(act,s,h){
 const [cmd,arg]=act.split(':');if(!cmd.startsWith('face-pilot-'))return false;
 if(cmd==='face-pilot-master'){if(s.org!==null||s.data?.regional)throw Error('Master Developer required');await center(s,h,true,arg);return true;}
 if(cmd==='face-pilot-enroll'){await center(s,h,false,s.org);return true;}
 if(cmd==='face-pilot-scan'){
  const f=await rpc(h,s.org,'status');if(!f.ready||!f.allowed)throw Error('Face pilot not enabled');
  if(!f.consented){await consentModal(s,h);return true;}if(!f.enrolled)throw Error('Ask your authorized manager to enroll your face first');
  await cameraSession(s,h,'verify');return true;
 }
 if(cmd==='face-pilot-revoke'){
  const org=s.org,actor=s.data.me.id;h.modal('Withdraw Face Scan consent',form('<p>This deletes your encrypted pilot face template and cancels verification eligibility. Existing attendance is unaffected.</p>'+check('Delete my pilot face template','confirmed',false,'required'),'Withdraw and delete'),async v=>{
   if(!v.confirmed||s.org!==org||s.data?.me?.id!==actor)throw Error('Confirm deletion');await rpc(h,org,'revoke',{});return true;
  });return true;
 }
 const st=s.dataState.facePilot;if(!st)throw Error('Open Face Scan management');requireCurrent(s,st);
 if(cmd==='face-pilot-first'||cmd==='face-pilot-next'){await showRows(s,h,st,st.q,cmd==='face-pilot-next'?st.next||'':'');return true;}
 if(cmd==='face-pilot-all'||cmd==='face-pilot-owner'){
  if(!st.master)throw Error('Master Developer required');const f=await rpc(h,st.org,'master_status');
  const all=cmd==='face-pilot-all';h.modal(all?'Face Scan · all staff':'Owner enrollment permission',form((all?'<p>Changes Face Scan only and resets individual overrides.</p>':'<p>Allow Owner to enroll consenting staff and delegate scope-limited enrollment.</p>')+check('Enable', 'enabled',all?f.all_staff:f.owner_enrollment)+check('Confirm change','confirmed',false,'required')+reason(),'Save permission'),async v=>{
   requireCurrent(s,st);if(!v.confirmed)throw Error('Confirm change');await rpc(h,st.org,all?'master_all':'master_owner',{enabled:v.enabled,reason:v.reason});await center(s,h,true,st.org,st.q);return false;});return true;
 }
 const m=st.rows.find(x=>x.id===arg);if(!m)throw Error('Select an eligible listed employee');
 if(cmd==='face-pilot-delete'&&(st.master||s.data?.me?.role==='owner')&&m.enrolled){
  h.modal('Delete encrypted face template · '+m.name,form('<p>This withdraws pilot consent and deletes the biometric template. Attendance and payroll records are not changed.</p>'+check('Confirm deletion','confirmed',false,'required')+reason(),'Delete template'),async v=>{
   requireCurrent(s,st);if(!v.confirmed)throw Error('Confirm deletion');await rpc(h,st.org,'delete_template',{member_id:m.id,reason:v.reason});await center(s,h,st.master,st.org,st.q);return false;});return true;
 }
 if(cmd==='face-pilot-staff'&&st.master){
  h.modal('Face permission · '+m.name,form(select('Face Scan permission','mode',[['inherit','Company default'],['allow','Allow'],['deny','Deny']],m.override===true?'allow':m.override===false?'deny':'inherit')+reason(),'Save'),async v=>{
   requireCurrent(s,st);await rpc(h,st.org,'master_staff',{member_id:m.id,mode:v.mode,reason:v.reason});await center(s,h,true,st.org,st.q);return false;});return true;
 }
 if(cmd==='face-pilot-delegate'&&!st.master&&m.may_delegate){
  h.modal('Enrollment access · '+m.name,form(check('Allow this manager to enroll consenting staff in their authorized scope','enabled',m.delegated)+check('Confirm change','confirmed',false,'required'),'Save'),async v=>{
   requireCurrent(s,st);if(!v.confirmed)throw Error('Confirm change');await rpc(h,st.org,'delegate',{member_id:m.id,enabled:v.enabled});await center(s,h,false,st.org,st.q);return false;});return true;
 }
 if(cmd==='face-pilot-register'&&!st.master&&m.may_enroll&&m.consented&&!m.enrolled){
  h.modal('Enroll '+m.employee_code+' · '+m.name,form(notice+'<p>Verify this employee’s identity in person and that they are physically present and willing to scan.</p>'+check('I checked the employee identity and the consenting staff member is present.','confirmed',false,'required'),'Start live enrollment'),async v=>{
   requireCurrent(s,st);if(!v.confirmed)throw Error('Confirm employee identity');await cameraSession(s,h,'enroll',m.id);return false;});return true;
 }
 throw Error('Face pilot action denied');
}
