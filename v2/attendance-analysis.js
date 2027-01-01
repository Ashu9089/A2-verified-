import * as U from './ui.js';
const {E,card,fmt}=U;
const ms=t=>Date.parse(t);
const minutes=(t,date)=>(ms(t)-ms(date+'T00:00:00+05:30'))/60000;
const valid=p=>p&&Number.isFinite(ms(p.punch_at));
function actualWorkMinutes(d){
 if(d.status!=='present'||d.machineReview||d.manualConflict||d.priorManualConflict)return null;
 let open=null,total=0;
 for(const p of d.punches){
  if(!valid(p)||p.needs_review)return null;
  if(p.direction==='in'){if(open!==null)return null;open=ms(p.punch_at);}
  else if(p.direction==='out'){const end=ms(p.punch_at);if(open===null||end<=open||end-open>36*3600000)return null;total+=(end-open)/60000;open=null;}
 }
 return open===null&&total>0?total:null;
}
export function attendanceAnalysis(days){
 let lateDays=0,lateTotal=0,arrivalDays=0,workDays=0,workTotal=0,reviewDays=0;
 const rows=days.map(d=>{
  const first=d.punches.find(p=>p.direction==='in'&&valid(p)),last=[...d.punches].reverse().find(p=>p.direction==='out'&&valid(p));
  const inMin=first?minutes(first.punch_at,d.date):null,outMin=last?minutes(last.punch_at,d.date):null;
  const starts=(d.shifts||[]).map(b=>ms(b.start_at)).filter(Number.isFinite);
  const rostered=d.roster?.published&&!d.roster.is_weekly_off&&!d.holidays?.length&&!d.leave&&starts.length;
  let late=null;
  if(rostered&&first&&!first.needs_review&&!d.machineReview&&!d.manualConflict&&!d.priorManualConflict){
   late=Math.max(0,(ms(first.punch_at)-Math.min(...starts))/60000);arrivalDays++;lateTotal+=late;if(late>0)lateDays++;
  }
  const duty=actualWorkMinutes(d);if(duty!==null){workDays++;workTotal+=duty;}
  const review=Boolean(d.machineReview||d.manualConflict||d.priorManualConflict||d.status==='missed'||(d.status==='present'&&duty===null));
  if(review)reviewDays++;
  return {date:d.date,status:d.status,inMin,outMin,first:first?.punch_at,last:last?.punch_at,firstCalculated:first?.source==='continuous_boundary',lastCalculated:last?.source==='continuous_boundary',late,duty,review};
 });
 return {rows,lateDays,lateTotal,arrivalDays,workDays,workTotal,reviewDays,avgLate:arrivalDays?lateTotal/arrivalDays:null,avgLateOnly:lateDays?lateTotal/lateDays:null,avgDuty:workDays?workTotal/workDays:null};
}
const decimal=n=>n===null?'—':n.toFixed(1);
const hours=n=>n===null?'—':(n/60).toFixed(2)+' h';
export function punchGraph(rows){
 const pts=rows.flatMap(r=>[r.inMin,r.outMin]).filter(Number.isFinite);
 if(!pts.length)return '<div class="empty">No recorded punches for the selected month.</div>';
 const low=Math.min(0,Math.floor(Math.min(...pts)/360)*360),high=Math.max(1440,Math.ceil(Math.max(...pts)/360)*360);
 const W=Math.max(790,rows.length*28+75),H=285,left=60,right=W-20,top=16,bottom=H-42;
 const x=i=>left+i*(right-left)/Math.max(1,rows.length-1),y=v=>bottom-(v-low)*(bottom-top)/(high-low);
 const axis=m=>{let h=((m/60)%24+24)%24,day=Math.floor(m/1440);return (String(h).padStart(2,'0')+':00')+(day>0?' +'+day:day<0?' '+day:'')};
 let svg='<svg viewBox="0 0 '+W+' '+H+'" width="'+W+'" height="'+H+'" role="img" aria-label="Monthly punch in and punch out, date by IST clock time">';
 for(let m=low;m<=high;m+=360){svg+='<line x1="'+left+'" x2="'+right+'" y1="'+y(m)+'" y2="'+y(m)+'" stroke="#94a3b8" stroke-opacity=".35"/><text x="'+(left-6)+'" y="'+(y(m)+4)+'" text-anchor="end" class="attendance-chart-label">'+E(axis(m))+'</text>';}
 rows.forEach((r,i)=>{svg+='<text x="'+x(i)+'" y="'+(bottom+18)+'" text-anchor="middle" class="attendance-chart-label">'+Number(r.date.slice(-2))+'</text>';});
 for(const [field,stamp,color,label] of [['inMin','first','#0d9488','IN'],['outMin','last','#f59e0b','OUT']]){
  rows.forEach((r,i)=>{const v=r[field];if(!Number.isFinite(v))return;const prev=rows[i-1];if(i&&Number.isFinite(prev[field])&&!r.review&&!prev.review)svg+='<line x1="'+x(i-1)+'" y1="'+y(prev[field])+'" x2="'+x(i)+'" y2="'+y(v)+'" stroke="'+color+'" stroke-width="2" stroke-opacity=".75"/>';svg+='<circle cx="'+x(i)+'" cy="'+y(v)+'" r="4" stroke="'+color+'" stroke-width="2" fill="'+(r.review?'white':color)+'"><title>'+E(r.date+' · '+label+' '+fmt(r[stamp])+(r[stamp+'Calculated']?' · Calculated roster boundary (not a scan)':'')+(r.review?' · Review':''))+'</title></circle>';});
 }
 return '<div class="attendance-chart" tabindex="0">'+svg+'</svg></div><p class="muted small">🟢 IN · 🟠 OUT · +1 = next calendar day (night duty). Gaps = missing punch, outlined points = review. Approved continuous duty boundaries are calculated, not machine scans. Use calendar date details for exact timestamps.</p>';
}
export function ownerAttendanceAnalysis(days,memberName,month){
 const a=attendanceAnalysis(days);
 const stats=[['No. of days arrived late',a.lateDays],['Average minutes late per scheduled arrival day',decimal(a.avgLate)],['Average total duty hours per completed day',hours(a.avgDuty)],['Average minutes on late days only',decimal(a.avgLateOnly)]];
 return card('Attendance analysis · '+memberName+' · '+month,'<div class="attendance-analysis-grid">'+stats.map(([label,value])=>'<div class="attendance-analysis-metric"><small>'+E(label)+'</small><strong>'+E(value)+'</strong></div>').join('')+'</div><p class="muted small">Late = actual minutes after published scheduled start (not payroll grace). Average late includes punctual arrivals as zero: '+a.arrivalDays+' scheduled arrival days. Duty hours sum valid IN–OUT pairs excluding breaks: '+a.workDays+' completed days. '+a.reviewDays+' day(s) need review; incomplete or conflicting pairs are excluded from duty averages.</p>')+card('Monthly Punch IN / OUT graph',punchGraph(a.rows));
}
