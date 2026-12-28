const {PGlite}=await import(process.env.PGLITE_MODULE);
import {readFileSync} from 'node:fs';
import assert from 'node:assert/strict';
const db=new PGlite();
const read=p=>readFileSync(new URL('../../'+p,import.meta.url),'utf8');
await db.exec(read('supabase/tests/business_centers_fixture_schema.sql'));
await db.exec(`
alter table public.inlist_v2_organizations add column calendar_features text[] default array['roster'],add column edit_days int default 7;
create table public.inlist_v2_rosters(id uuid primary key default gen_random_uuid(),org_id uuid,member_id uuid,work_date date,start_at timestamptz,end_at timestamptz,shift_name text,published boolean default false,is_weekly_off boolean default false,shift_blocks jsonb default '[]',unique(org_id,member_id,work_date));
create table public.inlist_v2_requests(id uuid primary key default gen_random_uuid(),org_id uuid,member_id uuid,kind text,status text,start_date date,end_date date,details jsonb default '{}');
create function inlist_v2_private.assert_workspace_available(p_org uuid) returns void language plpgsql as $$begin return;end$$;
create function inlist_v2_private.notify(uuid,uuid,text,text) returns void language plpgsql as $$begin return;end$$;
`);
const perms=read('supabase/migrations/20261226012600_individual_permissions.sql');await db.exec(perms.slice(perms.indexOf('create or replace function inlist_v2_private.member_feature_allowed'),perms.indexOf('create or replace function inlist_v2_private.guard_developer_permission_changes')));
await db.exec(read('supabase/migrations/20261229002300_hr_extension_permissions.sql'));
await db.exec(read('supabase/migrations/20261226190500_roster_bulk_import.sql'));
await db.exec(read('supabase/migrations/20261229002304_smart_roster.sql'));
await db.exec(`
insert into auth.users values ('52000000-0000-4000-8000-000000000001','qa-owner@example.invalid',now()),('52000000-0000-4000-8000-000000000002','qa-worker@example.invalid',now());
insert into public.inlist_v2_organizations(id,code,name,org_type,role_permissions) values('52000000-0000-4000-8000-000000000021','QA','QA Hospital','Hospital','{}');
insert into public.inlist_v2_branches values('52000000-0000-4000-8000-000000000031','52000000-0000-4000-8000-000000000021','MAIN','Main');
insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,auth_id,branch_id,department,designation) values
('52000000-0000-4000-8000-000000000041','52000000-0000-4000-8000-000000000021','qa-owner@example.invalid','OWNER','QA Owner','owner','52000000-0000-4000-8000-000000000001','52000000-0000-4000-8000-000000000031','Nursing','Nurse'),
('52000000-0000-4000-8000-000000000042','52000000-0000-4000-8000-000000000021','qa-worker@example.invalid','QA01','QA Worker','employee','52000000-0000-4000-8000-000000000002','52000000-0000-4000-8000-000000000031','Nursing','Nurse'),
('52000000-0000-4000-8000-000000000043','52000000-0000-4000-8000-000000000021','qa-other@example.invalid','QA02','QA Leave','employee',null,'52000000-0000-4000-8000-000000000031','Nursing','Nurse'),
('52000000-0000-4000-8000-000000000044','52000000-0000-4000-8000-000000000021','qa-off@example.invalid','QA03','QA Off','employee',null,'52000000-0000-4000-8000-000000000031','Nursing','Nurse');
insert into public.inlist_v2_requests(org_id,member_id,kind,status,start_date,end_date) values ('52000000-0000-4000-8000-000000000021','52000000-0000-4000-8000-000000000043','leave','approved',(now() at time zone 'Asia/Kolkata')::date+1,(now() at time zone 'Asia/Kolkata')::date+31);
insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,is_weekly_off) select '52000000-0000-4000-8000-000000000021','52000000-0000-4000-8000-000000000044',d,d::timestamp at time zone 'Asia/Kolkata',(d::timestamp+interval '1 minute') at time zone 'Asia/Kolkata',true from (select (now() at time zone 'Asia/Kolkata')::date+i d from generate_series(1,31)i)x;
select set_config('request.jwt.claims','{"sub":"52000000-0000-4000-8000-000000000001","role":"authenticated"}',false);
`);
const org='52000000-0000-4000-8000-000000000021';
const dates=(await db.query("select ((now() at time zone 'Asia/Kolkata')::date+1)::text as from, ((now() at time zone 'Asia/Kolkata')::date+31)::text as through")).rows[0];
const cfg={branch_id:'52000000-0000-4000-8000-000000000031',department:'Nursing',designation:'Nurse',place:'ICU',...dates,night:1,morning:1};
const call=async (action,p_data)=> (await db.query('select public.inlist_v2_smart_roster($1,$2,$3::jsonb) r',[org,action,JSON.stringify(p_data)])).rows[0].r;
await assert.rejects(()=>call('preview',{config:cfg}),/not enabled/);
await db.exec("insert into inlist_v2_private.hr_extension_permissions(org_id,smart_roster) values('52000000-0000-4000-8000-000000000021',true)");
const p=await call('preview',{config:cfg});assert.equal(p.coverage.length,62);assert(p.plan.length>0&&p.plan.length<31);assert(p.plan.every(r=>r.employee_code==='QA01'));assert.equal((await db.query('select count(*)::int n from public.inlist_v2_rosters')).rows[0].n,31);
assert.equal(new Set(p.plan.map(r=>r.date)).size,p.plan.length);
for(let i=1;i<p.plan.length;i++)assert(Date.parse(p.plan[i].start_at)-Date.parse(p.plan[i-1].end_at)>=11*3600000);
await assert.rejects(()=>call('save',{config:cfg,confirmed:true,preview_hash:'bad'}),/regenerate/);
const result=await call('save',{config:cfg,confirmed:true,preview_hash:p.preview_hash});assert.equal(result.saved,p.plan.length);assert.equal(result.published,false);
assert.equal((await db.query('select count(*)::int n from public.inlist_v2_rosters where is_weekly_off')).rows[0].n,31);
await assert.rejects(()=>call('save',{config:cfg,confirmed:true,preview_hash:p.preview_hash}),/regenerate/);
await db.exec(`select set_config('request.jwt.claims','{"sub":"52000000-0000-4000-8000-000000000002","role":"authenticated"}',false)`);await assert.rejects(()=>call('preview',{config:cfg}),/permission required/);
await db.close();console.log('PASS isolated database: full 31-day coverage, leave/weekly off, 11-hour rest, no duplicated duty date, draft save, stale preview rejection, gate and role denial');
