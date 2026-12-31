import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';const {PGlite}=await import(process.env.PGLITE_MODULE||'@electric-sql/pglite');const db=new PGlite();
const uuid=n=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0'),org=uuid(1),other=uuid(2),owner=uuid(10),staff=uuid(11),peer=uuid(12),hidden=uuid(13),foreign=uuid(14),ownerUser=uuid(100),staffUser=uuid(101);
await db.exec(`
create role anon;create role authenticated;create schema inlist_v2_private;create schema auth;
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('app.user',true),'')::uuid$$;
create function inlist_v2_private.verified_email() returns text language sql stable as $$select current_setting('app.email',true)$$;
create function inlist_v2_private.assert_workspace_available(uuid) returns void language sql as $$select$$;
create table public.inlist_v2_organizations(id uuid primary key,name text,features text[],active bool default true,archived_at timestamptz,suspended_at timestamptz);
create table public.inlist_v2_members(id uuid primary key,org_id uuid,auth_id uuid,email text,name text,employee_code text,role text,department text,designation text,enabled bool default true,suspended bool default false,staff_trashed_at timestamptz,developer_blocked_features text[] default '{}',created_at timestamptz default now(),manager_id uuid,unique(org_id,id));
create table inlist_v2_private.profile_photos(org_id uuid,kind text,subject_id uuid,image_data bytea);
create table inlist_v2_private.careers_applications(org_id uuid);
create table public.inlist_v2_audit(org_id uuid,actor uuid,action text,item_id uuid,details jsonb);
create function public.inlist_v2_company_backup(p_org uuid,p_reason text) returns jsonb language plpgsql as $$begin return jsonb_build_object('version',5,'inlist_v2_private.careers_applications',coalesce((select jsonb_agg(to_jsonb(t)) from inlist_v2_private.careers_applications t where t.org_id=p_org),'[]'::jsonb),'dummy',true);end$$;
insert into public.inlist_v2_organizations values('${org}','QA hospital',array['directory'],true,null,null),('${other}','Other company',array['directory'],true,null,null);
insert into public.inlist_v2_members(id,org_id,auth_id,email,name,employee_code,role,department,designation,manager_id) values
('${owner}','${org}','${ownerUser}','owner@example.invalid','QA Owner','QA00','owner','Management','Owner',null),
('${staff}','${org}','${staffUser}','staff@example.invalid','QA Staff','QA01','employee','Nursing','Nurse','${owner}'),
('${peer}','${org}',null,'peer@example.invalid','QA Peer','QA02','employee','Nursing','Nurse','${owner}'),
('${hidden}','${org}',null,'hidden@example.invalid','Unselected','QA03','employee','Nursing','Nurse','${owner}'),
('${foreign}','${other}',null,'foreign@example.invalid','Foreign','QA04','employee','Nursing','Nurse',null);
insert into inlist_v2_private.profile_photos values('${org}','staff','${staff}',decode('010203','hex'));
`);
await db.exec(readFileSync(new URL('../supabase/migrations/20261231044000_company_directory_hierarchy.sql',import.meta.url),'utf8'));
const sign=(uid,email)=>db.query("select set_config('app.user',$1,false),set_config('app.email',$2,false)",[uid,email]);
const rpc=async(action,data={},o=org)=>(await db.query('select public.inlist_v2_company_directory($1,$2,$3::jsonb) result',[o,action,JSON.stringify(data)])).rows[0].result;
await sign(ownerUser,'owner@example.invalid');let r=await rpc('children');assert.equal(r.root.id,owner);assert.equal(r.people,1);assert.deepEqual(r.rows,[]);
await rpc('add',{member_id:staff});await rpc('add',{member_id:peer,parent_id:staff});r=await rpc('children');assert.equal(r.rows.length,1);assert.equal(r.rows[0].id,staff);assert.equal(r.rows[0].image,'AQID');assert.equal(r.rows[0].children,1);assert.equal((await rpc('children',{parent_id:staff})).rows[0].id,peer);
assert.equal((await rpc('search',{q:'Unselected'})).rows.length,0);
await assert.rejects(rpc('add',{member_id:foreign}),/Active staff/);
let edit=(await rpc('edit')).rows;const lead=edit.find(x=>x.id===staff),child=edit.find(x=>x.id===peer);
await assert.rejects(rpc('move',{member_id:staff,parent_id:peer,expected_updated_at:lead.updated_at}),/cycle/);
await assert.rejects(rpc('remove',{member_id:staff,expected_updated_at:lead.updated_at}),/team members/);
await assert.rejects(rpc('move',{member_id:peer,expected_updated_at:'2020-01-01'}),/changed/);
await sign(staffUser,'staff@example.invalid');assert.equal((await rpc('search',{q:'QA'})).rows.length,2);await assert.rejects(rpc('candidates'),/Owner permission/);await assert.rejects(rpc('add',{member_id:hidden}),/Owner permission/);await assert.rejects(rpc('children',{},other),/access denied/);
await db.query("update public.inlist_v2_members set developer_blocked_features=array['directory'] where id=$1",[staff]);await assert.rejects(rpc('children'),/access denied/);
await sign(ownerUser,'owner@example.invalid');await db.query('update public.inlist_v2_members set enabled=false where id=$1',[staff]);assert.equal((await rpc('children')).rows.length,0);assert.equal((await rpc('edit')).rows.length,2);
await rpc('move',{member_id:peer,expected_updated_at:child.updated_at});assert.equal((await rpc('children')).rows[0].id,peer);await rpc('remove',{member_id:staff,expected_updated_at:lead.updated_at});
assert.equal((await db.query('select manager_id from public.inlist_v2_members where id=$1',[peer])).rows[0].manager_id,owner);
for(let i=30;i<46;i++){let id=uuid(i);await db.query("insert into public.inlist_v2_members(id,org_id,name,employee_code,role) values($1,$2,$3,$4,'employee')",[id,org,'QA '+i,'QA'+i]);await rpc('add',{member_id:id})}
r=await rpc('children');assert.equal(r.rows.length,13);assert.equal(r.more,true);assert.equal((await rpc('children',{offset:12})).rows.length,5);
const acl=(await db.query("select has_table_privilege('authenticated','inlist_v2_private.directory_nodes','select') can_table,has_function_privilege('anon','public.inlist_v2_company_directory(uuid,text,jsonb)','execute') anon_rpc,has_function_privilege('authenticated','public.inlist_v2_company_directory(uuid,text,jsonb)','execute') auth_rpc")).rows[0];assert.deepEqual(acl,{can_table:false,anon_rpc:false,auth_rpc:true});
const archive=(await db.query("select public.inlist_v2_company_backup($1,'QA') result",[org])).rows[0].result;assert.equal(archive.version,6);assert.equal(archive['inlist_v2_private.directory_nodes'].length,17);
console.log('PASS directory schema: owner-only, tenant, selected photos, pages, inactive subtree repair, stale and cycle, unchanged manager, backup V6.');
await db.close();
