// Local synthetic test for V55 only; no production mutations.
import fs from 'node:fs';
import assert from 'node:assert/strict';
const {PGlite}=await import(process.env.PGLITE_MODULE);
const db=new PGlite();
const read=p=>fs.readFileSync(new URL(p,import.meta.url),'utf8');
const mig=p=>read('../migrations/'+p);
const fn=(sql,n)=>{const i=sql.indexOf('create or replace function inlist_v2_private.'+n+'(');if(i<0)throw Error(n);return sql.slice(i,sql.indexOf('$$;',sql.indexOf('$$',i)+2)+3);};
try {
 await db.exec(read('./business_centers_fixture_schema.sql'));
 const perms=mig('20261226012600_individual_permissions.sql');
 await db.exec(['member_feature_allowed','management_allowed','can_manage'].map(n=>fn(perms,n)).join('\n'));
 await db.exec(`create function inlist_v2_private.assert_workspace_available(p_org uuid) returns void language sql as $$select$$;
 create table public.inlist_v2_rosters(id uuid primary key default gen_random_uuid(),org_id uuid,member_id uuid,published boolean,is_weekly_off boolean,work_date date,shift_blocks jsonb,start_at timestamptz,end_at timestamptz,shift_name text);
 create table public.inlist_v2_requests(org_id uuid,member_id uuid,kind text,status text,details jsonb,start_date date,end_date date);`);
 await db.exec(mig('20261228211501_duty_shortage.sql'));
 await db.exec(mig('20261229002300_hr_extension_permissions.sql'));
 const previous=mig('20261229103500_lifecycle_company_permission.sql');
 await db.exec(previous.slice(0,previous.indexOf('create or replace function public.inlist_v2_staff_lifecycle')));
 const org='10000000-0000-0000-0000-000000000001',other='10000000-0000-0000-0000-000000000002',branch='10000000-0000-0000-0000-000000000003',master='20000000-0000-0000-0000-000000000001',owner='20000000-0000-0000-0000-000000000002',incharge='20000000-0000-0000-0000-000000000003',manager='30000000-0000-0000-0000-000000000002',staff='30000000-0000-0000-0000-000000000003';
 await db.exec(`insert into auth.users values ('${master}','master@example.invalid',now()),('${owner}','owner@example.invalid',now()),('${incharge}','incharge@example.invalid',now());
 insert into public.inlist_v2_developers values ('master@example.invalid',true);
 insert into public.inlist_v2_organizations(id,code,name,role_permissions) values ('${org}','QA','Fixture','{"incharge":["roster"]}'),('${other}','OTHER','Other','{}');
 insert into public.inlist_v2_branches values ('${branch}','${org}','MAIN','Main');
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,auth_id,branch_id,department,manager_id) values
 ('30000000-0000-0000-0000-000000000001','${org}','owner@example.invalid','A','Owner','owner','${owner}','${branch}','Management',null),
 ('${manager}','${org}','incharge@example.invalid','B','Incharge','incharge','${incharge}','${branch}','Nursing',null),
 ('${staff}','${org}','staff@example.invalid','C','Staff','employee',null,'${branch}','Nursing','${manager}');
 insert into inlist_v2_private.hr_extension_permissions(org_id,recruitment,staff_lifecycle) values ('${org}',true,false);
 insert into public.inlist_v2_rosters(org_id,member_id,published,is_weekly_off,work_date,shift_blocks,start_at,end_at,shift_name)
 values ('${org}','${staff}',true,false,(now() at time zone 'Asia/Kolkata')::date,
 '[{"place":"ICU","type":"morning"}]',(((now() at time zone 'Asia/Kolkata')::date+time '08:00') at time zone 'Asia/Kolkata'),(((now() at time zone 'Asia/Kolkata')::date+time '14:00') at time zone 'Asia/Kolkata'),'Morning');`);
 const auth=id=>db.query("select set_config('request.jwt.claim.sub',$1,false)",[id]);
 const flags=async(oid,action='get',data={})=>(await db.query('select public.inlist_v2_hr_extension_permissions($1,$2,$3::jsonb) result',[oid,action,JSON.stringify(data)])).rows[0].result.flags;
 const shortage=async(oid,action='summary',data={})=>(await db.query('select public.inlist_v2_duty_shortage($1,$2,$3::jsonb) result',[oid,action,JSON.stringify(data)])).rows[0].result;
 await auth(owner);
 const r=await shortage(org,'save',{branch_id:branch,department:'Nursing',duty_place:'ICU',shift_type:'morning',start_time:'08:00',end_time:'14:00',minimum:2,manager_id:manager});
 assert(r.ok);
 const old=(await db.query('select to_jsonb(r) r from inlist_v2_private.duty_shortage_rules r')).rows[0].r;
 await db.exec(mig('20261229112400_duty_shortage_company_permission.sql'));
 const result=await shortage(org);assert.equal(result.rules.length,1);assert.equal(result.rows.find(x=>x.id===r.id).shortage,1);
 await auth(master);const before=await flags(org);assert.equal(before.duty_shortage,true);assert.equal(before.staff_lifecycle,false);assert.equal(before.recruitment,true);
 const off={...before,duty_shortage:false};assert.deepEqual(await flags(org,'set',{expected:before,flags:off,reason:'Disable shortage only'}),off);assert.equal((await flags(other)).duty_shortage,true);
 await auth(owner);await assert.rejects(()=>shortage(org),/disabled by Developer/);await assert.rejects(()=>shortage(org,'save',{}),/disabled by Developer/);
 await assert.rejects(()=>flags(org,'set',{expected:off,flags:before,reason:'No access'}),/Master Developer required/);
 await auth(incharge);await assert.rejects(()=>shortage(org),/disabled by Developer/);
 await auth(master);await flags(org,'set',{expected:off,flags:before,reason:'Enable shortage only'});
 await auth(incharge);assert.equal((await shortage(org)).rules.length,1);
 await auth(owner);assert.equal((await shortage(org)).rules.length,1);
 assert.deepEqual((await db.query('select to_jsonb(r) r from inlist_v2_private.duty_shortage_rules r')).rows[0].r,old);
 assert.equal((await db.query('select count(*)::int n from public.inlist_v2_rosters')).rows[0].n,1);
 const grants=(await db.query("select has_function_privilege('anon','public.inlist_v2_duty_shortage(uuid,text,jsonb)','execute') anon,has_table_privilege('authenticated','inlist_v2_private.duty_shortage_rules','select') direct")).rows[0];assert.deepEqual(grants,{anon:false,direct:false});
 console.log('PASS: initial ON, Owner/Incharge denied OFF, owner cannot re-enable, other company/flags preserved, re-enable restores rule/coverage, no roster mutation');
}finally{await db.close();}
