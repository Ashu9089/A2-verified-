import {teamRosterViewAllowed} from './owner-access.js';
import {isCalculatedBoundary,hasContinuousBoundary,openContinuousDutyReview} from './continuous-duty.js';
import {punchSourceLabel} from './owner-qr.js';
import {ownerAttendanceAnalysis} from './attendance-analysis.js';
import {swapDateAvailable} from './swap-center.js';
import * as U from './ui.js';
const {E,btn,field,select,check,form,card,table,empty,title,today,dateOf,fmt,time,isodate,nextDay}=U;
export const CAL_KINDS=['attendance','roster'];
export const mobileCalendarEnabled=s=>!!s.org&&!!globalThis.matchMedia?.('(max-width:760px) and (pointer:coarse)')?.matches;
const ATT={present:['Present','green'],absent:['Absent','red'],missed:['Missed punch','purple'],leave:['Leave','gray'],holiday:['Holiday','yellow'],off:['Weekly off','sky'],progress:['In progress','progress'],unassigned:['Not scheduled','neutral'],future:['Upcoming','neutral']};
const ROST={morning:['Morning','pink'],evening:['Evening','darkgreen'],night:['Night','brown'],general:['General Shift','general'],other:['Other shift','lavender'],leave:['Leave','gray'],off:['Weekly off','sky'],holiday:['Holiday','yellow'],double:['Double shift','dual'],draft:['Draft','neutral'],unassigned:['Not scheduled','neutral']};
const dayBefore=d=>{const n=new Date(d+'T12:00:00Z');n.setUTCDate(n.getUTCDate()-1);return n.toISOString().slice(0,10)};
const dateKeys=m=>{const [y,n]=m.split('-').map(Number);return Array.from({length:new Date(Date.UTC(y,n,0)).getUTCDate()},(_,i)=>m+'-'+String(i+1).padStart(2,'0'))};
const ms=v=>new Date(v).getTime();
function shiftType(n){return /general/i.test(n)?'general':/night/i.test(n)?'night':/evening|afternoon/i.test(n)?'evening':/morning|day/i.test(n)?'morning':'other'}
export function blocks(r){if(!r||r.is_weekly_off)return [];return Array.isArray(r.shift_blocks)&&r.shift_blocks.length?r.shift_blocks:[{type:shiftType(r.shift_name),name:r.shift_name,place:'Not specified',start_at:r.start_at,end_at:r.end_at}]}
const tag=(key,kind,label)=>{const v=(kind==='attendance'?ATT:ROST)[key]||['Unknown','neutral'];return '<span class="cal-tag cal-'+v[1]+'">'+E(label||v[0])+'</span>'};
const cap=(kind,k)=>((kind==='attendance'?ATT:ROST)[k]||['','neutral'])[0];
export function calendarAccess(data,kind){const o=data.org,a=data.me;return !!(CAL_KINDS.includes(kind)&&o?.features?.includes(kind)&&o.calendar_features?.includes(kind)&&!a.developer_blocked_features?.includes(kind)&&(a.role!=='employee'||(a['employee_'+kind+'_calendar_override']??o.employee_calendar_features?.includes(kind))))}
const validMonth=v=>/^\d{4}-(0[1-9]|1[0-2])$/.test(v||'')&&v>='2000-01'&&v<='2100-01';
export function adjacentCalendarMonth(month,delta){
 if(!validMonth(month)||![-1,1].includes(delta))return null;
 const [year,n]=month.split('-').map(Number),d=new Date(Date.UTC(year,n-1+delta,1));
 const next=d.toISOString().slice(0,7);return validMonth(next)?next:null;
}
const currentCalendarMonth=()=>today().slice(0,7);
const monthLabel=month=>new Intl.DateTimeFormat('en-GB',{timeZone:'UTC',month:'short',year:'2-digit'}).format(new Date(month+'-01T12:00:00Z'));
const monthIcon=(kind)=>'<svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="'+({prev:'m15 5-7 7 7 7',next:'m9 5 7 7-7 7',reset:'M4 10V4m0 6h6M4 10a8 8 0 1 1 2 9'}[kind])+'"/></svg>';
function monthNavigation(kind,month,mobile=false){
 const button=(direction,label)=>'<button type="button" class="cal-month-arrow'+(direction==='reset'?' cal-month-reset':'')+'" data-act="cal-month:'+kind+':'+direction+'" aria-label="'+label+'" title="'+label+'"'+(direction!=='reset'&&!adjacentCalendarMonth(month,direction==='prev'?-1:1)?' disabled':'')+'>'+monthIcon(direction)+'</button>';
 return '<div class="cal-month cal-month-nav" role="group" aria-label="Choose calendar month">'+button('prev','Previous month')+'<button type="button" class="cal-month-label" data-act="cal-month-picker:'+kind+'" aria-label="Select month '+E(month)+'" title="Choose another month">'+E(mobile?new Intl.DateTimeFormat('en-GB',{timeZone:'UTC',month:'long',year:'numeric'}).format(new Date(month+'-01T12:00:00Z')):monthLabel(month))+'</button>'+button('next','Next month')+(month!==currentCalendarMonth()?button('reset','Return to current month'):'')+'</div>';
}
function setCalendarMonth(c,month){
 if(!validMonth(month))throw Error('Choose a valid month between January 2000 and January 2100');
 if(c.month===month)return false;c.month=month;c.selectedDate='';c.key='';c.request=null;c.data=null;c.error=null;c.loading=false;return true;
}
export function myCalendarStaff(s,kind){const me=s.data.me,o=s.data.org;if(!calendarAccess(s.data,kind))return [];
return s.data.members.filter(m=>m.enabled&&(!(me.role==='owner')||m.role!=='owner')&&(m.id===me.id||me.role==='owner'||((o.role_permissions?.[me.role]?.includes(kind)||(kind==='roster'&&teamRosterViewAllowed(s.data)))&&!m.suspended&&!m.staff_trashed_at&&!['owner','admin','hr'].includes(m.role)&&((['admin','hr'].includes(me.role)&&m.branch_id===me.branch_id)||(me.role==='incharge'&&m.manager_id===me.id)))))}
const deptOf=m=>m.department?.trim()||'Unassigned';
const calendarStaffMatches=(m,q)=>String(q||'').trim().toLowerCase().split(/\s+/).every(token=>((m.employee_code||'')+' '+(m.name||'')).toLowerCase().includes(token));
function staffOptions(staff,c){const matches=staff.filter(m=>(!c.dept||deptOf(m)===c.dept)&&calendarStaffMatches(m,c.staffQuery));return matches;}
function filteredStaffOptions(staff,c){const matches=staffOptions(staff,c),showSelected=matches.some(m=>m.id===c.member);return (showSelected?[]:[['',matches.length?'Choose matching employee':'No matching employees']]).concat(matches.map(m=>[m.id,m.employee_code+' · '+m.name]));}
// Search is a local view filter only; never load a different employee until explicitly chosen.
export function searchCalendarStaff(s,el){const kind=el?.dataset?.calendarKind;if(el?.dataset?.calendarField!=='staff-search'||!CAL_KINDS.includes(kind)||!calendarAccess(s.data,kind))return false;
 const [c,staff]=selected(s,kind);if(staff.length<2&&s.data.me.role!=='owner')return false;c.staffQuery=String(el.value||'').slice(0,100);
 const box=el.closest('[data-cal-staff-filter]'),picker=box?.querySelector('[data-calendar-field="member"]');if(picker){picker.innerHTML=filteredStaffOptions(staff,c).map(([id,label])=>'<option value="'+E(id)+'">'+E(label)+'</option>').join('');picker.value=staffOptions(staff,c).some(m=>m.id===c.member)?c.member:'';picker.disabled=!staffOptions(staff,c).length;}
 const status=box?.querySelector('[data-cal-search-status]');if(status)status.textContent=staffOptions(staff,c).length+' matching employees';
 return true;
}
function calState(s,kind){if(!s.dataState.calendars||s.dataState.calendarOrg!==s.org){s.dataState.calendarOrg=s.org;s.dataState.calendars={}}
return s.dataState.calendars[kind]??=( {month:today().slice(0,7),view:'calendar',dept:'',member:s.data.me.id,key:'',data:null,error:null,loading:false});}
function selected(s,kind){const c=calState(s,kind),staff=myCalendarStaff(s,kind);if(!staff.some(m=>m.id===c.member)){const next=staff[0]?.id||s.data.me.id;if(next!==c.member){c.member=next;c.key='';c.request=null;c.data=null;c.error=null;c.loading=false;c.selectedDate='';}}if(!validMonth(c.month))c.month=today().slice(0,7);return [c,staff];}
export function invalidateCalendars(s){for(const c of Object.values(s.dataState.calendars||{})){c.key='';c.data=null;c.error=null;c.loading=false;c.request=null;}}
export async function ensureCalendar(s,api,render){const kind=s.page;if(!CAL_KINDS.includes(kind)||!calendarAccess(s.data,kind))return;const [c]=selected(s,kind), key=[s.org,kind,c.month,c.member].join('|');if(c.key===key)return;c.key=key;c.data=null;c.error=null;c.loading=true;const org=s.org,request=Symbol('calendar');c.request=request;
try{const d=await api.action('calendar_read',org,{view:kind,month:c.month,member_id:c.member});if(c.request!==request||c.key!==key||s.org!==org)return;c.data=d;}catch(err){if(c.request!==request||c.key!==key||s.org!==org)return;c.error=err.message;}finally{if(c.request===request&&c.key===key&&s.org===org){c.loading=false;if(s.page===kind)render()}}}
// Read the selected month without clearing the calendar or triggering a loading redraw.
export async function fetchVisibleCalendar(s,api,kind=s.page,accept=()=>true){
 if(!CAL_KINDS.includes(kind)||!calendarAccess(s.data,kind))return false;
 const [c]=selected(s,kind),org=s.org,key=[org,kind,c.month,c.member].join('|'),oldKey=c.key,month=c.month,member=c.member;
 if(c.loading||oldKey!==key)return false;
 try{const data=await api.action('calendar_read',org,{view:kind,month,member_id:member});if(!accept()||s.org!==org||s.page!==kind||c.key!==key||c.month!==month||c.member!==member)return false;c.data=data;c.error=null;return true;}catch{return false;}
}
export function changeCalendar(s,el){let kind=el.dataset.calendarKind, prop=el.dataset.calendarField;if(!CAL_KINDS.includes(kind)||!calendarAccess(s.data,kind))return false;const [c,staff]=selected(s,kind);if(prop==='month'){if(!validMonth(el.value))return false;return setCalendarMonth(c,el.value);}else if(prop==='dept'){c.dept=el.value;if(c.dept&&!staff.some(m=>m.id===c.member&&deptOf(m)===c.dept))c.member=staff.find(m=>deptOf(m)===c.dept)?.id||s.data.me.id;}else if(prop==='member'&&staffOptions(staff,c).some(m=>m.id===el.value)){c.member=el.value;c.staffQuery='';}else return false;c.key='';c.request=null;c.data=null;c.error=null;c.loading=false;return true;}
function publishedRoster(d){return d?.published?d:null}
// Calendar and payroll use published roster duty dates, not raw calendar dates.
// Server work_date is authoritative; this equivalent fallback supports cached payloads
// and tests. An OUT close to the previous overnight end belongs to that duty,
// even when the next roster starts exactly when the night duty finishes.
export function rosterPunchDate(p,shifts){
 const dt=dateOf(p.punch_at),prev=shifts.get(dayBefore(dt)),cur=shifts.get(dt),at=ms(p.punch_at),hour=3600000;
 if(!prev||dateOf(prev.end_at)!==dt||at<ms(prev.start_at)||at>ms(prev.end_at)+4*hour)return dt;
 const prevEnd=ms(prev.end_at);
 if(p.direction==='in'){
  if(at>=prevEnd)return dt;
  if(cur&&at>=ms(cur.start_at)-4*hour&&Math.abs(at-ms(cur.start_at))<=Math.abs(at-ms(prev.start_at)))return dt;
 }else if(p.direction==='out'&&cur&&at>=ms(cur.start_at)){
  const firstEnd=ms(blocks(cur)[0]?.end_at||cur.end_at);
  if(Math.abs(at-firstEnd)<Math.abs(at-prevEnd))return dt;
 }
 return prev.work_date;
}
function mapPunchDays(data){
 const shifts=new Map(data.rosters.filter(r=>r.published&&!r.is_weekly_off).map(r=>[r.work_date,r])), days=new Map();
 const workDate=p=>/^\d{4}-\d{2}-\d{2}$/.test(p.work_date||'')?p.work_date:rosterPunchDate(p,shifts);
 const sorted=[...data.punches].filter(p=>['in','out'].includes(p.direction)&&Number.isFinite(ms(p.punch_at))).sort((a,b)=>ms(a.punch_at)-ms(b.punch_at)||String(a.id).localeCompare(String(b.id)));
 // Never match an unrelated day's OUT with an earlier day's IN. Published overnight duty can share a work date.
 for(const p of sorted){const dt=workDate(p),day=days.get(dt)||{punches:[],pairs:0,unmatched:0,corrected:false,manualConflict:false,priorManualConflict:false};day.punches.push(p);days.set(dt,day);}
 for(const [dt,day] of days){
  const ps=day.punches, ins=ps.filter(p=>p.direction==='in'),outs=ps.filter(p=>p.direction==='out');let open=null;
  for(const p of ps){if(p.direction==='in'){if(open)day.unmatched++;open=p;}else if(open&&ms(p.punch_at)>ms(open.punch_at)&&ms(p.punch_at)-ms(open.punch_at)<=36*3600000){day.pairs++;open=null;}else{if(open){day.unmatched++;open=null;}day.unmatched++;}}
  if(open)day.unmatched++;
  const first=ins[0],last=outs.at(-1),latestIn=ins.at(-1),firstOut=outs[0],manual=ps.some(p=>p.source==='manual');
  const valid=first&&last&&ms(last.punch_at)>ms(first.punch_at)&&ms(last.punch_at)>ms(latestIn.punch_at)&&ms(last.punch_at)-ms(first.punch_at)<=36*3600000;
  const manualEndpoint=first?.source==='manual'||last?.source==='manual';
  const leadingOuts=first?outs.filter(p=>ms(p.punch_at)<=ms(first.punch_at)):[];
  // Only a valid stored manual endpoint can resolve redundant same-direction events
  // for a single duty. Do not use one correction to hide an incomplete double shift.
  // A later valid manual OUT may supersede an earlier, conflicting manual OUT for display;
  // both originals remain in the audit/punch history.
  const priorManualConflict=leadingOuts.length>0&&last?.source==='manual'&&leadingOuts.every(p=>p.source==='manual');
  const singleDuty=blocks(shifts.get(dt)).length<=1;
  if(manual&&manualEndpoint&&valid&&singleDuty&&(!leadingOuts.length||priorManualConflict)){
    day.unmatched=0;day.pairs=Math.max(1,day.pairs);day.corrected=true;day.priorManualConflict=priorManualConflict;
  }else if(manual&&day.unmatched===0&&day.pairs>0){
    day.corrected=true;
  }
  day.machineInferred=ps.some(p=>p.inferred);day.machineReview=ps.some(p=>p.needs_review);day.duplicateScans=ps.reduce((n,p)=>n+Math.max(0,(p.scan_count||1)-1),0);
  day.manualConflict=manual&&day.unmatched>0&&(!valid||(firstOut&&first&&ms(firstOut.punch_at)<=ms(first.punch_at)));
 }
 return days;
}
// Display only: the server's effective work date/directions are authoritative.
export function weeklyOffWorkedShift(r,punches){
 if(!r?.published||!r.is_weekly_off||r.work_date<'2027-01-01'||punches.length!==2)return null;
 const [a,b]=punches;
 if(a.direction!=='in'||b.direction!=='out'||[a,b].some(p=>p.source!=='biometric'||p.needs_review)||ms(b.punch_at)-ms(a.punch_at)<7200000)return null;
 if(dateOf(a.punch_at)!==r.work_date)return null;
 const mins=v=>{const d=new Date(ms(v)+19800000);return d.getUTCHours()*60+d.getUTCMinutes()+d.getUTCSeconds()/60;};
 const [start,end]=[mins(a.punch_at),mins(b.punch_at)];
 const between=(v,l,h)=>v>=l&&v<=h;
 const same=dateOf(b.punch_at)===r.work_date;
 if(same&&between(start,360,600)&&between(end,720,960))return 'Morning';
 if(same&&between(start,720,960)&&between(end,1080,1320))return 'Evening';
 if(dateOf(b.punch_at)===nextDay(r.work_date)&&between(start,1080,1320)&&between(end,360,600))return 'Night';
 return null;
}
export function classifyMonth(data,kind,now=new Date()){
 const dates=dateKeys(data.month), rosters=new Map(data.rosters.map(r=>[r.work_date,r])),punchMap=kind==='attendance'?mapPunchDays(data):new Map(),nowDay=dateOf(now),t=+now;
 return dates.map(date=>{const roster=rosters.get(date),r=publishedRoster(roster),leave=data.leaves.find(l=>date>=l.start_date&&date<=l.end_date),holidays=data.holidays.filter(h=>h.date===date),p=punchMap.get(date)||{punches:[],pairs:0,unmatched:0},shifts=blocks(r||roster);let status='unassigned',types=[];
 if(kind==='roster'){
  if(leave)status='leave';else if(r?.is_weekly_off)status='off';else if(roster&&!roster.published)status='draft';else if(r&&shifts.length){types=[...new Set(shifts.map(x=>ROST[x.type]?x.type:'other'))];status=types[0]}else if(holidays.length)status='holiday';
 }else {
  if(p.punches.length){
   const incomplete=p.unmatched>0;const stillActive=r&&!r.is_weekly_off?t<=ms(r.end_at)+2*3600000:date===nowDay;
   status=incomplete?(stillActive?'progress':'missed'):'present';
  }else if(r?.is_weekly_off)status='off';else if(holidays.length)status='holiday';else if(leave)status='leave';else if(date>=nowDay||(r&&t<=ms(r.end_at)+2*3600000))status='future';else status='absent';
 }
 return {date,roster,shifts,leave,holidays,...p,status,types,workedOffShift:kind==='attendance'&&status==='present'?weeklyOffWorkedShift(r,p.punches):null};
 });
}
function switcher(kind,c){return '<div class="cal-toggle" role="group" aria-label="Calendar view">'+btn('Calendar','cal-view:'+kind+':calendar',c.view==='calendar'?'primary':'')+btn('List','cal-view:'+kind+':list',c.view==='list'?'primary':'')+'</div>'}
function controls(s,kind,c,staff,mobile=false){const depts=[...new Set(staff.map(deptOf))].sort(),visible=staff.filter(m=>!c.dept||deptOf(m)===c.dept),m=staff.find(m=>m.id===c.member);
const dataAttr=f=>'data-calendar-kind="'+kind+'" data-calendar-field="'+f+'"';
let who='';if(staff.length>1||s.data.me.role==='owner'){who='<div class="cal-roster-selector">'+select('Department','cal-dept',[['','All departments'],...depts.map(v=>[v,v])],c.dept,dataAttr('dept'))+'<div data-cal-staff-filter>'+field('Search employee by name or ID','cal-staff-search','search',c.staffQuery||'',dataAttr('staff-search')+' autocomplete="off" maxlength="100" placeholder="Type name or employee ID"')+select('Employee','cal-member',filteredStaffOptions(staff,c),staffOptions(staff,c).some(m=>m.id===c.member)?c.member:'',dataAttr('member')+(staffOptions(staff,c).length?'':' disabled'))+'<small class="muted" data-cal-search-status aria-live="polite">'+staffOptions(staff,c).length+' matching employees</small></div>'+'</div>'+ (kind==='roster'&&visible.length>1?'<div class="cal-staff-list" aria-label="Department staff">'+visible.map(v=>'<button class="cal-person '+(v.id===c.member?'selected':'')+'" data-act="cal-person:'+kind+':'+E(v.id)+'"><span class="avatar">'+E(v.name.slice(0,2).toUpperCase())+'</span><span><strong>'+E(v.name)+'</strong><small>'+E(v.employee_code+' · '+deptOf(v))+'</small></span></button>').join('')+'</div>':'');}
if(mobile)return who+'<div class="v91-staff"><span class="v91-person-icon" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><circle cx="12" cy="7" r="4"/><path d="M4 22v-2a8 8 0 0 1 16 0v2"/></svg></span><div><h3>'+E(m?.name||'My calendar')+'</h3><p>'+E(m?.employee_code||'')+(m?' · '+E(m.designation||deptOf(m)):'')+'</p></div></div><div class="cal-toolbar v91-toolbar">'+monthNavigation(kind,c.month,true)+switcher(kind,c)+'</div>';
return who+'<div class="cal-toolbar"><div><h3>'+E(m?.name||'My calendar')+'</h3><p class="muted">'+E(m?.employee_code||'')+(m?' · '+E(deptOf(m)):'')+'</p></div>'+monthNavigation(kind,c.month)+switcher(kind,c)+'</div>'}
function counts(days,kind){let keys=kind==='attendance'?['present','absent','missed','leave','holiday','off','progress']:['morning','evening','night','general','other','double','leave','off','holiday'];let counts=Object.fromEntries(keys.map(k=>[k,0]));for(const d of days){if(kind==='roster'&&d.types.length){d.types.forEach(k=>counts[k]++);if(d.shifts.length>1)counts.double++}else if(d.status in counts)counts[d.status]++;if(d.holidays.length&&d.status!=='holiday')counts.holiday++}
return '<div class="cal-summary">'+keys.map(k=>{const v=(kind==='attendance'?ATT:ROST)[k];return '<div class="cal-stat"><span class="cal-swatch cal-'+v[1]+'"></span><div><b>'+counts[k]+'</b><small>'+E(v[0])+'</small></div></div>'}).join('')+'</div>'}
function statusTags(d,kind){if(kind==='roster'&&d.types.length)return d.shifts.map(x=>tag(x.type,kind,x.name)).join('');return tag(d.status,kind,kind==='attendance'&&d.status==='present'&&d.corrected?'Present · Corrected':kind==='attendance'&&d.status==='present'&&d.machineReview?'Present · Review':kind==='attendance'&&d.status==='present'&&d.machineInferred?'Present · Auto-paired':d.status==='leave'&&d.leave?'Leave · '+d.leave.leave_type:undefined);}
function dateGrid(days,kind){const offset=new Date(days[0].date+'T00:00:00Z').getUTCDay();return '<div class="cal-grid">'+['Sun','Mon','Tue','Wed','Thu','Fri','Sat'].map(n=>'<div class="cal-week">'+n+'</div>').join('')+'<span></span>'.repeat(offset)+days.map(d=>{const v=(kind==='attendance'?ATT:ROST)[d.status]||['','neutral'],split=kind==='roster'&&d.types.length>1?' cal-split':'',marks=d.holidays.length?'<i class="cal-holiday-dot" title="'+E(d.holidays.map(h=>h.title).join(', '))+'"></i>':'',desc=(kind==='roster'&&d.types.length?d.shifts.map(x=>x.name).join(' + '):kind==='attendance'&&d.status==='present'&&d.corrected?'Present · Corrected':kind==='attendance'&&d.status==='present'&&d.machineReview?'Present · Review':kind==='attendance'&&d.status==='present'&&d.machineInferred?'Present · Auto-paired':d.status==='leave'&&d.leave?'Leave · '+d.leave.leave_type:v[0]);return '<button class="cal-cell cal-'+v[1]+split+(d.date===today()?' is-today':'')+'" data-act="cal-date:'+kind+':'+d.date+'" aria-label="'+E(d.date+' · '+desc+(d.holidays.length?' · Holiday':''))+'"><span class="cal-day">'+Number(d.date.slice(-2))+marks+'</span>'+(kind==='roster'&&d.types.length?'<span class="cal-stripes">'+d.shifts.map(x=>'<i class="cal-'+(ROST[x.type]||ROST.other)[1]+'"></i>').join('')+'</span>':'')+'<small>'+E(desc)+'</small></button>'}).join('')+'</div>'}
const timePair=b=>time(b.start_at)+' – '+time(b.end_at)+(dateOf(b.start_at)!==dateOf(b.end_at)?' (+1 day)':'');
function listView(days,kind){const row=d=>{let first=d.punches.find(p=>p.direction==='in'),last=[...d.punches].reverse().find(p=>p.direction==='out');return [E(d.date)+(d.holidays.length?' <span class="cal-holiday-dot inline"></span>':''),statusTags(d,kind),kind==='attendance'?E(first?fmt(first.punch_at):'—')+(first?'<br><small>'+E(punchSourceLabel(first.source))+'</small>':''):E(d.shifts.map(x=>timePair(x)).join(' / ')||'—'),kind==='attendance'?E(last?fmt(last.punch_at):'—')+(last?'<br><small>'+E(punchSourceLabel(last.source))+'</small>':''):E(d.shifts.map(x=>x.place||'Not specified').join(' / ')||'—'),btn('Details','cal-date:'+kind+':'+d.date)]};return table(kind==='attendance'?['Date','Status','First IN (IST)','Last OUT (IST)','']:['Date','Shift','Time (IST)','Duty place',''],days.map(row))}
const MOBILE_CODES={morning:'M',evening:'E',night:'N',general:'G',other:'O',double:'D',off:'WO',leave:'L',holiday:'H',draft:'DR',unassigned:'—',present:'P',absent:'A',missed:'MP',progress:'IP',future:'—'};
const mobileCode=(d,kind)=>kind==='roster'&&d.types.length?d.types.map(t=>MOBILE_CODES[t]||'O').join('+'):MOBILE_CODES[d.status]||'—';
const dayLabel=d=>new Intl.DateTimeFormat('en-GB',{timeZone:'UTC',day:'numeric',month:'short'}).format(new Date(d+'T12:00:00Z'))+' · '+new Intl.DateTimeFormat('en-GB',{timeZone:'UTC',weekday:'long'}).format(new Date(d+'T12:00:00Z'));
function mobileDateGrid(days,kind,date){
 const offset=new Date(days[0].date+'T00:00:00Z').getUTCDay(),trailing=(7-(offset+days.length)%7)%7;
 const filler='<span class="v91-empty-day" aria-hidden="true"></span>';
 return '<div class="cal-grid v91-grid">'+['Sun','Mon','Tue','Wed','Thu','Fri','Sat'].map(n=>'<div class="cal-week">'+n+'</div>').join('')+filler.repeat(offset)+days.map(d=>{
 const v=(kind==='attendance'?ATT:ROST)[d.status]||['','neutral'],split=kind==='roster'&&d.types.length>1;const desc=kind==='roster'&&d.types.length?d.shifts.map(x=>x.name).join(' + '):v[0];
 const selected=d.date===date;return '<button type="button" class="cal-cell cal-'+v[1]+(split?' cal-split':'')+(selected?' v91-selected':'')+'" data-act="cal-date:'+kind+':'+d.date+'" aria-pressed="'+selected+'" aria-label="'+E(d.date+' · '+desc+(d.holidays.length?' · Holiday':''))+'"><span class="cal-day">'+Number(d.date.slice(-2))+(d.holidays.length?'<i class="cal-holiday-dot" title="Published holiday"></i>':'')+'</span><small class="v91-code">'+E(mobileCode(d,kind))+'</small>'+(split?'<span class="cal-stripes">'+d.shifts.map(x=>'<i class="cal-'+(ROST[x.type]||ROST.other)[1]+'"></i>').join('')+'</span>':'')+'</button>';
 }).join('')+filler.repeat(trailing)+'</div>';
}
function mobileList(days,kind,date){return '<div class="v91-day-list">'+days.map(d=>{
 const v=(kind==='attendance'?ATT:ROST)[d.status]||['','neutral'];const selected=d.date===date;
 const first=d.punches.find(p=>p.direction==='in'),last=[...d.punches].reverse().find(p=>p.direction==='out');
 const info=kind==='roster'?d.shifts.map(x=>timePair(x)+' · '+(x.place||'Not specified')).join(' / '):(first?time(first.punch_at):'—')+' IN · '+(last?time(last.punch_at):'—')+' OUT';
 return '<button class="v91-list-day'+(selected?' v91-list-selected':'')+'" type="button" data-act="cal-date:'+kind+':'+d.date+'" aria-pressed="'+selected+'"><span class="v91-list-code cal-'+v[1]+'">'+E(mobileCode(d,kind))+'</span><span><b>'+E(dayLabel(d.date))+'</b><small>'+E(info||v[0])+'</small></span><span aria-hidden="true">›</span></button>';
 }).join('')+'</div>';}
function mobileSelectedDetail(s,d,kind,c){
 const first=d.punches.find(p=>p.direction==='in'),last=[...d.punches].reverse().find(p=>p.direction==='out');
 const v=(kind==='attendance'?ATT:ROST)[d.status]||['','neutral'];
 const shiftHtml=d.shifts.map(x=>'<div class="v91-duty"><b>'+E(x.name||'Duty')+'</b><span>'+E(timePair(x))+'</span><small>Duty place: '+E(x.place||'Not specified')+'</small></div>').join('');
 const stamp=p=>p?E(dateOf(p.punch_at)===d.date?time(p.punch_at):fmt(p.punch_at)):'—';
 const punch=(p,label)=>'<div><small>'+E(isCalculatedBoundary(p)?label.replace('Punch','Calculated'):label)+'</small><b>'+stamp(p)+'</b>'+(p?'<small>'+E(punchSourceLabel(p.source))+'</small>':'')+'</div>';
 const status=kind==='attendance'?'<div class="v91-status">'+statusTags(d,kind)+'</div><div class="v91-punch-pair">'+punch(first,'Punch IN')+punch(last,'Punch OUT')+'</div>':'';
 let note=(d.holidays.length?'<p class="v91-day-note">Holiday: '+E(d.holidays.map(h=>h.title).join(', '))+'</p>':'')+(d.leave?'<p class="v91-day-note">'+E(d.leave.leave_type)+' · Approved leave</p>':'');
 if(kind==='attendance'&&d.workedOffShift)note+='<p class="v91-day-note">Weekly off · Worked '+E(d.workedOffShift)+' shift. CO subject to company policy.</p>';
 if(kind==='attendance'&&hasContinuousBoundary(d.punches))note+='<p class="v91-day-note">Approved continuous duty · roster boundary is calculated, not a biometric punch.</p>';
 if(kind==='attendance'&&d.machineReview)note+='<p class="v91-day-note">Machine punch needs review.</p>';
 if(kind==='roster'&&d.status==='draft')note+='<p class="v91-day-note">Draft · Not published</p>';
 const own=c.member===s.data.me.id,quick=kind==='roster'&&own&&swapDateAvailable(s.data,d)?btn('Shift swap','request:swap:'+d.date,'primary'):kind==='attendance'&&own&&d.status==='missed'&&d.punches.length?btn('Request missed punch','request:correction:'+d.date,'primary'):'';
 return '<section id="v91-selected-day" class="v91-selected-detail" aria-label="Selected date details"><div class="v91-selected-head"><span class="v91-date-icon" aria-hidden="true">▦</span><h3>'+E(dayLabel(d.date))+'</h3><span class="v91-detail-code cal-'+v[1]+'">'+E(mobileCode(d,kind))+'</span></div>'+status+(shiftHtml||(d.workedOffShift?'':'<p class="v91-day-note">'+E(d.status==='off'?'Weekly off — no duty scheduled.':kind==='roster'?v[0]:'No rostered shift.')+'</p>'))+note+'<div class="v91-detail-actions">'+btn(kind==='roster'&&rosterHistoryOwner(s)?'Details & change history':'Details','cal-detail:'+kind+':'+d.date)+quick+'</div></section>';
}
export function renderCalendar(s,kind){if(!calendarAccess(s.data,kind))return card('Calendar access','<div class="notice">The '+E(kind)+' calendar is not enabled for this workspace'+(s.data.me.role==='employee'?' or your employee access':'')+'. '+(s.data.me.role==='owner'?'Ask your developer to enable it.':'Contact your owner.')+'</div>');
const [c,staff]=selected(s,kind),mobile=mobileCalendarEnabled(s),shell=controls(s,kind,c,staff,mobile);if(c.error)return card(kind==='attendance'?'Attendance calendar':'Roster calendar',shell+'<div class="notice warning">'+E(c.error)+'</div>'+btn('Try again','cal-retry:'+kind));
if(!c.data)return card(kind==='attendance'?'Attendance calendar':'Roster calendar',shell+'<div class="empty" aria-live="polite">Loading monthly records…</div>');
const days=classifyMonth(c.data,kind);
const analysis=kind==='attendance'&&s.data.me.role==='owner'?ownerAttendanceAnalysis(days,staff.find(m=>m.id===c.member)?.name||'Selected staff',c.month):'';
if(mobile){const d=days.find(d=>d.date===c.selectedDate)||days.find(d=>d.date===today())||days[0];return '<section class="card v91-calendar">'+shell+(c.view==='list'?mobileList(days,kind,d.date):mobileDateGrid(days,kind,d.date))+mobileSelectedDetail(s,d,kind,c)+'<section class="v91-monthly"><h3>Monthly Summary</h3>'+counts(days,kind)+'</section></section>'+analysis;}
return card(kind==='attendance'?'Attendance calendar':'Roster calendar',shell+counts(days,kind)+(c.view==='list'?listView(days,kind):dateGrid(days,kind))+'<p class="cal-foot muted small">Select any date for details. Times use IST. Yellow dot = published company holiday.</p>')+analysis;}
function detailHtml(s,d,kind,extra=""){let first=d.punches.find(p=>p.direction==='in'),last=[...d.punches].reverse().find(p=>p.direction==='out');const holidays=d.holidays.map(h=>'<div class="notice cal-event"><span class="cal-holiday-dot inline"></span>'+E(h.title)+'</div>').join('');
const leave=d.leave?'<div class="notice">'+E(d.leave.leave_type)+' · Approved leave</div>':'';
let html='<div class="row" style="margin-bottom:14px">'+statusTags(d,kind)+(d.shifts.length>1&&kind==='roster'?tag('double',kind):'')+'</div>'+holidays+leave;
if(kind==='attendance'){if(hasContinuousBoundary(d.punches))html+='<div class="notice success">Approved continuous duty · calculated roster boundary, not an actual scan.</div>';if(d.workedOffShift)html+='<div class="notice">Weekly off · Worked '+E(d.workedOffShift)+' shift. CO subject to company policy.</div>';html+='<div class="notice"><strong>Duty date: '+E(d.date)+'</strong>'+(d.shifts.length?'<br>'+d.shifts.map(x=>E(x.name||'Duty')+' · '+E(timePair(x))+' · '+E(x.place||'Not specified')).join('<br>'):'')+(d.punches.some(p=>dateOf(p.punch_at)!==d.date)?'<br>Overnight punch times below show their actual dates in IST.':'')+'</div><div class="cal-detail-pair"><div><span class="muted small">'+(isCalculatedBoundary(first)?'Calculated start (roster boundary)':'First punch IN')+'</span><strong>'+E(first?fmt(first.punch_at):'—')+(first?'<br><small>'+E(punchSourceLabel(first.source))+'</small>':'')+'</strong></div><div><span class="muted small">'+(isCalculatedBoundary(last)?'Calculated end (roster boundary)':'Last punch OUT')+'</span><strong>'+E(last?fmt(last.punch_at):'—')+(last?'<br><small>'+E(punchSourceLabel(last.source))+'</small>':'')+'</strong></div></div><h3 class="cal-detail-title">Paired attendance records</h3>'+table(['Time (IST)','Direction','Source / scans'],d.punches.map(p=>[E(fmt(p.punch_at))+(isCalculatedBoundary(p)?'<div class="muted small">Calculated roster boundary (0 scans)</div>':''),tag(p.direction==='in'?'present':'missed','attendance',p.direction.toUpperCase())+(p.inferred?'<div class="muted small">Auto-paired · device: '+E((p.raw_direction||p.direction).toUpperCase())+'</div>':''),E(punchSourceLabel(p.source))+(p.scan_count>1?' · '+E(p.scan_count)+' scans':'')]),'No punches on this work date.');if(d.duplicateScans||d.machineInferred)html+='<div class="notice">'+E(d.duplicateScans)+' repeated scans grouped. Actual times are retained; no new punch is invented. Original machine events remain available to authorized operators.</div>';if(d.machineReview)html+='<div class="notice warning">This machine direction is provisional and needs review before payroll. Confirm the actual IN/OUT or publish the correct roster; the original machine scan is preserved.</div>';if(d.status==='present'&&d.corrected)html+='<div class="notice success">Manual correction recorded. A valid chronological IN / OUT pair is complete.'+(d.priorManualConflict?' An earlier conflicting manual OUT remains in punch history for review.':'')+'</div>';if(d.manualConflict)html+='<div class="notice warning">Manual correction has a conflicting time or missing opposite punch. OUT must be after the corresponding IN. Confirm the actual punch time before submitting another correction.</div>';else if(d.status==='missed')html+='<div class="notice warning">One or more IN/OUT records are missing. Review or request a correction.</div>';if(d.status==='absent')html+='<div class="notice warning">Published duty with no punches. Review before using for payroll.</div>';}
else {html+=d.shifts.map(x=>'<div class="cal-shift-detail">'+tag(x.type,kind,x.name)+'<strong>'+E(timePair(x))+'</strong><span class="muted">Duty place: '+E(x.place||'Not specified')+'</span><span class="muted small">'+E(d.roster?.published?'Published':'Draft')+'</span></div>').join('')||'<div class="empty">'+E(d.status==='off'?'Weekly off — no duty scheduled.':'No duty shift assigned.')+'</div>';}
return html+extra+'<div class="row end" style="margin-top:14px">'+btn('Close','close-dialog')+'</div>';}
const rosterHistoryOwner=s=>s.data?.me?.role==='owner'&&!s.data.me.suspended&&!(s.data.me.developer_blocked_features||[]).includes('roster');
function rosterHistoryShift(value,unknown=false){
 if(!value)return unknown?'Not recorded':'No shift';
 if(value.is_weekly_off)return 'Weekly off'+(value.published===false?' · Draft':'');
 const t=v=>v&&Number.isFinite(Date.parse(v))?fmt(v)+' IST':'—';
 const parts=Array.isArray(value.shift_blocks)&&value.shift_blocks.length?value.shift_blocks.map(b=>(b.name||value.shift_name||'Duty')+' · '+t(b.start_at)+' – '+t(b.end_at)+(b.place?' · '+b.place:'')):[(value.shift_name||'Duty')+' · '+t(value.start_at)+' – '+t(value.end_at)];
 return parts.join(' / ')+(value.published===false?' · Draft':' · Published');
}
export function renderRosterChangeHistory(data){
 const rows=data?.rows||[];
 if(!rows.length)return '<div class="notice">No recorded change history for this duty date. Older rosters may pre-date tracking.</div>';
 return rows.map((r,i)=>{
  const ed=r.editor,name=ed?.name?[ed.name,ed.role?(ed.role==='hr'?'HR':title(ed.role)):'',ed.employee_code||''].filter(Boolean).join(' · '):'Actor not recorded';
  const when=r.at&&Number.isFinite(Date.parse(r.at))?fmt(r.at)+' IST':'Time not recorded';
  const label=r.legacy?'Earlier recorded edit by':r.operation==='created'?'Created by':r.operation==='removed'?'Removed by':'Updated by';
  const unknown=r.legacy&&r.operation==='recorded edit';
  return '<section class="cal-shift-detail"><strong>'+E(label+': '+name)+'</strong><span class="muted small">'+E(when)+'</span>'+(r.legacy?'<small class="muted">Historical audit record'+(ed?.profile_only?' · Current profile':'')+'; not proof of the current last editor.</small>':'')+'<span class="muted small">Before</span><div>'+E(rosterHistoryShift(r.before,unknown))+'</div><span class="muted small">After</span><div>'+E(rosterHistoryShift(r.after,unknown))+'</div></section>';
 }).join('')+(data.more?'<div class="notice">Latest 20 changes shown.</div>':'');
}
const rosterHistoryPlaceholder='<h3 class="cal-detail-title">Roster change history</h3><div id="roster-change-history-result" role="status" aria-live="polite">Loading recorded changes…</div>';
async function loadRosterChangeHistory(s,h,{org,member,date,actor}){
 const result=U.$('#roster-change-history-result'),dialog=U.$('#dialog');
 const valid=()=>result&&dialog?.open&&U.$('#roster-change-history-result')===result&&s.org===org&&s.data?.me?.id===actor&&s.page==='roster'&&rosterHistoryOwner(s)&&selected(s,'roster')[0].member===member;
 if(!valid())return;
 try{const data=await h.api.rpc('roster_change_history',{p_org:org,p_member:member,p_date:date});if(valid())result.innerHTML=renderRosterChangeHistory(data);}
 catch(e){if(valid())result.innerHTML='<div class="notice warning">'+E(e.message||'Unable to load roster history')+'</div>';}
}
export async function handleCalendarAction(act,s,h,{canEdit,editRoster}){const [cmd,kind,arg]=act.split(':');if(!cmd.startsWith('cal-'))return false;if(!CAL_KINDS.includes(kind)||!calendarAccess(s.data,kind))throw Error('Calendar access is not enabled');const [c,staff]=selected(s,kind);
if(cmd==='cal-month'){
 const target=arg==='reset'?currentCalendarMonth():adjacentCalendarMonth(c.month,arg==='prev'?-1:arg==='next'?1:0);
 if(!target)return true;if(setCalendarMonth(c,target))h.render();return true;
}
if(cmd==='cal-month-picker'){
 const oid=s.org,actor=s.data.me.id;
 h.modal('Choose calendar month',form(field('Month','month','month',c.month,'required min="2000-01" max="2100-01"'),'Show month'),async v=>{
  if(s.org!==oid||s.data?.me?.id!==actor||s.page!==kind||!calendarAccess(s.data,kind))throw Error('Calendar workspace changed');
  setCalendarMonth(selected(s,kind)[0],v.month);U.$('#dialog')?.close();h.render();return false;
 });return true;
}
if(cmd==='cal-view'){c.view=arg==='list'?'list':'calendar';h.render();return true;}
if(cmd==='cal-retry'){c.key='';h.render();return true;}
if(cmd==='cal-person'){if(!staff.some(m=>m.id===arg))throw Error('Employee access denied');c.member=arg;c.staffQuery='';c.key='';c.request=null;c.data=null;c.error=null;c.loading=false;h.render();return true;}
if(cmd==='cal-continuous'){
 if(kind!=='attendance'||!canEdit(c.member,'attendance')||c.member===s.data.me.id)throw Error('Attendance management permission required');
 const oid=s.org,mid=c.member,actor=s.data.me.id;
 await openContinuousDutyReview(h,{org:oid,member:mid,date:arg,stillValid:()=>s.org===oid&&s.data?.me?.id===actor&&selected(s,kind)[0].member===mid,afterSave:async()=>{c.key='';c.data=null;U.$('#dialog')?.close();h.render();U.toast('Continuous duty review saved.');}});return true;
}
if(cmd==='cal-date'||cmd==='cal-detail'||cmd==='cal-edit'){if(!c.data)throw Error('Load the calendar first');const d=classifyMonth(c.data,kind).find(x=>x.date===arg);if(!d)throw Error('Select a valid date');if(cmd==='cal-edit'){if(kind!=='roster'||!canEdit(c.member,'roster'))throw Error('Roster editing not allowed');editRoster(d.roster,c.member,d.date);return true;}
if(cmd==='cal-date'&&mobileCalendarEnabled(s)){c.selectedDate=d.date;h.render();return true;}
const editable=kind==='roster'&&canEdit(c.member,'roster'),showHistory=kind==='roster'&&rosterHistoryOwner(s);h.modal(staff.find(m=>m.id===c.member)?.name+' · '+d.date,detailHtml(s,d,kind,showHistory?rosterHistoryPlaceholder:'')+(kind==='attendance'&&d.date<=today()&&c.member!==s.data.me.id&&canEdit(c.member,'attendance')?'<div class="row end">'+btn('Review continuous duty','cal-continuous:attendance:'+d.date,'primary')+'</div>':'')+(editable?'<div class="row end">'+btn(d.roster?'Edit roster':'Assign shift / weekly off','cal-edit:roster:'+d.date,'primary')+'</div>':'')+(kind==='roster'&&c.member===s.data.me.id&&swapDateAvailable(s.data,d)?'<div class="row end">'+btn('Shift Swap','request:swap:'+d.date,'primary')+'</div>':'')+(kind==='attendance'&&c.member===s.data.me.id&&d.status==='missed'&&d.punches.length>0?'<div class="row end">'+btn('Request missed punch','request:correction:'+d.date,'primary')+'</div>':''));if(showHistory)await loadRosterChangeHistory(s,h,{org:s.org,member:c.member,date:d.date,actor:s.data.me.id});return true;}return false;}
const localTime=v=>v?new Intl.DateTimeFormat('en-GB',{timeZone:'Asia/Kolkata',hour:'2-digit',minute:'2-digit',hourCycle:'h23'}).format(new Date(v)):'';
export const SHIFT_OPTIONS=[['morning','Morning (Pink)'],['evening','Evening (Dark green)'],['night','Night (Brown)'],['general','General Shift (Blue)'],['other','Other']];
export const shiftTitle=type=>ROST[type]?.[0]||'Other shift';
const defaults={morning:['08:00','14:00'],evening:['14:00','20:00'],night:['20:00','08:00'],general:['10:00','19:00'],other:['08:00','16:00'],off:['00:00','00:01']};
const pad=n=>String(n).padStart(2,'0');
const parts=t=>{const [h,m]=(t||'08:00').split(':').map(Number);return [String(h%12||12),pad(m),h>=12?'PM':'AM'];};
export function shiftTimeFields(label,key,value){const [hour,minute,period]=parts(value);return '<div class="shift-time"><span class="muted small">'+E(label)+'</span><div class="shift-time-inputs">'+select('Hour',key+'_h',Array.from({length:12},(_,i)=>String(i+1)),hour,'required')+select('Minute',key+'_m',Array.from({length:60},(_,i)=>pad(i)),minute,'required')+select('AM / PM',key+'_p',['AM','PM'],period,'required')+'</div></div>';}
export function readShiftTime(v,key){const h=Number(v[key+'_h']),m=Number(v[key+'_m']),p=v[key+'_p'];if(!Number.isInteger(h)||!Number.isInteger(m)||h<1||h>12||m<0||m>59||!['AM','PM'].includes(p))throw Error('Select a valid AM/PM shift time');return pad(h%12+(p==='PM'?12:0))+':'+pad(m);}
const setTime=(key,t)=>{const [hour,minute,period]=parts(t);for(const [suffix,value] of [['_h',hour],['_m',minute],['_p',period]]){const el=U.$('[name="'+key+suffix+'"]');if(el)el.value=value;}};
export function shiftPicker(key,selected,allowNone=false,allowOff=false){return select('Shift type',key,[...(allowNone?[['','No second shift']]:[]),...SHIFT_OPTIONS,...(allowOff?[['off','Weekly off (Sky blue)']]:[])],selected,'')+'<div class="shift-preview" id="shift-preview-'+key+'">'+(selected?tag(selected,'roster',shiftTitle(selected)):'')+'</div>';}
export function bindShiftDefaults(key,startKey,endKey){const el=U.$('[name="'+key+'"]'),preview=U.$('#shift-preview-'+key);if(!el)return;el.addEventListener('change',()=>{const d=defaults[el.value];if(d){setTime(startKey,d[0]);setTime(endKey,d[1]);}if(preview)preview.innerHTML=el.value?tag(el.value,'roster',shiftTitle(el.value)):'';});}
export const SWAP_LOCK_NOTICE='<p class="muted small">Approved Shift Swap duties are protected. Only the Owner or an authorized Developer can change either swapped roster entry.</p>';
export function rosterEditor(s,h,opts,r,memberId,date,advanced){
 const saved=blocks(r),a=saved[0],b=saved[1];
 if(!advanced){const typ=a?.type||'general';h.modal(r?'Edit roster':'Assign shift',form(SWAP_LOCK_NOTICE+select('Employee','member_id',opts,r?.member_id||memberId||'','required')+field('Roster date','date','date',r?.work_date||date||today(),'required')+shiftPicker('type1',typ)+shiftTimeFields('Start time (IST)','start1',a?localTime(a.start_at):defaults[typ][0])+shiftTimeFields('End time (IST)','end1',a?localTime(a.end_at):defaults[typ][1])+check('Publish immediately','published',r?r.published:true)+btn('Assign date range / whole month','roster-batch'+((r?.member_id||memberId)?':'+(r?.member_id||memberId):''))),async v=>{const start=readShiftTime(v,'start1'),end=readShiftTime(v,'end1');if(start===end)throw Error('Shift start and end must differ');await h.api.action('roster_save',s.org,{member_id:v.member_id,date:v.date,published:v.published,shift_name:shiftTitle(v.type1),start_at:isodate(v.date,start),end_at:isodate(end<start?nextDay(v.date):v.date,end)});});bindShiftDefaults('type1','start1','end1');return;}
 const part=(i,v)=>{const typ=v?.type||(i===1?'general':''), def=defaults[typ]||defaults.general;return '<div class="cal-shift-editor"><h3>'+(i===1?'First shift':'Second shift (optional)')+'</h3>'+shiftPicker('type'+i,typ,i===2)+shiftTimeFields('Start time (IST)','start'+i,v?localTime(v.start_at):def[0])+shiftTimeFields('End time (IST)','end'+i,v?localTime(v.end_at):def[1])+field('Duty place / unit','place'+i,'text',v?.place==='Not specified'?'':v?.place||'','maxlength="150"')+'</div>';};
 h.modal(r?'Edit roster':'Assign roster',form(SWAP_LOCK_NOTICE+select('Employee','member_id',opts,r?.member_id||memberId||'','required')+field('Roster date','date','date',r?.work_date||date||today(),'required')+select('Day type','day_type',[['duty','Duty shift'],['off','Weekly off']],r?.is_weekly_off?'off':'duty')+'<p class="muted small">Select Weekly off to ignore shift fields. Time is in IST (AM/PM). End before start means next day. Two shifts cannot overlap.</p>'+part(1,a)+part(2,b)+check('Publish immediately','published',r?r.published:true)+btn('Assign date range / whole month','roster-batch'+((r?.member_id||memberId)?':'+(r?.member_id||memberId):'')),'Save roster'),async v=>{
 const payload={member_id:v.member_id,date:v.date,published:v.published,is_weekly_off:v.day_type==='off',shift_blocks:[]};if(!payload.is_weekly_off){let lastEnd=null,firstStart=null;for(let i=1;i<=2;i++){if(!v['type'+i])continue;let start=readShiftTime(v,'start'+i),end=readShiftTime(v,'end'+i),place=v['place'+i]?.trim(),name=shiftTitle(v['type'+i]);if(start===end||!place)throw Error('Enter distinct start/end times and duty place for shift '+i);let d=v.date;if(lastEnd!==null&&ms(isodate(d,start))<firstStart)d=nextDay(d);let sa=isodate(d,start),ea=isodate(end<start?nextDay(d):d,end);if(lastEnd!==null&&ms(sa)<lastEnd)throw Error('Second shift overlaps the first shift');firstStart??=ms(sa);lastEnd=ms(ea);if(lastEnd-firstStart>24*3600000)throw Error('Both shifts must fit within 24 hours');payload.shift_blocks.push({type:v['type'+i],name,place,start_at:sa,end_at:ea});}}
 await h.api.action('roster_save',s.org,payload);
 });bindShiftDefaults('type1','start1','end1');bindShiftDefaults('type2','start2','end2');
}
// Range assignments use one server-side save per group of whole employees.
// Each employee's complete range stays in a single RPC; the backend generates one notice.
export function rosterRangeDates(mode,month,from,through){
 if(mode==='month'){if(!validMonth(month))throw Error('Select the roster month');const days=dateKeys(month);return [days[0],days.at(-1)];}
 if(!['single','range'].includes(mode))throw Error('Select a roster date option');
 if(mode==='single')through=from;
 const ok=d=>/^\d{4}-\d{2}-\d{2}$/.test(d||'')&&validMonth(d.slice(0,7))&&!Number.isNaN(Date.parse(d+'T00:00:00Z'))&&new Date(d+'T00:00:00Z').toISOString().slice(0,10)===d;
 if(!ok(from))throw Error('Choose a valid From date with the full four-digit year (e.g. 2027)');
 if(!ok(through))throw Error('Choose a valid Through date with the full four-digit year (e.g. 2027)');
 if(through<from)throw Error('Through date must be on or after From date');
 if((Date.parse(through)-Date.parse(from))/86400000>30)throw Error('Choose a range of up to 31 duty dates, inclusive');
 return [from,through];
}
export function rosterTargetBatches(ids){const out=[];for(let i=0;i<ids.length;i+=5)out.push(ids.slice(i,i+5));return out;}
export function rosterBatchSearchTargets(targets,query){
 const tokens=String(query||'').trim().toLowerCase().split(/\s+/).filter(Boolean);
 return targets.filter(t=>tokens.every(q=>((t.employee_code||'')+' '+(t.name||'')).toLowerCase().includes(q)));
}
export function rosterBatchSearchOptions(targets,query,selected){
 const q=String(query||'').trim(),matched=rosterBatchSearchTargets(targets,q);
 const choices=matched.map(t=>[t.id,(t.employee_code?t.employee_code+' · ':'')+t.name+(t.department?' · '+t.department:'')]);
 if(!q)choices.unshift(['all','All eligible active staff ('+targets.length+')']);
 const keep=choices.some(([v])=>v===selected)?selected:'';
 return {choices:[['',matched.length?'Choose employee':'No matching employees'],...choices],selected:keep,count:matched.length};
}
export async function rosterBatchEditor(s,h,{oid=s.org,dev=false,memberId=null,memberLabel='',advanced=true}={}){
 const rpc=(p_action,p_data)=>h.api.rpc('roster_batch',{p_org:oid,p_action,p_data:{...p_data,developer:dev}});
 let targets=[];
 if(memberId)targets=[{id:memberId,employee_code:'',name:memberLabel}];
 else{
  let after='';do{const r=await rpc('targets',{after});targets.push(...r.rows);if(r.next&&r.next===after)throw Error('Staff list could not be loaded');after=r.next||'';}while(after);
  targets.sort((a,b)=>a.employee_code.localeCompare(b.employee_code));
 }
 if(!targets.length)throw Error('No active staff in your roster scope');
 const todayDate=today(),selectedMonth=s.dataState?.calendars?.roster?.month,month=validMonth(selectedMonth)?selectedMonth:todayDate.slice(0,7),rangeStart=month===todayDate.slice(0,7)?todayDate:month+'-01';
 const choices=rosterBatchSearchOptions(targets,'',targets[0].id).choices;
 h.modal('Assign roster · date range / whole month',form(
 '<div class="notice">Choose one employee or all active staff you can manage. A published date range sends one grouped roster notice per changed employee. Existing rosters are preserved unless you explicitly replace them.</div>'+SWAP_LOCK_NOTICE+
 (memberId?'<p><strong>'+E(memberLabel)+'</strong></p>':field('Search employee ID or name','roster_staff_search','search','','id="roster-batch-search" maxlength="100" placeholder="Employee ID or name"')+'<p id="roster-batch-search-count" class="muted small" aria-live="polite">'+targets.length+' eligible employees · Clear search for All Staff</p>'+select('Employee scope','member_id',choices,targets[0].id,'required id="roster-batch-member"'))+
 select('Roster dates','mode',[['single','Single date'],['month','All dates of selected month'],['range','Custom date range']],'month')+
 '<div id="roster-batch-month">'+field('Roster month','month','month',month)+'</div><div id="roster-batch-from">'+field('From date / single date','from','date',rangeStart,'min="2000-01-01" max="2100-01-31"')+'</div><div id="roster-batch-through">'+field('Through date (inclusive)','through','date',rangeStart,'min="2000-01-01" max="2100-01-31"')+'</div><div class="notice" id="roster-batch-date-preview" role="status" aria-live="polite"></div>'+
 shiftPicker('type','general',false,advanced)+shiftTimeFields('Start time (IST)','start','10:00')+shiftTimeFields('End time (IST)','end','19:00')+
 (advanced?field('Duty place / unit','place','text','','maxlength="150"'):'')+
 (dev?U.textarea('Audit reason','reason','','required minlength="3" maxlength="1000"'):check('Publish immediately (uncheck to save drafts)','published',true))+
 check('Replace existing rosters, including weekly offs (originals audited)','replace_existing',false)+
 '<p class="muted small">All dates includes Sundays. Keep replacement OFF to fill only empty dates; use Weekly off separately when needed. Night shift ends next morning. Developer workflow email permission still applies.</p>','Review assignment'),async v=>{
  const [from,through]=rosterRangeDates(v.mode,v.month,v.from,v.through),start=readShiftTime(v,'start'),end=readShiftTime(v,'end');
  if(v.type!=='off'&&(start===end||(advanced&&!v.place?.trim())))throw Error('Enter distinct shift times and duty place');
  const query=String(v.roster_staff_search||'').trim();
  if(!memberId&&query&&v.member_id==='all')throw Error('Clear employee search before selecting All Staff');
  const ids=memberId?[memberId]:v.member_id==='all'?targets.map(x=>x.id):rosterBatchSearchTargets(targets,query).filter(x=>x.id===v.member_id).map(x=>x.id);
  if(!ids.length)throw Error('Select staff');
  const count=Math.round((Date.parse(through)-Date.parse(from))/86400000)+1;
  const payload={from,through,type:v.type,start,end,place:v.place||'',reason:v.reason||'',published:dev||v.published,replace_existing:!!v.replace_existing,confirmed:true};
  const chosen=targets.find(x=>x.id===ids[0]);const staffLabel=ids.length===1?[chosen?.employee_code,chosen?.name].filter(Boolean).join(' · '):'All '+ids.length+' eligible active staff';
  h.modal('Confirm roster batch',form('<div class="notice"><strong>'+E(staffLabel)+'</strong><br>'+E(from)+' to '+E(through)+' · '+count+' dates<br>'+E(shiftTitle(v.type))+(v.type==='off'?'': ' · '+E(start+'–'+end)+' IST · '+E(v.place||''))+'<br>Up to '+(ids.length*count)+' duty records · '+(payload.published?'Publish':'Draft')+'</div>'+
  '<div class="notice '+(payload.replace_existing?'warning':'')+'">'+(payload.replace_existing?'Existing duties and weekly offs in this range may be replaced. Original rows will be audited.':'Existing duties and weekly offs are skipped.')+'<br>'+(payload.published?'One grouped notification per changed employee; emails only when Developer permits.':'Drafts generate no email or notification.')+'</div>'+
  check('I confirm the staff, date range and shift assignment','confirmed',false,'required')+'<div id="roster-batch-progress" role="status"></div>','Save roster batch'),async c=>{
    if(!c.confirmed)throw Error('Confirm assignment');let saved=0,skipped=0,notified=0,done=0;
    const box=U.$('#roster-batch-progress');
    try{for(const member_ids of rosterTargetBatches(ids)){
      if(!dev&&s.org!==oid)throw Error('Organization changed');
      if(box)box.textContent='Saving '+done+' / '+ids.length+' staff…';
      const r=await rpc('save',{...payload,member_ids});saved+=r.saved;skipped+=r.skipped;notified+=r.notified;done+=member_ids.length;
    }}catch(e){if(box)box.textContent=done+' staff completed; '+saved+' duty dates saved. Review before retrying.';throw Error('Completed '+done+' staff. '+e.message);}
    let reloadWarning='';try{await h.reload();}catch{reloadWarning='<p class="muted">Saved, but refresh the roster to see changes.</p>';}
    h.modal('Roster assignment complete','<div class="notice success"><strong>'+saved+' duty dates saved</strong><br>'+skipped+' existing / unchanged dates skipped<br>'+notified+' grouped in-app notices; email is subject to Developer permission and verified recipient.</div>'+reloadWarning+'<div class="row end">'+btn('Close','close-dialog','primary')+'</div>');return false;
  });return false;
 });
 bindShiftDefaults('type','start','end');
 if(!memberId){
  const search=U.$('#roster-batch-search'),picker=U.$('#roster-batch-member'),count=U.$('#roster-batch-search-count');
  search?.addEventListener('input',()=>{
   if(!picker)return;const result=rosterBatchSearchOptions(targets,search.value,picker.value);
   picker.innerHTML=result.choices.map(([id,label])=>'<option value="'+E(id)+'">'+E(label)+'</option>').join('');
   picker.value=result.selected;if(count)count.textContent=result.count+' matching employees · Clear search for All Staff';
  });
 }
 const mode=U.$('[name="mode"]'),inputs=Object.fromEntries(['month','from','through'].map(key=>[key,U.$('#roster-batch-'+key).querySelector('input')]));
 const preview=U.$('#roster-batch-date-preview');
 const updatePreview=()=>{try{const [from,through]=rosterRangeDates(mode.value,inputs.month.value,inputs.from.value,inputs.through.value);const count=(Date.parse(through)-Date.parse(from))/86400000+1;preview.textContent=from+' to '+through+' · '+count+' duty date'+(count===1?'':'s')+' (inclusive)';}catch(e){preview.textContent=e.message;}};
 const sync=()=>{for(const [key,visible] of [['month',mode.value==='month'],['from',mode.value!=='month'],['through',mode.value==='range']]){
 const div=U.$('#roster-batch-'+key);div.hidden=!visible;inputs[key].required=visible;inputs[key].disabled=!visible;
 }updatePreview();};
 // When the month changes, seed the date range to that month, not today's month.
 inputs.month.addEventListener('change',()=>{if(validMonth(inputs.month.value)){inputs.from.value=inputs.month.value+'-01';inputs.through.value=inputs.from.value;}updatePreview();});
 // Start with a valid end date when a new From date crosses the old end.
 inputs.from.addEventListener('change',()=>{if(inputs.from.value&&(!inputs.through.value||inputs.through.value<inputs.from.value))inputs.through.value=inputs.from.value;updatePreview();});
 inputs.through.addEventListener('change',updatePreview);
 mode.addEventListener('change',sync);sync();
}
// Shared Owner / Master Developer calendar settings. The RPC repeats authorization.
const calendarPermissionRpc=(h,oid,action,data={})=>h.api.rpc('employee_calendar_access',{p_org:oid,p_action:action,p_data:data});
const calendarPermissionScope=(s,oid)=>s.org===oid&&s.data?.me?.role==='owner'||s.org===null&&!s.data?.regional&&(s.dataState.companyDetail?.company?.id===oid||s.data.organizations?.some(o=>o.id===oid));
const modeFor=v=>v===true?'allow':v===false?'deny':'inherit';
const modes=[['inherit','Inherit All Staff default'],['allow','ON · Allow'],['deny','OFF · Block']];
const auditCalendarReason=()=>U.textarea('Audit reason','reason','','required minlength="3" maxlength="1000"');
async function calendarPermissionCenter(s,h,oid,q='',offset=0){
 if(!calendarPermissionScope(s,oid))throw Error('Calendar permission access denied');
 const result=await calendarPermissionRpc(h,oid,'list',{search:q,offset});
 if(!calendarPermissionScope(s,oid))throw Error('Workspace changed');
 const st={oid,q,offset,result};s.dataState.employeeCalendarAccess=st;
 const disabled=result.locked;
 const controls=CAL_KINDS.map(k=>'<div class="listitem"><div><strong>'+E(title(k)+' calendar')+'</strong><br>'+U.pill(result.allowed.includes(k)?result.defaults.includes(k)?'All Staff default ON':'All Staff default OFF':'Developer disabled')+'</div>'+(!disabled?btn('All Staff ON/OFF','employee-calendar-all:'+oid+':'+k):'')+'</div>').join('');
 const lines=result.rows.map(m=>[E(m.employee_code)+'<br><strong>'+E(m.name)+'</strong>',E(m.department||'—'),...CAL_KINDS.map(k=>U.pill(m[k]?'ON':'OFF')+'<br><small>'+E(m[k+'_blocked']?'Developer blocked':title(modeFor(m[k+'_override'])))+'</small>'+(!disabled?'<br>'+btn('Edit','employee-calendar-staff:'+oid+':'+m.id+':'+k):''))]);
 h.modal('Employee calendar access · '+result.company,'<div class="notice">Attendance and roster calendar viewing only. Punch recording and management access are unchanged.'+(disabled?' Locked by Developer.':'')+'</div>'+controls+form(field('Employee ID or name','search','text',q,'maxlength="100"'),'Search staff')+table(['Employee','Department','Attendance','Roster'],lines,'No matching employees')+'<div class="row space">'+E((result.total?offset+1:0)+'–'+Math.min(offset+result.rows.length,result.total)+' of '+result.total)+ (offset>0?btn('Previous','employee-calendar-page:'+oid+':prev'):'')+(offset+50<result.total?btn('Next','employee-calendar-page:'+oid+':next'):'')+'</div>',async v=>{if(!calendarPermissionScope(s,oid)||s.dataState.employeeCalendarAccess!==st)throw Error('Workspace changed');await calendarPermissionCenter(s,h,oid,String(v.search||'').trim(),0);return false;});
}
export async function ownerCalSettings(s,h){return calendarPermissionCenter(s,h,s.org);}
export async function employeeCalendarPermissionAction(act,s,h){
 const [cmd,oid,arg,kind]=act.split(':');
 if(!['employee-calendar-open','employee-calendar-all','employee-calendar-staff','employee-calendar-page'].includes(cmd))return false;
 if(!calendarPermissionScope(s,oid))throw Error('Calendar permission access denied');
 if(cmd==='employee-calendar-open'){await calendarPermissionCenter(s,h,oid);return true;}
 const st=s.dataState.employeeCalendarAccess;
 if(!st||st.oid!==oid)throw Error('Open employee calendar access first');
 if(cmd==='employee-calendar-page'){await calendarPermissionCenter(s,h,oid,st.q,Math.max(0,st.offset+(arg==='next'?50:-50)));return true;}
 if(st.result.locked)throw Error('Calendar permissions locked by Developer');
 if(cmd==='employee-calendar-all'){
  if(!CAL_KINDS.includes(arg))throw Error('Choose calendar');
  h.modal('All Staff · '+title(arg),form('<div class="notice">Set this calendar for all employees, including new employees. Existing individual exceptions for this calendar will be reset; the other calendar is unchanged.</div>'+select('All Staff permission','mode',modes.slice(1),st.result.defaults.includes(arg)?'allow':'deny')+check('Confirm reset of individual permissions','confirmed',false,'required')+auditCalendarReason(),'Save All Staff'),async v=>{if(!calendarPermissionScope(s,oid)||s.dataState.employeeCalendarAccess!==st||v.confirmed!==true||!['allow','deny'].includes(v.mode))throw Error('Confirm permission reset');await calendarPermissionRpc(h,oid,'save_all',{kind:arg,mode:v.mode,confirmed:true,reason:v.reason});await calendarPermissionCenter(s,h,oid,st.q,st.offset);return false;});return true;
 }
 if(!CAL_KINDS.includes(kind))throw Error('Choose calendar');
 const m=st.result.rows.find(x=>x.id===arg);if(!m)throw Error('Employee unavailable');
 h.modal(title(kind)+' calendar · '+m.name,form('<div class="notice">'+E(m.employee_code)+' · '+E(m.name)+'<br>Effective: '+U.pill(m[kind]?'ON':'OFF')+'</div>'+select('Individual permission','mode',modes,modeFor(m[kind+'_override']))+auditCalendarReason(),'Save employee permission'),async v=>{if(!calendarPermissionScope(s,oid)||s.dataState.employeeCalendarAccess!==st||!modes.some(x=>x[0]===v.mode))throw Error('Workspace changed');await calendarPermissionRpc(h,oid,'save_staff',{kind,mode:v.mode,member_id:m.id,reason:v.reason});await calendarPermissionCenter(s,h,oid,st.q,st.offset);return false;});return true;
}
