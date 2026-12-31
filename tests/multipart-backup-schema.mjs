import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const {PGlite}=await import(process.env.PGLITE_MODULE||'@electric-sql/pglite');
const db=new PGlite(),uuid=n=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0'),org=uuid(1),other=uuid(2),master=uuid(10),sid=uuid(11),sid2=uuid(12),staff=uuid(20);
let legacy=readFileSync(new URL('../supabase/migrations/20261229004001_backup_public_careers.sql',import.meta.url),'utf8').replace("  'inlist_v2_private.workflow_mail_scope'","  'inlist_v2_private.directory_nodes',coalesce((select jsonb_agg(to_jsonb(t)) from inlist_v2_private.directory_nodes t where t.org_id=p_org),'[]'::jsonb),\n  'inlist_v2_private.workflow_mail_scope'").replace("'version',5","'version',6");
const tableNames=[...new Set([...legacy.matchAll(/'((?:public|inlist_v2_private)\.[a-z0-9_]+)',coalesce/g)].map(m=>m[1]))];
assert.equal(tableNames.length,53);
await db.exec(`
create role anon;create role authenticated;create schema inlist_v2_private;create schema auth;create schema extensions;create schema cron;
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('app.user',true),'')::uuid$$;
create function auth.jwt() returns jsonb language sql stable as $$select jsonb_build_object('session_id',current_setting('app.sid',true))$$;
create function inlist_v2_private.is_verified_developer() returns boolean language sql stable as $$select auth.uid()='${master}'::uuid$$;
create table auth.sessions(id uuid primary key,user_id uuid,created_at timestamptz,not_after timestamptz);
-- PGlite does not provide pgcrypto PGP here: use reversible fixture-only functions.
-- Production pgcrypto PGP roundtrip is separately verified with a read-only synthetic query.
create function extensions.digest(bytea,text) returns bytea language sql as $$select decode(md5($1)||md5($1),'hex')$$;
create function extensions.gen_random_bytes(integer) returns bytea language sql as $$select decode(repeat('ab',$1),'hex')$$;
create function extensions.pgp_sym_encrypt_bytea(bytea,text,text) returns bytea language sql as $$select $1$$;
create function extensions.pgp_sym_decrypt_bytea(bytea,text) returns bytea language sql as $$select $1$$;
create function cron.schedule(text,text,text) returns integer language sql as $$select 1$$;
${tableNames.map(t=>'create table '+t+'(id uuid primary key default gen_random_uuid(),org_id uuid,code text,payload text,thread_id uuid,notification_id uuid,link_id uuid,lot_id uuid,actor uuid,action text,item_id uuid,details jsonb,created_at timestamptz default now());').join('\n')}
insert into auth.sessions values('${sid}','${master}',now(),null),('${sid2}','${master}',now(),null),('${uuid(21)}','${staff}',now(),null);
insert into public.inlist_v2_organizations(id,code) values('${org}','QA'),('${other}','OTHER');
insert into public.inlist_v2_records(org_id,payload) values('${org}',repeat('A',4600000)),('${other}','foreign data');
`);
await db.exec(legacy);
await db.exec(readFileSync(new URL('../supabase/migrations/20261231082500_multipart_company_backup.sql',import.meta.url),'utf8'));
const sign=(u,x)=>db.query("select set_config('app.user',$1,false),set_config('app.sid',$2,false)",[u,x]);
const rpc=async(action,data={},o=org)=>(await db.query('select public.inlist_v2_company_backup_parts($1,$2,$3::jsonb) result',[o,action,JSON.stringify(data)])).rows[0].result;
await sign(staff,uuid(21));await assert.rejects(rpc('start',{reason:'QA test'}),/Master Developer/);
await sign(master,sid);const m=await rpc('start',{reason:'QA test only'});
assert.equal(m.company_id,org);assert.equal(m.part_count,2);assert.equal(m.part_size,4194304);
await assert.rejects(rpc('part',{backup_id:m.backup_id,index:1},other),/not available/);
await sign(master,sid2);await assert.rejects(rpc('part',{backup_id:m.backup_id,index:1}),/not available/);
await assert.rejects(rpc('start',{reason:'Another session'}),/Another temporary export/);
await sign(master,sid);await db.query("update public.inlist_v2_records set payload='updated after staging' where org_id=$1",[org]);
const parts=[];for(let i=1;i<=m.part_count;i++){const p=await rpc('part',{backup_id:m.backup_id,index:i});assert.equal(p.index,i);parts.push(Buffer.from(p.payload,'base64'));}
const assembled=JSON.parse(Buffer.concat(parts).toString('utf8'));assert.equal(assembled.tables['public.inlist_v2_records'][0].payload.length,4600000);assert.equal(Object.keys(assembled.tables).length,53);assert.equal(assembled.company_code,'QA');assert.equal(assembled.tables['public.inlist_v2_records'].length,1);
await rpc('finish',{backup_id:m.backup_id});assert.equal((await db.query('select count(*) n from inlist_v2_private.backup_part_chunks')).rows[0].n,0);
await assert.rejects(rpc('part',{backup_id:m.backup_id,index:1}),/not available/);
const q=await rpc('start',{reason:'Cancel test'});await rpc('cancel',{backup_id:q.backup_id});assert.equal((await db.query('select count(*) n from inlist_v2_private.backup_part_jobs')).rows[0].n,0);
const e=await rpc('start',{reason:'Expiry test'});await db.query("update inlist_v2_private.backup_part_jobs set expires_at=now()-interval '1 minute' where id=$1",[e.backup_id]);await assert.rejects(rpc('part',{backup_id:e.backup_id,index:1}),/expired/);
if(process.env.V94_LARGE_SQL==='1'){
 await db.query("insert into public.inlist_v2_records(org_id,payload) select $1::uuid,repeat('L',3500000) from generate_series(1,12)",[org]);
 const large=await rpc('start',{reason:'Large synthetic export'});assert.ok(large.total_bytes>40*1024*1024);assert.ok(large.part_count>10);
 const end=await rpc('part',{backup_id:large.backup_id,index:large.part_count});assert.ok(end.plain_bytes>0&&end.plain_bytes<=4194304);
 await rpc('cancel',{backup_id:large.backup_id});assert.equal((await db.query('select count(*) n from inlist_v2_private.backup_part_jobs')).rows[0].n,0);
 console.log('PASS server fixture exceeds old 40 MiB cap and prepares multiple parts.');
}
const acl=(await db.query("select has_table_privilege('authenticated','inlist_v2_private.backup_part_jobs','select') job_read, has_table_privilege('anon','inlist_v2_private.backup_part_chunks','select') anon_chunk,has_function_privilege('anon','public.inlist_v2_company_backup_parts(uuid,text,jsonb)','execute') anon_rpc,has_function_privilege('authenticated','inlist_v2_private.company_backup_v6_data(uuid)','execute') raw_helper")).rows[0];assert.deepEqual(acl,{job_read:false,anon_chunk:false,anon_rpc:false,raw_helper:false});
console.log('PASS multipart DB migration fixture: exact V6 projection, tenant/session/master guards, consistent point-in-time data after updates, part indexing, finish/cancel/expiry and ACL. Crypto and cron mocked in disposable DB.');
await db.close();
