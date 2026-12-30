import assert from 'node:assert/strict';
import {rosterRangeDates,rosterTargetBatches,rosterBatchEditor} from '../calendar.js';
import {renderScreen} from '../modules.js';
assert.deepEqual(rosterRangeDates('month','2027-01'),['2027-01-01','2027-01-31']);
assert.deepEqual(rosterRangeDates('month','2028-02'),['2028-02-01','2028-02-29']);
assert.deepEqual(rosterRangeDates('single',null,'2027-01-07'),['2027-01-07','2027-01-07']);
assert.deepEqual(rosterRangeDates('range',null,'2027-01-25','2027-02-24'),['2027-01-25','2027-02-24']);
assert.deepEqual(rosterRangeDates('range',null,'2027-01-01','2027-01-09'),['2027-01-01','2027-01-09']);
assert.deepEqual(rosterRangeDates('range',null,'2026-12-29','2027-01-09'),['2026-12-29','2027-01-09']);
assert.throws(()=>rosterRangeDates('range',null,'0027-01-01','0027-01-09'),/four-digit year/);
assert.throws(()=>rosterRangeDates('range',null,'2027-01-09','2027-01-01'),/on or after/);
assert.throws(()=>rosterRangeDates('range',null,'2027-01-01','2027-02-01'),/31/);
assert.throws(()=>rosterRangeDates('single',null,'2027-02-30'),/valid/);
const ids=Array.from({length:120},(_,i)=>'emp'+i);
assert.equal(rosterTargetBatches(ids).length,24);assert.deepEqual(rosterTargetBatches(ids).flat(),ids);
let modals=[], calls=[], refreshed=0;const elements={};
const node=id=>elements[id]??={value:id==='[name="mode"]'?'month':'',style:{},hidden:false,textContent:'',events:{},addEventListener(type,cb){this.events[type]=cb},querySelector(){return node(id+' input')},dispatch(type){this.events[type]?.()}};
globalThis.document={querySelector:node};
const s={org:'qa-org',dataState:{calendars:{roster:{month:'2027-01'}}}};
node('#roster-batch-month input').value='2027-01';
node('#roster-batch-from input').value='2027-01-01';
node('#roster-batch-through input').value='2027-01-01';
const targets=ids.map((id,i)=>({id,employee_code:'QA'+String(i).padStart(3,'0'),name:'Sample '+i}));
const h={api:{rpc:async (n,b)=>{assert.equal(n,'roster_batch');assert.equal(b.p_org,'qa-org');calls.push(b);if(b.p_action==='targets')return {rows:targets,next:null};return {saved:b.p_data.member_ids.length*((Date.parse(b.p_data.through)-Date.parse(b.p_data.from))/86400000+1),skipped:0,notified:b.p_data.member_ids.length};}},modal:(title,html,cb)=>modals.push({title,html,cb}),reload:async()=>{refreshed++}};
await rosterBatchEditor(s,h,{advanced:true});assert.match(modals[0].html,/All eligible active staff \(120\)/);assert.match(modals[0].html,/All dates of selected month/);
await modals[0].cb({mode:'month',month:'2027-01',member_id:'all',type:'general',start_h:'10',start_m:'00',start_p:'AM',end_h:'7',end_m:'00',end_p:'PM',place:'QA Ward',published:true,replace_existing:false});
assert.match(modals[1].html,/3720 duty records/);assert.match(modals[1].html,/Existing duties and weekly offs are skipped/);assert.equal(calls.length,1);
await modals[1].cb({confirmed:true});
const saves=calls.filter(c=>c.p_action==='save');assert.equal(saves.length,24);assert.deepEqual(saves.flatMap(c=>c.p_data.member_ids),ids);assert(saves.every(c=>c.p_data.from==='2027-01-01'&&c.p_data.through==='2027-01-31'&&c.p_data.start==='10:00'&&c.p_data.end==='19:00'&&c.p_data.replace_existing===false));
assert.match(modals[2].html,/3720 duty dates saved/);assert.match(modals[2].html,/120 grouped in-app notices/);assert.equal(refreshed,1);
console.log('PASS: full-month, leap day, explicit range, one-group-per-staff, 120-staff UI confirmation and 24 size-limited RPCs');

// Reopen the date-range editor and exercise its actual event handlers before submit.
modals=[];calls=[];await rosterBatchEditor(s,h,{advanced:true,memberId:'emp0',memberLabel:'Sample 0'});
const mode=node('[name="mode"]'),month=node('#roster-batch-month input'),from=node('#roster-batch-from input'),through=node('#roster-batch-through input'),preview=node('#roster-batch-date-preview');
month.value='2026-12';month.dispatch('change');assert.equal(from.value,'2026-12-01');
mode.value='range';mode.dispatch('change');assert.equal(from.disabled,false);assert.equal(through.disabled,false);assert.equal(month.disabled,true);
from.value='2027-01-01';from.dispatch('change');assert.equal(through.value,'2027-01-01');
through.value='2027-01-09';through.dispatch('change');assert.match(preview.textContent,/2027-01-01 to 2027-01-09 · 9 duty dates/);
await modals[0].cb({mode:mode.value,from:from.value,through:through.value,type:'night',start_h:'8',start_m:'00',start_p:'PM',end_h:'8',end_m:'00',end_p:'AM',place:'QA Ward',published:true,replace_existing:false});
assert.match(modals[1].html,/9 duty records/);assert.equal(calls.length,0);
await modals[1].cb({confirmed:true});assert.equal(calls.length,1);assert.equal(calls[0].p_data.from,'2027-01-01');assert.equal(calls[0].p_data.through,'2027-01-09');assert.equal(calls[0].p_data.type,'night');assert.match(modals[2].html,/9 duty dates saved/);
console.log('PASS: selected-month defaults, December to January changes, exact January 1–9 range, 9-date single-staff confirmation and one mocked save');

// V62: roster tools disclose the same server-side lock before editing.
assert.match(modals[0].html,/Approved Shift Swap duties are protected/);
