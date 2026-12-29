import assert from 'node:assert/strict';
import {classifyMonth} from '../calendar.js';
const first={id:'first',work_date:'2026-12-29',punch_at:'2026-12-29T02:57:05Z',direction:'in',raw_direction:'out',source:'biometric',inferred:true,needs_review:true};
const second={id:'second',work_date:'2026-12-29',punch_at:'2026-12-29T11:00:00Z',direction:'out',raw_direction:'in',source:'biometric',inferred:true,needs_review:true};
const data={month:'2026-12',rosters:[],leaves:[],holidays:[],punches:[first]};
const day=(d,n)=>classifyMonth(d,'attendance',n).find(x=>x.date==='2026-12-29');
let row=day(data,new Date('2026-12-29T09:45:00Z'));assert.equal(row.status,'progress');assert.equal(row.punches.length,1);assert.equal(row.machineReview,true);
row=day({...data,punches:[first,second]},new Date('2026-12-29T12:00:00Z'));assert.equal(row.status,'present');assert.equal(row.pairs,1);assert.equal(row.machineInferred,true);assert.equal(row.machineReview,true);
console.log('PASS: provisional first IN shows progress, actual later OUT completes day but keeps review flag');
