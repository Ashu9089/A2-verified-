import assert from 'node:assert/strict';
import {classifyMonth,handleCalendarAction} from '../calendar.js';
import {correctionDefaults} from '../missed-punch.js';
const at=(d,t)=>d+'T'+t+':00+05:30';
const r=(d,start,endDate,end,name='Night')=>({id:d,work_date:d,start_at:at(d,start),end_at:at(endDate,end),published:true,is_weekly_off:false,shift_name:name});
let seq=0;
const p=(d,t,direction,source='biometric',work_date)=>({id:String(++seq),punch_at:at(d,t),direction,source,...(work_date?{work_date}:{})});
const n22=r('2026-12-22','20:00','2026-12-23','08:00'),n23=r('2026-12-23','20:00','2026-12-24','08:00');
const in22=p('2026-12-22','20:00','in'),out22=p('2026-12-23','08:00','out'),in23=p('2026-12-23','20:00','in'),out23=p('2026-12-24','08:00','out');
const data=(rosters,punches,month='2026-12')=>({month,rosters,punches,leaves:[],holidays:[]});
const get=(fixture,day,now='2026-12-26T12:00:00+05:30')=>classifyMonth(fixture,'attendance',new Date(now)).find(d=>d.date===day);
let fixture=data([n22,n23],[out23,in23,out22,in22]); // out of order: raw timestamp sorting is deterministic
assert.equal(get(fixture,n22.work_date).status,'present');
assert.deepEqual(get(fixture,n22.work_date).punches.map(x=>x.id),[in22.id,out22.id]);
assert.equal(get(fixture,n23.work_date).status,'present');
assert.deepEqual(get(fixture,n23.work_date).punches.map(x=>x.id),[in23.id,out23.id]);
fixture=data([n22,n23],[out22,in23]);
assert.equal(get(fixture,n22.work_date).status,'missed');
assert.equal(get(fixture,n23.work_date).status,'missed');
assert.equal(get(fixture,n23.work_date,'2026-12-23T22:00:00+05:30').status,'progress');
assert.equal(get(fixture,n23.work_date,'2026-12-24T09:00:00+05:30').status,'progress');
assert.equal(get(fixture,n23.work_date,'2026-12-24T10:01:00+05:30').status,'missed');
const morning=r('2026-12-23','08:00','2026-12-23','14:00','Morning');
fixture=data([n22,morning],[in22,out22,p('2026-12-23','07:55','in'),p('2026-12-23','14:00','out')]);
assert.equal(get(fixture,n22.work_date).status,'present');
assert.equal(get(fixture,morning.work_date).status,'present');
assert.equal(get(fixture,morning.work_date).punches.length,2);
fixture=data([n22,morning],[in22,p('2026-12-23','09:00','out'),p('2026-12-23','08:00','in'),p('2026-12-23','12:00','out')]);
assert.equal(get(fixture,n22.work_date).status,'present'); // late night OUT
assert.equal(get(fixture,morning.work_date).status,'present'); // early morning OUT closer to its own shift end
const off={...morning,is_weekly_off:true};
fixture=data([n22,off],[in22,out22]);
assert.equal(get(fixture,n22.work_date).status,'present');
assert.equal(get(fixture,morning.work_date).status,'off');
fixture=data([{...n22,published:false},n23],[in22,out22,in23,out23]);
assert.equal(get(fixture,n22.work_date).status,'missed'); // draft is not a schedule
assert.equal(get(fixture,n23.work_date).status,'missed'); // prior OUT is not fabricated into a valid pair
const m31=r('2026-12-31','20:00','2027-01-01','08:00'),j1=r('2027-01-01','20:00','2027-01-02','08:00');
const cross=[p('2026-12-31','20:00','in'),p('2027-01-01','08:00','out'),p('2027-01-01','20:00','in'),p('2027-01-02','08:00','out')];
assert.equal(get(data([m31,j1],cross),'2026-12-31','2027-01-03T12:00:00+05:30').status,'present');
assert.equal(get(data([m31,j1],cross,'2027-01'),'2027-01-01','2027-01-03T12:00:00+05:30').status,'present');
fixture=data([n22,n23],[in22,p('2026-12-23','08:00','out','manual',n22.work_date),in23,out23]);
assert.equal(get(fixture,n22.work_date).corrected,true);
assert.equal(get(fixture,n22.work_date).status,'present');
const s={org:'QA',page:'attendance',dataState:{calendarOrg:'QA',calendars:{attendance:{month:'2026-12',view:'calendar',member:'m',data:fixture}}},data:{me:{id:'m',role:'employee'},org:{features:['attendance'],calendar_features:['attendance'],employee_calendar_features:['attendance']},members:[{id:'m',name:'Test staff',role:'employee',enabled:true}]}};
let modal;
await handleCalendarAction('cal-date:attendance:2026-12-22',s,{modal:(title,html)=>modal={title,html}},{canEdit:()=>false});
assert.match(modal.html,/Duty date: 2026-12-22/);
assert.match(modal.html,/Night/);
assert.match(modal.html,/Overnight punch times below show their actual dates/);
const cal=s.dataState.calendars.attendance;
cal.data=data([n22,n23],[]);
await handleCalendarAction('cal-date:attendance:2026-12-22',s,{modal:(title,html)=>modal={title,html}},{canEdit:()=>false});
assert.doesNotMatch(modal.html,/Request missed punch/);
cal.data=data([n22,n23],[in22]);
await handleCalendarAction('cal-date:attendance:2026-12-22',s,{modal:(title,html)=>modal={title,html}},{canEdit:()=>false});
assert.match(modal.html,/Request missed punch/);

const suggested=correctionDefaults({date:'2026-12-22',direction:'out',suggested_at:'2026-12-23T08:00:00+05:30'});
assert.deepEqual(suggested,{direction:'out',time:'08:00',offset:'1'});
assert.deepEqual(correctionDefaults({date:'2026-12-23',direction:'in',suggested_at:'2026-12-23T08:00:00+05:30'}),{direction:'in',time:'08:00',offset:'0'});
assert.deepEqual(correctionDefaults({date:'2026-12-23'}),{direction:'',time:'',offset:'0'});
console.log('PASS: two night duties, actual missing punches, shift transition, late OUT, weekly off, draft, month boundary, correction and attendance detail');
