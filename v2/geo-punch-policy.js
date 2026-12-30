import * as U from './ui.js';
const {E,btn,form,check,textarea,pill,title,geo,field,select,table}=U;
const canPunch=(s,method)=>Boolean(s.org&&s.data?.punch_permissions?.[method]===true&&s.data?.org?.features?.includes('attendance')&&(method!=='qr'||s.data.org.features.includes('qr'))&&s.data?.me?.enabled!==false&&!s.data?.me?.suspended&&!(s.data?.me?.developer_blocked_features||[]).includes('attendance')&&(method!=='qr'||!(s.data?.me?.developer_blocked_features||[]).includes('qr')));
export const geoPunchEnabled=s=>canPunch(s,'geo');
export const qrPunchEnabled=s=>canPunch(s,'qr');
const rpc=(api,oid,action,d={})=>api.rpc('geo_punch_policy',{p_org:oid,p_action:action,p_data:d});
function punchTile(dir,active){
 const label=dir==='in'?'Punch In':'Punch Out', path=dir==='in'?'M3 12a9 9 0 0 1 18 0 M6 14v-2a6 6 0 0 1 12 0v2c0 4-1 7-2 9 M9 16v-4a3 3 0 0 1 6 0v4c0 3-1 5-2 7 M12 12v5c0 2-1 4-2 5':'M12 3H5v18h7 M11 12h10m-5-5 5 5-5 5',icon='<svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="'+path+'"/></svg>';
 return '<button type="button" class="gps-action '+(active?'gps-action-active':'gps-action-disabled')+'" '+(active?'data-act="punch:'+dir+'"':'disabled aria-disabled="true"')+'><span class="gps-action-icon" aria-hidden="true">'+icon+'</span><strong>'+label+'</strong><small>'+(active?'Tap to '+label.toLowerCase():'Not available now')+'</small></button>';
}
export function geoPunchButton(s,inStatus){return geoPunchEnabled(s)?'<div class="gps-actions" aria-label="Mobile GPS punch">'+punchTile('in',!inStatus)+punchTile('out',inStatus)+'</div>':'<span class="muted small">Mobile GPS punching is disabled. Biometric and permitted QR attendance are unaffected.</span>';}
export function geoPunchDashboard(s){
 const allowGeo=geoPunchEnabled(s),allowQr=qrPunchEnabled(s);
 if((!allowGeo&&!allowQr)||s.data.me.role==='owner')return '';
 const self=s.data.me,id=self.id,last=(s.data.punches||[]).find(p=>p.member_id===id),onDuty=(s.data.own_punch_state||last?.direction)==='in',branch=(s.data.branches||[]).find(b=>b.id===self.branch_id);
 return '<section class="gps-punch-card" aria-label="Mobile attendance"><div class="gps-punch-header"><div><span class="gps-eyebrow">MOBILE ATTENDANCE</span><h2>Ready for your '+(onDuty?'punch out':'punch in')+'?</h2><p>'+E(branch?.name||'Assigned branch')+' · '+E(allowGeo?'Location checked at punch time':'QR attendance available')+'</p></div><span class="gps-status '+(onDuty?'gps-status-on':'')+'"><i aria-hidden="true"></i>'+E(onDuty?'Punched in':'Not punched in')+'</span></div>'+(allowGeo?geoPunchButton(s,onDuty):'')+(allowQr?'<div class="row">'+btn('Use QR code','qr-punch','primary')+'</div>':'')+(last?'<p class="gps-last-punch">Last recorded '+E(title(last.direction))+' · '+E(U.fmt(last.punch_at))+'</p>':'')+'</section>';
}
const master=(s,oid)=>{if(s.org!==null||s.data?.regional||!oid)throw Error('Master Developer required');};
const auditReason=()=>textarea('Audit reason','reason','','required minlength="3" maxlength="500"');
const methodName=m=>m==='geo'?'Mobile GPS':'Attendance QR';
const methodValid=m=>['geo','qr'].includes(m);
const modeText=v=>v===null?'Inherit company default':v===true?'Allow':'Deny';
const modeValue=v=>v===null?'inherit':v===true?'allow':'deny';
const scope=(s,oid)=>s.org===null&&!s.data?.regional&&s.dataState.punchPolicy?.oid===oid;
async function staffRows(s,h,oid,q='',after=''){
 master(s,oid);const result=await rpc(h.api,oid,'staff',{q,after});if(!scope(s,oid))throw Error('Company changed; reopen permission center');
 const st=s.dataState.punchPolicy;Object.assign(st,{q,after,rows:result.rows||[],next:result.next});
 const el=U.$('#punch-permission-staff');if(el)el.innerHTML=table(['Employee','GPS · effective','QR · effective','Action'],st.rows.map(r=>[E(r.employee_code+' · '+r.name)+'<br><small>'+E(r.department||'—')+' · '+E(r.enabled===false?'Inactive':'Active')+'</small>',pill(r.geo?'Enabled':'Disabled')+'<br><small>'+E(modeText(r.geo_override))+'</small>',pill(r.qr?'Enabled':'Disabled')+'<br><small>'+E(modeText(r.qr_override))+'</small>',btn('GPS','platform-geo-staff:'+oid+':'+r.id+':geo')+btn('QR','platform-geo-staff:'+oid+':'+r.id+':qr')]),'No matching staff')+(after?btn('First page','platform-geo-page:'+oid+':first'):'')+(st.next?btn('Next page','platform-geo-page:'+oid+':next'):'');
}
async function center(s,h,oid,q=''){
 master(s,oid);const st=s.dataState.punchPolicy={oid,q};const status=await rpc(h.api,oid,'status');if(!scope(s,oid)||s.dataState.punchPolicy!==st)throw Error('Company changed; reopen permission center');
 h.modal('GPS & QR punch permissions',form('<div class="notice"><p>Set a company default separately for Mobile GPS and QR redemption, or explicitly allow or deny any employee. Inherit follows the company default. An individual Allow can permit a staff member even if the default is OFF. Attendance and QR modules and individual module permissions still apply; the QR module must be ON for QR redemption. Applying an All Staff setting replaces every saved override for that method only. Biometric attendance, past punches and QR token creation are unaffected.</p></div><div class="row">'+pill(status.geo_all?'GPS enabled by default':'GPS disabled by default')+btn('GPS · All staff','platform-geo-all:'+oid+':geo','primary')+'</div><div class="row">'+pill(status.qr_all?'QR enabled by default':'QR disabled by default')+btn('QR · All staff','platform-geo-all:'+oid+':qr','primary')+'</div>'+field('Search employee name or ID','q','search',q,'maxlength="100"')+'<div id="punch-permission-staff">Loading…</div>','Search staff'),async v=>{await staffRows(s,h,oid,v.q,'');return false;});await staffRows(s,h,oid,q);
}
export async function geoPolicyAction(act,s,h){
 const [cmd,oid,arg,method]=act.split(':');if(!['platform-geo-punch','platform-geo-all','platform-geo-staff','platform-geo-page'].includes(cmd))return false;master(s,oid);
 if(cmd==='platform-geo-punch'){await center(s,h,oid);return true;}
 if(!scope(s,oid))throw Error('Open company punch permission center first');const st=s.dataState.punchPolicy;
 if(cmd==='platform-geo-page'){await staffRows(s,h,oid,st.q,arg==='next'?st.next||'':'');return true;}
 if(cmd==='platform-geo-all'){
  if(!methodValid(arg))throw Error('Choose punch method');const current=await rpc(h.api,oid,'status');if(!scope(s,oid)||st!==s.dataState.punchPolicy)throw Error('Company changed');
  h.modal(methodName(arg)+' · All staff',form('<div class="notice warning">This updates the company default and clears all individual overrides for '+E(methodName(arg))+'. The other method, biometric punches and history remain unchanged.</div>'+check('Allow all staff to redeem '+methodName(arg)+' punches','enabled',current[arg+'_all']===true)+check('Confirm resetting individual overrides for this method','confirmed',false,'required')+auditReason(),'Save all staff permission'),async v=>{master(s,oid);if(!scope(s,oid)||st!==s.dataState.punchPolicy||v.confirmed!==true||typeof v.enabled!=='boolean'||(v.reason||'').trim().length<3)throw Error('Confirm reset and enter reason');await rpc(h.api,oid,'save_all',{method:arg,enabled:v.enabled,reason:v.reason.trim()});await center(s,h,oid,st.q);return false;});return true;
 }
 if(!methodValid(method))throw Error('Choose punch method');const m=st.rows.find(r=>r.id===arg);if(!m)throw Error('Choose a listed employee');
 h.modal(methodName(method)+' permission · '+m.name,form('<div class="notice">'+E(m.employee_code)+' · '+E(m.name)+'<br>Effective: '+pill(m[method]?'Enabled':'Disabled')+'</div>'+select('Individual permission','mode',[['inherit','Inherit company default'],['allow','Allow'],['deny','Deny']],modeValue(m[method+'_override']))+auditReason(),'Save employee permission'),async v=>{master(s,oid);if(!scope(s,oid)||st!==s.dataState.punchPolicy||!['inherit','allow','deny'].includes(v.mode)||(v.reason||'').trim().length<3)throw Error('Choose permission and enter reason');await rpc(h.api,oid,'save_staff',{member_id:m.id,method,mode:v.mode,reason:v.reason.trim()});await center(s,h,oid,st.q);return false;});return true;
}
export async function preflightQrPunch(s,h){if(!qrPunchEnabled(s))throw Error('QR punch redemption is disabled by Developer');const oid=s.org,actor=s.data.me.id;const status=await rpc(h.api,oid,'status');if(status.qr!==true||s.org!==oid||s.data?.me?.id!==actor||!qrPunchEnabled(s))throw Error('QR punch redemption is disabled by Developer');return {oid,actor};}
export async function submitQrPunch(s,h,v,ctx,acquire=geo,stillActive=()=>true){
 const same=()=>stillActive()&&s.org===ctx.oid&&s.data?.me?.id===ctx.actor&&qrPunchEnabled(s);
 if(!same())throw Error('Workspace changed or QR punch disabled; reopen QR punch');
 const token=String(v.token||'').trim();
 if(!token||token.length>512)throw Error('Enter a valid attendance token');
 if(v.consent!==true)throw Error('Location consent is required for QR attendance');
 await preflightQrPunch(s,h);if(!same())throw Error('Workspace changed or QR punch disabled');
 const coords=await acquire();
 if(!same())throw Error('Workspace changed or QR punch disabled');
 if(!Number.isFinite(coords?.lat)||!Number.isFinite(coords?.lng)||!Number.isFinite(coords?.accuracy)||coords.accuracy<0)throw Error('A valid browser location is required');
 await preflightQrPunch(s,h);if(!same())throw Error('Workspace changed or QR punch disabled');
 const result=await h.api.action('punch',ctx.oid,{token,lat:coords.lat,lng:coords.lng,accuracy:coords.accuracy,consent:true});
 if(result?.direction==='out'&&s.org===ctx.oid&&s.data?.me?.id===ctx.actor){clearInterval(s.dataState.shareTimer);s.dataState.shareTimer=null;}
 return result;
}
export async function confirmGeoPunch(s,h,direction,acquire=geo){
 if(!['in','out'].includes(direction)||!geoPunchEnabled(s))throw Error('Mobile GPS punching is disabled by Developer');
 const oid=s.org,actor=s.data.me.id;
 const same=()=>s.org===oid&&s.data?.me?.id===actor&&geoPunchEnabled(s);
 const status=await rpc(h.api,oid,'status');if(status.geo!==true||!same())throw Error('Mobile GPS punching is disabled by Developer');
 h.modal('Confirm GPS punch '+title(direction),form('<p class="muted">Your coordinates and punch time will be recorded against your assigned organization. No background tracking.</p>'+check('I consent to use my location for this punch.','consent',false,'required'),'Get location & punch '+title(direction)),async v=>{
  if(!v.consent)throw Error('Consent is required');if(!same())throw Error('Workspace changed or mobile GPS punching is disabled');
  const p=await rpc(h.api,oid,'status');if(p.geo!==true||!same())throw Error('Mobile GPS punching is disabled by Developer');
  const coords=await acquire();if(!same())throw Error('Workspace changed or mobile GPS punching is disabled');
  // Backend punch action must enforce the same live gate as the definitive check.
  await h.api.action('punch',oid,{direction,...coords});if(direction==='out'){clearInterval(s.dataState.shareTimer);s.dataState.shareTimer=null;}
 });
}
