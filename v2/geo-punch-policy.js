import * as U from './ui.js';
const {E,btn,form,check,textarea,pill,title,geo}=U;
export const geoPunchEnabled=s=>Boolean(s.org&&s.data?.org?.developer_geo_punch_enabled===true&&s.data?.org?.features?.includes('attendance')&&s.data?.me?.enabled!==false&&!s.data?.me?.suspended&&!(s.data?.me?.developer_blocked_features||[]).includes('attendance'));
const rpc=(api,oid,action,d={})=>api.rpc('geo_punch_policy',{p_org:oid,p_action:action,p_data:d});
function punchTile(dir,active){
 const label=dir==='in'?'Punch In':'Punch Out', icon=dir==='in'?'↳':'↲';
 return '<button type="button" class="gps-action '+(active?'gps-action-active':'gps-action-disabled')+'" '+(active?'data-act="punch:'+dir+'"':'disabled aria-disabled="true"')+'><span class="gps-action-icon" aria-hidden="true">'+icon+'</span><strong>'+label+'</strong><small>'+(active?'Tap to '+label.toLowerCase():'Not available now')+'</small></button>';
}
export function geoPunchButton(s,inStatus){return geoPunchEnabled(s)?'<div class="gps-actions" aria-label="Mobile GPS punch">'+punchTile('in',!inStatus)+punchTile('out',inStatus)+'</div>':'<span class="muted small">Mobile GPS punching is disabled. Biometric and permitted QR attendance are unaffected.</span>';}
export function geoPunchDashboard(s){
 if(!geoPunchEnabled(s)||s.data.me.role==='owner')return '';
 const self=s.data.me,id=self.id,last=(s.data.punches||[]).find(p=>p.member_id===id),onDuty=(s.data.own_punch_state||last?.direction)==='in',branch=(s.data.branches||[]).find(b=>b.id===self.branch_id);
 return '<section class="gps-punch-card" aria-label="Mobile attendance"><div class="gps-punch-header"><div><span class="gps-eyebrow">MOBILE ATTENDANCE</span><h2>Ready for your '+(onDuty?'punch out':'punch in')+'?</h2><p>'+E(branch?.name||'Assigned branch')+' · Location checked at punch time</p></div><span class="gps-status '+(onDuty?'gps-status-on':'')+'"><i aria-hidden="true"></i>'+E(onDuty?'Punched in':'Not punched in')+'</span></div>'+geoPunchButton(s,onDuty)+(last?'<p class="gps-last-punch">Last recorded '+E(title(last.direction))+' · '+E(U.fmt(last.punch_at))+'</p>':'')+'</section>';
}
export async function geoPolicyAction(act,s,h){const [cmd,oid]=act.split(':');if(cmd!=='platform-geo-punch')return false;if(s.org!==null||s.data?.regional||!oid)throw Error('Master Developer required');
 const status=await rpc(h.api,oid,'status');h.modal('Mobile GPS punch permission',form('<div class="notice">'+pill(status.enabled?'Enabled':'Disabled')+'<p>Company-wide permission for mobile browser GPS punches. Turning OFF blocks new mobile GPS IN/OUT immediately, but does not disable biometric devices, QR attendance, their past records or optional on-duty location sharing. Existing geofence and account checks still apply when ON. New GPS punches accepted while ON are payroll-eligible; half-day rules follow the company roster and payroll setting. Past GPS records are not retroactively added.</p></div>'+check('Allow mobile GPS punch IN / OUT for this company','enabled',status.enabled===true)+textarea('Audit reason','reason','','required minlength="3" maxlength="500"'),'Save GPS punch permission'),async v=>{if(s.org!==null||s.data?.regional)throw Error('Master Developer required');if(typeof v.enabled!=='boolean'||(v.reason||'').trim().length<3)throw Error('Select permission and enter reason');await rpc(h.api,oid,'save',{enabled:v.enabled,reason:v.reason.trim()});});return true;}
export async function confirmGeoPunch(s,h,direction,acquire=geo){
 if(!['in','out'].includes(direction)||!geoPunchEnabled(s))throw Error('Mobile GPS punching is disabled by Developer');
 const oid=s.org,actor=s.data.me.id;
 const same=()=>s.org===oid&&s.data?.me?.id===actor&&geoPunchEnabled(s);
 const status=await rpc(h.api,oid,'status');if(!status.enabled||!same())throw Error('Mobile GPS punching is disabled by Developer');
 h.modal('Confirm GPS punch '+title(direction),form('<p class="muted">Your coordinates and punch time will be recorded against your assigned organization. No background tracking.</p>'+check('I consent to use my location for this punch.','consent',false,'required'),'Get location & punch '+title(direction)),async v=>{
  if(!v.consent)throw Error('Consent is required');if(!same())throw Error('Workspace changed or mobile GPS punching is disabled');
  const p=await rpc(h.api,oid,'status');if(!p.enabled||!same())throw Error('Mobile GPS punching is disabled by Developer');
  const coords=await acquire();if(!same())throw Error('Workspace changed or mobile GPS punching is disabled');
  // Backend punch action must enforce the same live gate as the definitive check.
  await h.api.action('punch',oid,{direction,...coords});if(direction==='out'){clearInterval(s.dataState.shareTimer);s.dataState.shareTimer=null;}
 });
}
