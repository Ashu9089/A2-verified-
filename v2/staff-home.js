import {E,time,dateOf} from './ui.js';
import {geoPunchEnabled,qrPunchEnabled} from './geo-punch-policy.js';
const paths={
 home:'M3 10.5 12 3l9 7.5V21h-6v-7H9v7H3z', attendance:'M12 7v6l4 2 M22 12a10 10 0 1 1-20 0 10 10 0 0 1 20 0', roster:'M4 5h16v16H4z M4 10h16 M8 2v6 M16 2v6 M8 14h2m4 0h2m-8 4h2m4 0h2', leave:'M5 5h14v16H5z M8 2v6 M16 2v6 M8 14l3 3 5-6', qr:'M3 3h7v7H3z M14 3h7v7h-7z M3 14h7v7H3z M14 14h3v3h-3z M21 14v7h-7 M6 6h1m10 0h1M6 17h1', swap:'M3 7h17l-4-4m4 4-4 4 M21 17H4l4-4m-4 4 4 4', document:'M5 2h10l4 4v16H5z M14 2v6h5 M8 12h8m-8 4h8', more:'M4 12h1m6 0h1m6 0h1', profile:'M16 7a4 4 0 1 1-8 0 4 4 0 0 1 8 0 M4 22v-3a8 8 0 0 1 16 0v3z', bell:'M5 17h14l-2-4V8a5 5 0 0 0-10 0v5z M10 21h4', menu:'M3 5h18M3 12h18M3 19h12', fingerprint:'M3 12a9 9 0 0 1 18 0 M6 14v-2a6 6 0 0 1 12 0v2c0 4-1 7-2 9 M9 16v-4a3 3 0 0 1 6 0v4c0 3-1 5-2 7 M12 12v5c0 2-1 4-2 5 M6 17c0 2-1 3-2 4', out:'M12 3H5v18h7 M11 12h10m-5-5 5 5-5 5', chevron:'m9 5 7 7-7 7'
};
export const staffIcon=k=>'<svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="'+paths[k]+'"/></svg>';
const formatPart=(now,part)=>new Intl.DateTimeFormat('en-IN',{timeZone:'Asia/Kolkata',...part}).format(now);
export const staffHomeEnabled=(data,dev=false)=>!dev&&data?.me?.role==='employee';
export function staffMobileNav(nav,s){const items=[['dashboard','Home','home'],['attendance','Attendance','attendance'],['qr-punch','QR Scan','qr'],['requests','Requests','document'],['profile','Profile','profile']];return items.filter(([id])=>id==='qr-punch'?qrPunchEnabled(s||{}):nav.some(n=>n[0]===id));}
export function staffBottomHtml(nav,s,page,now=new Date()){return '<div class="staff-floating-clock" aria-label="Live India Standard Time"><span>IST</span> <strong data-staff-floating-time>'+E(formatPart(now,{hour:'numeric',minute:'2-digit',second:'2-digit',hour12:true}).toUpperCase())+'</strong></div>'+staffMobileNav(nav,s).map(([id,label,icon])=>'<button type="button" class="'+(id===page?'active ':'')+(id==='qr-punch'?'staff-nav-qr':'')+'" data-act="'+(id==='qr-punch'?id:'nav:'+id)+'"'+(id==='qr-punch'?' aria-label="Scan attendance QR using your location" title="Scan QR using your location for one attendance punch"':'')+'><span>'+staffIcon(icon)+'</span>'+E(label)+'</button>').join('');}
export function staffHomeHeader(nav,unseen,me){const allowed=id=>nav.some(n=>n[0]===id);
 return '<div class="staff-mobile-header"><button data-act="menu" aria-label="Open menu">'+staffIcon('menu')+'</button><div class="staff-mobile-brand"><span class="brand-mark">IN</span> INLIST</div><div class="staff-mobile-tools">'+(allowed('notifications')?'<button data-act="nav:notifications" aria-label="Notifications'+(unseen?' ('+E(unseen)+' unread)':'')+'">'+staffIcon('bell')+(unseen?'<i></i>':'')+'</button>':'')+(allowed('profile')?'<button class="staff-mobile-avatar" data-act="nav:profile" aria-label="My profile">'+E((me.name||'U').trim().slice(0,1).toUpperCase())+'</button>':'')+'</div></div>';}
function punch(dir,active){return '<button type="button" class="staff-punch '+(active?'staff-punch-active':'')+'" '+(active?'data-act="punch:'+dir+'"':'disabled aria-disabled="true"')+'>'+staffIcon(dir==='in'?'fingerprint':'out')+'<strong>Punch '+(dir==='in'?'In':'Out')+'</strong></button>';}
function tile(label,icon,act){return '<button class="staff-feature staff-feature-'+icon+'" '+(act?'data-act="'+act+'"':'disabled')+'><span>'+staffIcon(icon)+'</span>'+E(label)+'</button>';}
// Show only duration supported by the actual effective records. Do not invent a break
// or count an overnight OUT against an unknown previous-day IN.
export function summarizeStaffToday(punches,state,now,roster){
 const available=(punches||[]).filter(p=>Number.isFinite(Date.parse(p.punch_at))).sort((a,b)=>Date.parse(a.punch_at)-Date.parse(b.punch_at));
 if(!available.length||available.some(p=>p.needs_review))return null;
 let opened=null,lastOut=null,worked=0,rest=0,estimated=false;
 for(const p of available){const t=Date.parse(p.punch_at);if(t>now.getTime())return null;
  if(p.direction==='in'){if(opened!==null)return null;if(lastOut!==null)rest+=Math.max(0,t-lastOut);opened=t;}
  else if(p.direction==='out'){if(opened===null||t<=opened)return null;worked+=t-opened;opened=null;lastOut=t;}
  else return null;
 }
 if(opened!==null){if(state!=='in')return null;worked+=Math.max(0,now.getTime()-opened);estimated=true;}
 else if(state==='in')return null;
 let scheduled=0;
 if(roster?.published&&!roster.is_weekly_off){
  if(Array.isArray(roster.shift_blocks)&&roster.shift_blocks.length)scheduled=roster.shift_blocks.reduce((n,r)=>n+Math.max(0,Date.parse(r.end_at)-Date.parse(r.start_at)),0);
  else scheduled=Date.parse(roster.end_at)-Date.parse(roster.start_at);
 }
 return {worked,rest,estimated,progress:scheduled>0&&Number.isFinite(scheduled)?Math.min(100,Math.round(100*worked/scheduled)):null};
}
function duration(ms){const m=Math.floor(ms/60000);return String(Math.floor(m/60)).padStart(2,'0')+'h '+String(m%60).padStart(2,'0')+'m';}
export function renderStaffHome(s,nav,canView,now=new Date()){
 const me=s.data.me, allowed=id=>nav.some(n=>n[0]===id), own=(s.data.punches||[]).filter(p=>p.member_id===me.id), latest=own[0], state=s.data.own_punch_state||latest?.direction, inDuty=state==='in', geo=geoPunchEnabled(s), qr=qrPunchEnabled(s);
 const day=dateOf(now), today=Array.isArray(s.data.own_effective_today)?s.data.own_effective_today:own.filter(p=>dateOf(p.punch_at)===day);
 const sorted=[...today].sort((a,b)=>Date.parse(a.punch_at)-Date.parse(b.punch_at)), pi=sorted.find(p=>p.direction==='in'), po=[...sorted].reverse().find(p=>p.direction==='out');
 const hour=Number(formatPart(now,{hour:'2-digit',hourCycle:'h23'})), greeting=hour<12?'Good Morning':hour<17?'Good Afternoon':'Good Evening';
 const tally=canView?summarizeStaffToday(today,state,now,(s.data.rosters||[]).find(r=>r.member_id===me.id&&r.work_date===day)):null;
 const status=state==='in'?'In Progress':pi&&po&&Date.parse(po.punch_at)>Date.parse(pi.punch_at)?'Recorded OUT':state==='out'?'Punched Out':'No status';
 const tiles=[['Attendance','attendance','attendance'],['Leave','leave','leave'],['Roster','roster','roster'],['QR Scan','qr',''],['Shift Swap','swap','swap'],['Overtime','attendance','overtime'],['Documents','document','documents'],['More','more','more']];
 return '<section class="staff-home"><div class="staff-greeting"><h1>'+greeting+', '+E((me.name||'').trim().split(/\s+/)[0]||'Staff')+' 👋</h1><p>'+E([me.employee_code,me.designation||'Employee'].filter(Boolean).join(' · '))+'</p></div><section class="staff-punch-card" aria-label="Mobile attendance"><div class="staff-datebox"><div><span data-staff-day>'+E(formatPart(now,{weekday:'short',day:'numeric',month:'short',year:'numeric'}))+'</span><small>'+E(geo?'Location checked at punch time':qr?'QR attendance available':'Mobile GPS unavailable')+'</small></div><strong data-staff-time>'+E(formatPart(now,{hour:'numeric',minute:'2-digit',hour12:true}).toUpperCase())+'</strong></div>'+(geo?'<div class="staff-punch-row">'+punch('in',!inDuty)+punch('out',inDuty)+'</div>':'<p class="staff-punch-note">GPS punching is disabled. Use your permitted attendance method.</p>')+'</section><div class="staff-features">'+tiles.filter(([label,icon,id])=>icon==='qr'?qr:allowed(id)).map(([label,icon,id])=>tile(label,icon,icon==='qr'?'qr-punch':'nav:'+id)).join('')+'</div><section class="staff-summary"><div class="staff-summary-title"><h2>Today’s Summary</h2>'+(allowed('attendance')?'<button data-act="nav:attendance" aria-label="View attendance">'+staffIcon('chevron')+'</button>':'')+'</div><div class="staff-summary-grid"><div><small>Worked</small><strong>'+E(tally?duration(tally.worked):'—')+'</strong></div><div><small>Break</small><strong>'+E(tally?duration(tally.rest):'—')+'</strong></div><div><small>Status</small><strong class="'+(inDuty?'on-duty':'')+'">'+E(canView?status:'Unavailable')+'</strong></div></div>'+(tally?.progress!==null&&tally?.progress!==undefined?'<progress class="staff-summary-progress" max="100" value="'+E(tally.progress)+'" title="Recorded time vs scheduled duty"></progress>':'')+'<p class="staff-summary-note">'+E(tally?(tally.estimated?'Worked includes current open session estimate. ':'')+'Break = gap between recorded punches.':'Duration unavailable until there is a clear recorded attendance session.')+'</p></section></section>';
}
export function updateStaffClock(root=globalThis.document,now=new Date()){const d=root?.querySelector('[data-staff-day]'),t=root?.querySelector('[data-staff-time]');if(d)d.textContent=formatPart(now,{weekday:'short',day:'numeric',month:'short',year:'numeric'});if(t)t.textContent=formatPart(now,{hour:'numeric',minute:'2-digit',hour12:true}).toUpperCase();const f=root?.querySelector('[data-staff-floating-time]');if(f)f.textContent=formatPart(now,{hour:'numeric',minute:'2-digit',second:'2-digit',hour12:true}).toUpperCase();}
