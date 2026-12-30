import * as U from './ui.js';
const {E,btn,field,select,textarea,check,form,table,pill,today,fmt,time}=U;
const rpc=(h,oid,dev,p_action,p_data={})=>h.api.rpc('shift_swap',{p_org:oid,p_action,p_data:{...p_data,developer:!!dev}});
const reason=()=>textarea('Reason','reason','','required minlength="3" maxlength="1000"');
export function swapCanApply(data){
 const p=data?.swap_policy;return Boolean(data?.me?.role!=='owner'&&data?.org?.features?.includes('roster')&&!data?.me?.developer_blocked_features?.includes('roster')&&p?.developer_enabled&&p?.owner_enabled&&Number(p.limit)>0);
}
export function swapDateAvailable(data,d){
 return swapCanApply(data)&&d?.roster?.published&&!d.roster.is_weekly_off&&d.date>=swapAllowedDates(data.swap_policy).min&&d.date<=swapAllowedDates(data.swap_policy).max&&Date.parse(d.roster.start_at)>Date.now();
}
export function swapDateMax(days,base=today()){
 const t=new Date(base+'T12:00:00Z');t.setUTCDate(t.getUTCDate()+Math.min(366,Math.max(0,Number(days)||0)));return t.toISOString().slice(0,10);
}
export function swapAllowedDates(policy,base=today()){
 const min=policy?.date_from&&policy.date_from>base?policy.date_from:base;
 const relative=swapDateMax(policy?.advance_days,base),max=policy?.date_through&&policy.date_through<relative?policy.date_through:relative;
 return {min,max};
}
const windowText=p=>p?.date_from||p?.date_through?'Fixed window: '+E(p.date_from||'Open start')+' to '+E(p.date_through||'Open end')+'.':'No fixed date range.';
const dutyLine=r=>r?E(r.shift_name)+' · '+E(fmt(r.start_at))+' to '+E(fmt(r.end_at)):'—';
function dutyHtml(r){
 if(!r)return '<p class="muted">No published duty.</p>';
 return '<strong>'+E(r.shift_name)+'</strong><br>'+E(fmt(r.start_at))+' to '+E(fmt(r.end_at))+
 (Array.isArray(r.shift_blocks)?r.shift_blocks.map(b=>'<div class="muted small">'+E(b.name||b.type)+' · '+E(time(b.start_at))+'–'+E(time(b.end_at))+' · '+E(b.place||'')+'</div>').join(''):'');
}
export const swapApprovalTitle=mode=>({manager_owner:'Colleague → Reporting Manager → Owner',owner_only:'Colleague → Owner',peer_only:'Colleague acceptance = final approval'}[mode]||'Colleague → Reporting Manager → Owner');
export function swapCanManualApprove(data,r){
 if(r.kind!=='swap')return true;
 if(!r.details?.partner_accepted)return false;
 const mode=r.details.approval_mode||'manager_owner',me=data?.me;
 if(mode==='peer_only')return false;
 if(mode==='owner_only')return me?.role==='owner';
 if(r.status==='manager_approved')return me?.role==='owner';
 return r.status==='pending'&&me?.id===r.manager_id;
}
export function swapStage(r){
 if(r.kind!=='swap'||!['pending','manager_approved'].includes(r.status))return '';
 if(!r.details?.partner_accepted)return 'Waiting for colleague acceptance';
 if(r.status==='manager_approved'||r.details?.approval_mode==='owner_only')return 'Waiting for Owner final approval';
 if(r.details?.approval_mode==='peer_only')return 'Colleague final approval';
 return 'Waiting for reporting manager / Owner';
}
export function swapRequestPreviewHtml(r){
 const d=r?.details;if(!d?.own_roster||!d?.partner_roster)return '';
 return '<div class="notice"><strong>Requested exchange · '+E(r.start_date)+'</strong><br>'+E(swapApprovalTitle(d.approval_mode))+'<br>Requester: '+dutyLine(d.own_roster)+' → '+dutyLine(d.partner_roster)+'<br>Partner receives: '+dutyLine(d.own_roster)+(d.cutoff?'<br>Submit & final approval before '+E(fmt(d.cutoff)):'')+'</div>';
}
export function swapPolicyNote(policy){
 if(!policy?.developer_enabled||!policy?.owner_enabled)return '<div class="notice warning">Shift Swap requires both Developer and Owner permission. Existing requests can still be cancelled/rejected.</div>';
 return '<div class="notice">Single duty date only. Monthly limit: '+E(policy.limit)+' per employee (pending and approved). Advance booking: '+E(policy.advance_days)+' days (Developer controlled). '+windowText(policy)+' Final approval before either shift starts.<br>Same department, job designation and branch, different shift type.<br>Approval: '+E(swapApprovalTitle(policy.approval_mode))+'</div>';
}
async function showSearch(s,h,st,q='',after=''){
 const r=await rpc(h,st.oid,false,'search',{date:st.date,q,after});
 st.q=q;st.after=after;st.next=r.next;st.rows=r.rows;st.own=r.own;st.policy=r.policy;
 h.modal('Swap duty · '+st.date,form('<div class="notice"><strong>Your published roster</strong><br>'+dutyHtml(r.own)+'<br>Eligible same-department colleagues: '+E(r.designation||s.data.me.designation||'Same designation')+' · different shift type<br>Month usage: '+E(r.policy.used)+' / '+E(r.policy.limit)+' swaps</div>'+
 field('Search employee ID or name','q','search',q,'maxlength="100" placeholder="Employee ID or name"')+
 table(['Colleague','Same-date duty','Select'],r.rows.map(x=>[E(x.employee_code+' · '+x.name)+(x.designation?'<br><small>'+E(x.designation)+'</small>':'')+(x.department?'<br><small>'+E(x.department)+'</small>':''),dutyHtml(x.duty),btn('Select swap partner','swap-center-select:'+x.id,'primary')]),'No eligible same-department and designation colleagues on a different shift. Search another name or date.')+
 '<div class="row">'+(after?btn('First page','swap-center-first'):'')+(r.next?btn('Next 50','swap-center-next'):'')+(!st.fixed?btn('Change date','swap-center-date'):'')+'</div>','Search colleagues'),async v=>{await showSearch(s,h,st,v.q,'');return false;});
}
function chooseDate(s,h,st){
 const {min,max}=swapAllowedDates(st.policy);if(max<min)throw Error('No swap dates are currently allowed by Developer');
 h.modal('Request Shift Swap',form(swapPolicyNote(st.policy)+field('Duty date (single date)','date','date',(st.date>=min&&st.date<=max?st.date:min),'required min="'+min+'" max="'+max+'"')+'<p class="muted">Choose a published future duty before its start time. Only eligible colleagues of the same department, job designation and branch on a different shift are shown.</p>','Find colleagues'),async v=>{
  if(v.date<min||v.date>max)throw Error('Date outside allowed swap window');st.date=v.date;await showSearch(s,h,st);return false;
 });
}
export async function openShiftSwap(s,h,date){
 if(!swapCanApply(s.data))throw Error('Shift Swap requires Developer and Owner permission');
 const p=await rpc(h,s.org,false,'status',date?{date}:{});
 if(!p.developer_enabled||!p.owner_enabled||Number(p.limit)<=0)throw Error('Shift Swap is disabled for your account');
 const st=s.dataState.swapCenter={oid:s.org,dev:false,mode:'request',policy:p,date:date||today(),fixed:!!date};
 if(date){const {min,max}=swapAllowedDates(p);if(date<min||date>max)throw Error('Date outside Developer allowed swap window');await showSearch(s,h,st);}else chooseDate(s,h,st);
}
async function showPreview(s,h,st,id){
 const peer=st.rows.find(x=>x.id===id);if(!peer)throw Error('Select a colleague from the current search');
 const pair=await rpc(h,st.oid,false,'preview',{date:st.date,partner_id:id});
 h.modal('Confirm shift exchange · '+st.date,form('<div class="notice"><strong>Final approval must happen before '+E(fmt(pair.cutoff))+'</strong><br>Both published roster entries (including timing and duty place) will exchange only after final approval.</div>'+
 table(['Staff','Current duty','After approval'],[[E(s.data.me.name),dutyHtml(pair.own),dutyHtml(pair.partner)],[E(peer.employee_code+' · '+peer.name),dutyHtml(pair.partner),dutyHtml(pair.own)]])+
 textarea('Reason for swap','reason','','required minlength="3" maxlength="1500"')+
 '<p class="muted">Approval flow: '+E(swapApprovalTitle(st.policy.approval_mode))+'. The colleague must accept first. A pending request reserves one monthly swap for both staff. Cancelled/rejected requests release it.</p>'+btn('← Search colleagues','swap-center-back'),'Submit swap request'),async v=>{
  await h.api.action('request_create',st.oid,{kind:'swap',start_date:st.date,end_date:st.date,partner_id:id,reason:v.reason,own_version:pair.own.version,partner_version:pair.partner.version});
  delete s.dataState.swapCenter;return true;
 });
}
async function showPolicy(s,h,oid,dev){
 const p=await rpc(h,oid,dev,'policy');const st=s.dataState.swapCenter={oid,dev,mode:'policy',policy:p};
 h.modal('Shift Swap permissions & limits',form('<div class="notice"><strong>Developer:</strong> '+E(p.developer_enabled?'ON':'OFF')+' · <strong>Owner:</strong> '+E(p.owner_enabled?'ON':'OFF')+'<br>Both must be ON. Turning either OFF stops new requests and approval; rejected/cancelled requests can still be closed.</div>'+
 check(dev?'Developer allows Shift Swap':'Owner allows Shift Swap','enabled',dev?!!p.developer_enabled:!!p.owner_enabled)+
 field(dev?'Maximum monthly swaps per staff':'Default monthly swaps per staff','monthly_limit','number',dev?p.developer_monthly_max:Math.min(p.owner_monthly_limit,p.developer_monthly_max),'required min="0" max="'+(dev?31:p.developer_monthly_max)+'" step="1"')+
 (dev?field('Allowed days ahead (Developer only)','advance_days','number',p.developer_advance_max,'required min="0" max="366" step="1"')+field('Allowed From date (optional)','date_from','date',p.date_from||'')+field('Allowed Through date (optional)','date_through','date',p.date_through||'')+'<p class="muted small">Both the days-ahead limit and any fixed From/Through dates must allow the chosen day.</p>':'<div class="notice">🔒 Developer-controlled date window: '+E(p.advance_days)+' days ahead. '+windowText(p)+' Owner cannot edit this.</div>')+
 '<h3>Approval chain</h3><div class="notice">Current: '+E(swapApprovalTitle(p.approval_mode))+'<br>Colleague acceptance is always required first.</div>'+
 (dev?check('Allow colleague → direct Owner (skip reporting manager)','allow_skip_manager',!!p.developer_allow_skip_manager)+check('Allow colleague acceptance as final approval (automatic roster swap)','allow_peer_final',!!p.developer_allow_peer_final)+'<p class="muted small">Owner chooses the allowed route in company settings.</p>':
 select('Company approval route','approval_mode',[['manager_owner',swapApprovalTitle('manager_owner')],...(p.developer_allow_skip_manager||p.developer_allow_peer_final?[['owner_only',swapApprovalTitle('owner_only')]]:[]),...(p.developer_allow_peer_final?[['peer_only',swapApprovalTitle('peer_only')]]:[])],p.approval_mode||'manager_owner','required'))+
 '<p class="muted">0 monthly swaps = disabled; 0 days ahead = same day only, before duty start. Monthly cap counts both requesting and receiving staff. No swap is possible once either scheduled duty starts or has punches.</p>'+
 '<div class="row">'+btn('Individual staff limits','swap-center-staff:'+oid,'primary')+'</div>'+reason(),'Save swap settings'),async v=>{
  await rpc(h,oid,dev,'policy_save',{...v,expected_updated_at:p.updated_at||null});await showPolicy(s,h,oid,dev);U.toast('Shift Swap policy saved');return false;
 });
}
async function showStaff(s,h,st,q='',after=''){
 const r=await rpc(h,st.oid,st.dev,'staff',{q,after});st.rows=r.rows;st.q=q;st.after=after;st.next=r.next;
 h.modal('Individual shift swap limits',form(field('Search ID or name','q','search',q,'maxlength="100"')+
 table(['Employee','Effective monthly limit','Custom limit','Action'],r.rows.map(m=>[E(m.employee_code+' · '+m.name)+(m.department?'<br><small>'+E(m.department)+'</small>':''),E(m.effective_limit),E(m.monthly_limit??'Company default')+(m.locked?' 🔒':''),st.dev||!m.locked?btn('Edit limit','swap-center-staff-edit:'+m.id,'primary'):'Developer locked']),'No staff found.')+
 '<div class="row">'+(after?btn('First page','swap-center-staff-first'):'')+(r.next?btn('Next 50','swap-center-staff-next'):'')+btn('← Policy','swap-center-policy:'+st.oid)+'</div>','Search staff'),async v=>{await showStaff(s,h,st,v.q,'');return false;});
}
export async function shiftSwapAction(act,s,h){
 const [cmd,id,arg]=act.split(':');if(cmd==='request'&&id==='swap'){await openShiftSwap(s,h,arg);return true;}
 if(!cmd.startsWith('swap-center-'))return false;
 const dev=s.org===null,oid=dev?id:s.org;let st=s.dataState.swapCenter;
 if(cmd==='swap-center-policy'){await showPolicy(s,h,oid,dev);return true;}
 if(cmd==='swap-center-staff'){if(!st||st.oid!==oid||st.mode!=='policy'||st.dev!==dev){const p=await rpc(h,oid,dev,'policy');st=s.dataState.swapCenter={oid,dev,mode:'policy',policy:p};}await showStaff(s,h,st);return true;}
 if(!st||st.dev!==dev||(!dev&&st.oid!==s.org))throw Error('Open Shift Swap first');
 if(cmd==='swap-center-date'){st.fixed=false;chooseDate(s,h,st);return true;}
 if(cmd==='swap-center-next'||cmd==='swap-center-first'||cmd==='swap-center-back'){await showSearch(s,h,st,st.q||'',cmd==='swap-center-next'?st.next:cmd==='swap-center-back'?st.after:'');return true;}
 if(cmd==='swap-center-select'){await showPreview(s,h,st,id);return true;}
 if(cmd==='swap-center-staff-next'||cmd==='swap-center-staff-first'){await showStaff(s,h,st,st.q||'',cmd==='swap-center-staff-next'?st.next:'');return true;}
 if(cmd==='swap-center-staff-edit'){
  const m=st.rows.find(x=>x.id===id);if(!m||(!dev&&m.locked))throw Error('Staff limit unavailable');
  h.modal('Shift swap limit · '+m.name,form('<div class="notice">Leave blank to inherit the company monthly limit. Zero blocks this staff from both requesting and receiving swaps.</div>'+
   field('Individual monthly limit','monthly_limit','number',m.monthly_limit??'','min="0" max="'+st.policy.developer_monthly_max+'" step="1"')+(dev?check('Lock individual limit from Owner edits','locked',!!m.locked):'')+reason(),'Save individual limit'),async v=>{
    await rpc(h,st.oid,dev,'staff_save',{...v,member_id:id});await showStaff(s,h,st,st.q||'',st.after||'');return false;
   });return true;
 }
 throw Error('Unknown Shift Swap action');
}
