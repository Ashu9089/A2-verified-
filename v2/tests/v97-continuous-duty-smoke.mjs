import assert from 'node:assert/strict';
import {openContinuousDutyReview,continuousDutyPreviewHtml,isCalculatedBoundary} from '../continuous-duty.js';
import {classifyMonth,renderCalendar,handleCalendarAction} from '../calendar.js';
import {punchSourceLabel} from '../owner-qr.js';
import {attendanceAnalysis,punchGraph} from '../attendance-analysis.js';
const d='2026-12-31',next='2027-01-01';
const cand={first_date:d,first_at:d+'T20:14:10+05:30',boundary:next+'T08:00:00+05:30',last_at:next+'T14:00:00+05:30',fingerprint:'hash'};
const review={candidate:cand,first_date:d,approved:false,can_approve:true};
assert.match(continuousDutyPreviewHtml(review),/not a machine scan/);
let modal,calls=[],saved=0,valid=true;
const h={api:{rpc:async(name,args)=>{calls.push({name,args});return args.p_action==='preview'?review:{ok:true};}},modal:(title,html,cb)=>modal={title,html,cb}};
await openContinuousDutyReview(h,{org:'o',member:'m',date:next,stillValid:()=>valid,afterSave:()=>saved++});
assert.match(modal.title,/Confirm continuous duty/);assert.match(modal.html,/verified the staff worked continuously/);
await assert.rejects(()=>modal.cb({confirmed:false,reason:'verified'}),/Confirm/);
await modal.cb({confirmed:true,reason:'verified'});
assert.equal(saved,1);assert.equal(calls[1].args.p_data.date,d);assert.equal(calls[1].args.p_data.fingerprint,'hash');
valid=false;await assert.rejects(()=>modal.cb({confirmed:true,reason:'verified'}),/workspace changed/);valid=true;
review.approved=true;review.approval_id='approved';
await openContinuousDutyReview(h,{org:'o',member:'m',date:d,stillValid:()=>valid,afterSave:()=>saved++});
assert.match(modal.html,/Revoke approval/);await modal.cb({confirmed:true,reason:'wrong'});
assert.equal(calls.at(-1).args.p_action,'revoke');
const prior={work_date:d,member_id:'m',published:true,is_weekly_off:false,shift_name:'Night',start_at:d+'T20:00:00+05:30',end_at:cand.boundary,shift_blocks:[]};
const current={work_date:next,member_id:'m',published:true,is_weekly_off:false,shift_name:'Morning',start_at:cand.boundary,end_at:cand.last_at,shift_blocks:[]};
const punches=[
 {id:'p1',work_date:d,punch_at:cand.first_at,source:'biometric',direction:'in',scan_count:1},
 {id:'b1',work_date:d,punch_at:cand.boundary,source:'continuous_boundary',direction:'out',scan_count:0},
 {id:'b2',work_date:next,punch_at:cand.boundary,source:'continuous_boundary',direction:'in',scan_count:0},
 {id:'p2',work_date:next,punch_at:cand.last_at,source:'biometric',direction:'out',scan_count:1}
];
assert(isCalculatedBoundary(punches[1]));assert.match(punchSourceLabel('continuous_boundary'),/not a scan/);
const data={month:'2027-01',rosters:[prior,current],punches,holidays:[],leaves:[]};
const days=classifyMonth(data,'attendance',new Date('2027-01-02T00:00Z'));
assert.equal(days[0].status,'present');assert.equal(attendanceAnalysis(days).rows[0].duty,360);
assert.match(punchGraph(attendanceAnalysis(days).rows),/Calculated roster boundary/);
let mobile=true;globalThis.matchMedia=()=>({matches:mobile});
const emp={id:'m',name:'QA staff',employee_code:'QA1',department:'QA',designation:'Nurse',role:'employee',enabled:true};
const s={org:'o',page:'attendance',dataState:{},data:{org:{features:['attendance','roster'],calendar_features:['attendance','roster'],employee_calendar_features:['attendance','roster']},me:emp,members:[emp]}};
renderCalendar(s,'attendance');const c=s.dataState.calendars.attendance;c.month='2027-01';c.selectedDate=next;c.data=data;
assert.match(renderCalendar(s,'attendance'),/Calculated IN/);assert.match(renderCalendar(s,'attendance'),/not a biometric punch/);
mobile=false;await handleCalendarAction('cal-date:attendance:'+next,s,h,{canEdit:()=>false});
assert.match(modal.html,/Calculated start/);assert.match(modal.html,/0 scans/);assert.doesNotMatch(modal.html,/Review continuous duty/);
const boss={id:'owner',name:'QA owner',employee_code:'OWN',role:'owner',enabled:true};
const bossState={org:'o',page:'attendance',dataState:{},data:{...s.data,me:boss,members:[boss,emp]}};
renderCalendar(bossState,'attendance');const bc=bossState.dataState.calendars.attendance;bc.month='2027-01';bc.member='m';bc.data=data;
await handleCalendarAction('cal-date:attendance:'+next,bossState,h,{canEdit:()=>true});
assert.match(modal.html,/Review continuous duty/);
review.approved=false;
await handleCalendarAction('cal-continuous:attendance:'+next,bossState,h,{canEdit:()=>true});
assert.match(modal.title,/Confirm continuous duty/);
await assert.rejects(()=>handleCalendarAction('cal-continuous:attendance:'+next,s,h,{canEdit:()=>true}),/permission/);
console.log('PASS V97 continuous approval preview, stale workspace and consent guards, revocation, approved allocation label and graph, employee no approve button.');
