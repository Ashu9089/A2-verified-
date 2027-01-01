import {managerDutyPlacesAllowed} from './owner-access.js';
import * as U from './ui.js';
const {E,btn,field,form,table,empty,time,fmt,pill}=U;
const cards=[
 ['active','Active staff','♙','Currently active employees'],
 ['inactive','Inactive staff','×','Inactive or suspended employees'],
 ['checked_in',"Today's punch IN",'↳','First actual IN today (IST)'],
 ['checked_out',"Today's punch OUT",'↲','Last actual OUT today (IST)'],
 ['leave','On approved leave','▤','Approved leave covering today'],
 ['late','Late today','◷','Published roster • beyond grace']
];
const byKey=new Map(cards.map(c=>[c[0],c]));
byKey.set('upcoming',['upcoming','Upcoming Staff','◷','Next scheduled shift']);
const dateFmt=new Intl.DateTimeFormat('en-IN',{timeZone:'Asia/Kolkata',weekday:'long',day:'numeric',month:'long',year:'numeric'});
const clockFmt=new Intl.DateTimeFormat('en-IN',{timeZone:'Asia/Kolkata',hour:'numeric',minute:'2-digit',second:'2-digit',hour12:true});
const dayLabel=d=>dateFmt.format(new Date(d+'T12:00:00+05:30'));
export function dashboardClockHtml(now=new Date()){
 return '<div class="dashboard-clock" aria-label="India Standard Time"><span data-dashboard-day>'+E(dateFmt.format(now))+'</span><strong data-dashboard-time>'+E(clockFmt.format(now))+'</strong><small>IST · India Standard Time</small></div>';
}
// Update only two text nodes; no network request or dashboard re-render every second.
export function updateDashboardClock(root=globalThis.document,now=new Date()){
 if(!root)return;
 const d=root.querySelector('[data-dashboard-day]'),t=root.querySelector('[data-dashboard-time]');
 if(d&&t){const day=dateFmt.format(now),clock=clockFmt.format(now);if(d.textContent!==day)d.textContent=day;if(t.textContent!==clock)t.textContent=clock;}
}
export const upcomingCardColor=value=>/^#[0-9a-f]{6}$/i.test(String(value||''))?String(value).toLowerCase():'#f2f3f5';
export function upcomingCardStyle(value){
 const bg=upcomingCardColor(value),rgb=bg.slice(1).match(/../g).map(h=>parseInt(h,16)/255);
 const lum=rgb.map(v=>v<=0.04045?v/12.92:((v+0.055)/1.055)**2.4).reduce((a,v,i)=>a+v*[0.2126,0.7152,0.0722][i],0);
 const fg=lum>0.179?'#000000':'#ffffff';
 return '--upcoming-bg:'+bg+';--upcoming-fg:'+fg;
}
export function dashboardStats(overview){
 if(!overview)return U.card('Workforce overview','<p>Refresh to load live staff counts from Supabase.</p>');
 const enabled=new Set(overview.allowed||[]);
 const items=cards.filter(([key])=>enabled.has(key));
 const regular=items.map(([key,label,icon,sub])=>
  '<button type="button" class="card quarter metric dashboard-metric" data-act="dashboard-list:'+key+'" aria-label="'+E(label+': '+overview[key]+'. View staff list')+'"><div class="row space"><span class="metric-label">'+E(label)+'</span><span class="metric-icon">'+E(icon)+'</span></div><strong>'+E(overview[key]??'—')+'</strong><span class="muted small dashboard-metric-help">'+E(sub)+' <span aria-hidden="true">›</span></span></button>').join('');
 const up=overview.upcoming;
 const upcoming=up?.enabled===true?'<button type="button" class="card quarter metric dashboard-metric upcoming-staff-metric" style="'+E(upcomingCardStyle(up.color))+'" data-act="dashboard-list:upcoming" aria-label="Upcoming Staff: '+E(up.count)+'. View next shift staff"><div class="row space"><span class="metric-label">Upcoming Staff</span><span class="metric-icon">◷</span></div><strong>'+E(up.count??'—')+'</strong><span class="muted small dashboard-metric-help">'+E(up.start_at?fmt(up.start_at)+' IST':'No upcoming shift in 7 days')+' <span aria-hidden="true">›</span></span></button>':'';
 return regular+upcoming||U.card('Workforce overview','<p>Workforce details are disabled for this account.</p>');
}
const labels={
 upcoming:'Next published shift · scheduled staff, not confirmed arrivals. Weekly off and approved leave are excluded.',
 active:'Currently active staff. The company owner is not counted.',
 inactive:'Inactive and suspended staff. The company owner is not counted.',
 checked_in:'One row per active employee who punched IN on the selected actual calendar date in IST.',
 checked_out:'One row per active employee who punched OUT on this actual calendar date in IST. Includes a morning OUT for the preceding night duty.',
 leave:'Active employees with an approved leave covering this day. Earned comp-off credits are not leave.',
 late:'Employees whose first IN for the published duty starting on this date exceeded their configured grace. Actual late minutes and minutes beyond grace are shown.'
};
function listTable(kind,rows){
 const heads=['Employee','Department','Branch'];
 const cells=r=>['<strong>'+E(r.name)+'</strong><div class="muted small">'+E(r.employee_code)+'</div>',E(r.department||'—'),E(r.branch||'—')];
 if(kind==='upcoming'){heads.push('Designation','Duty place','Shift','Start (IST)','End (IST)');return table(heads,rows.map(r=>[...cells(r),E(r.designation||'—'),E(r.place||'—'),E(r.shift_name||'Duty'),E(fmt(r.shift_start)),E(fmt(r.shift_end))]),'No matching upcoming staff.');}
 if(kind==='presence'){heads.push('Designation','Roster duty place','Latest IN (IST)');return table(heads,rows.map(r=>[...cells(r),E(r.designation||'—'),E(r.place||'—'),E(fmt(r.punch_in))+(r.review?' <span class="pill red">Review punch</span>':'')]),'No matching staff currently punched IN.');}
 if(kind==='active'||kind==='inactive'){
  heads.push('Designation','Status');return table(heads,rows.map(r=>[...cells(r),E(r.designation||'—'),pill(r.status)]),'No matching staff.');
 }
 if(kind==='checked_in'||kind==='checked_out'){
  heads.push(kind==='checked_in'?'First IN (IST)':'Last OUT (IST)');return table(heads,rows.map(r=>[...cells(r),E(fmt(kind==='checked_in'?r.punch_in:r.punch_out))]),'No matching employees punched '+(kind==='checked_in'?'IN':'OUT')+'.');
 }
 if(kind==='leave'){
  heads.push('Leave type','From','To','Status');return table(heads,rows.map(r=>[...cells(r),E(r.leave_type),E(r.leave_from),E(r.leave_to),pill('approved')]),'No matching employees on approved leave.');
 }
 heads.push('Scheduled start (IST)','Actual IN (IST)','Late by','Grace','Beyond grace');
 return table(heads,rows.map(r=>[...cells(r),E(fmt(r.shift_start))+'<div class="muted small">'+E(r.shift_name||'Duty')+'</div>',E(fmt(r.punch_in)),'<span class="pill red">'+E(r.late_minutes)+' min</span>',E(r.late_grace)+' min',E(r.beyond_grace)+' min']),'No matching late employees.');
}
const rpc=(api,org,action,data={})=>api.rpc('dashboard',{p_org:org,p_action:action,p_data:data});
export const loadDashboardOverview=(api,org)=>rpc(api,org,'summary');
const upcomingRpc=(api,org,action,data={})=>api.rpc('dashboard_upcoming',{p_org:org,p_action:action,p_data:data});
const managerRpc=(api,org,action,data={})=>api.rpc('manager_presence',{p_org:org,p_action:action,p_data:data});
export const loadManagerPresence=(api,org)=>managerRpc(api,org,'summary');
function valid(s,st){return s.org===st.org&&s.data?.me?.id===st.actor&&(st.manager?managerDutyPlacesAllowed(s.data):s.data?.me?.role==='owner')&&s.dataState.dashboardDetails===st&&Boolean(U.$('#dashboard-list-result'))&&Boolean(U.$('#dialog')?.open);}
function showPage(st,res){
 const el=U.$('#dashboard-list-result');if(!el)return;
 const rows=res.rows||[],num=st.history.length+1;
 st.next=res.next||null;st.ready=true;
 el.innerHTML=(st.kind==='upcoming'?'<div class="notice"><strong>'+E(res.count??0)+' scheduled staff</strong><br>'+E(res.start_at?fmt(res.start_at)+' IST':'No shift scheduled in the next 7 days')+'</div>':'')+'<div class="row space dashboard-list-meta"><span class="muted small">Page '+num+' · '+rows.length+' staff shown</span><div class="row">'+(num>1?btn('Previous','dashboard-prev'):'')+(st.next?btn('Next','dashboard-next','primary'):'')+btn('Refresh list','dashboard-refresh')+'</div></div>'+listTable(st.kind,rows);
}
async function fetchPage(s,st,api){
 if(!valid(s,st))return;
 const el=U.$('#dashboard-list-result'),token=Symbol('dashboard-list');st.token=token;st.ready=false;
 el.innerHTML='<div class="notice" role="status">Loading staff from Supabase…</div>';
 try{
  const filters={department_key:st.departmentKey,place_key:st.placeKey,q:st.q,after:st.after};
  const res=st.kind==='upcoming'?await upcomingRpc(api,st.org,'list',{slot:st.slot,q:st.q,after:st.after}):st.kind==='presence'?(st.manager?await managerRpc(api,st.org,'list',filters):await api.rpc('dashboard_presence',{p_org:st.org,p_data:filters})):await rpc(api,st.org,'list',{kind:st.kind,date:st.date,q:st.q,after:st.after});
  if(!valid(s,st)||st.token!==token)return;
  if(st.kind==='upcoming')st.slot=res.start_at||null;
  showPage(st,res);
 }catch(err){if(valid(s,st)&&st.token===token){st.ready=true;el.innerHTML='<div class="notice warning">'+E(err.message)+'</div>'+btn('Try again','dashboard-refresh');}}
}
export async function dashboardAction(act,s,h){
 const [cmd,k,p]=act.split(':');
 if(cmd==='dev-upcoming-staff'||cmd==='dev-upcoming-owner'){
  if(s.org!==null||s.data?.regional)throw Error('Master Developer required');
  const res=await upcomingRpc(h.api,k,'developer_get');
  if(cmd==='dev-upcoming-staff'){
   h.modal('Upcoming Staff permission · '+res.company,'<div class="notice">Default OFF. Select an Owner to allow or deny the live next-shift card and staff list.</div><div class="stack">'+(res.owners||[]).map(m=>'<div class="listitem"><span>'+E(m.name)+' · '+E(m.employee_code)+'</span>'+btn(m.enabled?'ON · Edit':'OFF · Edit','dev-upcoming-owner:'+k+':'+m.id,m.enabled?'primary':'')+'</div>').join('')+'</div>'+(!res.owners?.length?empty('No company Owner found.'):''));
  }else{
   const m=res.owners?.find(x=>x.id===p);if(!m)throw Error('Company Owner required');
   h.modal('Upcoming Staff · '+m.name,form(U.check('Allow Upcoming Staff card and list','enabled',m.enabled)+field('Card background color','color','color',upcomingCardColor(m.color),'required aria-label="Card background color"')+'<p class="muted small">Choose any color. Default light grey: #f2f3f5. Text contrast adjusts automatically.</p>'+U.textarea('Audit reason','reason','','required minlength="3" maxlength="1000"'),'Save permission'),async v=>upcomingRpc(h.api,k,'developer_save',{member_id:m.id,enabled:!!v.enabled,expected:m.enabled,color:upcomingCardColor(v.color??m.color),expected_color:upcomingCardColor(m.color),reason:v.reason}));
  }
  return true;
 }
 if(!['dashboard-list','dashboard-presence','dashboard-next','dashboard-prev','dashboard-refresh'].includes(cmd))return false;
 const isOwner=s.data?.me?.role==='owner';
 if(!s.org||(!isOwner&&!managerDutyPlacesAllowed(s.data)))throw Error('Company owner required or duty place access denied');
 if(!isOwner&&cmd==='dashboard-list')throw Error('Company owner required');
 if(cmd==='dashboard-presence'){
  const overview=isOwner?s.data.overview:s.data.manager_presence;
  const d=/^\d+$/.test(k||'')?overview?.presence_departments?.[Number(k)]:null,place=p===undefined?null:/^\d+$/.test(p)?d?.places?.[Number(p)]:null;
  if(!d||!d.punched_in||(p!==undefined&&!place)||(isOwner&&(!overview?.allowed?.includes('active')||!overview?.allowed?.includes('checked_in'))))throw Error('Live staff access denied');
  const st={org:s.org,actor:s.data.me.id,kind:'presence',manager:!isOwner,departmentKey:d.key,placeKey:place?.key||null,q:'',after:'',history:[],next:null,ready:false};s.dataState.dashboardDetails=st;
  h.modal(d.department+(place?' · '+place.place:'')+' · Punched IN',form('<div class="notice">Latest recorded IN without a later OUT. Live results may change; duty place is the published roster assignment, not GPS presence.</div>'+field('Search name or employee code','q','search','','maxlength="100" placeholder="Search staff"')+'<div id="dashboard-list-result"></div>','Search'),async v=>{if(!valid(s,st))return false;st.q=String(v.q||'').trim();st.after='';st.history=[];await fetchPage(s,st,h.api);return false;});
  await fetchPage(s,st,h.api);return true;
 }
 if(cmd==='dashboard-list'){
  const overview=s.data.overview;
  if(!byKey.has(k)||(k==='upcoming'?overview?.upcoming?.enabled!==true:!overview?.allowed?.includes(k)))throw Error('Dashboard card access denied');
  const st={org:s.org,actor:s.data.me.id,kind:k,date:overview.date,slot:k==='upcoming'?overview.upcoming.start_at:null,q:'',after:'',history:[],next:null,ready:false};
  s.dataState.dashboardDetails=st;
  h.modal(byKey.get(k)[1]+' · '+(k==='upcoming'?'Next scheduled shift':dayLabel(st.date)),form('<div class="notice">'+E(labels[k])+'</div>'+field('Search name, employee code or department','q','search','','maxlength="100" placeholder="Search staff"')+'<div id="dashboard-list-result"></div>','Search'),async v=>{
    if(!valid(s,st))return false;st.q=String(v.q||'').trim();st.after='';st.history=[];await fetchPage(s,st,h.api);return false;
  });
  await fetchPage(s,st,h.api);return true;
 }
 const st=s.dataState.dashboardDetails;if(!st||!valid(s,st)||!st.ready)return true;
 if(cmd==='dashboard-refresh'&&st.kind==='upcoming'){st.slot=null;st.after='';st.history=[];}
 if(cmd==='dashboard-next'){if(!st.next)return true;st.history.push(st.after);st.after=st.next;}
 if(cmd==='dashboard-prev'){if(!st.history.length)return true;st.after=st.history.pop();}
 await fetchPage(s,st,h.api);return true;
}


export function departmentOverview(overview){
 if(!Array.isArray(overview?.presence_departments))return '';
 const rows=overview.presence_departments.map((d,i)=>({d,i})).filter(({d})=>d.punched_in>0);
 const total=rows.reduce((n,{d})=>n+Number(d.punched_in),0);
 const h='<div class="presence-intro"><span class="presence-live"><i></i> PUNCHED IN NOW</span><strong>'+E(total)+'</strong><span>staff • '+E(rows.length)+' departments</span></div><p class="muted small">Latest recorded IN without a later OUT. Overnight duty is included; roster places are assignments, not physical presence. Tap a department or place for names.</p>';
 return U.card('Department-wise staff & duty places',h+'<div class="presence-grid">'+rows.map(({d,i})=>'<section class="presence-tile"><button type="button" class="presence-dept" data-act="dashboard-presence:'+i+'"><span><small>DEPARTMENT</small><strong>'+E(d.department)+'</strong><span class="presence-view">View staff ›</span></span><b>'+E(d.punched_in)+'</b></button>'+((d.places||[]).length?'<div class="presence-places">'+d.places.map((p,j)=>p.punched_in>0?'<button type="button" class="presence-place" data-act="dashboard-presence:'+i+':'+j+'"><span>'+E(p.place)+'</span><b>'+E(p.punched_in)+'</b><span aria-hidden="true">›</span></button>':'').join('')+'</div>':'')+'</section>').join('')+'</div>'+(!rows.length?'<div class="presence-empty">No staff currently punched IN.</div>':''));
}
