import assert from 'node:assert/strict';
import {renderCalendar,searchCalendarStaff,changeCalendar,ensureCalendar,handleCalendarAction} from '../calendar.js';
const owner={id:'O',name:'Owner',employee_code:'OWN',role:'owner',enabled:true,branch_id:'B'};
const a={id:'A',name:'Anu Shah',employee_code:'LH084',role:'employee',enabled:true,branch_id:'B',department:'Ward'};
const b={id:'B2',name:'Ravi <Nurse>',employee_code:'LH085',role:'employee',enabled:true,branch_id:'B2',department:'ICU'};
const c={id:'C',name:'Inactive staff',employee_code:'LH099',role:'employee',enabled:false,department:'Ward'};
const org={features:['attendance','roster'],calendar_features:['attendance','roster'],employee_calendar_features:['roster','attendance'],role_permissions:{hr:['roster','attendance']}};
const s={org:'ORG',page:'roster',data:{org,me:owner,members:[owner,a,b,c]},dataState:{}};
const select={innerHTML:'',value:'',disabled:false},status={textContent:''},box={querySelector:q=>q.includes('status')?status:select};
const input=(kind,value)=>({dataset:{calendarKind:kind,calendarField:'staff-search'},value,closest:()=>box});
const change=(kind,prop,value)=>changeCalendar(s,{dataset:{calendarKind:kind,calendarField:prop},value});
let reads=[];const api={action:async(cmd,org,d)=>{reads.push(d);return {}}};
for(const kind of ['roster','attendance']){
 s.page=kind;assert.match(renderCalendar(s,kind),/Search employee by name or ID/);
 const state=s.dataState.calendars[kind],existing=state.member;
 assert(searchCalendarStaff(s,input(kind,'lh085 ravi')));assert.match(select.innerHTML,/Ravi &lt;Nurse&gt;/);assert.doesNotMatch(select.innerHTML,/LH084/);assert.equal(state.member,existing);assert.equal(select.value,'');
 assert(change(kind,'member','B2'));await ensureCalendar(s,api,()=>{});assert.equal(reads.at(-1).member_id,'B2');
 state.data=null;assert.equal(state.staffQuery,'');
 assert(change(kind,'dept','Ward'));assert(searchCalendarStaff(s,input(kind,'ravi')));assert(select.disabled);assert.match(select.innerHTML,/No matching employees/);assert.equal(status.textContent,'0 matching employees');assert(!change(kind,'member','B2'));
 assert(searchCalendarStaff(s,input(kind,'ANU')));assert.match(select.innerHTML,/LH084/);assert(!select.disabled);assert(change(kind,'member','A'));
 assert(searchCalendarStaff(s,input(kind,'LH099')));assert(select.disabled);assert(!change(kind,'member','C'));
}
const hr={id:'H',name:'HR',employee_code:'HR',role:'hr',enabled:true,branch_id:'B',department:'Ward'};s.data.me=hr;s.data.members.push(hr);s.dataState={};s.page='roster';renderCalendar(s,'roster');assert(searchCalendarStaff(s,input('roster','ravi')));assert(select.disabled);assert(!change('roster','member','B2'));
s.data.me=a;s.dataState={};assert.doesNotMatch(renderCalendar(s,'attendance'),/Search employee by name or ID/);assert(!searchCalendarStaff(s,input('attendance','ravi')));
console.log('PASS: attendance and roster search ID/name, combined query, department, no auto-load, explicit member load, no results, staff scopes and escaping');
