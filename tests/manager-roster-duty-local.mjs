// Isolated synthetic database test. Baseline definitions and schema-only columns
// are captured from the authorized deployed database; no real records copied.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import {resolve} from 'node:path';
const {PGlite}=await import(process.env.PGLITE_PATH || resolve('../../inlist-v96-stage/qa/node_modules/@electric-sql/pglite/dist/index.js'));
const db=new PGlite();
const baseline=fs.readFileSync(process.env.INLIST_V98_BASELINE||'../qa/production-permissions.sql','utf8');
const tables=fs.readFileSync(process.env.INLIST_V98_TABLES||'../qa/schema-tables.sql','utf8');
const migration=fs.readFileSync('supabase/migrations/20270101081500_manager_roster_duty_access.sql','utf8');
await db.exec('create schema auth;create schema inlist_v2_private;create role anon;create role authenticated;'+tables);
await db.exec(`
alter table public.inlist_v2_rosters alter column id set default gen_random_uuid(),add unique(org_id,member_id,work_date);
create table public.inlist_v2_notifications(id uuid,org_id uuid,member_id uuid,read_at timestamptz,created_at timestamptz);
create table public.inlist_v2_live_locations(id uuid,org_id uuid,member_id uuid,expires_at timestamptz);
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('qa.uid',true),'')::uuid$$;
create function inlist_v2_private.verified_email() returns text language sql stable as $$select nullif(current_setting('qa.email',true),'')$$;
create function inlist_v2_private.assert_workspace_available(uuid) returns void language sql stable as $$select null::void$$;
create function inlist_v2_private.is_verified_developer() returns bool language sql stable as $$select coalesce(current_setting('qa.email',true)='dev@example.invalid',false)$$;
create function inlist_v2_private.regional_can(uuid,text) returns bool language sql stable as $$select inlist_v2_private.is_verified_developer()$$;
create function inlist_v2_private.current_punch_permissions(uuid) returns jsonb language sql stable as $$select '{}'::jsonb$$;
create function inlist_v2_private.face_pilot_status(public.inlist_v2_members) returns jsonb language sql stable as $$select '{}'::jsonb$$;
create function inlist_v2_private.current_support_access(uuid) returns jsonb language sql stable as $$select '{}'::jsonb$$;
create function inlist_v2_private.current_id_card_permissions(uuid) returns jsonb language sql stable as $$select '{}'::jsonb$$;
create function inlist_v2_private.appointment_has_received(uuid,uuid) returns bool language sql stable as $$select false$$;
create function inlist_v2_private.swap_policy_summary(uuid,uuid,date) returns jsonb language sql stable as $$select '{}'::jsonb$$;
create function inlist_v2_private.chat_flags(public.inlist_v2_members,public.inlist_v2_organizations) returns jsonb language sql stable as $$select '{}'::jsonb$$;
create function inlist_v2_private.chat_allowed(public.inlist_v2_members,public.inlist_v2_organizations,text) returns bool language sql stable as $$select false$$;
create function inlist_v2_private.workflow_roster_notice(uuid,uuid,date[],text) returns void language sql as $$select null::void$$;
create function inlist_v2_private.effective_punches(p_org uuid,p_member uuid,from_day date,through_day date,p_allow bool)
returns table(id uuid,punch_at timestamptz,work_date date,direction text,needs_review bool) language sql stable as $$
 select p.id,p.punch_at,(p.punch_at at time zone 'Asia/Kolkata')::date,p.direction,false
 from public.inlist_v2_punches p where p.org_id=p_org and p.member_id=p_member
 and (p.punch_at at time zone 'Asia/Kolkata')::date between from_day and through_day $$;
`);
await db.exec('set check_function_bodies=false;'+baseline+'set check_function_bodies=true;');
await db.exec(migration);
await db.exec(fs.readFileSync('supabase/migrations/20261230171000_approved_swap_roster_lock.sql','utf8'));
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const org=id(1),other=id(2),branch=id(10),second=id(11),foreign=id(12);
const users={owner:[20,org,branch,'owner'],admin:[21,org,branch,'admin'],hr:[22,org,branch,'hr'],worker:[23,org,branch,'employee'],worker2:[24,org,second,'employee'],outsider:[25,other,foreign,'employee'],incharge:[26,org,branch,'incharge'],draft:[27,org,branch,'employee'],checkedOut:[28,org,branch,'employee'],suspended:[29,org,branch,'employee'],dev:[99,null,null,'developer']};
const uid=n=>id(n+100);
const query=async(q,args=[])=>db.query(q,args);
const sign=async k=>{const u=users[k];await query("select set_config('qa.uid',$1,false),set_config('qa.email',$2,false)",[uid(u[0]),k+'@example.invalid']);};
for(const o of [org,other])await query("insert into public.inlist_v2_organizations(id,active,features,calendar_features,employee_calendar_features,role_permissions,edit_days,developer_locked_fields,half_day_enabled,half_day_min_pct,full_day_min_pct) values($1,true,array['attendance','roster'],array['attendance','roster'],array['attendance','roster'],'{\"admin\":[],\"hr\":[],\"incharge\":[]}',31,'{}',false,50,100)",[o]);
for(const [b,o] of [[branch,org],[second,org],[foreign,other]])await query("insert into public.inlist_v2_branches(id,org_id,name) values($1,$2,$3)",[b,o,b===branch?'Main':'Other']);
for(const [k,[n,o,b,r]] of Object.entries(users))if(k!=='dev')await query("insert into public.inlist_v2_members(id,org_id,auth_id,email,employee_code,name,role,branch_id,department,designation,enabled,suspended,developer_blocked_features,developer_locked_fields,leave_types) values($1,$2,$3,$4,$5,$6,$7,$8,'Nursing','Nurse',true,$9,'{}','{}',array['Unpaid Leave'])",[id(n),o,uid(n),k+'@example.invalid','QA'+n,k,r,b,k==='suspended']);
const date=(await query("select (now() at time zone 'Asia/Kolkata')::date::text d")).rows[0].d;
// The current instant is between shift start/end. Keep the fixture independent
// of wall-clock hour, including midnight; use the fixture's actual day.
const now=(await query("select now() t")).rows[0].t;
const stamp=new Date(now).toISOString(),start=new Date(new Date(now).getTime()-60000).toISOString(),end=new Date(new Date(now).getTime()+3600000).toISOString();
for(const k of ['worker','worker2','outsider','draft','checkedOut','suspended','owner','hr']){
 const [n,o,b]=users[k],published=k!=='draft',place=k==='worker'?'ICU':k==='worker2'?'Secret ward':k==='outsider'?'Foreign ward':'Ward';
 await query("insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off,shift_blocks) values($1,$2,$3,$4,$5,'QA Shift',$6,false,$7::jsonb)",[o,id(n),date,start,end,published,JSON.stringify([{type:'general',name:'QA Shift',place,start_at:start,end_at:end}])]);
 if(k!=='draft')await query("insert into public.inlist_v2_punches(id,org_id,member_id,branch_id,punch_at,direction,source) values(gen_random_uuid(),$1,$2,$3,$4,'in','biometric')",[o,id(n),b,start]);
 if(k==='checkedOut')await query("insert into public.inlist_v2_punches(id,org_id,member_id,branch_id,punch_at,direction,source) values(gen_random_uuid(),$1,$2,$3,$4,'out','biometric')",[o,id(n),b,stamp]);
}
const action=async(a,p={},o=org)=>(await query("select public.inlist_v2_action($1,$2,$3::jsonb) j",[a,o,JSON.stringify(p)])).rows[0].j;
const snap=async()=>(await query("select public.inlist_v2_snapshot($1) j",[org])).rows[0].j;
const calendar=async(k,view='roster')=>action('calendar_read',{view,month:date.slice(0,7),member_id:id(users[k][0])});
const presence=async(a='summary',p={},o=org)=>(await query("select public.inlist_v2_manager_presence($1,$2,$3::jsonb) j",[o,a,JSON.stringify(p)])).rows[0].j;
const roles=async(p)=>action('owner_settings',{role_permissions:p});
const devRole=async(p)=>(await query("select public.inlist_v2_console($1,'roles',$2::jsonb) j",[org,JSON.stringify({permissions:p,reason:'Synthetic QA grant'})])).rows[0].j;
const devPerm=async(k,act,p={})=>(await query("select public.inlist_v2_developer_permissions($1,$2,$3::jsonb) j",[org,act,JSON.stringify({member_id:id(users[k][0]),...p})])).rows[0].j;
const edit=async(k)=>action('roster_save',{member_id:id(users[k][0]),date,shift_blocks:[{...{type:'general',name:'Changed',place:'Ward B'},start_at:date+'T08:00:00+05:30',end_at:date+'T14:00:00+05:30'}]});
await sign('admin');
await assert.rejects(calendar('worker'),/Calendar staff access denied/);
await assert.rejects(presence(),/not enabled/);
await assert.rejects(roles({admin:['roster'],hr:[],incharge:[]}),/Owner required/);
await sign('owner');
await roles({admin:['roster_view','duty_places'],hr:[],incharge:[]});
await assert.rejects(roles({admin:[],hr:[],incharge:['duty_places']}),/Admin or HR/);
await sign('admin');
assert.equal((await calendar('worker')).rosters.length,1);
assert.equal((await calendar('draft')).rosters.length,0);
assert.equal((await snap()).rosters.filter(r=>r.member_id!==id(21)).length,2); // published active worker + checked out worker only
for(const k of ['worker2','owner','hr','suspended'])await assert.rejects(calendar(k),/Calendar staff access denied/);
await assert.rejects(calendar('worker','attendance'),/Calendar staff access denied/);
await assert.rejects(edit('worker'),/Roster management denied/);
const overview=await presence();assert.equal(overview.presence_departments[0].punched_in,1);assert.equal(overview.presence_departments[0].places[0].place,'ICU');
const rows=(await presence('list',{department_key:'nursing',place_key:'icu'})).rows;
assert.deepEqual(rows.map(r=>r.employee_code),['QA23']);
assert.deepEqual((await presence('list',{department_key:'nursing',place_key:'secret ward'})).rows,[]);
assert.deepEqual((await presence('list',{department_key:'nursing',q:'unknown'})).rows,[]);
await assert.rejects(presence('summary',{},other),/Admin or HR/);
await sign('hr');await assert.rejects(presence(),/not enabled/);
await sign('dev');await devRole({admin:['roster_view','duty_places'],hr:['roster'],incharge:[]});
let perm=await devPerm('admin','get');assert(perm.delegated.includes('roster_view')&&perm.delegated.includes('duty_places'));
assert(!(await devPerm('incharge','get')).delegated.includes('duty_places'));
await assert.rejects(devRole({admin:[],hr:[],incharge:['roster_view']}),/Admin or HR/);
await sign('hr');await edit('worker');await assert.rejects(edit('worker2'),/Roster management denied/);await assert.rejects(edit('owner'),/Roster management denied/);
assert.equal((await calendar('worker')).rosters[0].shift_name,'Changed');await assert.rejects(presence(),/not enabled/);
await query("insert into public.inlist_v2_requests(org_id,member_id,kind,status,start_date,details) values($1,$2,'swap','approved',$3,'{}')",[org,id(23),date]);
await assert.rejects(action('roster_save',{member_id:id(23),date,is_weekly_off:true}),/Approved Shift Swap roster is locked/);
await sign('owner');await action('roster_save',{member_id:id(23),date,is_weekly_off:true});
assert.equal((await calendar('worker')).rosters[0].is_weekly_off,true);
await sign('dev');await devPerm('admin','save',{version:perm.version,blocked:[],override:[],leave_types:['Unpaid Leave'],reason:'QA revoke'});
await sign('admin');await assert.rejects(calendar('worker'),/Calendar staff access denied/);await assert.rejects(presence(),/not enabled/);
assert.equal((await snap()).rosters.length,0);
await sign('dev');perm=await devPerm('admin','get');await devPerm('admin','save',{version:perm.version,blocked:['attendance'],override:['roster_view','duty_places'],leave_types:['Unpaid Leave'],reason:'QA explicit blocked attendance'});
await sign('admin');assert.equal((await calendar('worker')).rosters.length,1);await assert.rejects(presence(),/not enabled/);
await sign('dev');perm=await devPerm('admin','get');await devPerm('admin','save',{version:perm.version,blocked:['roster'],override:['roster_view','duty_places'],leave_types:['Unpaid Leave'],reason:'QA explicit blocked roster'});
await sign('admin');await assert.rejects(calendar('worker'),/Calendar disabled/);await assert.rejects(presence(),/not enabled/);
await sign('worker');await assert.rejects(presence(),/Admin or HR/);await assert.rejects(calendar('worker2'),/Calendar staff access denied/);assert.equal((await calendar('worker')).rosters.length,1);
const acl=(await query("select has_function_privilege('anon','public.inlist_v2_manager_presence(uuid,text,jsonb)','execute') anon,has_function_privilege('authenticated','public.inlist_v2_manager_presence(uuid,text,jsonb)','execute') auth,has_function_privilege('authenticated','inlist_v2_private.manager_presence_rows(uuid,boolean,timestamptz,public.inlist_v2_members)','execute') helper,has_function_privilege('authenticated','inlist_v2_private.manager_roster_view(public.inlist_v2_members,public.inlist_v2_members)','execute') viewer")).rows[0];
assert.deepEqual(acl,{anon:false,auth:true,helper:false,viewer:false});
console.log('PASS V98 role defaults, individual developer overrides, read-only published roster/snapshot, edit denial and grant, same-branch and tenant boundaries, duty-place actual punches, revocation, disabled modules, ACL.');
await db.close();
