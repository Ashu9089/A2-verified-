// Isolated PostgreSQL integration test; no production data or mutations.
// PGLITE_HELPERS_SQL points to the SQL definitions of the existing ten private functions
// (pg_get_functiondef, in dependency order: is_verified_developer, regional_can,
// swap_role_key, swap_shift_kind, swap_shift_types, swap_effective_mode, swap_policy_summary,
// swap_roster_json, swap_member_duty, swap_check_pair). Only function definitions, never data.
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
const {PGlite}=await import(process.env.PGLITE_MODULE||'@electric-sql/pglite');
const db=new PGlite();
const source=filename=>fs.readFile(new URL('../migrations/'+filename,import.meta.url),'utf8');
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const [org,other,staff,peer,owner,manager,master,regional,partial,cross,unverified,branch]=Array.from({length:12},(_,i)=>id(i+1));
await db.exec(`
create role anon;create role authenticated;
create schema auth;create schema inlist_v2_private;
create table auth.users(id uuid primary key,email text,email_confirmed_at timestamptz);
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
create function inlist_v2_private.verified_email() returns text language sql stable security definer set search_path='' as $$select lower(email) from auth.users where id=auth.uid() and email_confirmed_at is not null$$;
create table public.inlist_v2_developers(email text primary key,enabled boolean default true);
create table public.inlist_v2_organizations(id uuid primary key,active boolean default true,archived_at timestamptz,suspended_at timestamptz,developer_state text default '',developer_city text default '',features text[] default array['roster']);
create table public.inlist_v2_members(id uuid primary key,org_id uuid,email text,auth_id uuid,role text,branch_id uuid,employee_code text,name text,designation text,enabled boolean default true,suspended boolean default false,staff_trashed_at timestamptz);
create table inlist_v2_private.regional_developers(email text primary key,enabled boolean,city_scopes text[],company_ids uuid[],permissions text[]);
create table inlist_v2_private.swap_policy(org_id uuid primary key,developer_enabled boolean,owner_enabled boolean,developer_monthly_max int,owner_monthly_limit int,developer_advance_max int,developer_date_from date,developer_date_through date,developer_allow_skip_manager boolean default false,developer_allow_peer_final boolean default false,owner_approval_mode text default 'manager_owner',updated_at timestamptz default now());
create table inlist_v2_private.swap_staff(org_id uuid,member_id uuid,monthly_limit int,locked boolean);
create table public.inlist_v2_requests(id uuid primary key,org_id uuid,member_id uuid,start_date date,end_date date,kind text,status text,details jsonb,reason text default 'QA only',created_at timestamptz default now(),updated_at timestamptz default now(),decision_by uuid);
create table public.inlist_v2_rosters(id int primary key,org_id uuid,member_id uuid,work_date date,shift_name text,published boolean default true,is_weekly_off boolean default false,start_at timestamptz,end_at timestamptz,shift_blocks jsonb,unique(org_id,member_id,work_date));
create table public.inlist_v2_punches(org_id uuid,member_id uuid,punch_at timestamptz);
create table public.inlist_v2_audit(org_id uuid,actor uuid,action text,item_id uuid,details jsonb);
create table notices(org_id uuid,member_id uuid,label text);
create function inlist_v2_private.assert_workspace_available(uuid) returns void language sql as $$select$$;
create function inlist_v2_private.member_feature_allowed(m public.inlist_v2_members,f text) returns boolean language sql as $$select true$$;
create function inlist_v2_private.workflow_request_notice(uuid,uuid,uuid,text) returns void language sql as $$insert into public.notices values($1,$2,$4)$$;
create function inlist_v2_private.workflow_roster_notice(uuid,uuid,date[],text) returns void language sql as $$insert into public.notices values($1,$2,$4)$$;
insert into public.inlist_v2_organizations(id) values('${org}'),('${other}');
insert into inlist_v2_private.swap_policy(org_id,developer_enabled,owner_enabled,developer_monthly_max,owner_monthly_limit,developer_advance_max) values('${org}',true,true,31,31,31),('${other}',true,true,31,31,31);
`);
await db.exec(await fs.readFile(process.env.PGLITE_HELPERS_SQL,'utf8'));
await db.exec(await source('20261230171000_approved_swap_roster_lock.sql'));
await db.exec(await source('20261230172000_developer_final_shift_swap.sql'));
for(const who of [staff,peer,owner,manager,master,regional,partial,cross,unverified]){
 await db.query('insert into auth.users values($1,$2,$3)',[who,who+'@example.invalid',who===unverified?null:new Date().toISOString()]);
}
for(const [who,role,code] of [[staff,'employee','QA01'],[peer,'employee','QA02'],[owner,'owner','QAO'],[manager,'incharge','QAM']])await db.query('insert into public.inlist_v2_members(id,org_id,email,auth_id,role,branch_id,employee_code,name,designation) values($1,$2,$3,$1,$4,$5,$6,$6,$7)',[who,org,who+'@example.invalid',role,branch,code,'Staff Nurse']);
await db.query('insert into public.inlist_v2_developers(email) values($1),($2)',[master+'@example.invalid',unverified+'@example.invalid']);
await db.query("insert into inlist_v2_private.regional_developers values($1,true,'{}',array[$4::uuid],array['roster','approvals']),($2,true,'{}',array[$4::uuid],array['approvals']),($3,true,'{}',array[$5::uuid],array['roster','approvals'])",[regional+'@example.invalid',partial+'@example.invalid',cross+'@example.invalid',org,other]);
const actor=who=>db.query("select set_config('request.jwt.claim.sub',$1,false)",[who||'']);
const invoke=async (action,data={},oid=org)=>(await db.query('select public.inlist_v2_developer_swap_approval($1,$2,$3) r',[oid,action,JSON.stringify(data)])).rows[0].r;
const d=(await db.query("select (now() at time zone 'Asia/Kolkata')::date::text d")).rows[0].d;
const addDays=n=>new Date(Date.parse(d+'T12:00:00Z')+86400000*n).toISOString().slice(0,10);
async function make(n,accepted=true,status='pending'){
 const date=addDays(n+1),req=id(100+n);
 for(const [offset,who,name,start,end] of [[0,staff,'Morning','08:00','14:00'],[1,peer,'Evening','14:00','20:00']]){
  await db.query("insert into public.inlist_v2_rosters(id,org_id,member_id,work_date,shift_name,start_at,end_at,shift_blocks) values($1,$2,$3,$4,$5,$6,$7,$8)",[n*2+offset+1,org,who,date,name,date+'T'+start+':00+05:30',date+'T'+end+':00+05:30',JSON.stringify([{type:name.toLowerCase(),name,place:offset?'Ward B':'Ward A',start_at:date+'T'+start+':00+05:30',end_at:date+'T'+end+':00+05:30'}])]);
 }
 const versions=(await db.query('select md5(to_jsonb(r)::text) v from public.inlist_v2_rosters r where org_id=$1 and work_date=$2 order by id',[org,date])).rows;
 await db.query("insert into public.inlist_v2_requests(id,org_id,member_id,start_date,end_date,kind,status,details) values($1,$2,$3,$4,$4,'swap',$5,$6)",[req,org,staff,date,status,JSON.stringify({partner_id:peer,partner_accepted:accepted,own_version:versions[0].v,partner_version:versions[1].v,approval_mode:'manager_owner'})]);
 return {req,date,first:n*2+1,second:n*2+2};
}
const status=async req=>(await db.query('select status,details from public.inlist_v2_requests where id=$1',[req])).rows[0];
const shift=async i=>(await db.query('select shift_name,shift_blocks from public.inlist_v2_rosters where id=$1',[i])).rows[0];
const ok=async (r,preview)=>invoke('approve',{id:r.req,version:preview.version,reason:'QA final approval',confirmed:true});
await actor(master);
const a=await make(0,false);
for(const who of [null,staff,peer,owner,manager,partial,cross,unverified]){
 await actor(who);await assert.rejects(invoke('preview',{id:a.req}),/Developer approvals and roster permission required/);
}
await actor(master);
await assert.rejects(invoke('preview',{id:a.req}),/colleague must Accept first/);
await assert.rejects(invoke('approve',{id:a.req,confirmed:true,reason:'QA'}),/colleague must Accept first/);
await db.query("update public.inlist_v2_requests set details=jsonb_set(details,'{partner_accepted}','true') where id=$1",[a.req]);
let p=await invoke('preview',{id:a.req});assert.equal(p.requester.employee_code,'QA01');assert.equal(p.colleague.employee_code,'QA02');
let pending=await invoke('list',{q:'QA02',status:'pending'});assert.equal(pending.rows.length,1);assert.equal(pending.rows[0].partner_accepted,true);
await assert.rejects(invoke(null,{id:a.req}),/Unknown Developer/);
await assert.rejects(invoke('approve',{id:a.req,version:p.version,reason:'QA test'}),/Confirm both rosters/);
await assert.rejects(invoke('approve',{id:a.req,version:'old',confirmed:true,reason:'QA test'}),/Request changed/);
assert.equal((await status(a.req)).status,'pending');assert.equal((await shift(a.first)).shift_name,'Morning');
assert.equal((await ok(a,p)).status,'approved');assert.equal((await status(a.req)).details.developer_final_approved,true);
assert.equal((await shift(a.first)).shift_name,'Evening');assert.equal((await shift(a.second)).shift_name,'Morning');
assert.equal((await shift(a.first)).shift_blocks[0].place,'Ward B');
const audit=(await db.query("select actor,action,item_id,details from public.inlist_v2_audit where action='developer:swap_final_approved'")).rows[0];assert.equal(audit.actor,master);assert.equal(audit.item_id,a.req);assert.equal(audit.details.reason,'QA final approval');assert.equal(audit.details.previous_status,'pending');
assert.equal((await db.query('select count(*)::int n from notices')).rows[0].n,2);
await assert.rejects(ok(a,p),/not pending/);
await actor(manager);await assert.rejects(db.query("update public.inlist_v2_rosters set shift_name='Other' where id=$1",[a.first]),/Approved Shift Swap roster is locked/);
await actor(master);
const b=await make(1,true,'manager_approved');p=await invoke('preview',{id:b.req});
await db.query("update public.inlist_v2_rosters set shift_name='Changed' where id=$1",[b.second]);await assert.rejects(ok(b,p),/One roster changed/);assert.equal((await status(b.req)).status,'manager_approved');
const c=await make(2);p=await invoke('preview',{id:c.req});
await db.query("insert into public.inlist_v2_punches values($1,$2,$3)",[org,staff,c.date+'T08:15:00+05:30']);await assert.rejects(ok(c,p),/Attendance is already recorded/);
const e=await make(3);p=await invoke('preview',{id:e.req});
await db.query('update inlist_v2_private.swap_policy set owner_enabled=false where org_id=$1',[org]);await assert.rejects(ok(e,p),/Shift swap is disabled/);
await db.query('update inlist_v2_private.swap_policy set owner_enabled=true where org_id=$1',[org]);
const f=await make(4,true,'manager_approved');
await actor(regional);p=await invoke('preview',{id:f.req});assert.equal((await ok(f,p)).status,'approved');assert.equal((await status(f.req)).details.developer_final_label,'Regional Developer');
await actor(master);await assert.rejects(invoke('preview',{id:e.req},other),/not pending/);
const ent=(await db.query("select has_function_privilege('anon','public.inlist_v2_developer_swap_approval(uuid,text,jsonb)','EXECUTE') anon,has_function_privilege('authenticated','public.inlist_v2_developer_swap_approval(uuid,text,jsonb)','EXECUTE') auth")).rows[0];assert.deepEqual(ent,{anon:false,auth:true});
await db.close();
console.log('PASS: actual existing swap validation, colleague consent, Master and scoped regional approval, both staff roster exchange/place, two notices, immutable audit, V62 lock, stale roster, recorded punch, disabled policy, duplicate and cross-company denial.');
