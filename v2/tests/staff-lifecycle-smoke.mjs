import assert from 'node:assert/strict';
import {lifecycleAction as action,lifecycleCard,lifecycleVisible} from '../staff-lifecycle.js';
const owner={id:'OWN',role:'owner'}, s={org:'ORG',data:{org:{role_permissions:{hr:['employees']}},me:owner},dataState:{hrExtensionFlags:{org:"ORG",flags:{staff_lifecycle:true}}}};
const m={id:'M',employee_code:'QA01',name:'QA <Manager>',role:'incharge',branch:'Main',enabled:true,reports:1}, dst={id:'D',employee_code:'QA02',name:'New manager',role:'hr'};
let modal,calls=[],r={member:m,version:'V1',onboarding:{},exit_checklist:{},can_pay:true,can_join:true,salary_setup:false,appointment_state:'draft',documents:{approved:1,pending:2}},out={innerHTML:''};
globalThis.document={querySelector:()=>out};
const h={modal:(title,html,cb)=>{modal={title,html,cb}},api:{rpc:async(n,p)=>{
 assert.equal(n,'staff_lifecycle');assert.equal(p.p_org,'ORG');calls.push(p);const d=p.p_data;
 switch(p.p_action){
 case 'list':return {rows:[m]};
 case 'get':return r;
 case 'join':r.joining_date=d.joining_date;return {ok:true};
 case 'onboard':r.onboarding=d.checklist;return {ok:true};
 case 'exit':r.exit_date=d.exit_date;r.exit_checklist=d.checklist;return {ok:true};
 case 'settlement':r.settlement={...d,net_estimate:100};return {ok:true};
 case 'manager_choices':return {rows:[dst]};
 case 'manager_preview':return {version:'PREVIEW',count:1,blocked:2,more:0,source:m,destination:dst,rows:[{id:'X',employee_code:'QA03',name:'Staff',role:'employee'}]};
 case 'manager_apply':assert(d.confirmed);assert.equal(d.version,'PREVIEW');return {count:1,blocked:2,more:0};
 default:throw Error('Unexpected '+p.p_action);
 }
}}};
assert(lifecycleVisible(s));assert.match(lifecycleCard(s),/lifecycle-open:ORG/);
s.dataState.hrExtensionFlags.flags.staff_lifecycle=false;assert(!lifecycleVisible(s));assert.equal(lifecycleCard(s),'');await assert.rejects(()=>action('lifecycle-open:ORG',s,h),/access required/);s.dataState.hrExtensionFlags.flags.staff_lifecycle=true;
assert.equal(await action('unrelated',s,h),false);
await action('lifecycle-open:ORG',s,h);assert.match(out.innerHTML,/QA &lt;Manager&gt;/);assert.match(modal.html,/will not deactivate users/);
await action('lifecycle-detail:ORG:M',s,h);assert.match(modal.html,/1 approved · 2 pending/);assert.match(modal.html,/Not set/);
await action('lifecycle-join:ORG:M',s,h);assert.match(modal.html,/leave entitlement/i);await modal.cb({joining_date:'2020-01-01',reason:'Verified',confirmed:true});assert.equal(r.joining_date,'2020-01-01');
await assert.rejects(()=>action('lifecycle-join:ORG:M',s,h),/already set/);
await action('lifecycle-onboard:ORG:M',s,h);await modal.cb({ck_identity:true,reason:'Seen originals'});assert.equal(r.onboarding.identity,true);assert.equal(r.onboarding.address,false);
await action('lifecycle-settlement:ORG:M',s,h).then(()=>assert.fail(),e=>assert.match(e.message,/exit date/));
await action('lifecycle-exit:ORG:M',s,h);assert.match(modal.html,/does not end employment/);await modal.cb({exit_date:'2026-12-28',exit_reason:'Resigned',ck_assets:true,reason:'Approved'});
await action('lifecycle-settlement:ORG:M',s,h);assert.match(modal.html,/no ledger or payment/i);await modal.cb({earnings:'100',state:'estimate',reason:'Manual estimate',confirmed:true});assert.equal(r.settlement.earnings,'100');
await action('lifecycle-manager:ORG:M',s,h);assert.match(out.innerHTML,/lifecycle-manager-preview:ORG:M:D/);
await action('lifecycle-manager-preview:ORG:M:D',s,h);assert.match(modal.html,/1 employees in this batch. 2 visible reports skipped/);const n=calls.length;await assert.rejects(()=>modal.cb({confirmed:false,reason:'No'}),/confirmation/);assert.equal(calls.length,n);await modal.cb({confirmed:true,reason:'Reviewed'});assert.match(modal.html,/1 reporting managers updated/);
await assert.rejects(()=>action('lifecycle-open:OTHER',s,h),/access required/);
s.data.me={id:'HR',role:'hr'};assert(lifecycleVisible(s));r.can_pay=false;await action('lifecycle-detail:ORG:M',s,h);assert.match(modal.html,/Payroll management permission required/);await assert.rejects(()=>action('lifecycle-settlement:ORG:M',s,h),/Payroll management/);
s.data.me={id:'E',role:'employee'};assert(!lifecycleVisible(s));await assert.rejects(()=>action('lifecycle-open:ORG',s,h),/access required/);
s.data.me=owner;s.dataState.hrExtensionFlags.flags.staff_lifecycle=false;s.org=null;s.data={regional:false};assert(lifecycleVisible(s));await action('lifecycle-open:ORG',s,h);assert.equal(calls.at(-1).p_data.developer,true);s.data.regional=true;assert(!lifecycleVisible(s));await assert.rejects(()=>action('lifecycle-open:ORG',s,h),/access required/);
console.log('PASS: lifecycle list/search, verified joining, onboarding, exit, manual settlement, immutable scope, preview confirmation, role-gated amounts and Master-only context');
