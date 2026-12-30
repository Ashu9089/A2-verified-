import * as U from './ui.js';
const {E,btn,field,form,card,table,check,textarea,fmt,today,pill}=U;
const rpc=(h,org,action,data={})=>h.api.rpc('dashboard_history',{p_org:org,p_action:action,p_data:data});
const kinds=[
 ['active','Active staff','♙'],['inactive','Inactive / suspended','×'],['checked_in','Punch IN','↳'],
 ['checked_out','Punch OUT','↲'],['leave','Approved leave','▤'],['late','Late arrivals','◷']
];
const labels=Object.fromEntries(kinds.map(([k,l])=>[k,l]));
const punchKind=k=>k==='checked_in'||k==='checked_out';
const statusKind=k=>k==='active'||k==='inactive';
const safeDate=d=>/^\d{4}-\d{2}-\d{2}$/.test(d||'')&&d>='2000-01-01'&&d<=today()&&!Number.isNaN(Date.parse(d+'T00:00:00Z'))&&new Date(Date.parse(d+'T00:00:00Z')).toISOString().slice(0,10)===d;
const clock=new Intl.DateTimeFormat('en-IN',{timeZone:'Asia/Kolkata',hour:'2-digit',minute:'2-digit',second:'2-digit',hour12:true});
const actual=t=>t?clock.format(new Date(t)):'—';
const matches=(s,st)=>s.org===st.org&&s.data?.me?.role==='owner'&&s.data.me.id===st.actor&&s.data?.overview?.history_enabled===true;
const state=s=>s.dataState.dashboardHistory;
function stFor(s){let st=state(s);if(!st||!matches(s,st)){st={org:s.org,actor:s.data.me.id,date:today(),summary:null};s.dataState.dashboardHistory=st;}return st}
export function dashboardHistoryCard(s){
 if(s.data?.me?.role!=='owner'||s.data?.overview?.history_enabled!==true)return '';
 const st=stFor(s),v=st.summary;
 const cards=v?kinds.filter(([k])=>v.allowed.includes(k)).map(([k,l,i])=>{
  const known=!(statusKind(k)&&!v.status_known);
  return '<button type="button" class="card quarter metric dashboard-metric" data-act="dashboard-history-list:'+E(k)+'" '+(known?'':'disabled')+'><span class="metric-label">'+E(l)+'</span><span class="metric-icon">'+E(i)+'</span><strong>'+E(known?v[k]??0:'—')+'</strong><span class="muted small">'+(known?'View staff ›':'Not recorded')+'</span></button>';
 }).join(''):'';
 return card('Date-wise dashboard','<div class="notice">Choose a past date (IST). Live dashboard cards above stay current. Historical punches include retained records of former staff.</div>'+
 '<div class="row wrap"><label>Attendance date<input id="dashboard-history-date" type="date" value="'+E(st.date)+'" min="2000-01-01" max="'+E(today())+'"></label>'+btn('View date','dashboard-history-load','primary')+'</div>'+
 (st.loading?'<p class="muted" role="status">Loading selected date…</p>':'')+
 (st.error?'<div class="notice warning">'+E(st.error)+'</div>':'')+
 (v?'<h3>'+E(v.date)+' · date-wise records</h3><div class="grid">'+cards+'</div><p class="muted small">'+
 (v.status_known?'Staff account status as of '+E(fmt(v.as_of))+'.':'Past Active/Inactive status was not recorded. Reliable account status history starts '+E(fmt(v.status_since))+'.')+
 ' Punch IN/OUT are actual calendar-date timestamps; morning OUT from an overnight shift appears on its actual date. Leave is currently approved for that date. Late uses the saved roster and current grace. Names and departments reflect saved staff profiles.</p>':''));
}
function historyTable(k,rows){
 const heads=['Employee','Department','Branch'];
 const base=r=>[E(r.employee_code)+'<br><strong>'+E(r.name)+'</strong>',E(r.department||'—'),E(r.branch||'—')];
 if(statusKind(k))return table([...heads,'Designation','Account status'],rows.map(r=>[...base(r),E(r.designation||'—'),pill(r.status)]),'No matching staff.');
 if(punchKind(k)){const key=k==='checked_in'?'punch_in':'punch_out';return table([...heads,k==='checked_in'?'First IN (IST)':'Last OUT (IST)','Review'],rows.map(r=>[...base(r),E(actual(r[key])),r.review?pill('review'):'—']),'No matching punches.');}
 if(k==='leave')return table([...heads,'Leave type','From','Through'],rows.map(r=>[...base(r),E(r.leave_type),E(r.leave_from),E(r.leave_to)]),'No approved leave.');
 return table([...heads,'Scheduled start','Actual IN','Late','Grace','Review'],rows.map(r=>[...base(r),E(fmt(r.shift_start))+'<br>'+E(r.shift_name),E(actual(r.punch_in)),E(r.late_minutes)+' min',E(r.late_grace)+' min',r.review?pill('review'):'—']),'No matching late arrivals.');
}
function listValid(s,st){return matches(s,st)&&s.dataState.dashboardHistoryList===st&&Boolean(U.$('#dashboard-history-list'))&&Boolean(U.$('#dialog')?.open)}
async function loadRows(s,h,st){
 if(!listValid(s,st))return;
 const target=U.$('#dashboard-history-list'),token=Symbol();st.token=token;st.ready=false;target.innerHTML='<p role="status">Loading staff…</p>';
 try{
  const res=await rpc(h,st.org,'list',{date:st.date,kind:st.kind,q:st.q,after:st.after});
  if(!listValid(s,st)||st.token!==token)return;
  st.next=res.next;st.ready=true;st.exportAllowed=res.export_allowed===true;
  const exports=punchKind(st.kind)&&st.exportAllowed?'<div class="row wrap">'+btn('Download Excel (.xlsx)','dashboard-history-export:xlsx','primary')+btn('Download PDF','dashboard-history-export:pdf')+'</div><p class="muted small">Download includes all matching employees, not just this page.</p>':'';
  target.innerHTML=exports+'<div id="dashboard-history-progress" aria-live="polite"></div>'+historyTable(st.kind,res.rows||[])+'<div class="row wrap"><small>Page '+(st.previous.length+1)+'</small>'+(st.previous.length?btn('Previous','dashboard-history-page:prev'):'')+(st.next?btn('Next','dashboard-history-page:next'):'')+btn('Refresh','dashboard-history-page:refresh')+'</div>';
 }catch(e){if(listValid(s,st)&&st.token===token){st.ready=true;target.innerHTML='<div class="notice warning">'+E(e.message)+'</div>'}}
}
export function historyExportRows(kind,date,rows){
 const key=kind==='checked_in'?'punch_in':'punch_out',direction=kind==='checked_in'?'First Punch IN':'Last Punch OUT';
 return {headers:['Employee ID','Name','Department','Designation','Branch','Actual Date (IST)',direction+' (IST)','Review'],rows:rows.map(r=>[r.employee_code,r.name,r.department||'',r.designation||'',r.branch||'',date,actual(r[key]),r.review?'Review':''])};
}
async function exportRows(s,h,st,format){
 if(!listValid(s,st)||!st.ready||st.exporting||!st.exportAllowed||!punchKind(st.kind)||!['xlsx','pdf'].includes(format))throw Error('Report download permission required');
 const limit=format==='pdf'?1500:50000,progress=U.$('#dashboard-history-progress'),q=st.q;let rows=[],after='';
 st.exporting=true;
 try{
  do{
   if(!listValid(s,st)||q!==st.q)throw Error('Search changed; restart download');
   if(progress)progress.textContent='Preparing report… '+rows.length+' rows';
   const res=await rpc(h,st.org,'export',{kind:st.kind,date:st.date,q,after});
   if(!listValid(s,st)||q!==st.q||res.export_allowed!==true)throw Error('Report access changed');
   rows.push(...(res.rows||[]));if(rows.length>limit)throw Error('Too many rows; narrow your staff search or use Excel');
   if(res.next===after&&res.next)throw Error('Unable to page report');after=res.next||'';
  }while(after);
  const data=historyExportRows(st.kind,st.date,rows),filename='INLIST_'+(st.kind==='checked_in'?'Punch_IN':'Punch_OUT')+'_'+st.date;
  if(format==='xlsx')U.xlsx(filename,[data.headers,...data.rows]);else await U.pdfReport(filename,s.data.org.name+' · '+labels[st.kind],st.date+' | IST | '+rows.length+' staff',data.headers,data.rows);
  if(progress)progress.textContent='Report downloaded · '+rows.length+' rows';
 }finally{st.exporting=false;}
}
export async function dashboardHistoryAction(act,s,h){
 const [cmd,arg]=act.split(':');
 if(cmd==='dev-dashboard-history'){
  if(s.org!==null||s.data?.regional)throw Error('Master Developer required');
  const p=await rpc(h,arg,'developer_get');
  h.modal('Date-wise dashboard permission · '+p.company,form('<div class="notice">OFF hides the new date-wise dashboard and blocks its API. Live dashboard remains available. Excel/PDF additionally requires existing Report export permission.</div>'+check('Allow Owner date-wise dashboard and eligible downloads','enabled',p.enabled)+textarea('Audit reason','reason','','required minlength="3" maxlength="1000"'),'Save permission'),async v=>rpc(h,arg,'developer_save',{enabled:!!v.enabled,expected:p.enabled,reason:v.reason}));return true;
 }
 if(!['dashboard-history-load','dashboard-history-list','dashboard-history-page','dashboard-history-export'].includes(cmd))return false;
 if(s.data?.me?.role!=='owner'||s.data?.overview?.history_enabled!==true||!s.org)throw Error('Date-wise dashboard disabled by Developer');
 if(cmd==='dashboard-history-load'){
  const st=stFor(s),d=U.$('#dashboard-history-date')?.value;if(!safeDate(d))throw Error('Choose a valid date up to today');
  const token=Symbol();st.date=d;st.summary=null;st.error=null;st.loading=true;st.token=token;h.render();
  try{const res=await rpc(h,s.org,'summary',{date:d});if(matches(s,st)&&state(s)===st&&st.token===token)st.summary=res;}
  catch(e){if(matches(s,st)&&state(s)===st&&st.token===token)st.error=e.message;}
  finally{if(matches(s,st)&&state(s)===st&&st.token===token){st.loading=false;if(s.page==='dashboard')h.render();}}
  return true;
 }
 if(cmd==='dashboard-history-list'){
  const sh=state(s);if(!sh||!matches(s,sh)||!sh.summary?.allowed?.includes(arg)||statusKind(arg)&&!sh.summary.status_known)throw Error('Historical card access denied');
  const st={org:sh.org,actor:sh.actor,date:sh.date,kind:arg,q:'',after:'',previous:[],next:null,ready:false};s.dataState.dashboardHistoryList=st;
  h.modal(labels[arg]+' · '+st.date,form('<div class="notice">Selected date '+E(st.date)+' (IST). '+(statusKind(arg)?'Account status at the end of the date, or now if today.':punchKind(arg)?'Actual recorded calendar date; corrected/inferred directions follow attendance normalization.':'Calculated from saved records.')+'</div>'+field('Search employee name, ID or department','q','search','','maxlength="100"')+'<div id="dashboard-history-list"></div>','Search'),async v=>{
   if(!listValid(s,st)||st.exporting)return false;st.q=String(v.q||'').trim();st.after='';st.previous=[];await loadRows(s,h,st);return false;});
  await loadRows(s,h,st);return true;
 }
 const st=s.dataState.dashboardHistoryList;if(!st||!listValid(s,st))throw Error('Open a date-wise staff list first');
 if(cmd==='dashboard-history-export'){await exportRows(s,h,st,arg);return true;}
 if(st.exporting||!st.ready)return true;
 if(arg==='next'&&st.next){st.previous.push(st.after);st.after=st.next;}else if(arg==='prev'&&st.previous.length)st.after=st.previous.pop();
 await loadRows(s,h,st);return true;
}
