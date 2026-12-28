import assert from 'node:assert/strict';
import {branchTransferAction as action} from '../branch-transfer.js';
let modal,calls=[];
const s={org:'ORG',data:{me:{role:'owner'}},ctx:{},dataState:{}};
const h={modal:(title,html,cb)=>modal={title,html,cb},api:{rpc:async(n,p)=>{assert.equal(n,'branch_transfer');calls.push(p);switch(p.p_action){
case 'get':return {employee_code:'QA01',name:'QA <Nurse>',branch:'MAIN',branches:[{id:'B',code:'B',name:'Branch B'}],managers:[],history:[]};
case 'preview':return {version:'v1',employee_code:'QA01',name:'QA Nurse',from_branch:'MAIN',to_branch:'B',effective_date:'2026-12-29',manager:'None',blockers:[],warnings:['Review device']};
case 'commit':return {ok:true};}}}};
globalThis.document={querySelector:()=>({textContent:'',className:'',style:{}})};
await action('branch-transfer:ORG:M',s,h);assert.match(modal.html,/QA &lt;Nurse&gt;/);
await modal.cb({branch_id:'B',manager_id:''});assert.equal(calls.length,2);assert.match(modal.title,/Confirm immediate/);
await assert.rejects(()=>modal.cb({confirmed:true,employee_code:'WRONG'}),/exact Employee/);assert.equal(calls.length,2);
await modal.cb({confirmed:true,employee_code:'QA01',reason:'QA only'});assert.equal(calls.at(-1).p_data.version,'v1');
s.data.me.role='employee';await assert.rejects(()=>action('branch-transfer:ORG:M',s,h),/Owner or Master/);
console.log('PASS: branch transfer preview, explicit employee-ID confirmation, bound version, scope');
