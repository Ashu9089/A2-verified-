import assert from 'node:assert/strict';
import {renderCalendar,handleCalendarAction,ensureCalendar,adjacentCalendarMonth} from '../calendar.js';
import {today} from '../ui.js';
const now=today().slice(0,7);
const employee={id:'emp',employee_code:'D001',name:'Demo Staff',role:'employee',department:'Nursing',enabled:true};
const s={org:'org',page:'attendance',dataState:{},data:{me:employee,members:[employee],org:{features:['attendance','roster'],calendar_features:['attendance','roster'],employee_calendar_features:['attendance','roster']}}};
let renders=0;const calls=[],pending=[];
const h={render:()=>{renders++},modal:(title,html,callback)=>{h.lastModal={title,html,callback}},api:{action:(action,org,p)=>{calls.push({action,org,...p});return new Promise(resolve=>pending.push({p,resolve}))}}};
const other={canEdit:()=>false,editRoster:()=>{}};
const act=(kind,action)=>handleCalendarAction('cal-month:'+kind+':'+action,s,h,other);
const html=kind=>renderCalendar(s,kind);
const result=month=>({month,rosters:[],punches:[],holidays:[],leaves:[]});
assert.equal(adjacentCalendarMonth('2026-12',1),'2027-01');assert.equal(adjacentCalendarMonth('2027-01',-1),'2026-12');assert.equal(adjacentCalendarMonth('2000-01',-1),null);assert.equal(adjacentCalendarMonth('2100-01',1),null);
for(const kind of ['attendance','roster']){
 const original=html(kind);assert.match(original,new RegExp('cal-month:'+kind+':prev'));assert.match(original,new RegExp('cal-month:'+kind+':next'));assert.doesNotMatch(original,/Return to current month/);
 await act(kind,'prev');const state=s.dataState.calendars[kind];assert.equal(state.month,adjacentCalendarMonth(now,-1));assert.match(html(kind),/Return to current month/);assert.match(html(kind),/Loading monthly records/);
 s.page=kind;const older=ensureCalendar(s,h.api,h.render);assert.equal(calls.at(-1).month,state.month);
 await act(kind,'next');assert.equal(state.month,now);assert.doesNotMatch(html(kind),/Return to current month/);
 const current=ensureCalendar(s,h.api,h.render);assert.equal(calls.at(-1).month,now);
 pending.at(-1).resolve(result(now));await current;
 pending.at(-2).resolve(result(adjacentCalendarMonth(now,-1)));await older;assert.equal(state.data.month,now);
 const loaded=html(kind);assert.doesNotMatch(loaded,/Multiple scans in a two-minute burst|Shift counts are per day|cal-note/);assert.match(loaded,/Select any date for details/);
 await act(kind,'next');assert.equal(state.month,adjacentCalendarMonth(now,1));assert.match(html(kind),/Return to current month/);
 await act(kind,'reset');assert.equal(state.month,now);assert.doesNotMatch(html(kind),/Return to current month/);
 await handleCalendarAction('cal-month-picker:'+kind,s,h,other);assert.match(h.lastModal.html,/type="month"/);
}
assert.equal(s.dataState.calendars.attendance.month,now);assert.equal(s.dataState.calendars.roster.month,now);
console.log('V77 arrows, cross-year navigation, reset visibility, independent state, stale-request protection and clean calendar passed');
