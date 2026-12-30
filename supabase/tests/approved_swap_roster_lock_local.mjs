// Isolated PostgreSQL regression: no production access or real staff.
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
const {PGlite}=await import(process.env.PGLITE_MODULE||'@electric-sql/pglite');
const db=new PGlite();
const read=filename=>fs.readFile(new URL('../migrations/'+filename,import.meta.url),'utf8');
const fn=(src,name)=>{const start=src.indexOf('create or replace function inlist_v2_private.'+name+'(');assert(start>=0);return src.slice(start,src.indexOf('$$;',src.indexOf('$$',start)+2)+3)};
const uuid=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const [org,other,owner,manager,hr,admin,staff,peer,third,otherOwner,master,regional,unscoped,disabled,unverified]=[1,2,3,4,5,6,7,8,9,10,11,12,13,14,15].map(uuid);
const day='2027-01-03',otherDay='2027-01-04';
await db.exec(`
create role anon; create role authenticated;
create schema auth; create schema inlist_v2_private;
create table auth.users(id uuid primary key,email text,email_confirmed_at timestamptz);
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
create function inlist_v2_private.verified_email() returns text language sql stable security definer set search_path='' as $$select lower(email) from auth.users where id=auth.uid() and email_confirmed_at is not null$$;
create table public.inlist_v2_developers(email text primary key,enabled boolean default true);
create table public.inlist_v2_organizations(id uuid primary key,active boolean default true,archived_at timestamptz,developer_state text default '',developer_city text default '');
create table public.inlist_v2_members(id uuid primary key,org_id uuid,email text,auth_id uuid,role text,enabled boolean default true,suspended boolean default false,staff_trashed_at timestamptz);
create table inlist_v2_private.regional_developers(email text primary key,enabled boolean,city_scopes text[],company_ids uuid[],permissions text[]);
create table public.inlist_v2_requests(id int primary key,org_id uuid,member_id uuid,start_date date,end_date date,kind text,status text,details jsonb);
create table public.inlist_v2_rosters(id int primary key,org_id uuid,member_id uuid,work_date date,shift_name text,published boolean default true,unique(org_id,member_id,work_date));
insert into public.inlist_v2_organizations(id) values ('${org}'),('${other}');
`);
const masterSrc=await read('20261226012000_developer_profile_controls.sql');
const regionalSrc=await read('20261226024500_master_regional_developer_scoping.sql');
await db.exec(fn(masterSrc,'is_verified_developer'));await db.exec(fn(regionalSrc,'regional_can'));
for(const [id,company,role] of [[owner,org,'owner'],[manager,org,'incharge'],[hr,org,'hr'],[admin,org,'admin'],[staff,org,'employee'],[peer,org,'employee'],[third,org,'employee'],[otherOwner,other,'owner'],[disabled,org,'owner'],[unverified,org,'owner']]){
 await db.query('insert into auth.users values ($1,$2,$3)',[id,id+'@example.invalid',id===unverified?null:new Date().toISOString()]);
 await db.query('insert into public.inlist_v2_members(id,org_id,email,auth_id,role,enabled) values($1,$2,$3,$1,$4,$5)',[id,company,id+'@example.invalid',role,id!==disabled]);
}
for(const id of [master,regional,unscoped])await db.query('insert into auth.users values($1,$2,now())',[id,id+'@example.invalid']);
await db.query('insert into public.inlist_v2_developers(email) values($1)',[master+'@example.invalid']);
await db.query("insert into inlist_v2_private.regional_developers values($1,true,'{}',array[$2::uuid],array['roster']),($3,true,'{}',array[$2::uuid],array['attendance'])",[regional+'@example.invalid',org,unscoped+'@example.invalid']);
const migration=await read('20261230171000_approved_swap_roster_lock.sql');await db.exec(migration);
const actor=id=>db.query("select set_config('request.jwt.claim.sub',$1,false)",[id||'']);
const ins=(id,o,m,d,shift)=>db.query('insert into public.inlist_v2_rosters(id,org_id,member_id,work_date,shift_name) values($1,$2,$3,$4,$5)',[id,o,m,d,shift]);
const change=(id,shift='changed')=>db.query('update public.inlist_v2_rosters set shift_name=$1 where id=$2',[shift,id]);
const get=async id=>(await db.query('select shift_name from public.inlist_v2_rosters where id=$1',[id])).rows[0].shift_name;
const blocked=async p=>assert.rejects(p,e=>e.code==='42501'&&/Approved Shift Swap roster is locked/.test(e.message));
await actor(manager);
await ins(1,org,staff,day,'Morning');await ins(2,org,peer,day,'Evening');await ins(3,org,staff,otherDay,'General');await ins(4,org,third,day,'General');await ins(5,other,staff,day,'General');
await db.query("insert into public.inlist_v2_requests values (1,$1,$2,$3,$3,'swap','pending',$4)",[org,staff,day,JSON.stringify({partner_id:peer})]);
await change(3,'Night');assert.equal(await get(3),'Night');
await actor(peer);
// Simulate actual peer-final transaction order: exchange roster first, then approve.
await db.exec("begin;update public.inlist_v2_rosters set shift_name=case id when 1 then 'Evening' else 'Morning' end where id in(1,2);update public.inlist_v2_requests set status='approved' where id=1;commit;");
assert.equal(await get(1),'Evening');assert.equal(await get(2),'Morning');
for(const id of [manager,hr,admin,staff,peer,otherOwner,unscoped,disabled,unverified,null]){
 await actor(id);await blocked(change(1));await blocked(change(2));
}
await actor(manager);await blocked(db.query('delete from public.inlist_v2_rosters where id=2'));
await blocked(db.query("update public.inlist_v2_rosters set published=false where id=1"));
await blocked(db.query('update public.inlist_v2_rosters set work_date=$1 where id=1',[otherDay]));
await blocked(db.query("insert into public.inlist_v2_rosters(id,org_id,member_id,work_date,shift_name) values(10,$1,$2,$3,'changed') on conflict(org_id,member_id,work_date) do update set shift_name=excluded.shift_name",[org,staff,day]));
await blocked(db.query("update public.inlist_v2_rosters set shift_name='Batch overwrite' where id in (1,3)"));
assert.equal(await get(3),'Night'); // whole statement rolled back
await change(3,'Morning');await change(4,'Evening');await change(5,'Night');
assert.equal(await get(1),'Evening');assert.equal(await get(2),'Morning');
for(const id of [owner,master,regional]){await actor(id);await change(1,'Authorized edit');await change(2,'Authorized edit 2');}
await actor(owner);await db.query('delete from public.inlist_v2_rosters where id=2');
await actor(manager);await blocked(ins(2,org,peer,day,'Reinsert'));
await actor(master);await ins(2,org,peer,day,'Restored by developer');
await actor(manager);await blocked(change(2));
const grants=await db.query("select has_function_privilege('authenticated','inlist_v2_private.guard_approved_swap_roster()','EXECUTE') x,has_function_privilege('anon','inlist_v2_private.approved_swap_roster_locked(uuid,uuid,date)','EXECUTE') y");
assert.deepEqual(grants.rows,[{x:false,y:false}]);
await db.close();
console.log('PASS: pending peer exchange, both approved duty dates, all subordinate roles denied, same-tenant/date isolation, Owner and authorized regional/Master Developer overrides, atomic batch/upsert, delete/reinsert and private helper grants.');
