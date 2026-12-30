// Disposable database; production helper definitions only, no production rows.
// PGLITE_HELPERS_SQL contains attendance_duty_date, payroll_manual_verified,
// effective_punches and validate_new_leave from the installed catalog.
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
const {PGlite}=await import(process.env.PGLITE_MODULE||'@electric-sql/pglite');
const db=new PGlite(), u=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const org=u(1),other=u(2),staff=u(3),second=u(4),legacy=u(5),branch=u(6);
await db.exec(`
create role anon; create role authenticated;
create schema inlist_v2_private;
create table public.inlist_v2_members(id uuid primary key,org_id uuid,leave_types text[]);
create table public.inlist_v2_punches(id uuid primary key,org_id uuid,member_id uuid,branch_id uuid,punch_at timestamptz,direction text,source text,external_id text);
create table public.inlist_v2_rosters(id uuid primary key,org_id uuid,member_id uuid,work_date date,start_at timestamptz,end_at timestamptz,shift_name text,published boolean default true,is_weekly_off boolean default false,shift_blocks jsonb);
create table public.inlist_v2_requests(id uuid primary key,org_id uuid,member_id uuid,kind text,start_date date,end_date date,status text,details jsonb);
create table public.inlist_v2_records(id uuid primary key,org_id uuid,kind text,data jsonb);
create table public.inlist_v2_audit(org_id uuid,item_id uuid,action text,actor uuid,details jsonb);
create table inlist_v2_private.developer_punch_corrections(org_id uuid,member_id uuid,punch_id uuid,after_record jsonb);
create table inlist_v2_private.leave_policy(org_id uuid primary key,enabled boolean,effective_on date);
insert into public.inlist_v2_members values ('${staff}','${org}',array['CL','Unpaid Leave','CO Leave']),('${second}','${org}',array['CL']),('${legacy}','${other}',array['CL','CO Leave']);
insert into inlist_v2_private.leave_policy values ('${org}',true,current_date-100);
`);
await db.exec(await fs.readFile(process.env.PGLITE_HELPERS_SQL,'utf8'));
await db.exec('create trigger inlist_v2_leave_entitlement before insert on public.inlist_v2_requests for each row execute function inlist_v2_private.validate_new_leave()');
const td=(await db.query("select (now() at time zone 'Asia/Kolkata')::date::text d")).rows[0].d;
const date=n=>new Date(Date.parse(td+'T12:00:00Z')+n*86400000).toISOString().slice(0,10);
let ix=100;
const punch=(member,d,t,dir,o=org,source='biometric')=>db.query('insert into public.inlist_v2_punches values($1,$2,$3,$4,$5,$6,$7,$8)',[u(ix++),o,member,branch,d+'T'+t+':00+05:30',dir,source,null]);
const roster=(member,d,start,end,off=false,o=org)=>db.query('insert into public.inlist_v2_rosters values($1,$2,$3,$4,$5,$6,$7,true,$8,null)',[u(ix++),o,member,d,start,end,off?'Weekly Off':'Duty',off]);
const request=(member,d,end=d,type='CL',o=org,status='pending',kind='leave',id=u(ix++))=>db.query('insert into public.inlist_v2_requests values($1,$2,$3,$4,$5,$6,$7,$8) returning id,details',[id,o,member,kind,d,end,status,JSON.stringify({leave_type:type})]);
const status=(id,s)=>db.query('update public.inlist_v2_requests set status=$1 where id=$2 returning status',[s,id]);
const eq=async (p,s)=>assert.equal((await p).rows[0].status,s);
await punch(staff,date(-5),'08:00','in');await punch(staff,date(-5),'14:00','out');
await punch(staff,date(-4),'08:00','in');
await roster(staff,date(-3),date(-3)+'T20:00:00+05:30',date(-2)+'T08:00:00+05:30');
await punch(staff,date(-3),'20:00','in');await punch(staff,date(-2),'08:00','out');
// An earlier approved leave is historical; migration must not alter it.
const old=(await request(staff,date(-5),date(-5),'CL',org,'approved')).rows[0].id;
await db.exec(await fs.readFile(new URL('../migrations/20261230183000_leave_attendance_conflict_guard.sql',import.meta.url),'utf8'));
assert.equal((await db.query('select status from public.inlist_v2_requests where id=$1',[old])).rows[0].status,'approved');
for(const d of [date(-5),date(-4),date(-3)])await assert.rejects(request(staff,d),/attendance punch already recorded/);
await assert.rejects(request(staff,date(-6),date(-5)),/attendance punch already recorded/);
await assert.rejects(request(staff,date(-5),date(-5),'Unpaid Leave'),/attendance punch already recorded/);
await assert.rejects(request(staff,date(-5),date(-5),'CO Leave'),/attendance punch already recorded/);
// Overnight OUT should not falsely block the next calendar day.
assert((await request(staff,date(-2))).rows[0].id);
// Tenant/member separation and future no-punch leave.
assert((await request(second,date(-5))).rows[0].id);
assert((await request(legacy,date(-5),date(-5),'CL',other)).rows[0].id);
assert((await request(staff,date(1))).rows[0].id);
// Non-leave actions untouched.
assert((await request(staff,date(-5),date(-5),'CL',org,'pending','correction')).rows[0].id);
// Punch arrives after submission: both manager and final approval blocked,
// but rejection remains possible (and releases balance in existing trigger).
let p=(await request(second,date(-1))).rows[0].id;await punch(second,date(-1),'08:00','in');
await assert.rejects(status(p,'manager_approved'),/attendance punch already recorded/);
await assert.rejects(status(p,'approved'),/attendance punch already recorded/);
await eq(status(p,'rejected'),'rejected');
let p2=(await request(second,date(-3))).rows[0].id;await eq(status(p2,'manager_approved'),'manager_approved');await punch(second,date(-3),'14:00','out');
await assert.rejects(status(p2,'approved'),/attendance punch already recorded/);await eq(status(p2,'cancelled'),'cancelled');
// Legacy CO earn claim is validated using actual same-day worked off/holiday,
// despite punches; ordinary CO Leave on the same date is denied.
const t=(await db.query("select now() at time zone 'Asia/Kolkata' as t")).rows[0].t;
const recent=(await db.query("select to_char(now() at time zone 'Asia/Kolkata'-interval '2 hours','YYYY-MM-DD') d, now()-interval '2 hours' as pi,now()-interval '1 hour' as po")).rows[0];
await roster(legacy,recent.d,recent.pi,recent.po,true,other);
for(const [ts,dir] of [[recent.pi,'in'],[recent.po,'out']])await db.query('insert into public.inlist_v2_punches values($1,$2,$3,$4,$5,$6,$7,$8)',[u(ix++),other,legacy,branch,ts,dir,'biometric',null]);
let co=(await request(legacy,recent.d,recent.d,'CO',other)).rows[0];assert.equal(co.details.earned_comp_off,true);await eq(status(co.id,'approved'),'approved');
await assert.rejects(request(legacy,recent.d,recent.d,'CO Leave',other),/attendance punch already recorded/);
const privilege=await db.query("select has_function_privilege('anon','inlist_v2_private.leave_attendance_conflict_guard()','execute') a,has_function_privilege('authenticated','inlist_v2_private.leave_attendance_conflict_guard()','execute') b");
assert.deepEqual(privilege.rows[0],{a:false,b:false});
console.log('PASS: existing approved leave preserved; complete/single punches, date ranges, CO Leave, unpaid, overnight duty mapping, tenant isolation, future leave, late arriving punch at approval, reject/cancel, verified legacy CO, no direct role access.');
await db.close();
