import assert from 'node:assert/strict';
import fs from 'node:fs';
const {PGlite}=await import(process.env.PGLITE_MODULE||'@electric-sql/pglite');
const db=new PGlite();
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const org=id(1),other=id(2),owner=id(3),auth=id(4),dev=id(5),second=id(6),auth2=id(7),otherOwner=id(8),otherAuth=id(9),empAuth=id(10);
const query=async(s,p=[])=> (await db.query(s,p)).rows;
const exec=s=>db.exec(s);
try {
 await exec(`create role anon;create role authenticated;create schema auth;create schema inlist_v2_private;
 create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('qa.uid',true),'')::uuid$$;
 create function inlist_v2_private.verified_email() returns text language sql stable as $$select nullif(current_setting('qa.email',true),'')$$;
 create function inlist_v2_private.assert_workspace_available(uuid) returns void language sql as $$select null::void$$;
 create function inlist_v2_private.is_verified_developer() returns boolean language sql stable as $$select auth.uid()='00000000-0000-4000-8000-000000000005'::uuid$$;
 grant usage on schema public,auth,inlist_v2_private to authenticated,anon;`);
 await exec(fs.readFileSync(process.env.QA_SCHEMA,'utf8'));
 await exec(`create function inlist_v2_private.member_feature_allowed(a public.inlist_v2_members,f text) returns boolean language sql stable as $$select coalesce(not(f=any(a.developer_blocked_features)),true)$$;
 create function inlist_v2_private.owner_department_breakdown(uuid,boolean,timestamptz) returns jsonb language sql as $$select '[]'::jsonb$$;
 create function inlist_v2_private.owner_presence_departments(uuid,boolean,timestamptz) returns jsonb language sql as $$select '[]'::jsonb$$;
 create function inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean) returns table(member_id uuid,punch_at timestamptz,direction text,work_date date,source text) language sql as $$select null::uuid,null::timestamptz,null::text,null::date,null::text where false$$;`);
 await exec(fs.readFileSync(process.env.QA_DASHBOARD,'utf8'));
 await exec(fs.readFileSync(new URL('../migrations/20270101131000_owner_upcoming_staff.sql',import.meta.url),'utf8'));
 const addOrg=async(k)=>query("insert into public.inlist_v2_organizations(id,name,active,features,calendar_features,developer_dashboard_history_enabled) values($1,'QA',true,array['roster','attendance','leave'],array['roster'],false)",[k]);
 await addOrg(org);await addOrg(other);
 const member=async(i,o,authId,code,role='employee',enabled=true,suspended=false)=>query("insert into public.inlist_v2_members(id,org_id,auth_id,email,employee_code,name,role,enabled,suspended,department,designation,developer_blocked_features) values($1,$2,$3,$4,$5,$5,$6,$7,$8,'Nursing','Nurse','{}')",[i,o,authId,code+'@example.invalid',code,role,enabled,suspended]);
 await member(owner,org,auth,'OWNER','owner');await member(second,org,auth2,'OWNER2','owner');await member(otherOwner,other,otherAuth,'OTHER','owner');await member(id(11),org,empAuth,'EMP');
 const now=(await query("select now() now"))[0].now;
 const shift=async(i,o,h,{published=true,off=false,blocks=null}={})=>query("insert into public.inlist_v2_rosters(id,org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off,shift_blocks) values(gen_random_uuid(),$1,$2,(($3::timestamptz+($4::int*interval '1 hour')) at time zone 'Asia/Kolkata')::date,$3::timestamptz+($4::int*interval '1 hour'),$3::timestamptz+(($4::int+12)*interval '1 hour'),'Night',$5,$6,coalesce($7::jsonb,'[]'))",[o,i,now,h,published,off,blocks?JSON.stringify(blocks):null]);
 for(let x=100;x<155;x++){await member(id(x),org,null,'QA'+x);await shift(id(x),org,2);}
 await shift(id(11),org,3);
 // Staff with an ongoing block and a second future block must appear in the
 // next scheduled group; duplicate blocks must not double-count.
 const at=h=>new Date(new Date(now).getTime()+h*3600000).toISOString();
 await member(id(159),org,null,'QA159');
 await shift(id(159),org,-2,{blocks:[{name:'Evening',place:'ICU',start_at:at(-2),end_at:at(1)},{name:'Night',place:'ICU',start_at:at(2),end_at:at(14)},{name:'Night',place:'ICU',start_at:at(2),end_at:at(14)}]});
 for(let x=160;x<166;x++)await member(id(x),x===165?other:org,null,'EX'+x,'employee',x!==162,x===163);
 await shift(id(160),org,1,{published:false});await shift(id(161),org,1,{off:true});await shift(id(162),org,1);await shift(id(163),org,1);await shift(id(164),org,1);await shift(id(165),other,1);
 await query("insert into public.inlist_v2_requests(org_id,member_id,kind,status,start_date,end_date,details) values($1,$2,'leave','approved',(now() at time zone 'Asia/Kolkata')::date-1,(now() at time zone 'Asia/Kolkata')::date+2,'{}')",[org,id(164)]);
 const login=async(uid,email)=>{await query("select set_config('qa.uid',$1,false),set_config('qa.email',$2,false)",[uid,email]);};
 const rpc=async(o,a,d={})=>(await query("select public.inlist_v2_dashboard_upcoming($1,$2,$3) v",[o,a,JSON.stringify(d)]))[0].v;
 const summary=async()=> (await query("select public.inlist_v2_dashboard($1,'summary','{}') v",[org]))[0].v;
 const perm=async(i,v,expected)=>rpc(org,'developer_save',{member_id:i,enabled:v,expected,reason:'Test permission'});
 await login(auth,'OWNER@example.invalid');assert(!('upcoming' in await summary()));await assert.rejects(()=>rpc(org,'list'),/disabled/);await assert.rejects(()=>perm(owner,true,false),/Master Developer/);
 await assert.rejects(()=>query("update public.inlist_v2_members set developer_upcoming_staff_enabled=true where id=$1",[owner]),/Master Developer/);
 await login(dev,'DEV@example.invalid');assert.equal((await rpc(org,'developer_get')).owners.length,2);await perm(owner,true,false);await assert.rejects(()=>perm(otherOwner,true,false),/Company Owner/);await assert.rejects(()=>perm(owner,false,false),/Permission changed/);
 await login(auth,'OWNER@example.invalid');let sr=(await summary()).upcoming;assert.equal(sr.count,56);assert(sr.start_at);let page=await rpc(org,'list',{slot:sr.start_at});assert.equal(page.rows.length,50);assert.equal(page.count,56);assert.equal(page.rows[0].employee_code,'QA100');assert.equal(page.rows[0].shift_name,'Night');assert.equal((await rpc(org,'list',{slot:sr.start_at,after:page.next})).rows.length,6);assert.equal((await rpc(org,'list',{slot:sr.start_at,q:'QA105'})).rows.length,1);await assert.rejects(()=>rpc(other,'list'),/Company Owner/);
 await login(auth2,'OWNER2@example.invalid');assert(!('upcoming' in await summary()));await assert.rejects(()=>rpc(org,'list'),/disabled/);
 await login(empAuth,'EMP@example.invalid');await assert.rejects(()=>rpc(org,'list'),/Company Owner/);
 await login(dev,'DEV@example.invalid');await perm(owner,false,true);await login(auth,'OWNER@example.invalid');await assert.rejects(()=>rpc(org,'list'),/disabled/);
 assert.deepEqual((await query("select has_function_privilege('anon','public.inlist_v2_dashboard_upcoming(uuid,text,jsonb)','execute') anon,has_function_privilege('authenticated','inlist_v2_private.upcoming_staff(uuid,timestamptz,timestamptz,text,text,boolean)','execute') private"))[0],{anon:false,private:false});
 console.log('PASS V104 actual dashboard summary integration, next shift 56 staff/50+6 pages, roster state/leave/tenant isolation, Owner-only deny/default, master individual allow/revoke, guarded writes and ACL');
}finally{await db.close();}
