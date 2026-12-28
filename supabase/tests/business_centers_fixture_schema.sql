create schema auth; create schema inlist_v2_private; create role anon; create role authenticated;
create table auth.users(id uuid primary key,email text,email_confirmed_at timestamptz);
create table auth.sessions(id uuid primary key,user_id uuid,created_at timestamptz default now(),not_after timestamptz);
create function auth.uid() returns uuid language sql stable as $$select coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub')::uuid$$;
create function auth.jwt() returns jsonb language sql stable as $$select coalesce(nullif(current_setting('request.jwt.claims',true),'')::jsonb,'{}')$$;
create table public.inlist_v2_developers(email text primary key,enabled boolean default true);
create table public.inlist_v2_organizations(id uuid primary key, code text unique,name text,org_type text,active boolean default true,expires_on date,plan text default 'free',report_export_mode text default 'feature',features text[] default array['attendance','reports','roster','leave','payroll','documents'],archived_at timestamptz,suspended_at timestamptz,role_permissions jsonb default '{}',max_staff int default 100,support_enabled boolean default true);
create table public.inlist_v2_branches(id uuid primary key,org_id uuid references public.inlist_v2_organizations(id),code text,name text);
create table public.inlist_v2_members(id uuid primary key,org_id uuid references public.inlist_v2_organizations(id),email text,employee_code text,name text,role text,auth_id uuid,branch_id uuid references public.inlist_v2_branches(id),enabled boolean default true,suspended boolean default false,staff_trashed_at timestamptz,support_hidden boolean default false,manager_id uuid,department text,designation text,developer_locked_fields text[] default '{}',developer_blocked_features text[] default '{}',developer_management_permissions text[],personal_details jsonb default '{}');
create table inlist_v2_private.regional_developers(email text,name text,created_by uuid,enabled boolean default true,permissions text[],company_ids uuid[]);
create table public.inlist_v2_punches(id uuid primary key default gen_random_uuid(),org_id uuid,member_id uuid,branch_id uuid,punch_at timestamptz,direction text,source text);
create table public.inlist_v2_audit(id uuid primary key default gen_random_uuid(),org_id uuid,actor uuid,action text,item_id uuid,details jsonb,created_at timestamptz default now());
create table public.inlist_v2_records(id uuid primary key default gen_random_uuid(),org_id uuid,member_id uuid,kind text,title text,data jsonb,created_at timestamptz default now(),updated_at timestamptz default now());
create table inlist_v2_private.leave_staff(org_id uuid,member_id uuid primary key,joining_date date,checked_at timestamptz);
create table inlist_v2_private.leave_policy(org_id uuid primary key,owner_edit boolean default true);
create table inlist_v2_private.appointment_letters(id uuid primary key default gen_random_uuid(),org_id uuid,member_id uuid,state text,deleted_at timestamptz,created_at timestamptz default now());
create function inlist_v2_private.verified_email() returns text language sql stable security definer set search_path='' as $$ select lower(email) from auth.users where id=auth.uid() and email_confirmed_at is not null $$;
create function inlist_v2_private.is_verified_developer() returns boolean language sql stable security definer set search_path='' as $$ select exists(select from public.inlist_v2_developers d where d.enabled and d.email=inlist_v2_private.verified_email()) $$;
-- Minimal fixture-only snapshot verifying membership remains enabled and expiry is not used for login.
create function public.inlist_v2_snapshot(p_org uuid) returns jsonb language plpgsql security definer set search_path='' as $$begin
 if p_org is null and inlist_v2_private.is_verified_developer() then return jsonb_build_object('organizations',coalesce((select jsonb_agg(to_jsonb(x)||jsonb_build_object('staff_count',(select count(*) from public.inlist_v2_members m where m.org_id=x.id and m.enabled),'branch_count',(select count(*) from public.inlist_v2_branches b where b.org_id=x.id))) from public.inlist_v2_organizations x),'[]'));end if;
 if not exists(select from public.inlist_v2_members m join public.inlist_v2_organizations o on o.id=m.org_id where m.org_id=p_org and m.auth_id=auth.uid() and m.enabled and not m.suspended and o.active and o.archived_at is null and o.suspended_at is null) then raise exception 'Company access denied';end if;
 return jsonb_build_object('ok',true);end$$;
