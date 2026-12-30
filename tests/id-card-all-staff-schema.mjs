import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';const {PGlite}=await import(process.env.PGLITE_MODULE||'@electric-sql/pglite');const db=new PGlite();
const org='10000000-0000-4000-8000-000000000001',other='10000000-0000-4000-8000-000000000002',staff='20000000-0000-4000-8000-000000000001',owner='20000000-0000-4000-8000-000000000002',peer='20000000-0000-4000-8000-000000000003',foreign='20000000-0000-4000-8000-000000000004',u='30000000-0000-4000-8000-000000000001',uo='30000000-0000-4000-8000-000000000002',up='30000000-0000-4000-8000-000000000003',master='30000000-0000-4000-8000-000000000004',regional='30000000-0000-4000-8000-000000000005';
await db.exec(`
create role anon;create role authenticated;create schema inlist_v2_private;create schema auth;
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('app.user',true),'')::uuid$$;
create function inlist_v2_private.verified_email() returns text language sql stable as $$select current_setting('app.email',true)$$;
create function inlist_v2_private.is_verified_developer() returns bool language sql stable as $$select current_setting('app.email',true)='master@example.invalid'$$;
create function inlist_v2_private.regional_can(p_org uuid,p_permission text) returns bool language sql stable as $$select inlist_v2_private.is_verified_developer() or (p_org='${org}' and current_setting('app.email',true)='regional@example.invalid')$$;
create function inlist_v2_private.assert_workspace_available(uuid) returns void language sql as $$select$$;
create function inlist_v2_private.current_support_access(uuid) returns jsonb language sql as $$select '{}'::jsonb$$;
create table public.inlist_v2_organizations(id uuid primary key,name text,developer_city text,active bool default true,archived_at timestamptz,suspended_at timestamptz);
create table public.inlist_v2_branches(id uuid,org_id uuid,name text);
create table public.inlist_v2_members(id uuid primary key,org_id uuid,auth_id uuid,email text,name text,phone text,employee_code text,role text,department text,designation text,branch_id uuid,enabled bool default true,suspended bool default false,unique(org_id,id));
create table inlist_v2_private.profile_photos(org_id uuid,kind text,subject_id uuid,image_data bytea);
create table public.inlist_v2_audit(org_id uuid,actor uuid,action text,item_id uuid,details jsonb);
create function public.inlist_v2_snapshot(p_org uuid) returns jsonb language sql as $$select jsonb_build_object('support_permissions',inlist_v2_private.current_support_access(p_org))$$;
create function public.inlist_v2_service_status(p_org uuid) returns jsonb language sql as $$select jsonb_build_object('support_permissions',inlist_v2_private.current_support_access(p_org))$$;
insert into public.inlist_v2_organizations(id,name) values('${org}','QA hospital'),('${other}','Other company');
insert into public.inlist_v2_members(id,org_id,auth_id,email,name,employee_code,role,department,designation) values
('${staff}','${org}','${u}','staff@example.invalid','QA staff','QA01','employee','QA','Nurse'),
('${owner}','${org}','${uo}','owner@example.invalid','QA owner','QA00','owner','QA','Owner'),
('${peer}','${org}','${up}','peer@example.invalid','QA peer','QA02','employee','QA','Nurse'),
('${foreign}','${other}',null,'foreign@example.invalid','Foreign Staff','QA01','employee','QA','Nurse');
`);
const v40=readFileSync(new URL('../supabase/migrations/20261228000100_digital_identity_cards.sql',import.meta.url),'utf8');await db.exec(v40);
const sign=async(id,email)=>db.query("select set_config('app.user',$1,false),set_config('app.email',$2,false)",[id,email]);
const rpc=async(action,payload={},oid=org)=>(await db.query('select public.inlist_v2_id_card($1,$2,$3::jsonb) result',[oid,action,JSON.stringify(payload)])).rows[0].result;
const publicCard=async(token)=>(await db.query('select public.inlist_v2_id_card_public($1) result',[token])).rows[0].result;
const get=()=>rpc('get',{member_id:staff});const permission=async()=> (await db.query('select public.inlist_v2_snapshot($1) result',[org])).rows[0].result.id_card_permissions;
await sign(u,'staff@example.invalid');let {share_token:token}=await rpc('share_enable',{member_id:staff,confirmed:true,include_contact:false});assert(await publicCard(token));
await db.exec(readFileSync(new URL('../supabase/migrations/20261231040700_id_card_individual_access.sql',import.meta.url),'utf8'));
assert(await publicCard(token));assert.deepEqual(await permission(),{enabled:true,download:false});assert.equal((await get()).can_download,false);await assert.rejects(rpc('download',{member_id:staff}),/download not permitted/);
await assert.rejects(rpc('set_access',{member_id:staff,card_enabled:false,download_allowed:true,reason:'QA',expected_updated_at:null}),/Master Developer/);
await sign(up,'peer@example.invalid');await assert.rejects(get(),/access denied/);
await sign(regional,'regional@example.invalid');assert.equal((await get()).can_manage_access,false);await assert.rejects(rpc('set_access',{member_id:staff,card_enabled:false,download_allowed:true,reason:'QA',expected_updated_at:null}),/Master Developer/);await assert.rejects(rpc('download',{member_id:staff}),/not permitted/);
await sign(master,'master@example.invalid');let r=await get();assert.equal(r.can_manage_access,true);assert.equal(r.can_download,true);
await rpc('set_access',{member_id:staff,card_enabled:false,download_allowed:true,expected_updated_at:r.metadata.updated_at,reason:'QA off'});
assert.equal(await publicCard(token),null);r=await get();assert.equal(r.card_enabled,false);assert.equal(r.can_download,true);assert.equal((await rpc('download',{member_id:staff})).card.employee_code,'QA01');assert.equal((await rpc('download',{member_id:staff})).share_token,null);
await assert.rejects(rpc('get',{member_id:foreign}),/unavailable/);
await sign(u,'staff@example.invalid');assert.deepEqual(await permission(),{enabled:false,download:false});await assert.rejects(get(),/disabled by Developer/);await assert.rejects(rpc('share_enable',{member_id:staff,confirmed:true}),/explicitly enable/);await assert.rejects(rpc('download',{member_id:staff}),/not permitted/);
await sign(uo,'owner@example.invalid');await assert.rejects(get(),/disabled by Developer/);await assert.rejects(rpc('download',{member_id:staff}),/not permitted/);
await sign(master,'master@example.invalid');r=await get();await rpc('set_access',{member_id:staff,card_enabled:true,download_allowed:true,expected_updated_at:r.metadata.updated_at,reason:'QA on'});
await sign(u,'staff@example.invalid');assert.deepEqual(await permission(),{enabled:true,download:true});r=await get();assert.equal(r.can_download,true);assert.equal(r.share_token,null);assert.equal(await publicCard(token),null);assert.equal((await rpc('download',{member_id:staff})).card.employee_code,'QA01');
const acl=(await db.query("select has_table_privilege('authenticated','inlist_v2_private.id_card_metadata','select') direct,has_function_privilege('anon','public.inlist_v2_id_card(uuid,text,jsonb)','execute') anon_exec,has_function_privilege('anon','public.inlist_v2_id_card_public(text)','execute') public_exec")).rows[0];assert.deepEqual(acl,{direct:false,anon_exec:false,public_exec:true});

await db.exec(readFileSync(new URL('../supabase/migrations/20261231042000_id_card_all_staff_access.sql',import.meta.url),'utf8'));
assert.deepEqual(await permission(),{enabled:true,download:true});
({share_token:token}=await rpc('share_enable',{member_id:staff,confirmed:true,include_contact:false}));assert(await publicCard(token));
await assert.rejects(rpc('company_access_get'),/Master Developer/);
await sign(regional,'regional@example.invalid');await assert.rejects(rpc('company_access_set',{method:'card',enabled:false,confirmed:true,expected_version:0,reason:'QA bulk'}),/Master Developer/);
await sign(master,'master@example.invalid');let all=await rpc('company_access_get');assert.equal(all.total_members,3);assert.equal(all.card_count,3);assert.equal(all.download_count,1);
await assert.rejects(rpc('company_access_set',{method:'card',enabled:false,confirmed:false,expected_version:all.version,reason:'QA bulk'}),/Confirm selected/);
all=await rpc('company_access_set',{method:'card',enabled:false,confirmed:true,expected_version:all.version,reason:'QA bulk off'});
assert.equal(all.card_count,0);assert.equal(all.download_count,1);assert.equal(await publicCard(token),null);
await sign(u,'staff@example.invalid');assert.deepEqual(await permission(),{enabled:false,download:false});await assert.rejects(get(),/disabled/);
await sign(uo,'owner@example.invalid');assert.deepEqual(await permission(),{enabled:false,download:false});await assert.rejects(rpc('get',{member_id:owner}),/disabled/);
await sign(master,'master@example.invalid');let current=await get();assert.equal(current.can_download,true);
await assert.rejects(rpc('set_access',{member_id:staff,card_enabled:true,download_allowed:true,expected_company_version:0,expected_updated_at:current.metadata.updated_at,reason:'QA stale'}),/Company access changed/);
await rpc('set_access',{member_id:staff,card_enabled:true,download_allowed:true,expected_company_version:current.company_access_version,expected_updated_at:current.metadata.updated_at,reason:'QA individual'});
await sign(u,'staff@example.invalid');assert.deepEqual(await permission(),{enabled:true,download:true});assert.equal((await get()).share_token,null);
await sign(master,'master@example.invalid');all=await rpc('company_access_get');assert.equal(all.card_count,1);
all=await rpc('company_access_set',{method:'download',enabled:true,confirmed:true,expected_version:all.version,reason:'QA all download'});
assert.equal(all.card_count,1);assert.equal(all.download_count,3);
await sign(up,'peer@example.invalid');assert.deepEqual(await permission(),{enabled:false,download:false});await assert.rejects(rpc('download',{member_id:peer}),/not permitted/);
await sign(master,'master@example.invalid');all=await rpc('company_access_set',{method:'card',enabled:true,confirmed:true,expected_version:all.version,reason:'QA all on'});assert.equal(all.card_count,3);assert.equal(all.download_count,3);assert.equal(await publicCard(token),null);
await sign(up,'peer@example.invalid');assert.deepEqual(await permission(),{enabled:true,download:true});assert.equal((await rpc('download',{member_id:peer})).card.employee_code,'QA02');
await sign(master,'master@example.invalid');const otherAll=await rpc('company_access_get',{},other);assert.equal(otherAll.card_all,true);assert.equal(otherAll.download_all,false);
const future='20000000-0000-4000-8000-000000000009';await db.query("insert into public.inlist_v2_members(id,org_id,auth_id,email,name,employee_code,role) values($1,$2,$3,'new@example.invalid','QA New','QA09','employee')",[future,org,'30000000-0000-4000-8000-000000000009']);await sign('30000000-0000-4000-8000-000000000009','new@example.invalid');assert.deepEqual(await permission(),{enabled:true,download:true});await rpc('share_enable',{member_id:future,confirmed:true});assert.deepEqual(await permission(),{enabled:true,download:true});
console.log('PASS: V87 and V88 private ACL, prior defaults, bulk OFF revokes links, owner included, independent switches, individual override, stale revision, future staff inherits, other company unchanged.');await db.close();
