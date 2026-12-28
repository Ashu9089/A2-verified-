-- Same-company current branch transfer; never rewrite historical attendance/roster/request/device linkage.
create table inlist_v2_private.branch_transfers(
 id uuid primary key default gen_random_uuid(), org_id uuid not null references public.inlist_v2_organizations(id),
 member_id uuid not null references public.inlist_v2_members(id),
 from_branch uuid not null references public.inlist_v2_branches(id), to_branch uuid not null references public.inlist_v2_branches(id),
 from_manager uuid references public.inlist_v2_members(id), to_manager uuid references public.inlist_v2_members(id),
 employee_code text not null, effective_at timestamptz not null default now(), actor uuid not null, reason text not null,
 check(from_branch<>to_branch)
);
alter table inlist_v2_private.branch_transfers enable row level security;
revoke all on inlist_v2_private.branch_transfers from public,anon,authenticated;
create index branch_transfers_company_member_idx on inlist_v2_private.branch_transfers(org_id,member_id,effective_at desc);
create or replace function public.inlist_v2_branch_transfer(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare m public.inlist_v2_members%rowtype; b public.inlist_v2_branches%rowtype; mg public.inlist_v2_members%rowtype;
 master boolean; who text; mid uuid; dest uuid; mgr uuid; day_ist date=(now() at time zone 'Asia/Kolkata')::date;
 blockers text[]='{}'; warnings text[]='{}'; rows jsonb; branches jsonb; managers jsonb; hist jsonb; q text; last_direction text; version text; why text; transfer_id uuid; device_count bigint; old_branch text;
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 if not coalesce(inlist_v2_private.hr_extension_enabled(p_org,'branch_transfer'),false) then raise exception 'Branch transfer is disabled';end if;
 if not exists(select from public.inlist_v2_organizations o where id=p_org and active and archived_at is null and suspended_at is null) then raise exception 'Active company required';end if;
 master=coalesce(inlist_v2_private.is_verified_developer(),false);
 if not master and not exists(select from public.inlist_v2_members a where a.org_id=p_org and a.auth_id=auth.uid() and a.email=inlist_v2_private.verified_email() and a.role='owner' and a.enabled and not a.suspended and a.staff_trashed_at is null and inlist_v2_private.member_feature_allowed(a,'employees')) then raise exception 'Company Owner or Master Developer required';end if;
 if not master then perform inlist_v2_private.assert_workspace_available(p_org);end if;
 if p_action is null or p_action not in ('list','get','preview','commit') then raise exception 'Unknown branch transfer action';end if;
 if p_action='list' then
  q=left(trim(coalesce(p_data->>'q','')),100);
  select coalesce(jsonb_agg(to_jsonb(x) order by x.employee_code),'[]') into rows from (select id,employee_code,name,role,branch_id from public.inlist_v2_members where org_id=p_org and role<>'owner' and enabled and not suspended and staff_trashed_at is null and (q='' or employee_code ilike q||'%' or name ilike '%'||q||'%') and employee_code>coalesce(p_data->>'after','') order by employee_code limit 50)x;
  return jsonb_build_object('rows',rows);
 end if;
 mid=nullif(p_data->>'member_id','')::uuid;
 if p_action='commit' then
  perform pg_advisory_xact_lock(hashtextextended(p_org::text||':hr_extension_permissions',0));
  -- Fail quickly on concurrent employee/roster/punch/request writes; retrying needs a fresh preview.
  lock table public.inlist_v2_members in share row exclusive mode nowait;
  lock table public.inlist_v2_rosters, public.inlist_v2_requests, public.inlist_v2_punches, inlist_v2_private.biometric_inbox, inlist_v2_private.biometric_links in share mode nowait;
  if not coalesce(inlist_v2_private.hr_extension_enabled(p_org,'branch_transfer'),false) then raise exception 'Branch transfer is disabled';end if;
  if not exists(select from public.inlist_v2_organizations o where id=p_org and active and archived_at is null and suspended_at is null) then raise exception 'Active company required';end if;
  if not master and not exists(select from public.inlist_v2_members a where a.org_id=p_org and a.auth_id=auth.uid() and a.email=inlist_v2_private.verified_email() and a.role='owner' and a.enabled and not a.suspended and a.staff_trashed_at is null and inlist_v2_private.member_feature_allowed(a,'employees')) then raise exception 'Company Owner or Master Developer required';end if;
 end if;
 select * into m from public.inlist_v2_members where org_id=p_org and id=mid and enabled and not suspended and role<>'owner' and staff_trashed_at is null;
 if not found then raise exception 'Active staff member not found in company';end if;
 select code||' · '||name into old_branch from public.inlist_v2_branches where org_id=p_org and id=m.branch_id;
 if p_action='get' then
  select coalesce(jsonb_agg(to_jsonb(x) order by x.code),'[]') into branches from (select id,code,name from public.inlist_v2_branches where org_id=p_org and id is distinct from m.branch_id order by code)x;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.employee_code),'[]') into managers from (select id,name,employee_code,branch_id,role from public.inlist_v2_members where org_id=p_org and id<>mid and role<>'employee' and enabled and not suspended and staff_trashed_at is null order by employee_code limit 1000)x;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.effective_at desc),'[]') into hist from (select t.effective_at,t.from_branch,t.to_branch,t.from_manager,t.to_manager,t.reason,fb.code||' · '||fb.name source,tb.code||' · '||tb.name destination from inlist_v2_private.branch_transfers t join public.inlist_v2_branches fb on fb.id=t.from_branch join public.inlist_v2_branches tb on tb.id=t.to_branch where t.org_id=p_org and t.member_id=mid order by t.effective_at desc limit 50)x;
  return jsonb_build_object('member_id',mid,'name',m.name,'employee_code',m.employee_code,'branch',old_branch,'manager_id',m.manager_id,'branches',branches,'managers',managers,'history',hist);
 end if;
 dest=nullif(p_data->>'branch_id','')::uuid; mgr=nullif(p_data->>'manager_id','')::uuid;
 select * into b from public.inlist_v2_branches where org_id=p_org and id=dest;
 if not found or dest=m.branch_id then raise exception 'Choose another branch in this company';end if;
 if m.branch_id is null or old_branch is null then blockers=array_append(blockers,'Current branch is not assigned; use staff profile assignment first');end if;
 if not master and ('branch_id'=any(coalesce(m.developer_locked_fields,'{}')) or (mgr is distinct from m.manager_id and 'manager_id'=any(coalesce(m.developer_locked_fields,'{}')))) then blockers=array_append(blockers,'Developer has locked branch or manager edits');end if;
 if mgr is not null then
  select * into mg from public.inlist_v2_members where id=mgr and org_id=p_org and id<>mid and enabled and not suspended and staff_trashed_at is null and role<>'employee' and (role='owner' or branch_id=dest);
  if not found then blockers=array_append(blockers,'Choose an active manager in the destination branch or the company owner');end if;
  if exists(with recursive chain(id) as (select mgr union select x.manager_id from public.inlist_v2_members x join chain c on x.id=c.id where x.org_id=p_org and x.manager_id is not null) select from chain where id=mid) then blockers=array_append(blockers,'Circular manager hierarchy');end if;
 end if;
 if exists(select from public.inlist_v2_members x where x.org_id=p_org and x.manager_id=mid and x.staff_trashed_at is null and x.branch_id is distinct from dest and x.enabled and not x.suspended) then blockers=array_append(blockers,'Reassign active direct reports outside the destination branch first');end if;
 if exists(select from public.inlist_v2_members x where x.org_id=p_org and x.id<>mid and upper(trim(x.employee_code))=upper(trim(m.employee_code))) then blockers=array_append(blockers,'Employee ID conflicts with another company staff record');end if;
 if exists(select from public.inlist_v2_rosters r where r.org_id=p_org and r.member_id=mid and (r.work_date>=day_ist or r.end_at>now())) then blockers=array_append(blockers,'Today or future roster exists, or an overnight duty has not ended; review the roster before transfer');end if;
 if exists(select from public.inlist_v2_punches p where p.org_id=p_org and p.member_id=mid and p.punch_at>=day_ist::timestamp at time zone 'Asia/Kolkata') then blockers=array_append(blockers,'Today has a punch; transfer on a clean duty date instead');end if;
 select p.direction into last_direction from public.inlist_v2_punches p where p.org_id=p_org and p.member_id=mid order by p.punch_at desc,p.id desc limit 1;
 if last_direction='in' then blockers=array_append(blockers,'Latest punch is IN; verify and resolve duty completion first');end if;
 if exists(select from public.inlist_v2_requests r where r.org_id=p_org and (r.member_id=mid or r.manager_id=mid or r.details->>'partner_id'=mid::text) and (r.status not in ('approved','rejected','cancelled') or r.status='approved' and r.end_date>=day_ist)) then blockers=array_append(blockers,'An open or approved current/future workflow involves this employee; resolve before transfer');end if;
 if exists(select from inlist_v2_private.biometric_inbox i join inlist_v2_private.biometric_links l on l.id=i.link_id where l.org_id=p_org and upper(trim(i.employee_code))=upper(trim(m.employee_code)) and i.mapped_member is null) then blockers=array_append(blockers,'Unmatched biometric record(s) for this employee ID; sync/reconcile before transfer');end if;
 select count(*) into device_count from inlist_v2_private.biometric_links l where l.org_id=p_org and l.branch_id=dest and l.enabled;
 if device_count=0 then warnings=array_append(warnings,'Destination has no enabled biometric mapping; check attendance method before transfer');end if;
 warnings=array_append(warnings,'Confirm the old device has fully synced and the destination accepts this exact employee ID. Device mapping remains unchanged. Delayed punches from the old branch may be unmatched; reconcile them through the authorised correction workflow, never delete raw history.');
 warnings=array_append(warnings,'Historical raw punches retain their original branch. Historical roster/request reports may display the current branch because those records do not store a branch snapshot.');
 version=md5(jsonb_build_object('member',to_jsonb(m),'dest',to_jsonb(b),'manager',to_jsonb(mg),'date',day_ist,'blockers',blockers,'warnings',warnings,'devices',device_count)::text);
 if p_action='preview' then return jsonb_build_object('version',version,'blockers',blockers,'warnings',warnings,'employee_code',m.employee_code,'name',m.name,'from_branch',old_branch,'to_branch',b.code||' · '||b.name,'manager',case when mgr is null then 'None' else mg.name end,'effective_date',day_ist);end if;
 if cardinality(blockers)>0 then raise exception 'Transfer blocked: %',array_to_string(blockers,'; ');end if;
 if p_data->>'version' is distinct from version then raise exception 'Transfer preview changed; preview again';end if;
 why=trim(coalesce(p_data->>'reason',''));
 if p_data->'confirmed' is distinct from 'true'::jsonb or p_data->>'employee_code' is distinct from m.employee_code or length(why) not between 3 and 1000 then raise exception 'Confirm exact Employee ID and audit reason';end if;
 insert into inlist_v2_private.branch_transfers(org_id,member_id,from_branch,to_branch,from_manager,to_manager,employee_code,actor,reason) values(p_org,mid,m.branch_id,dest,m.manager_id,mgr,m.employee_code,auth.uid(),why) returning id into transfer_id;
 update public.inlist_v2_members set branch_id=dest,manager_id=mgr where id=mid and org_id=p_org;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'hr:branch_transfer',transfer_id,jsonb_build_object('member_id',mid,'old_branch',m.branch_id,'new_branch',dest,'old_manager',m.manager_id,'new_manager',mgr,'reason',why));
 return jsonb_build_object('ok',true,'transfer_id',transfer_id);
end $$;
revoke all on function public.inlist_v2_branch_transfer(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_branch_transfer(uuid,text,jsonb) to authenticated;
