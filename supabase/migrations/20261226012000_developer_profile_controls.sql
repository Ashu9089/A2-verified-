-- IN-LIST V2: developer profile controls, field locks and audited recovery requests.
alter table public.inlist_v2_organizations add column if not exists developer_locked_fields text[] not null default '{}';
alter table public.inlist_v2_members add column if not exists developer_locked_fields text[] not null default '{}';
alter table public.inlist_v2_branches add column if not exists developer_locked_fields text[] not null default '{}';

create or replace function inlist_v2_private.is_verified_developer()
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.inlist_v2_developers d where d.enabled and d.email=inlist_v2_private.verified_email())
$$;
revoke all on function inlist_v2_private.is_verified_developer() from public,anon,authenticated;

create or replace function inlist_v2_private.developer_lock_fields(p_kind text)
returns text[] language sql immutable set search_path='' as $$
 select case p_kind
 when 'company' then array['name','org_type','role_permissions','edit_days','ot_min','ot_max_dates','ot_reporting','handover_required','owner_request_email','employee_calendar_features','half_day_enabled','half_day_min_pct','full_day_min_pct','half_day_from','approval_pdf_enabled']
 when 'member' then array['name','employee_code','phone','department','designation','role','branch_id','manager_id','enabled','payslip_access','appointment_access','leave_types','address','emergency_contact','email']
 when 'branch' then array['name','code','lat','lng','radius_m']
 else array[]::text[] end
$$;
revoke all on function inlist_v2_private.developer_lock_fields(text) from public,anon,authenticated;

create or replace function inlist_v2_private.enforce_developer_field_locks()
returns trigger language plpgsql security definer set search_path='' as $$
declare k text; old_row jsonb; new_row jsonb; a jsonb; b jsonb;
begin
 if new.developer_locked_fields is distinct from old.developer_locked_fields then
  if not inlist_v2_private.is_verified_developer() then raise exception 'Only a verified developer may change field locks'; end if;
  if exists(select 1 from unnest(new.developer_locked_fields) f where f is null or not f=any(inlist_v2_private.developer_lock_fields(TG_ARGV[0]))) then raise exception 'Invalid field lock'; end if;
 end if;
 if cardinality(old.developer_locked_fields)=0 or inlist_v2_private.is_verified_developer() then return new; end if;
 old_row=to_jsonb(old); new_row=to_jsonb(new);
 foreach k in array old.developer_locked_fields loop
  if TG_ARGV[0]='member' and k in ('address','emergency_contact') then
   a=old_row->'personal_details'->k; b=new_row->'personal_details'->k;
   if coalesce(a,'""'::jsonb) is distinct from coalesce(b,'""'::jsonb) then raise exception 'Field % is locked by developer',k; end if;
  elsif old_row->k is distinct from new_row->k or (TG_ARGV[0]='member' and k='enabled' and old_row->'suspended' is distinct from new_row->'suspended') then raise exception 'Field % is locked by developer',k;
  end if;
 end loop;
 return new;
end $$;
revoke all on function inlist_v2_private.enforce_developer_field_locks() from public,anon,authenticated;
create trigger inlist_v2_company_field_lock before update on public.inlist_v2_organizations for each row execute function inlist_v2_private.enforce_developer_field_locks('company');
create trigger inlist_v2_member_field_lock before update on public.inlist_v2_members for each row execute function inlist_v2_private.enforce_developer_field_locks('member');
create trigger inlist_v2_branch_field_lock before update on public.inlist_v2_branches for each row execute function inlist_v2_private.enforce_developer_field_locks('branch');

create or replace function inlist_v2_private.guard_profile_change_locked()
returns trigger language plpgsql security definer set search_path='' as $$
declare m public.inlist_v2_members%rowtype; k text; current_value text;
begin
 if new.kind <> 'profile_change' or inlist_v2_private.is_verified_developer() then return new; end if;
 select * into m from public.inlist_v2_members where id=new.member_id and org_id=new.org_id;
 if not found then raise exception 'Unknown profile'; end if;
 foreach k in array m.developer_locked_fields loop
  if k in ('name','phone','address','emergency_contact') and new.data ? k then
   current_value=case when k in ('address','emergency_contact') then m.personal_details->>k else to_jsonb(m)->>k end;
   if coalesce(new.data->>k,'') is distinct from coalesce(current_value,'') then raise exception 'Field % is locked by developer',k; end if;
  end if;
 end loop;
 return new;
end $$;
revoke all on function inlist_v2_private.guard_profile_change_locked() from public,anon,authenticated;
create trigger inlist_v2_profile_locked_request before insert on public.inlist_v2_records for each row execute function inlist_v2_private.guard_profile_change_locked();

create or replace function public.inlist_v2_developer_manage(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare o public.inlist_v2_organizations%rowtype; m public.inlist_v2_members%rowtype; b public.inlist_v2_branches%rowtype;
 newlocks text[]; kind text; why text; ks text[]; target uuid; oldj jsonb; newj jsonb; nm text; typ text; ids uuid; branchid uuid; managerid uuid; st text; em text; roles text; q text; limit_rows int; old_role text; version text;
begin
 if not inlist_v2_private.is_verified_developer() then raise exception 'Verified developer required'; end if;
 select * into o from public.inlist_v2_organizations where id=p_org;
 if not found then raise exception 'Company not found'; end if;
 if p_action='company_get' then
  return jsonb_build_object('company',to_jsonb(o),'version',md5(to_jsonb(o)::text),'lockable',inlist_v2_private.developer_lock_fields('company'),
   'owners',coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'name',x.name,'email',x.email,'phone',x.phone,'enabled',x.enabled,'suspended',x.suspended) order by x.name) from public.inlist_v2_members x where x.org_id=p_org and x.role='owner'),'[]'),
   'branches',coalesce((select jsonb_agg(to_jsonb(x) order by x.code) from public.inlist_v2_branches x where x.org_id=p_org),'[]'),
   'counts',(select jsonb_build_object('total',count(*),'active',count(*) filter(where x.enabled and not x.suspended),'inactive',count(*) filter(where not x.enabled and not x.suspended),'suspended',count(*) filter(where x.suspended),'invited',count(*) filter(where x.auth_id is null),'joined',count(*) filter(where x.auth_id is not null)) from public.inlist_v2_members x where x.org_id=p_org));
 elsif p_action='member_get' then
  select * into m from public.inlist_v2_members where org_id=p_org and id=(p_data->>'member_id')::uuid;
  if not found then raise exception 'Employee not found'; end if;
  return jsonb_build_object('member',to_jsonb(m)-'auth_id'||jsonb_build_object('joined',m.auth_id is not null),'version',md5(to_jsonb(m)::text),'lockable',inlist_v2_private.developer_lock_fields('member'),
   'branches',coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'code',x.code,'name',x.name) order by x.code) from public.inlist_v2_branches x where x.org_id=p_org),'[]'),
   'managers',coalesce((select jsonb_agg(to_jsonb(x)) from (select id,name,employee_code,role from public.inlist_v2_members where org_id=p_org and id<>m.id and (enabled and not suspended and role<>'employee' or id=m.manager_id) order by name limit 1000)x),'[]'),
   'counts',jsonb_build_object('punches',(select count(*) from public.inlist_v2_punches x where x.org_id=p_org and x.member_id=m.id),'roster',(select count(*) from public.inlist_v2_rosters x where x.org_id=p_org and x.member_id=m.id),'requests',(select count(*) from public.inlist_v2_requests x where x.org_id=p_org and x.member_id=m.id),'documents',(select count(*) from public.inlist_v2_records x where x.org_id=p_org and x.member_id=m.id and x.kind in ('document','appointment'))));
 elsif p_action='branch_get' then
  select * into b from public.inlist_v2_branches where org_id=p_org and id=(p_data->>'branch_id')::uuid;
  if not found then raise exception 'Branch not found'; end if;
  return jsonb_build_object('branch',to_jsonb(b),'version',md5(to_jsonb(b)::text),'lockable',inlist_v2_private.developer_lock_fields('branch'));
 elsif p_action='audit' then
  return jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at desc,x.id desc) from (select a.id,a.action,a.created_at,a.item_id,a.details->>'reason' reason,a.details->'changed_fields' changed_fields,a.details->'locked_fields' locked_fields from public.inlist_v2_audit a where a.org_id=p_org and (not p_data?'member_id' or a.item_id=(p_data->>'member_id')::uuid) order by a.created_at desc,a.id desc limit 100)x),'[]'));
 end if;
 why=trim(coalesce(p_data->>'reason',''));
 if length(why) not between 3 and 1000 then raise exception 'Audit reason required (3–1000 characters)'; end if;
 if p_action='reset_prepare' then
  select * into m from public.inlist_v2_members where org_id=p_org and id=(p_data->>'member_id')::uuid for update;
  if not found or m.auth_id is null then raise exception 'Account must join and verify email first'; end if;
  select lower(u.email) into em from auth.users u where u.id=m.auth_id and u.email_confirmed_at is not null and lower(u.email)=lower(m.email);
  if em is null then raise exception 'Verified login email not available'; end if;
  if exists(select 1 from public.inlist_v2_audit a where a.org_id=p_org and a.item_id=m.id and a.action='developer:recovery_requested' and a.created_at>now()-interval '60 seconds') then raise exception 'Wait 60 seconds before requesting another recovery email'; end if;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'developer:recovery_requested',m.id,jsonb_build_object('reason',why));
  return jsonb_build_object('email',em);
 end if;
 kind=case p_action when 'company_save' then 'company' when 'member_save' then 'member' when 'branch_save' then 'branch' else null end;
 if kind is null then raise exception 'Unknown developer operation'; end if;
 if jsonb_typeof(p_data->'locks') is distinct from 'array' or exists(select from jsonb_array_elements(p_data->'locks') z where jsonb_typeof(z)<>'string') then raise exception 'Invalid field locks'; end if;
 select array(select distinct z from jsonb_array_elements_text(p_data->'locks') z order by z) into newlocks;
 if exists(select 1 from unnest(newlocks) z where not z=any(inlist_v2_private.developer_lock_fields(kind))) then raise exception 'Invalid field lock'; end if;
 if kind='company' then
  select * into o from public.inlist_v2_organizations where id=p_org for update;
  oldj=to_jsonb(o); target=o.id;
  if p_data->>'version' is distinct from md5(oldj::text) then raise exception 'Company changed; reopen details'; end if;
  nm=trim(coalesce(p_data->>'name','')); typ=trim(coalesce(p_data->>'org_type',''));
  if length(nm) not between 2 and 150 or length(typ) not between 1 and 60 then raise exception 'Valid company name and organization type required'; end if;
  update public.inlist_v2_organizations x set name=nm,org_type=typ,developer_locked_fields=newlocks where id=o.id returning to_jsonb(x) into newj;
 elsif kind='branch' then
  select * into b from public.inlist_v2_branches where org_id=p_org and id=(p_data->>'branch_id')::uuid for update;
  if not found then raise exception 'Branch not found'; end if;
  oldj=to_jsonb(b); target=b.id;
  if p_data->>'version' is distinct from md5(oldj::text) then raise exception 'Branch changed; reopen details'; end if;
  nm=trim(coalesce(p_data->>'name','')); typ=upper(trim(coalesce(p_data->>'code','')));
  if length(nm) not between 1 and 100 or length(typ) not between 1 and 60 then raise exception 'Valid branch name and code required'; end if;
  if (nullif(p_data->>'lat','') is null) <> (nullif(p_data->>'lng','') is null) then raise exception 'Enter both coordinates or leave both empty'; end if;
  update public.inlist_v2_branches x set name=nm,code=typ,lat=nullif(p_data->>'lat','')::double precision,lng=nullif(p_data->>'lng','')::double precision,radius_m=(p_data->>'radius_m')::integer,developer_locked_fields=newlocks where id=b.id and org_id=p_org returning to_jsonb(x) into newj;
 else
  -- Organization lock serializes staff enable/role/manager changes and capacity checks.
  select * into o from public.inlist_v2_organizations where id=p_org for update;
  select * into m from public.inlist_v2_members where org_id=p_org and id=(p_data->>'member_id')::uuid for update;
  if not found then raise exception 'Employee not found'; end if;
  oldj=to_jsonb(m); target=m.id;
  if p_data->>'version' is distinct from md5(oldj::text) then raise exception 'Employee changed; reopen details'; end if;
  nm=trim(coalesce(p_data->>'name','')); typ=upper(trim(coalesce(p_data->>'employee_code',''))); em=lower(trim(coalesce(p_data->>'email','')));
  st=p_data->>'status'; roles=p_data->>'role'; branchid=nullif(p_data->>'branch_id','')::uuid; managerid=nullif(p_data->>'manager_id','')::uuid;
  if length(nm) not between 1 and 100 or length(typ) not between 1 and 60 or em !~ '^[^@ ]+@[^@ ]+\.[^@ ]+$' or length(em)>254 then raise exception 'Valid employee name, code, and email required'; end if;
  if st is null or st not in ('active','inactive','suspended') or roles is null or roles not in ('owner','admin','hr','incharge','employee') then raise exception 'Invalid status or role'; end if;
  if (roles='owner')<>(m.role='owner') then raise exception 'Owner identity cannot be assigned or removed here'; end if;
  if m.auth_id is not null and em is distinct from lower(m.email) then raise exception 'Verified account email cannot be replaced; use authenticated account email change'; end if;
  if st='active' and not m.enabled and (select count(*) from public.inlist_v2_members where org_id=p_org and enabled)>=o.max_staff then raise exception 'Company staff limit reached'; end if;
  if branchid is not null and not exists(select from public.inlist_v2_branches where org_id=p_org and id=branchid) then raise exception 'Branch must belong to this company'; end if;
  if managerid=m.id then raise exception 'Reporting manager cannot be the same staff member'; end if;
  if managerid is not null and managerid is distinct from m.manager_id and not exists(select from public.inlist_v2_members where org_id=p_org and id=managerid and enabled and not suspended and role<>'employee') then raise exception 'Choose an active manager in this company'; end if;
  if managerid is not null and managerid is distinct from m.manager_id and exists(with recursive chain(id) as (select managerid union select x.manager_id from public.inlist_v2_members x join chain c on c.id=x.id where x.org_id=p_org and x.manager_id is not null) select from chain where id=m.id) then raise exception 'Circular reporting hierarchy is not allowed'; end if;
  if roles='employee' and m.role<>'employee' and exists(select from public.inlist_v2_members where org_id=p_org and manager_id=m.id and enabled) then raise exception 'Reassign direct reports before changing manager to employee'; end if;
  update public.inlist_v2_members x set name=nm,employee_code=typ,email=em,phone=left(coalesce(p_data->>'phone',''),30),department=left(coalesce(p_data->>'department',''),100),designation=left(coalesce(p_data->>'designation',''),100),role=roles,branch_id=branchid,manager_id=managerid,enabled=st='active',suspended=st='suspended',
   personal_details=x.personal_details||jsonb_build_object('address',left(coalesce(p_data->>'address',''),500),'emergency_contact',left(coalesce(p_data->>'emergency_contact',''),100)),developer_locked_fields=newlocks where id=m.id and org_id=p_org returning to_jsonb(x) into newj;
 end if;
 -- Keep sensitive contact values out of the public audit feed; field names and reasons suffice.
 select array(select j.key from jsonb_each(oldj) j where j.key not in ('developer_locked_fields','auth_id') and j.value is distinct from newj->j.key order by j.key) into ks;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'developer:'||p_action,target,jsonb_build_object('reason',why,'changed_fields',ks,'locked_fields',newlocks));
 return jsonb_build_object('ok',true,'changed_fields',ks,'locked_fields',newlocks);
end $$;
revoke all on function public.inlist_v2_developer_manage(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_developer_manage(uuid,text,jsonb) to authenticated;

