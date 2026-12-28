-- Dedicated optional company controls. Never changes the core feature list,
-- operational plan, login, attendance, payroll, roster or biometric mappings.
create table inlist_v2_private.hr_extension_permissions (
 org_id uuid primary key references public.inlist_v2_organizations(id) on delete cascade,
 recruitment boolean not null default false,
 branch_transfer boolean not null default false,
 employee_feedback boolean not null default false,
 smart_roster boolean not null default false,
 updated_at timestamptz not null default now()
);
alter table inlist_v2_private.hr_extension_permissions enable row level security;
revoke all on inlist_v2_private.hr_extension_permissions from public,anon,authenticated;
create function inlist_v2_private.hr_extension_enabled(p_org uuid,p_key text)
returns boolean language sql stable set search_path='' as $$
 select coalesce((select case p_key when 'recruitment' then p.recruitment
 when 'branch_transfer' then p.branch_transfer when 'employee_feedback' then p.employee_feedback
 when 'smart_roster' then p.smart_roster else false end
 from inlist_v2_private.hr_extension_permissions p
 join public.inlist_v2_organizations o on o.id=p.org_id
 where p.org_id=p_org and o.active and o.archived_at is null and o.suspended_at is null),false)
$$;
revoke all on function inlist_v2_private.hr_extension_enabled(uuid,text) from public,anon,authenticated;
create function public.inlist_v2_hr_extension_permissions(p_org uuid,p_action text default 'get',p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare o public.inlist_v2_organizations%rowtype;m public.inlist_v2_members%rowtype;
 p inlist_v2_private.hr_extension_permissions%rowtype;dev boolean; flags jsonb;why text;
begin
 if auth.uid() is null or inlist_v2_private.verified_email() is null then raise exception 'Verified sign in required';end if;
 dev=coalesce(inlist_v2_private.is_verified_developer(),false);
 select * into o from public.inlist_v2_organizations where id=p_org;
 if not found then raise exception 'Company unavailable';end if;
 if not dev then
  select * into m from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid()
   and email=inlist_v2_private.verified_email() and enabled and not suspended and staff_trashed_at is null;
  if not found or not o.active or o.archived_at is not null or o.suspended_at is not null then raise exception 'Company access denied';end if;
 end if;
 if p_action='set' then
  if not dev then raise exception 'Master Developer required';end if;
  if not o.active or o.archived_at is not null or o.suspended_at is not null then raise exception 'Activate company first';end if;
  perform pg_advisory_xact_lock(hashtextextended(p_org::text||':hr_extension_permissions',0));
 elsif p_action is distinct from 'get' then raise exception 'Unknown permissions action';end if;
 select * into p from inlist_v2_private.hr_extension_permissions where org_id=p_org;
 flags=jsonb_build_object('recruitment',coalesce(p.recruitment,false),'branch_transfer',coalesce(p.branch_transfer,false),
 'employee_feedback',coalesce(p.employee_feedback,false),'smart_roster',coalesce(p.smart_roster,false));
 if p_action='get' then return jsonb_build_object('flags',flags,'company',o.name,'master',dev);end if;
 why=trim(coalesce(p_data->>'reason',''));
 if length(why) not between 3 and 500 then raise exception 'Audit reason required';end if;
 if p_data->'expected' is distinct from flags then raise exception 'Permissions changed; reopen and review';end if;
 if jsonb_typeof(p_data->'flags') is distinct from 'object' or exists (
 select 1 from jsonb_object_keys(flags) k where jsonb_typeof(p_data->'flags'->k) is distinct from 'boolean'
 ) or (select count(*) from jsonb_object_keys(p_data->'flags'))<>4 then raise exception 'Invalid permission values';end if;
 if p_data->'flags'=flags then return jsonb_build_object('flags',flags,'company',o.name,'master',dev);end if;
 insert into inlist_v2_private.hr_extension_permissions(org_id,recruitment,branch_transfer,employee_feedback,smart_roster)
 values(p_org,(p_data->'flags'->>'recruitment')::boolean,(p_data->'flags'->>'branch_transfer')::boolean,
 (p_data->'flags'->>'employee_feedback')::boolean,(p_data->'flags'->>'smart_roster')::boolean)
 on conflict(org_id) do update set recruitment=excluded.recruitment,branch_transfer=excluded.branch_transfer,
 employee_feedback=excluded.employee_feedback,smart_roster=excluded.smart_roster,updated_at=now();
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details)
 values(p_org,auth.uid(),'developer:hr_extension_permissions',p_org,jsonb_build_object('old',flags,'new',p_data->'flags','reason',why));
 return jsonb_build_object('flags',p_data->'flags','company',o.name,'master',dev);
end $$;
revoke all on function public.inlist_v2_hr_extension_permissions(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_hr_extension_permissions(uuid,text,jsonb) to authenticated;
