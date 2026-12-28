import assert from 'node:assert/strict';
import {attendanceAnalysis,ownerAttendanceAnalysis,punchGraph} from '../attendance-analysis.js';
import {departmentOverview} from '../dashboard.js';
const p=(direction,punch_at)=>({direction,punch_at});
const duty=(date,start,end,punches,status='present',extra={})=>({date,roster:{published:true,is_weekly_off:false},shifts:[{start_at:start,end_at:end}],punches,status,holidays:[],...extra});
const days=[
 duty('2026-12-01','2026-12-01T08:00:00+05:30','2026-12-01T18:00:00+05:30',[p('in','2026-12-01T08:15:00+05:30'),p('out','2026-12-01T12:00:00+05:30'),p('in','2026-12-01T13:00:00+05:30'),p('out','2026-12-01T18:00:00+05:30')]),
 duty('2026-12-02','2026-12-02T20:00:00+05:30','2026-12-03T08:00:00+05:30',[p('in','2026-12-02T20:00:00+05:30'),p('out','2026-12-03T08:00:00+05:30')]),
 duty('2026-12-03','2026-12-03T08:00:00+05:30','2026-12-03T14:00:00+05:30',[p('in','2026-12-03T08:15:00+05:30')],'missed'),
 duty('2026-12-04','2026-12-04T08:00:00+05:30','2026-12-04T14:00:00+05:30',[p('in','2026-12-04T08:30:00+05:30'),p('out','2026-12-04T14:00:00+05:30')],'present',{machineReview:true}),
 {date:'2026-12-05',punches:[],status:'off',holidays:[]}
];
const a=attendanceAnalysis(days);assert.equal(a.lateDays,2);assert.equal(a.arrivalDays,3);assert.equal(a.avgLate,10);assert.equal(a.avgLateOnly,15);assert.equal(a.workDays,2);assert.equal(a.workTotal,525+720);assert.equal(a.rows[1].outMin,1920);assert.equal(a.reviewDays,2);
assert.match(punchGraph(a.rows),/06:00 \+1/);assert.match(ownerAttendanceAnalysis(days,'QA <Nurse>','2026-12'),/QA &lt;Nurse&gt;/);
assert.match(departmentOverview({departments:[{department:'Nursing',active:10,inactive:1,scheduled_now:3,scheduled_today:8,places:[{place:'ICU',scheduled_now:2,scheduled_today:4},{place:'GW',scheduled_now:1,scheduled_today:4}]}]}),/ICU/);
assert.equal(departmentOverview({departments:null}),'');
console.log('PASS: late averaging, break-adjusted hours, overnight next-day graph, missing/review handling, department/place labels');
