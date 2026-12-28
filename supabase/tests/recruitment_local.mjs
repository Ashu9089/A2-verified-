// Disposable PGlite PostgreSQL harness. Run only with isolated synthetic records.
// With PGLITE_MODULE set to local installation's absolute dist/index.js, no network or production connection required.
import fs from 'node:fs/promises';
import {fileURLToPath} from 'node:url';
const root=new URL('../../',import.meta.url);
const source=async p=>fs.readFile(new URL(p,root),'utf8');
const {PGlite}=await import(process.env.PGLITE_MODULE||'@electric-sql/pglite');
const db=new PGlite();
const mig=async file=>source('supabase/migrations/'+file);
const fn=(sql,n)=>{const marker='create or replace function inlist_v2_private.'+n+'(';const i=sql.indexOf(marker);if(i<0)throw Error(n);return sql.slice(i,sql.indexOf('$$;',sql.indexOf('$$',i)+2)+3);};
const baseline=String.raw`
create schema auth;create schema inlist_v2_private;
create role anon;create role authenticated;
create table auth.users(id uuid primary key default gen_random_uuid(),email text,email_confirmed_at timestamptz);
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
create function inlist_v2_private.verified_email() returns text language sql stable security definer set search_path='' as $$select lower(email) from auth.users where id=auth.uid() and email_confirmed_at is not null$$;
create table public.inlist_v2_developers(email text primary key,enabled boolean not null default true);
create table public.inlist_v2_organizations(id uuid primary key,code text,name text,org_type text,active boolean not null default true,max_staff int,features text[],role_permissions jsonb,archived_at timestamptz,suspended_at timestamptz);
create table public.inlist_v2_branches(id uuid primary key,org_id uuid not null references public.inlist_v2_organizations(id),code text,name text);
create table public.inlist_v2_members(id uuid primary key,org_id uuid not null references public.inlist_v2_organizations(id),email text,employee_code text not null,name text,department text,designation text,role text,branch_id uuid references public.inlist_v2_branches(id),manager_id uuid,enabled boolean not null default true,suspended boolean not null default false,auth_id uuid,staff_trashed_at timestamptz, developer_locked_fields text[] not null default '{}', developer_blocked_features text[] not null default '{}',developer_management_permissions text[],personal_details jsonb not null default '{}',unique(org_id,employee_code));
create table public.inlist_v2_records(id uuid primary key default gen_random_uuid(),org_id uuid,member_id uuid,kind text,title text,data jsonb,updated_at timestamptz not null default now());
create table public.inlist_v2_audit(org_id uuid,actor uuid,action text,item_id uuid,details jsonb);
create function inlist_v2_private.assert_workspace_available(p_org uuid) returns void language sql as $$select$$; -- unrelated maintenance subsystem not simulated
insert into auth.users(email,email_confirmed_at) values('master@example.invalid',now()),('owner@example.invalid',now()),('hr@example.invalid',now()),('emp@example.invalid',now());
insert into public.inlist_v2_developers(email) values('master@example.invalid');
`;
try{
 await db.exec(baseline);
 const ind=await mig('20261226012600_individual_permissions.sql');
 const dev=await mig('20261226012000_developer_profile_controls.sql');

 await db.exec(['member_feature_allowed','management_allowed','can_manage'].map(n=>fn(ind,n)).join('\n'));
 await db.exec(fn(dev,'is_verified_developer'));
 await db.exec(await mig('20261229002300_hr_extension_permissions.sql'));
 await db.exec('begin;');
 await db.exec(await mig('20261229002301_recruitment_center.sql'));
 const result=await db.exec(await source('supabase/tests/recruitment_fixture.sql'));
 console.log(result.at(-1).rows[0].result);
 await db.exec('rollback;');
 const clean=await db.query("select to_regclass('inlist_v2_private.recruitment_vacancies') is null as rolled_back, (select count(*) from public.inlist_v2_members)=0 as no_members");
 if(!clean.rows[0].rolled_back||!clean.rows[0].no_members)throw Error('Cleanup check failed');
 console.log('PASS: local rollback leaves no recruitment table or synthetic staff');
}catch(e){console.error(e.message,e.detail||'',e.where||'');process.exitCode=1;}finally{await db.close();}
