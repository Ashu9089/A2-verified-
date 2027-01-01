-- V104: read-only next scheduled shift, individual Owner permission, default OFF.
alter table public.inlist_v2_members add column if not exists developer_upcoming_staff_enabled boolean not null default false;

create function inlist_v2_private.guard_upcoming_staff_permission()
returns trigger language plpgsql set search_path='' as $$
begin
 if (tg_op='INSERT' and new.developer_upcoming_staff_enabled)
    or (tg_op='UPDATE' and new.developer_upcoming_staff_enabled is distinct from old.developer_upcoming_staff_enabled) then
  if not coalesce(inlist_v2_private.is_verified_developer(),false) then raise exception 'Master Developer required for Upcoming Staff permission' using errcode='42501';end if;
 end if;
 return new;
end $$;
revoke all on function inlist_v2_private.guard_upcoming_staff_permission() from public,anon,authenticated;
create trigger inlist_v2_upcoming_staff_permission_guard before insert or update on public.inlist_v2_members
for each row execute function inlist_v2_private.guard_upcoming_staff_permission();

create function inlist_v2_private.upcoming_staff_allowed(a public.inlist_v2_members,o public.inlist_v2_organizations)
returns boolean language sql stable set search_path='' as $$
 select coalesce(a.org_id=o.id and a.role='owner' and a.enabled and not a.suspended and a.staff_trashed_at is null
 and a.developer_upcoming_staff_enabled and o.active and o.archived_at is null and o.suspended_at is null
 and 'roster'=any(o.features) and 'roster'=any(o.calendar_features)
 and inlist_v2_private.member_feature_allowed(a,'roster') and inlist_v2_private.member_feature_allowed(a,'employees'),false)
$$;
revoke all on function inlist_v2_private.upcoming_staff_allowed(public.inlist_v2_members,public.inlist_v2_organizations) from public,anon,authenticated;

-- Published roster blocks, not predictions from punches. Earliest future slot
-- within seven days, distinct employee count and keyset-paged drilldown.
create function inlist_v2_private.upcoming_staff(p_org uuid,p_now timestamptz,p_slot timestamptz,p_q text,p_after text,p_list boolean)
returns jsonb language sql stable set search_path='' as $$
 with limits as (select (p_now at time zone 'Asia/Kolkata')::date d),
 candidate as materialized (
  select m.id,m.employee_code,m.name,m.department,m.designation,b.name branch,
   coalesce(nullif(x->>'name',''),r.shift_name) shift_name,
   coalesce(nullif(x->>'place',''),'Not specified') place,
   coalesce((x->>'start_at')::timestamptz,r.start_at) shift_start,
   coalesce((x->>'end_at')::timestamptz,r.end_at) shift_end
  from limits l
  join public.inlist_v2_rosters r on r.org_id=p_org and r.work_date between l.d-1 and l.d+7
   and r.published and not r.is_weekly_off and r.end_at>p_now and r.start_at<=p_now+interval '7 days'
  join public.inlist_v2_members m on m.id=r.member_id and m.org_id=p_org and m.role<>'owner' and m.enabled and not m.suspended and m.staff_trashed_at is null
  left join public.inlist_v2_branches b on b.id=m.branch_id and b.org_id=p_org
  cross join lateral jsonb_array_elements(case when jsonb_typeof(r.shift_blocks)='array' and jsonb_array_length(r.shift_blocks)>0 then r.shift_blocks
   else jsonb_build_array(jsonb_build_object('start_at',r.start_at,'end_at',r.end_at,'name',r.shift_name)) end) x
  where not exists(select 1 from public.inlist_v2_requests lv where lv.org_id=p_org and lv.member_id=m.id
   and lv.kind='leave' and lv.status='approved' and r.work_date between lv.start_date and lv.end_date
   and coalesce(lv.details->>'earned_comp_off','false')<>'true')
 ), eligible as materialized (
  select * from candidate where shift_start>p_now and shift_start<=p_now+interval '7 days' and shift_end>shift_start
 ), slot as (
  select coalesce(p_slot,min(shift_start)) start_at from eligible
 ), staff as materialized (
  select distinct on(e.id) e.* from eligible e join slot s on e.shift_start=s.start_at order by e.id,e.shift_end desc,e.place,e.shift_name
 ), page_rows as (
  select * from staff where p_list and employee_code>p_after
   and (p_q='' or employee_code ilike p_q||'%' or name ilike '%'||p_q||'%' or department ilike '%'||p_q||'%')
  order by employee_code limit 51
 ), page as (select * from page_rows order by employee_code limit 50)
 select jsonb_build_object('enabled',true,'start_at',(select start_at from slot),'count',(select count(*) from staff))
  || case when p_list then jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(p)-'id' order by p.employee_code) from page p),'[]'::jsonb),
     'next',case when (select count(*) from page_rows)>50 then (select max(employee_code) from page) end) else '{}'::jsonb end
$$;
revoke all on function inlist_v2_private.upcoming_staff(uuid,timestamptz,timestamptz,text,text,boolean) from public,anon,authenticated;

-- Existing summary authorization is retained. OFF never reads roster candidates.
do $m$
declare src text; anchor text:='end if; return result;'; revised text;
begin
 src=pg_get_functiondef('public.inlist_v2_dashboard(uuid,text,jsonb)'::regprocedure);
 if (length(src)-length(replace(src,anchor,'')))/length(anchor)<>1 then raise exception 'Unexpected dashboard summary anchor';end if;
 revised=replace(src,anchor,$a$end if;
 if p_action='summary' and inlist_v2_private.upcoming_staff_allowed(a,o) then
  result=result||jsonb_build_object('upcoming',inlist_v2_private.upcoming_staff(p_org,now(),null,'','',false));
 end if;
 return result;$a$);
 execute revised;
end $m$;

create function public.inlist_v2_dashboard_upcoming(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype; o public.inlist_v2_organizations%rowtype; e text; why text; mid uuid; slot timestamptz;
begin
 e=inlist_v2_private.verified_email();
 if auth.uid() is null or e is null then raise exception 'Verified sign in required' using errcode='42501';end if;
 if p_action in ('developer_get','developer_save') then
  if not coalesce(inlist_v2_private.is_verified_developer(),false) then raise exception 'Master Developer required' using errcode='42501';end if;
  select * into o from public.inlist_v2_organizations where id=p_org;
  if not found then raise exception 'Unknown company';end if;
  if p_action='developer_save' then
   mid=nullif(p_data->>'member_id','')::uuid;
   why=trim(coalesce(p_data->>'reason',''));
   if length(why) not between 3 and 1000 or jsonb_typeof(p_data->'enabled') is distinct from 'boolean' or jsonb_typeof(p_data->'expected') is distinct from 'boolean' then raise exception 'Permission and audit reason required';end if;
   select * into a from public.inlist_v2_members where org_id=p_org and id=mid and role='owner' and staff_trashed_at is null for update;
   if not found then raise exception 'Company Owner required';end if;
   if a.developer_upcoming_staff_enabled is distinct from (p_data->>'expected')::boolean then raise exception 'Permission changed; reopen and review';end if;
   update public.inlist_v2_members set developer_upcoming_staff_enabled=(p_data->>'enabled')::boolean where id=mid and org_id=p_org;
   insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'developer:upcoming_staff_permission',mid,jsonb_build_object('enabled',(p_data->>'enabled')::boolean,'reason',why));
  end if;
  return jsonb_build_object('company',o.name,'owners',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'name',m.name,'employee_code',m.employee_code,'enabled',m.developer_upcoming_staff_enabled) order by m.employee_code) from public.inlist_v2_members m where m.org_id=p_org and m.role='owner' and m.staff_trashed_at is null),'[]'::jsonb));
 end if;
 if p_action is distinct from 'list' then raise exception 'Unknown upcoming staff action';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=e and role='owner' and enabled and not suspended and staff_trashed_at is null;
 if not found then raise exception 'Company Owner required' using errcode='42501';end if;
 select * into o from public.inlist_v2_organizations where id=p_org;
 if not found or not inlist_v2_private.upcoming_staff_allowed(a,o) then raise exception 'Upcoming Staff disabled by Developer' using errcode='42501';end if;
 slot=nullif(p_data->>'slot','')::timestamptz;
 if slot is not null and (slot<=now() or slot>now()+interval '7 days') then raise exception 'Shift time passed or changed. Refresh the dashboard.';end if;
 return inlist_v2_private.upcoming_staff(p_org,now(),slot,left(trim(coalesce(p_data->>'q','')),100),left(coalesce(p_data->>'after',''),60),true);
end $$;
revoke all on function public.inlist_v2_dashboard_upcoming(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_dashboard_upcoming(uuid,text,jsonb) to authenticated;
