import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const {PGlite}=await import(process.env.PGLITE_MODULE||'@electric-sql/pglite');
const db=new PGlite();
const root=new URL('../',import.meta.url);
const migration=readFileSync(new URL('supabase/migrations/20270101054500_weekly_off_shift_punches.sql',root),'utf8');
if(!process.env.INLIST_HELPER_SNAPSHOT)throw Error('Set INLIST_HELPER_SNAPSHOT to an exported schema-only SQL snapshot of the V95 effective punch and CO helpers (no staff data).');
const baseline=readFileSync(process.env.INLIST_HELPER_SNAPSHOT,'utf8');
const org='10000000-0000-4000-8000-000000000001',other='10000000-0000-4000-8000-000000000002';
const id=n=>'20000000-0000-4000-8000-'+String(n).padStart(12,'0');
await db.exec(`
create role anon;create role authenticated;create schema inlist_v2_private;
create table public.inlist_v2_punches(id uuid primary key default gen_random_uuid(),org_id uuid,member_id uuid,branch_id uuid,punch_at timestamptz,direction text,source text,lat numeric,lng numeric,external_id text,created_at timestamptz default now());
create table public.inlist_v2_rosters(id uuid primary key default gen_random_uuid(),org_id uuid,member_id uuid,work_date date,start_at timestamptz,end_at timestamptz,shift_name text,published bool,is_weekly_off bool,shift_blocks jsonb);
create table public.inlist_v2_records(org_id uuid,kind text,data jsonb);
create table public.inlist_v2_members(id uuid primary key,org_id uuid,enabled bool,suspended bool,role text);
create table public.inlist_v2_requests(org_id uuid,member_id uuid,kind text,status text,details jsonb,start_date date,end_date date);
create table inlist_v2_private.leave_policy(org_id uuid primary key,enabled bool,effective_on date,rules_on date,co_on date,lapse_on date,rules jsonb,co_automatic bool,co_min_minutes int,co_lapse_days int,co_grace_months int);
create table inlist_v2_private.leave_staff(org_id uuid,member_id uuid primary key,joining_date date,checked_at timestamptz);
create table inlist_v2_private.leave_lots(id uuid default gen_random_uuid() primary key,org_id uuid,member_id uuid,leave_type text,credit_key text,earned_on date,expires_on date,amount int,deducted int default 0,source text,reason text,unique(member_id,credit_key));
create table inlist_v2_private.leave_use(id uuid primary key,lot_id uuid,released_at timestamptz);
create table inlist_v2_private.leave_lapse(org_id uuid,member_id uuid,period date,amount int,unique(member_id,period));
create table inlist_v2_private.developer_punch_corrections(org_id uuid,member_id uuid,punch_id uuid,after_record jsonb);
create function inlist_v2_private.payroll_manual_verified(p public.inlist_v2_punches) returns bool language sql as $$select false$$;
create function inlist_v2_private.payroll_geo_verified(p public.inlist_v2_punches) returns bool language sql as $$select false$$;
create function inlist_v2_private.payroll_qr_verified(p public.inlist_v2_punches) returns bool language sql as $$select false$$;
`);
await db.exec("set check_function_bodies=false;"+baseline+";set check_function_bodies=true;");
await db.exec(migration);
// Test the exact applied definitions in an isolated database using a fixed
// simulated clock so a January night shift can already be complete.
for(const fn of ['effective_punches','effective_payroll_punches','leave_co_minutes']){
 const def=(await db.query("select pg_get_functiondef(p.oid) d from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='inlist_v2_private' and p.proname=$1",[fn])).rows[0].d;
 await db.exec(def.replaceAll('now()',"(timestamp with time zone '2027-01-05 12:00+05:30')"));
}
const day='2027-01-01',next='2027-01-02',prev='2026-12-31';
const stamp=(d,t)=>d+' '+t+'+05:30';
async function rost(n,d,wo=true,start='00:00',end='00:01',endDay=d,pub=true,o=org){
 await db.query('insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off,shift_blocks) values($1,$2,$3,$4,$5,$6,$7,$8,\'[]\')',[o,id(n),d,stamp(d,start),stamp(endDay,end),wo?'Weekly Off':'Duty',pub,wo]);
}
async function punch(n,d,t,dir,source='biometric',o=org){
 return (await db.query('insert into public.inlist_v2_punches(org_id,member_id,punch_at,direction,source) values($1,$2,$3,$4,$5) returning id',[o,id(n),stamp(d,t),dir,source])).rows[0].id;
}
const effective=async(n,d=day,through=d,fn='effective_punches',pay=false)=>(await db.query(`select work_date::text d,to_char(punch_at at time zone 'Asia/Kolkata','YYYY-MM-DD HH24:MI:SS') t,direction,raw_direction,scan_count,inferred,needs_review from inlist_v2_private.${fn}($1,$2,$3,$4,$5)`,[org,id(n),d,through,pay])).rows;
const co=async(n,d=day,through=d)=>(await db.query('select work_day::text d,minutes from inlist_v2_private.leave_co_minutes($1,$2,$3,$4)',[org,id(n),d,through])).rows;
async function pair(n,d,start,end,rawIn='out',rawOut='in',endDay=d){
 await rost(n,d);await punch(n,d,start,rawIn);await punch(n,endDay,end,rawOut);
}
await pair(1,day,'08:00:00','14:00:00');await punch(1,day,'08:00:02','out');await punch(1,day,'14:00:02','in');
await pair(2,day,'14:00','20:00','out','out');
await pair(3,day,'20:00','08:00','out','in',next);
await rost(3,next,false,'14:00','20:00'); // subsequent evening roster is separate
await pair(4,day,'08:01','14:01','in','out');
await pair(5,day,'20:01','08:01','in','out',next);
await pair(6,day,'20:00','08:00','in','in',next);await rost(6,next,false,'08:00','14:00'); // ambiguous next-day arrival
await rost(7,day);await punch(7,day,'08:00','out'); // missing OUT
await pair(8,day,'08:00','14:00');await punch(8,day,'09:00','in'); // three distinct groups
await pair(9,day,'08:00','14:00');let corrected=(await db.query('select id from public.inlist_v2_punches where member_id=$1 order by punch_at limit 1',[id(9)])).rows[0].id;
await db.query("insert into inlist_v2_private.developer_punch_corrections values($1,$2,$3,'{}')",[org,id(9),corrected]);
await rost(10,prev,false,'20:00','08:00',day);await rost(10,day);await punch(10,prev,'20:00','in');await punch(10,day,'08:00','out'); // actual prior night
await pair(11,prev,'14:00','20:00','out','out'); // prospective only
await pair(12,day,'08:00','14:00');await punch(12,day,'10:00','in','geo'); // mixed method cannot earn CO through inferred pair
await rost(13,day,true,'00:00','00:01',day,false);await punch(13,day,'14:00','out');await punch(13,day,'20:00','in'); // unpublished WO
await rost(14,day,false,'14:00','20:00');await punch(14,day,'14:00','out');await punch(14,day,'20:00','in'); // old scheduled logic
await pair(15,day,'20:00','08:00','in','in',next);await punch(15,next,'14:00','out'); // could be next day's unrostered arrival
await pair(16,day,'14:15','19:45','out','in'); // 330 mins (existing 360 threshold still applies)
await pair(17,day,'08:00','14:00');await punch(17,day,'10:00','out','biometric',other); // isolation
await pair(18,day,'08:00','14:00','out','in');await punch(18,prev,'23:00','in'); // ambiguous open previous duty
await pair(19,day,'08:00','14:00','in','out');await punch(19,prev,'23:00','in'); // preserve genuine raw pair even if prior duty open
const countBefore=(await db.query('select count(*)::int n from public.inlist_v2_punches')).rows[0].n;
for(const [n,mins] of [[1,360],[2,360],[3,720],[4,360],[5,720],[16,330],[17,360],[19,360]]){
 const p=await effective(n);assert.equal(p.length,2,`pair ${n}: ${JSON.stringify(p)}`);
 assert.deepEqual(p.map(x=>x.direction),['in','out']);assert(p.every(x=>!x.needs_review),JSON.stringify(p));
 assert.deepEqual(await co(n),[{d:day,minutes:mins}]);
 assert.deepEqual(await effective(n,day,day,'effective_payroll_punches',true),p);
 assert.deepEqual((await effective(n,day,next)).filter(x=>x.d===day),p);
}
assert.equal((await effective(1))[0].t,day+' 08:00:00');assert.equal((await effective(1))[1].t,day+' 14:00:02');assert.equal((await effective(1))[0].scan_count,2);
assert.equal((await effective(3))[1].t,next+' 08:00:00');assert.equal((await effective(3,next)).length,0);
for(const n of [6,7,8,9,10,12,13,14,15,18])assert.equal((await co(n)).length,0,`unexpected CO for ${n}`);
assert((await effective(10,prev,day)).every(x=>x.d===prev));
assert.equal((await effective(11,prev))[0].direction,'out');
assert.equal((await effective(9))[0].direction,'out');
assert.deepEqual((await effective(14)).map(x=>x.direction),['in','out']);
assert.equal((await db.query('select count(*)::int n from public.inlist_v2_punches')).rows[0].n,countBefore);
for(const fn of ['weekly_off_shift_kind(date,timestamptz,timestamptz)','effective_punches(uuid,uuid,date,date,boolean)','effective_payroll_punches(uuid,uuid,date,date,boolean)']){
 const ac=(await db.query("select has_function_privilege('anon',$1,'execute') a,has_function_privilege('authenticated',$1,'execute') b",['inlist_v2_private.'+fn])).rows[0];assert.deepEqual(ac,{a:false,b:false});
}
// Run the actual existing reconciler (unchanged by the migration) twice.
await db.query("insert into inlist_v2_private.leave_policy values($1,true,$2,$2,$2,$2,'[]',true,360,2,0)",[org,day]);
for(let n=1;n<=19;n++){
 await db.query("insert into public.inlist_v2_members values($1,$2,true,false,'employee')",[id(n),org]);
 for(let i=0;i<2;i++)await db.query("select inlist_v2_private.leave_reconcile($1,$2,'2027-01-05')",[org,id(n)]);
}
const credits=(await db.query("select member_id,earned_on::text d,amount,source from inlist_v2_private.leave_lots order by member_id")).rows;
assert.deepEqual(credits, [1,2,3,4,5,17,19].map(n=>({member_id:id(n),d:day,amount:1,source:'biometric'})));
console.log('PASS actual CO reconciliation: seven eligible 1-day credits, repeat run no double credit, 330-minute duty no credit at 360 threshold.');
console.log('PASS M/E/N reversed endpoints, duplicate scans, overnight duty date, month/day consistency, payroll parity, CO minutes, explicit correction, mixed sources, incomplete/ambiguous scans, prior night, prospective cutoff, tenant and ACL.');
await db.close();
