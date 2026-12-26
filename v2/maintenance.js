import {E,btn,field,select,textarea,pill,form,fmt,empty} from './ui.js';
export const isMaster=s=>s.org===null&&!s.data?.regional&&!!s.data?.organizations;
const statusName=(x,now=Date.now())=>!x.enabled?'Stopped':Date.parse(x.ends_at)<=now?'Ended':Date.parse(x.starts_at)>now?'Scheduled':'Active';
const zoneFormat=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Kolkata',year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hourCycle:'h23'});
export function istInput(date){const p=Object.fromEntries(zoneFormat.formatToParts(new Date(date)).map(x=>[x.type,x.value]));return p.year+'-'+p.month+'-'+p.day+'T'+p.hour+':'+p.minute}
const duration=(a,b)=>fmt(a)+' – '+fmt(b)+' IST';
const label=(x,companies)=>x.scope==='global'?'All companies':x.scope==='state'?x.state_name:x.scope==='city'?x.state_name+' / '+x.city_name:companies.find(c=>c.id===x.org_id)?.name||'Company';
const companyOptions=s=>[['','Choose company'],...(s.data.organizations||[]).filter(c=>!c.archived_at).map(c=>[c.id,c.name+' · '+c.code+(c.developer_city?' · '+c.developer_city:'')])];
const panel=(title,body)=>'<section class="service-admin-section"><h3>'+E(title)+'</h3>'+body+'</section>';
const future=(x)=>x&&Date.parse(x.ends_at)>Date.now();
const timeFields=x=>'<div class="form-grid">'+field('Start date & time (IST)','start','datetime-local',future(x)?istInput(x.starts_at):istInput(Date.now()),'required')+field('End date & time (IST)','end','datetime-local',future(x)?istInput(x.ends_at):istInput(Date.now()+3600000),'required')+'</div>';
const noticeField=x=>textarea('Message (max 500 characters)','message',x||'','required maxlength="500" rows="3"');
export async function serviceAction(action,s,{api,modal}){
 const [cmd,id]=action.split(':');
 if(!['service-center','maintenance-new','maintenance-edit','maintenance-stop','announcement-new','announcement-edit','announcement-stop'].includes(cmd))return false;
 if(!isMaster(s))throw Error('Master Developer required');
 const load=()=>api.rpc('service_admin',{p_action:'list',p_data:{}}),save=(p_action,p_data)=>api.rpc('service_admin',{p_action,p_data});
 const data=await load(),now=Date.parse(data.server_time)||Date.now(),companies=s.data.organizations;
 if(cmd==='service-center'){
  const windows=data.maintenance.map(x=>'<div class="service-admin-row"><div><strong>'+E(label(x,companies))+'</strong> '+pill(statusName(x,now))+'<p>'+E(x.message)+'</p><small>'+E(duration(x.starts_at,x.ends_at))+'</small></div><div class="row">'+btn('Edit','maintenance-edit:'+x.id)+(x.enabled&&Date.parse(x.ends_at)>now?btn('Stop','maintenance-stop:'+x.id,'danger'):'')+'</div></div>').join('');
  const announcements=data.announcements.map(x=>'<div class="service-admin-row"><div><strong>'+E(companies.find(c=>c.id===x.org_id)?.name||'Company')+'</strong> '+pill(statusName(x,now))+'<p>'+E(x.message)+'</p><small>'+E(duration(x.starts_at,x.ends_at))+'</small></div><div class="row">'+btn('Edit','announcement-edit:'+x.org_id)+(x.enabled&&Date.parse(x.ends_at)>now?btn('Stop','announcement-stop:'+x.org_id,'danger'):'')+'</div></div>').join('');
  modal('Service Status Center','<div class="notice">Only Master Developer can change service status. Company workspaces are blocked during active maintenance; biometric and mail background processing continue. Staff dashboards show announcements until their scheduled end. All times are IST.</div>'+panel('Scheduled maintenance',btn('Schedule maintenance','maintenance-new','primary')+(windows||empty('No maintenance scheduled.')))+panel('Company dashboard marquee',btn('New announcement','announcement-new','primary')+(announcements||empty('No company announcements.'))));return true;
 }
 if(cmd==='maintenance-new'||cmd==='maintenance-edit'){
  const x=cmd==='maintenance-edit'?data.maintenance.find(w=>w.id===id):null;
  if(cmd==='maintenance-edit'&&!x)throw Error('Schedule not found');
  const areas=[...new Set(companies.filter(c=>c.developer_state&&c.developer_city&&!c.archived_at).map(c=>c.developer_state+' / '+c.developer_city))];
  modal(x?'Edit maintenance schedule':'Schedule maintenance',form('<div class="notice warning">The selected company staff cannot use the app during this window. Scheduled start and end apply automatically. Set company city under Developer Team for city/state targeting.</div>'+select('Area scope','scope',[['company','One company'],['city','City'],['state','State'],['global','All companies']],x?.scope||'company','required')+select('Company (company scope only)','org_id',companyOptions(s),x?.org_id||'')+field('State (state or city scope)','state','text',x?.state_name||'','maxlength="100"')+field('City (city scope only)','city','text',x?.city_name||'','maxlength="100"')+(areas.length?'<p class="small muted">Assigned areas: '+E(areas.join(' · '))+'</p>':'<p class="small muted">No assigned cities yet. Choose a company directly or assign its city first.</p>')+timeFields(x)+noticeField(x?.message||'IN-LIST is undergoing scheduled maintenance. Please try again after the scheduled end.')+'<p class="small muted">Use the company announcement feature to warn staff before this window begins.</p>',x?'Save and enable':'Schedule / enable'),async v=>{await save('maintenance_save',{...v,id:x?.id||''})});return true;
 }
 if(cmd==='maintenance-stop'){
  const x=data.maintenance.find(w=>w.id===id);if(!x)throw Error('Schedule not found');
  modal('Stop maintenance',form('<p>Restore interactive access for <strong>'+E(label(x,companies))+'</strong> now. Other overlapping windows remain in effect.</p>','Stop maintenance'),async()=>{await save('maintenance_stop',{id})});return true;
 }
 if(cmd==='announcement-new'||cmd==='announcement-edit'){
  const x=id?data.announcements.find(a=>a.org_id===id):null;
  modal('Company dashboard marquee',form('<div class="notice">Shown to every active employee, Owner, HR, Admin and Incharge of the selected company. Only this company sees it. Saving replaces its previous scheduled announcement.</div>'+select('Company','org_id',companyOptions(s),id||'','required')+select('Style','tone',[['info','Information'],['important','Important / maintenance warning']],x?.tone||'info')+timeFields(x)+noticeField(x?.message||''),'Publish scheduled announcement'),async v=>{await save('announcement_save',v)});return true;
 }
 if(cmd==='announcement-stop'){
  const x=data.announcements.find(a=>a.org_id===id);if(!x)throw Error('Announcement not found');
  modal('Stop company announcement',form('<p>Remove the dashboard marquee for '+E(companies.find(c=>c.id===id)?.name||'this company')+'.</p>','Stop announcement'),async()=>{await save('announcement_stop',{org_id:id})});return true;
 }
 return false;
}
export function announcementHtml(a,paused=false){
 if(!a?.message)return '';
 return '<section class="service-marquee '+(a.tone==='important'?'service-important':'')+(paused?' paused':'')+'" aria-label="Company announcement"><strong class="service-marquee-label">📣 ANNOUNCEMENT</strong><div class="service-marquee-view" tabindex="0"><span class="service-marquee-text">'+E(a.message)+'</span></div><button type="button" data-act="service-marquee-pause" class="service-marquee-toggle" aria-label="'+(paused?'Resume':'Pause')+' announcement" aria-pressed="'+String(paused)+'">'+(paused?'▶':'⏸')+'</button></section>';
}
export function maintenanceBadge(w){return w?'<p class="service-badge">Maintenance · '+E(fmt(w.starts_at))+' – '+E(fmt(w.ends_at))+' IST</p>':''}
export function overlayHtml(kind,w){
 const offline=kind==='offline',network=kind==='connection';
 const icon=offline?'📶':network?'⚠':'🛠';
 return '<div class="service-screen"><div class="service-screen-brand"><span class="brand-mark">IN</span> IN-LIST</div><div class="service-screen-icon" aria-hidden="true">'+icon+'</div><p class="service-screen-eyebrow">'+(offline?'YOU ARE OFFLINE':network?'CONNECTION UNAVAILABLE':'SCHEDULED SERVICE WINDOW')+'</p><h1>'+E(offline?'No internet connection':network?'Cannot connect to IN-LIST':'Under maintenance')+'</h1><p class="service-screen-message">'+E(offline?'Turn on mobile data or Wi-Fi. IN-LIST will reconnect automatically. Attendance is not submitted while offline.':network?'Check your internet connection and try again. Your session is preserved.':w?.message||'IN-LIST is temporarily unavailable for this workspace.')+'</p>'+(!offline&&!network&&w?'<div class="service-screen-times"><div><small>STARTS (IST)</small><strong>'+E(fmt(w.starts_at))+'</strong></div><div><small>EXPECTED END (IST)</small><strong>'+E(fmt(w.ends_at))+'</strong></div></div><p class="muted small">This screen will close automatically once maintenance ends.</p>':'')+'<div class="row center">'+btn('Check again','service-retry','primary')+(!offline&&!network?btn('Switch workspace','service-workspaces')+btn('Sign out','service-logout'):'')+'</div></div>';
}
