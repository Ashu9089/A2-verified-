import assert from 'node:assert/strict';
import {renderCalendar,handleCalendarAction,mobileCalendarEnabled} from '../calendar.js';
const employee={id:'emp',name:'QA Nurse',employee_code:'QA01',designation:'Staff Nurse',department:'Nursing',role:'employee',enabled:true};
let mobile=true;globalThis.matchMedia=()=>({matches:mobile});
const s={org:'qa',page:'roster',dataState:{},data:{org:{features:['attendance','roster'],calendar_features:['attendance','roster'],employee_calendar_features:['attendance','roster']},me:employee,members:[employee]}};
const roster={member_id:'emp',work_date:'2026-12-26',shift_name:'Morning Shift',start_at:'2026-12-26T08:00:00+05:30',end_at:'2026-12-26T14:00:00+05:30',published:true,shift_blocks:[{type:'morning',name:'Morning Shift',start_at:'2026-12-26T08:00:00+05:30',end_at:'2026-12-26T14:00:00+05:30',place:'ICU'}]};
const overnight={member_id:'emp',work_date:'2026-12-25',shift_name:'Night Shift',start_at:'2026-12-25T20:00:00+05:30',end_at:'2026-12-26T08:00:00+05:30',published:true,shift_blocks:[{type:'night',name:'Night Shift',start_at:'2026-12-25T20:00:00+05:30',end_at:'2026-12-26T08:00:00+05:30',place:'Ward'}]};
const punches=[{id:'p1',work_date:'2026-12-25',direction:'in',punch_at:'2026-12-25T20:00:00+05:30',source:'biometric'},{id:'p2',work_date:'2026-12-25',direction:'out',punch_at:'2026-12-26T08:00:00+05:30',source:'qr'}];
let redraws=0,modal;
const h={render:()=>redraws++,modal:(title,html)=>{modal={title,html}}},other={canEdit:()=>false,editRoster:()=>{}};
for(const kind of ['roster','attendance']){
  s.page=kind;renderCalendar(s,kind);const c=s.dataState.calendars[kind];
  c.month='2026-12';c.data={month:'2026-12',rosters:[roster,overnight],punches,holidays:[],leaves:[]};
  assert(mobileCalendarEnabled(s));let html=renderCalendar(s,kind);
  assert(html.includes('v91-calendar'));assert(html.indexOf('v91-grid')<html.indexOf('v91-selected-detail'));assert(html.indexOf('v91-selected-detail')<html.indexOf('Monthly Summary'));
  const day=kind==='roster'?'2026-12-26':'2026-12-25';
  await handleCalendarAction('cal-date:'+kind+':'+day,s,h,other);
  html=renderCalendar(s,kind);assert.equal(c.selectedDate,day);assert.equal(modal,undefined);assert.match(html,/aria-pressed="true"/);
  if(kind==='roster'){assert.match(html,/26 Dec · Saturday/);assert.match(html,/Morning Shift/);assert.match(html,/Duty place: ICU/);}
  else{assert.match(html,/25 Dec · Friday/);assert.match(html,/Night Shift/);assert.match(html,/\(\+1 day\)/);assert.match(html,/Biometric/i);assert.match(html,/QR/i);}
  await handleCalendarAction('cal-detail:'+kind+':'+day,s,h,other);assert(modal.html.includes(kind==='roster'?'ICU':'Paired attendance records'));modal=undefined;
  await handleCalendarAction('cal-view:'+kind+':list',s,h,other);assert.match(renderCalendar(s,kind),/v91-day-list/);
  await handleCalendarAction('cal-view:'+kind+':calendar',s,h,other);
  mobile=false;let desktop=renderCalendar(s,kind);assert.doesNotMatch(desktop,/v91-selected-detail|v91-calendar/);assert(desktop.indexOf('cal-summary')<desktop.indexOf('cal-grid'));await handleCalendarAction('cal-date:'+kind+':'+day,s,h,other);assert(modal);modal=undefined;mobile=true;
  await handleCalendarAction('cal-month:'+kind+':next',s,h,other);assert.equal(c.month,'2027-01');assert.equal(c.selectedDate,'');assert.equal(c.data,null);
}
console.log('PASS V91 mobile roster/attendance order, selected local duty date, overnight punches, list, desktop classic, next month reset.');
