import * as U from './ui.js';
import {blocks,classifyMonth} from './calendar.js';
const {E,btn,field,select,check,form,today,table,nextDay,download,csv,xlsx,pdfReport}=U;
const SHIFT={morning:'M',evening:'E',night:'N',general:'G',other:'O'};
const STATUS={present:'P',absent:'A',missed:'MP',leave:'L',holiday:'H',off:'WO',progress:'IP',unassigned:'—',future:'—',draft:'DR'};
const label={attendance:'Attendance Register',roster:'Roster Register'};
const dateLabel=d=>d.slice(8,10)+'-'+d.slice(5,7)+'-'+d.slice(0,4).slice(2);
const time=v=>{const d=new Date(v);return Number.isFinite(+d)?new Intl.DateTimeFormat('en-GB',{timeZone:'Asia/Kolkata',hour:'numeric',minute:'2-digit',hour12:true}).format(d).toUpperCase():''};
const dateOf=v=>U.dateOf(v);
export function registerDates(from,to){if(!/^\d{4}-\d{2}-\d{2}$/.test(from||'')||!/^\d{4}-\d{2}-\d{2}$/.test(to||'')||!Number.isFinite(Date.parse(from))||!Number.isFinite(Date.parse(to))||to<from||(Date.parse(to)-Date.parse(from))/864e5>365||from<'2000-01-01'||to>'2100-12-31')throw Error('Choose a valid range up to 366 days');const dates=[];for(let d=from;d<=to;d=nextDay(d))dates.push(d);return dates;}
function shiftCode(b){return SHIFT[b.type]||(/general/i.test(b.name)?'G':/night/i.test(b.name)?'N':/evening|afternoon/i.test(b.name)?'E':/morning|day/i.test(b.name)?'M':'O');}
function shiftWindow(b){return time(b.start_at)+' – '+time(b.end_at)+(dateOf(b.start_at)!==dateOf(b.end_at)?' (+1 day)':'');}
const leaveCode=d=>({ 'CL':'CL','PL':'PL','OL':'OL','CO':'CO','CO LEAVE':'CO','UNPAID LEAVE':'UL','SICK LEAVE':'SL'}[String(d.leave?.leave_type||'').toUpperCase()]||'L');
export function buildRegister(rows,holidays,kind,dates,includeTimes,now=new Date()){
 const months=[...new Set(dates.map(d=>d.slice(0,7)))],legend=new Map(),used=new Set();
 // Stable timing codes: distinct windows for the same shift become M1/M2 etc.
 if(kind==='roster'){
  for(const m of rows)for(const r of m.rosters||[])if(r.published&&!r.is_weekly_off&&dates.includes(r.work_date))for(const b of blocks(r)){
   const base=shiftCode(b),w=shiftWindow(b),by=legend.get(base)||new Map();if(!by.has(w))by.set(w,{name:b.name||base,window:w});legend.set(base,by);
  }
  for(const [base,by] of legend){let i=0;for(const w of [...by.keys()].sort()){const x=by.get(w);x.code=by.size===1?base:base+(++i);}}
 }
 const people=[...rows].sort((a,b)=>String(a.department||'').localeCompare(String(b.department||''))||String(a.name||'').localeCompare(String(b.name||''))||String(a.employee_code).localeCompare(String(b.employee_code)));
 const matrix=people.map(m=>{
  const all=new Map(),places=new Set();
  const input={rosters:m.rosters||[],punches:m.punches||[],leaves:m.leaves||[],holidays:holidays||[]};
  for(const month of months)for(const d of classifyMonth({...input,month},kind,now))all.set(d.date,d);
  for(const d of dates){const day=all.get(d);if(day?.roster?.published)for(const b of day.shifts)if(b.place&&b.place!=='Not specified')places.add(b.place);}
  const cells=dates.map(d=>{
   const v=all.get(d);if(!v)return '—';let code=STATUS[v.status]||'—';
   if(kind==='roster'&&v.types.length){const codes=v.shifts.map(b=>legend.get(shiftCode(b))?.get(shiftWindow(b))?.code||shiftCode(b));code=codes.join('+');codes.forEach(c=>used.add(c)); if(places.size>1)code+='\n'+[...new Set(v.shifts.map(b=>b.place).filter(Boolean))].join(' / ');if(includeTimes)code+='\n'+v.shifts.map(b=>shiftWindow(b)).join(' / ');}
   else if(v.status==='leave')code=leaveCode(v);
   else if(kind==='attendance'&&v.status==='present'&&v.machineReview)code='P*';
   if(kind==='attendance'&&includeTimes&&v.punches.length){code+='\n'+v.punches.map(p=>p.direction.toUpperCase()+' '+time(p.punch_at)+(dateOf(p.punch_at)!==d?' +1':'')+(p.source==='continuous_boundary'?' (calc)':'')).join('\n');}
   return code;
  });
  return [m.name,m.employee_code,m.department||m.designation||'',places.size===1?[...places][0]:places.size>1?'Varies by day':'—',...cells];
 });
 const foot=kind==='roster'?[...legend.values()].flatMap(by=>[...by.values()].filter(x=>used.has(x.code)).map(x=>x.code+' - '+x.name+' · '+x.window)).concat(['WO - Weekly off','H - Holiday','DR - Draft (not published)','L / CL / PL / OL / CO / UL / SL - Approved leave','— - Not scheduled']):['P - Present','P* - Present / review','A - Absent','MP - Missed punch','IP - In progress','WO - Weekly off','H - Holiday','L / CL / PL / OL / CO / UL / SL - Approved leave','— - Upcoming / not scheduled','+1 - Next calendar day; calc - approved calculated boundary, not a scan'];
 return {headers:['Name','Emp ID','Department','Place',...dates.map(dateLabel)],matrix,foot};
}
const rpc=(h,org,action,data)=>h.api.rpc('register_report',{p_org:org,p_action:action,p_data:data});
export async function openRegister(s,h,kind,org,branches){
 if(!label[kind])throw Error('Invalid register');
 const actor=s.data.me?.id,dev=s.org===null,valid=()=>dev?(s.dataState.companyDetail?.company.id||s.dataState.controlOrg)===org:s.org===org&&s.data.me?.id===actor;
 h.modal(label[kind],form('<div class="form-grid">'+field('From','from','date',today().slice(0,7)+'-01','required')+field('To','to','date',today(),'required')+'</div>'+field('Employee ID or name','q','search','','maxlength="100"')+field('Department (exact)','department','text','')+select('Branch','branch_id',[['','All branches'],...branches.map(b=>[b.id,b.code+' · '+b.name])],'')+check(kind==='attendance'?'Include punch times (IN / OUT)':'Include scheduled shift times in cells','times',false)+select('Output','format',[['xlsx','Excel (.xlsx)'],['pdf','PDF'],['csv','CSV'],['preview','Preview']],'xlsx')+'<div id="register-progress" aria-live="polite"></div>','Generate report'),async v=>{
  const dates=registerDates(v.from,v.to),box=U.$('#register-progress');let rows=[],after='',result;box.textContent='Loading register…';
  do{if(!valid()||!box.isConnected)throw Error('Workspace changed');result=await rpc(h,org,'read',{kind,from:v.from,to:v.to,q:v.q,department:v.department,branch_id:v.branch_id,after});if(!valid()||!box.isConnected)throw Error('Workspace changed');rows.push(...result.rows);after=result.next||'';if(rows.length*dates.length>180000||v.format==='pdf'&&rows.length>1500)throw Error('Register is too large. Narrow the date or staff range; no partial file downloaded.');box.textContent=rows.length+' staff loaded';}while(after);
  const {headers,matrix,foot}=buildRegister(rows,result.holidays,kind,dates,v.times===true),head=result.company+' · '+label[kind],subtitle=result.code+' | '+v.from+' to '+v.to+' | IST',filename='INLIST_'+result.code+'_'+kind+'_register_'+v.from+'_'+v.to;
  if(v.format==='preview'){box.innerHTML='<div class="notice">'+E(head)+'<br>'+E(subtitle)+' · '+rows.length+' staff</div>'+table(headers,matrix.slice(0,100).map(row=>row.map(x=>E(x).replaceAll('\n','<br>'))))+'<p class="muted">'+foot.map(E).join('<br>')+'</p>';return false;}
  const exportRows=[[head],[subtitle],headers,...matrix,[],['Legend'],...foot.map(x=>[x])];
  if(v.format==='xlsx')xlsx(filename,exportRows,{matrix:true,dates:dates.length,times:v.times===true});
  else if(v.format==='csv')download(filename+'.csv','\ufeff'+csv(exportRows),'text/csv;charset=utf-8');
  else {const chunk=v.times===true?7:12,sections=[];for(let i=0;i<dates.length;i+=chunk)sections.push({headers:[...headers.slice(0,4),...headers.slice(4+i,4+i+chunk)],rows:matrix.map(row=>[...row.slice(0,4),...row.slice(4+i,4+i+chunk)]),subtitle:subtitle+' | '+dateLabel(dates[i])+' – '+dateLabel(dates[Math.min(dates.length-1,i+chunk-1)])});sections.push({headers:['Legend'],rows:foot.map(x=>[x]),subtitle});await pdfReport(filename,head,subtitle,headers,matrix,sections);}
  box.textContent='Report ready · '+rows.length+' staff';return false;
 });
}
export async function openRegisterPermission(s,h,org){
 if(s.data.regional)throw Error('Master Developer required');
 h.modal('Register report permissions',form(field('Search management account by name or employee ID','q','search','')+'<div id="register-permission-list"></div>','Search'),async v=>{
  const r=await rpc(h,org,'permissions',{q:v.q});const box=U.$('#register-permission-list');box.innerHTML=table(['Staff','Role','Attendance / Roster / Import','Action'],r.rows.map(m=>[E(m.employee_code+' · '+m.name),E(m.role),E(m.developer_matrix_reports.join(', ')||'OFF'),btn('Edit','register-permission-edit:'+org+':'+m.id)]));s.dataState.registerPermissions={org,rows:r.rows};return false;
 });
}
export function editRegisterPermission(s,h,org,id){
 const state=s.dataState.registerPermissions,m=state?.org===org&&state.rows.find(x=>x.id===id);if(!m||s.data.regional)throw Error('Select account first');
 h.modal('Register access · '+m.name,form(check('Attendance Register','attendance',m.developer_matrix_reports.includes('attendance'))+check('Roster Register','roster',m.developer_matrix_reports.includes('roster'))+check('Department roster template & import','department_roster',m.developer_matrix_reports.includes('department_roster'))+'<p class="muted">Existing company export and management scope still apply.</p>'+U.textarea('Audit reason','reason','','required minlength="3" maxlength="1000"'),'Save'),async v=>{await rpc(h,org,'save',{member_id:id,expected:m.developer_matrix_reports,department_roster_explicit:true,flags:['attendance','roster','department_roster'].filter(k=>v[k]===true),reason:v.reason});delete s.dataState.registerPermissions;});
}
