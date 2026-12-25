-- IN-LIST V2 platform command center: branch creation gate and audited developer operations.
alter table public.inlist_v2_organizations add column if not exists developer_branch_creation_locked boolean not null default false;

create or replace function inlist_v2_private.guard_branch_creation()
returns trigger language plpgsql security definer set search_path='' as $$
declare locked boolean;
begin
 select developer_branch_creation_locked into locked from public.inlist_v2_organizations where id=new.org_id for update;
 if locked and not inlist_v2_private.is_verified_developer() then raise exception 'New branch creation is locked by the developer';end if;
 return new;
end $$;
revoke all on function inlist_v2_private.guard_branch_creation() from public,anon,authenticated;
create trigger inlist_v2_branch_creation_gate before insert on public.inlist_v2_branches for each row execute function inlist_v2_private.guard_branch_creation();

create or replace function inlist_v2_private.guard_branch_creation_setting()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.developer_branch_creation_locked is distinct from old.developer_branch_creation_locked and not inlist_v2_private.is_verified_developer() then raise exception 'Only verified developers can change the branch creation lock';end if;
 return new;
end $$;
revoke all on function inlist_v2_private.guard_branch_creation_setting() from public,anon,authenticated;
create trigger inlist_v2_branch_creation_setting before update on public.inlist_v2_organizations for each row execute function inlist_v2_private.guard_branch_creation_setting();

create or replace function public.inlist_v2_developer_platform(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare o public.inlist_v2_organizations%rowtype;why text;code text;nm text;typ text;em text;role_name text;member_code text;v_manager_id uuid;v_branch_id uuid;target uuid;org_id uuid;staff_limit int;branch_limit int;q text;st text;f text;v text;oldj jsonb;newj jsonb;feature_enabled boolean;flags text[];lat double precision;lng double precision;radius int;
begin
 if not inlist_v2_private.is_verified_developer() then raise exception 'Verified developer required';end if;
 why=trim(coalesce(p_data->>'reason',''));
 if p_action='company_create' then
  if length(why) not between 3 and 1000 then raise exception 'Audit reason required';end if;
  nm=trim(coalesce(p_data->>'name',''));typ=trim(coalesce(p_data->>'org_type','Other'));em=lower(trim(coalesce(p_data->>'owner_email','')));
  staff_limit=coalesce((p_data->>'max_staff')::int,25);branch_limit=coalesce((p_data->>'max_branches')::int,1);
  if length(nm) not between 2 and 150 or length(typ) not between 1 and 60 or length(trim(coalesce(p_data->>'owner_name',''))) not between 1 and 100 or em !~ '^[^@ ]+@[^@ ]+\.[^@ ]+$' or length(em)>254 then raise exception 'Valid company and owner invitation details required';end if;
  if staff_limit not between 1 and 2000000 or branch_limit not between 1 and 1000 then raise exception 'Invalid company limits';end if;
  insert into public.inlist_v2_organizations(code,name,org_type,max_staff,max_branches) values('IN-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,10)),nm,typ,staff_limit,branch_limit) returning id,public.inlist_v2_organizations.code into org_id,code;
  insert into public.inlist_v2_branches(org_id,code,name) values(org_id,'MAIN','Main Branch') returning id into v_branch_id;
  insert into public.inlist_v2_members(org_id,email,employee_code,name,role,branch_id) values(org_id,em,'OWNER',trim(p_data->>'owner_name'),'owner',v_branch_id) returning id into target;
  update public.inlist_v2_organizations set developer_branch_creation_locked=coalesce((p_data->>'branch_lock')::boolean,false) where id=org_id;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(org_id,auth.uid(),'developer:company_create',org_id,jsonb_build_object('reason',why,'owner_invitation',target,'branch_id',v_branch_id));
  return jsonb_build_object('ok',true,'id',org_id,'code',code);
 end if;
 select * into o from public.inlist_v2_organizations where id=p_org;
 if not found then raise exception 'Company not found';end if;
 if p_action='health' then
  return jsonb_build_object('company',to_jsonb(o),'branches', (select jsonb_build_object('total',count(*),'geo_missing',count(*) filter(where b.lat is null or b.lng is null)) from public.inlist_v2_branches b where b.org_id=p_org),
   'staff',(select jsonb_build_object('total',count(*),'active',count(*) filter(where enabled and not suspended),'inactive',count(*) filter(where not enabled and not suspended),'suspended',count(*) filter(where suspended),'invited',count(*) filter(where auth_id is null),'no_branch',count(*) filter(where enabled and branch_id is null),'no_manager',count(*) filter(where enabled and role<>'owner' and manager_id is null),'locked',count(*) filter(where cardinality(developer_locked_fields)>0),'individual_permissions',count(*) filter(where cardinality(developer_blocked_features)>0 or developer_management_permissions is not null)) from public.inlist_v2_members m where m.org_id=p_org),
   'biometric',jsonb_build_object('devices',(select count(*) from inlist_v2_private.biometric_links l where l.org_id=p_org and l.enabled),'last_sync',(select max(l.last_sync) from inlist_v2_private.biometric_links l where l.org_id=p_org and l.enabled),'inbox',(select count(*) from inlist_v2_private.biometric_inbox i join inlist_v2_private.biometric_links l on l.id=i.link_id where l.org_id=p_org and l.enabled),'unmatched',(select count(*) from inlist_v2_private.biometric_inbox i join inlist_v2_private.biometric_links l on l.id=i.link_id where l.org_id=p_org and l.enabled and i.mapped_at is null)),
   'requests',(select jsonb_build_object('pending',count(*) filter(where status in ('pending','manager_approved')),'leave',count(*) filter(where kind='leave' and status in ('pending','manager_approved')),'ot',count(*) filter(where kind='overtime' and status in ('pending','manager_approved')),'correction',count(*) filter(where kind='correction' and status in ('pending','manager_approved')),'swap',count(*) filter(where kind='swap' and status in ('pending','manager_approved'))) from public.inlist_v2_requests r where r.org_id=p_org));
 elsif p_action='staff_find' then
  q=left(trim(coalesce(p_data->>'q','')),100);st=coalesce(p_data->>'status','all');
  if st not in ('all','active','inactive','suspended','invited','owners','no_manager','no_branch','locked') then raise exception 'Invalid staff filter';end if;
  return jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(x) order by x.employee_code) from (select m.id,m.name,m.employee_code,m.role,m.department,m.designation,m.enabled,m.suspended,m.auth_id is not null joined,m.branch_id,m.manager_id from public.inlist_v2_members m where m.org_id=p_org and (q='' or m.employee_code ilike q||'%' or m.name ilike '%'||q||'%') and (st='all' or st='active' and m.enabled and not m.suspended or st='inactive' and not m.enabled and not m.suspended or st='suspended' and m.suspended or st='invited' and m.auth_id is null or st='owners' and m.role='owner' or st='no_manager' and m.enabled and m.role<>'owner' and m.manager_id is null or st='no_branch' and m.enabled and m.branch_id is null or st='locked' and cardinality(m.developer_locked_fields)>0) and m.employee_code>coalesce(p_data->>'after','') order by m.employee_code limit 50)x),'[]'));
 end if;
 if length(why) not between 3 and 1000 then raise exception 'Audit reason required';end if;
 select * into o from public.inlist_v2_organizations where id=p_org for update;oldj=to_jsonb(o);target=o.id;
 if p_action='branch_gate' then
  if jsonb_typeof(p_data->'locked') is distinct from 'boolean' then raise exception 'Choose locked or unlocked';end if;
  update public.inlist_v2_organizations set developer_branch_creation_locked=(p_data->>'locked')::boolean where id=p_org;
 elsif p_action='branch_create' then
  if (select count(*) from public.inlist_v2_branches b where b.org_id=p_org)>=o.max_branches then raise exception 'Branch limit reached; increase company limit first';end if;
  code=upper(trim(coalesce(p_data->>'code','')));nm=trim(coalesce(p_data->>'name',''));lat=nullif(p_data->>'lat','')::double precision;lng=nullif(p_data->>'lng','')::double precision;radius=coalesce((p_data->>'radius_m')::int,100);
  if length(code) not between 1 and 60 or length(nm) not between 1 and 100 or (lat is null)<>(lng is null) or lat not between -90 and 90 or lng not between -180 and 180 or radius not between 10 and 10000 then raise exception 'Invalid branch details';end if;
  insert into public.inlist_v2_branches(org_id,code,name,lat,lng,radius_m) values(p_org,code,nm,lat,lng,radius) returning id into target;
 elsif p_action='staff_invite' then
  if (select count(*) from public.inlist_v2_members m where m.org_id=p_org and m.enabled)>=o.max_staff then raise exception 'Staff limit reached';end if;
  nm=trim(coalesce(p_data->>'name',''));em=lower(trim(coalesce(p_data->>'email','')));member_code=upper(trim(coalesce(p_data->>'employee_code','')));role_name=p_data->>'role';v_branch_id=(p_data->>'branch_id')::uuid;v_manager_id=nullif(p_data->>'manager_id','')::uuid;
  if length(nm) not between 1 and 100 or length(member_code) not between 1 and 60 or length(em)>254 or em !~ '^[^@ ]+@[^@ ]+\.[^@ ]+$' or role_name is null or role_name not in ('admin','hr','incharge','employee') then raise exception 'Valid employee details required';end if;
  if not exists(select from public.inlist_v2_branches b where b.org_id=p_org and b.id=v_branch_id) then raise exception 'Branch must belong to company';end if;
  if v_manager_id is not null and not exists(select from public.inlist_v2_members m where m.org_id=p_org and m.id=v_manager_id and m.enabled and not m.suspended and m.role<>'employee') then raise exception 'Choose an active reporting manager';end if;
  insert into public.inlist_v2_members(org_id,email,employee_code,name,role,branch_id,manager_id,department,designation,phone) values(p_org,em,member_code,nm,role_name,v_branch_id,v_manager_id,left(coalesce(p_data->>'department',''),100),left(coalesce(p_data->>'designation',''),100),left(coalesce(p_data->>'phone',''),30)) returning id into target;
 elsif p_action='feature' then
  f=p_data->>'feature';if f is null or f not in ('attendance','roster','leave','overtime','approvals','chat','documents','profile','payroll','policies','holidays','directory','notifications','reports','geo','qr','biometric') or jsonb_typeof(p_data->'enabled') is distinct from 'boolean' then raise exception 'Invalid feature';end if;
  feature_enabled=(p_data->>'enabled')::boolean;flags=case when feature_enabled then array(select distinct x from unnest(o.features||array[f]) x) else array_remove(o.features,f) end;
  update public.inlist_v2_organizations set features=flags,calendar_features=array(select x from unnest(o.calendar_features) x where x=any(flags)),employee_calendar_features=array(select x from unnest(o.employee_calendar_features) x where x=any(flags)) where id=p_org;
 elsif p_action='policy' then
  f=p_data->>'key';v=p_data->>'value';
  if f='plan' then if v not in ('free','paid') or v is null then raise exception 'Invalid plan';end if;update public.inlist_v2_organizations set plan=v where id=p_org;
  elsif f='expires_on' then update public.inlist_v2_organizations set expires_on=nullif(v,'')::date where id=p_org;
  elsif f='max_staff' then update public.inlist_v2_organizations set max_staff=v::int where id=p_org;
  elsif f='max_branches' then update public.inlist_v2_organizations set max_branches=v::int where id=p_org;
  elsif f='edit_days' then update public.inlist_v2_organizations set edit_days=v::int where id=p_org;
  elsif f='owner_edit_window' then update public.inlist_v2_organizations set owner_edit_window=v::boolean where id=p_org;
  elsif f='ot_min' then update public.inlist_v2_organizations set ot_min=v::int where id=p_org;
  elsif f='ot_max_dates' then update public.inlist_v2_organizations set ot_max_dates=v::int where id=p_org;
  elsif f='ot_reporting' then update public.inlist_v2_organizations set ot_reporting=v::boolean where id=p_org;
  elsif f='handover_required' then update public.inlist_v2_organizations set handover_required=v::boolean where id=p_org;
  elsif f='owner_request_email' then update public.inlist_v2_organizations set owner_request_email=v::boolean where id=p_org;
  elsif f='support_enabled' then update public.inlist_v2_organizations set support_enabled=v::boolean where id=p_org;
  elsif f='half_day' then
   if (p_data->>'min')::int not between 0 and 99 or (p_data->>'full')::int not between 1 and 100 or (p_data->>'min')::int>=(p_data->>'full')::int or (p_data->>'from')::date not between date '2000-01-01' and date '2100-01-01' then raise exception 'Invalid half-day thresholds';end if;
   update public.inlist_v2_organizations set half_day_enabled=(p_data->>'enabled')::boolean,half_day_min_pct=(p_data->>'min')::int,full_day_min_pct=(p_data->>'full')::int,half_day_from=(p_data->>'from')::date where id=p_org;
  else raise exception 'Unknown company policy';end if;
 else raise exception 'Unknown developer platform operation';end if;
 select to_jsonb(x) into newj from public.inlist_v2_organizations x where id=p_org;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'developer:'||p_action,target,jsonb_build_object('reason',why,'key',f,'changed_fields',coalesce((select jsonb_agg(j.key order by j.key) from jsonb_each(oldj) j where j.value is distinct from newj->j.key),'[]'::jsonb),'branch_creation_locked',newj->'developer_branch_creation_locked'));
 return jsonb_build_object('ok',true,'id',target);
end $$;
revoke all on function public.inlist_v2_developer_platform(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_developer_platform(uuid,text,jsonb) to authenticated;

