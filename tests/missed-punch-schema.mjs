import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const {PGlite}=await import(process.env.PGLITE_MODULE||'@electric-sql/pglite');const db=new PGlite();
const org='10000000-0000-4000-8000-000000000001',staff='20000000-0000-4000-8000-000000000001',other='20000000-0000-4000-8000-000000000002';
await db.exec(`
create role anon;create role authenticated;create schema inlist_v2_private;
create table public.inlist_v2_rosters(id uuid default gen_random_uuid(),org_id uuid,member_id uuid,work_date date,published bool,is_weekly_off bool,start_at timestamptz,end_at timestamptz,shift_blocks jsonb default '[]',shift_name text);
create table public.inlist_v2_requests(id uuid default gen_random_uuid(),org_id uuid,member_id uuid,start_date date,end_date date,kind text,status text);
create table public.inlist_v2_records(org_id uuid,kind text,data jsonb);
create table public.inlist_v2_punches(id uuid default gen_random_uuid(),org_id uuid,member_id uuid,work_date date,punch_at timestamptz,direction text,source text,raw_direction text);
create function inlist_v2_private.effective_punches(p_org uuid,p_member uuid,p_from date,p_to date,p_payroll bool) returns setof public.inlist_v2_punches language sql stable as $$select * from public.inlist_v2_punches where org_id=p_org and member_id=p_member and work_date between p_from and p_to$$;
create table public.inlist_v2_members(id uuid);create table public.inlist_v2_organizations(features text[],edit_days int);
create function inlist_v2_private.member_feature_allowed(a public.inlist_v2_members,f text) returns bool language sql as $$select true$$;
create function public.inlist_v2_action(p_action text,p_org uuid,p_data jsonb) returns jsonb language plpgsql as $$declare a public.inlist_v2_members;mid uuid;o public.inlist_v2_organizations;d date;d2 date;k text;dir text;ts timestamptz;calc jsonb;r public.inlist_v2_requests;begin
a.id='${staff}';mid=a.id;o.features=array['attendance'];o.edit_days=30;
if p_action='calendar_read' then return '{}'::jsonb;
elsif p_action='request_create' then
d=(p_data->>'start_date')::date;dir=p_data->>'direction';ts=(p_data->>'punch_at')::timestamptz;k='correction';
if k='correction' then
if ts is null then raise exception 'Choose the actual punch time for this roster duty date (next day for overnight), within the permitted correction window'; end if;
 end if;
elsif p_action='request_decide' then
if ts is null then raise exception 'Correction outside allowed window or invalid'; end if;
 insert into public.inlist_v2_punches(org_id) values(p_org);
end if; return '{"ok":true}';end$$;
`);
const migration=readFileSync(new URL('../supabase/migrations/20261231032000_smart_missed_punch.sql',import.meta.url),'utf8');
await db.exec(migration);
await db.exec(readFileSync(new URL('../supabase/migrations/20261231032500_missed_punch_requires_existing_scan.sql',import.meta.url),'utf8'));
const dates=(await db.query("select to_char((now() at time zone 'Asia/Kolkata')::date-n,'YYYY-MM-DD') d from generate_series(1,10) n order by n")).rows.map(x=>x.d);
const [complete,missingOut,missingIn,reverse,night,weekly,dupe,empty,foreign,manual]=dates;
const roster=async(d,start='08:00',end='14:00',off=false,overnight=false)=>db.query("insert into public.inlist_v2_rosters(org_id,member_id,work_date,published,is_weekly_off,start_at,end_at,shift_name) values($1,$2,$3,true,$4,($3::date+$5::time) at time zone 'Asia/Kolkata',($3::date+($6::int)+$7::time) at time zone 'Asia/Kolkata',$8)",[org,staff,d,off,start,overnight?1:0,end,overnight?'Night':'Morning']);
const punch=async(d,clock,dir,raw=dir,source='biometric',member=staff,offset=0)=>db.query("insert into public.inlist_v2_punches(org_id,member_id,work_date,punch_at,direction,raw_direction,source) values($1,$2,$3,($3::date+$4::int+$5::time) at time zone 'Asia/Kolkata',$6,$7,$8)",[org,member,d,offset,clock,dir,raw,source]);
for(const d of [complete,missingOut,missingIn,reverse,dupe,manual])await roster(d);
await roster(night,'20:00','08:00',false,true);await roster(weekly,'00:00','00:01',true);
await punch(complete,'08:00','in');await punch(complete,'14:00','out');
await punch(missingOut,'08:12','in');await punch(missingIn,'14:09','out');await punch(reverse,'08:00','in','out');await punch(night,'20:00','in');await punch(weekly,'08:00','in');
await punch(dupe,'08:00','in');await db.query("insert into public.inlist_v2_requests(org_id,member_id,start_date,end_date,kind,status) values($1,$2,$3,$3,'correction','pending')",[org,staff,dupe]);
await punch(foreign,'08:00','in','in','biometric',other);
await punch(manual,'08:00','in');await punch(manual,'14:00','out','out','manual');
const rows=(await db.query('select inlist_v2_private.missed_punch_choices($1,$2,$3,$4,30) rows',[org,staff,manual,complete])).rows[0].rows;
const row=d=>rows.find(x=>x.date===d);
assert.equal(row(complete),undefined);assert.equal(row(manual),undefined);assert.equal(row(dupe),undefined);
assert.equal(row(missingOut).direction,'out');assert.match(row(missingOut).suggested_at,/08:30:00/);
assert.equal(row(missingIn).direction,'in');assert.match(row(missingIn).suggested_at,/02:30:00/);
assert.equal(row(reverse).direction,'out');assert.equal(row(night).direction,'out');assert.equal(row(night).suggested_at.slice(0,10),new Date(Date.parse(night+'T00:00:00Z')+86400000).toISOString().slice(0,10));
assert.equal(row(weekly).direction,null);assert.equal(row(weekly).suggested_at,null);assert.equal(row(empty),undefined);assert.equal(row(foreign),undefined);
const action=async(d,dir)=>db.query("select public.inlist_v2_action('request_create',$1,$2::jsonb)",[org,JSON.stringify({start_date:d,direction:dir,punch_at:d+'T14:00:00+05:30'})]);
await assert.rejects(action(empty,'out'),/Date is complete/);await assert.rejects(action(foreign,'in'),/Date is complete/);await assert.rejects(action(complete,'out'),/Date is complete/);await assert.rejects(action(reverse,'in'),/missing punch direction/);await action(reverse,'out');
assert.equal((await db.query("select has_function_privilege('anon','inlist_v2_private.missed_punch_choices(uuid,uuid,date,date,integer,uuid)','execute') allowed")).rows[0].allowed,false);
console.log('PASS: present, manual complete and duplicate blocked; missing IN/OUT, normalized reversed OUT, overnight date, off/manual, no-punch days excluded, employee isolation and server request guard');
await db.close();
