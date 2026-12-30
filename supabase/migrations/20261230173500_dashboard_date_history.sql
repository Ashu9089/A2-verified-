-- V64: opt-in date-wise Owner dashboard, actual calendar-date punches and exports.
-- Existing dashboards, attendance, payroll, roster, and subscription access remain unchanged.
alter table public.inlist_v2_organizations add column if not exists developer_dashboard_history_enabled boolean not null default false;
alter table public.inlist_v2_organizations add column if not exists dashboard_staff_history_since timestamptz not null default now();

-- Keep minimal status history from this deployment, never reconstruct earlier status.
-- Existing encrypted company backup already includes organizations and audit records.
create index if not exists inlist_v2_dashboard_state_history_idx on public.inlist_v2_audit(org_id,item_id,created_at desc,id desc)
 where action='dashboard:staff_state';
create or replace function inlist_v2_private.dashboard_staff_state(m public.inlist_v2_members)
returns text language sql immutable set search_path='' as $$
 select case when m.role='owner' or m.staff_trashed_at is not null then 'excluded'
 when m.suspended then 'suspended' when m.enabled then 'active' else 'inactive' end
$$;
revoke all on function inlist_v2_private.dashboard_staff_state(public.inlist_v2_members) from public,anon,authenticated;
insert into public.inlist_v2_audit(org_id,actor,action,item_id,details,created_at)
 select m.org_id,null,'dashboard:staff_state',m.id,
 jsonb_build_object('state',inlist_v2_private.dashboard_staff_state(m),'baseline',true),o.dashboard_staff_history_since
 from public.inlist_v2_members m join public.inlist_v2_organizations o on o.id=m.org_id
 where not exists(select 1 from public.inlist_v2_audit a where a.org_id=m.org_id and a.item_id=m.id and a.action='dashboard:staff_state');

create or replace function inlist_v2_private.track_dashboard_staff_state()
returns trigger language plpgsql security definer set search_path='' as $$
declare old_state text; new_state text;
begin
 if tg_op<>'INSERT' then old_state=inlist_v2_private.dashboard_staff_state(old);end if;
 if tg_op<>'DELETE' then new_state=inlist_v2_private.dashboard_staff_state(new);end if;
 if tg_op='DELETE' or (tg_op='UPDATE' and old.org_id is distinct from new.org_id) then
  if exists(select 1 from public.inlist_v2_organizations o where o.id=old.org_id) then
   insert into public.inlist_v2_audit(org_id,actor,action,item_id,details,created_at)
   values(old.org_id,auth.uid(),'dashboard:staff_state',old.id,jsonb_build_object('state','excluded'),clock_timestamp());
  end if;
 end if;
 if tg_op='INSERT' or (tg_op='UPDATE' and (new.org_id is distinct from old.org_id or new_state is distinct from old_state)) then
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details,created_at)
  values(new.org_id,auth.uid(),'dashboard:staff_state',new.id,jsonb_build_object('state',new_state),clock_timestamp());
 end if;
 if tg_op='DELETE' then return old; end if;
 return new;
end $$;
revoke all on function inlist_v2_private.track_dashboard_staff_state() from public,anon,authenticated;
drop trigger if exists inlist_v2_track_dashboard_staff_state on public.inlist_v2_members;
create trigger inlist_v2_track_dashboard_staff_state after insert or update or delete on public.inlist_v2_members
 for each row execute function inlist_v2_private.track_dashboard_staff_state();

create or replace function inlist_v2_private.guard_dashboard_history_permission()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.dashboard_staff_history_since is distinct from old.dashboard_staff_history_since then raise exception 'Staff status history start is immutable';end if;
 if new.developer_dashboard_history_enabled is distinct from old.developer_dashboard_history_enabled and not coalesce(inlist_v2_private.is_verified_developer(),false) then
  raise exception 'Master Developer required for date-wise dashboard permission' using errcode='42501';
 end if;
 return new;
end $$;
revoke all on function inlist_v2_private.guard_dashboard_history_permission() from public,anon,authenticated;
drop trigger if exists inlist_v2_dashboard_history_permission_guard on public.inlist_v2_organizations;
create trigger inlist_v2_dashboard_history_permission_guard before update on public.inlist_v2_organizations
 for each row execute function inlist_v2_private.guard_dashboard_history_permission();

-- Return the visibility flag alongside the existing light summary; no extra polling RPC.
do $patch$
declare src text; modified text;
begin
 select pg_get_functiondef('public.inlist_v2_dashboard(uuid,text,jsonb)'::regprocedure) into src;
 modified=replace(src,'return result;','if p_action=''summary'' then result=result||jsonb_build_object(''history_enabled'',o.developer_dashboard_history_enabled);end if; return result;');
 if src=modified then raise exception 'Dashboard summary contract changed; review required';end if;
 execute modified;
end $patch$;

create or replace function public.inlist_v2_dashboard_history(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 o public.inlist_v2_organizations%rowtype; a public.inlist_v2_members%rowtype; e text; why text;
 d date; td date:=(now() at time zone 'Asia/Kolkata')::date; ts timestamptz; te timestamptz; asof timestamptz;
 k text; q text; aft text; allowed text[]:='{}'; want_punch boolean; want_late boolean; want_leave boolean; status_known boolean; can_export boolean; page_size int; output jsonb;
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 e=inlist_v2_private.verified_email();if e is null then raise exception 'Verified email required';end if;
 if p_action in ('developer_get','developer_save') then
  if not coalesce(inlist_v2_private.is_verified_developer(),false) then raise exception 'Master Developer required' using errcode='42501';end if;
  select * into o from public.inlist_v2_organizations where id=p_org for update;
  if not found then raise exception 'Unknown company';end if;
  if p_action='developer_save' then
   why=trim(coalesce(p_data->>'reason',''));
   if length(why) not between 3 and 1000 or jsonb_typeof(p_data->'enabled') is distinct from 'boolean' or jsonb_typeof(p_data->'expected') is distinct from 'boolean' then raise exception 'Permission and audit reason required';end if;
   if (p_data->>'expected')::boolean is distinct from o.developer_dashboard_history_enabled then raise exception 'Permission changed; reopen and review';end if;
   update public.inlist_v2_organizations set developer_dashboard_history_enabled=(p_data->>'enabled')::boolean where id=p_org returning * into o;
   insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'developer:dashboard_history_permission',p_org,jsonb_build_object('enabled',o.developer_dashboard_history_enabled,'reason',why));
  end if;
  return jsonb_build_object('enabled',o.developer_dashboard_history_enabled,'company',o.name,'since',o.dashboard_staff_history_since);
 end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=e and role='owner' and enabled and not suspended and staff_trashed_at is null;
 if not found then raise exception 'Company Owner required' using errcode='42501';end if;
 select * into o from public.inlist_v2_organizations where id=p_org and active and archived_at is null and suspended_at is null;
 if not found or not o.developer_dashboard_history_enabled then raise exception 'Date-wise dashboard disabled by Developer' using errcode='42501';end if;
 if p_action is null or p_action not in ('summary','list','export') then raise exception 'Unknown historical dashboard action';end if;
 if inlist_v2_private.member_feature_allowed(a,'employees') then allowed=allowed||array['active','inactive'];end if;
 if 'attendance'=any(o.features) and inlist_v2_private.member_feature_allowed(a,'attendance') then allowed=allowed||array['checked_in','checked_out','late'];end if;
 if 'leave'=any(o.features) and inlist_v2_private.member_feature_allowed(a,'leave') then allowed=allowed||array['leave'];end if;
 can_export=coalesce('reports'=any(o.features) and
   (o.report_export_mode='feature' or o.report_export_mode='plan' and o.plan='paid' and (o.expires_on is null or o.expires_on>=td))
   and inlist_v2_private.management_allowed(a,'reports') and 'checked_in'=any(allowed),false);
 d=nullif(p_data->>'date','')::date;
 if d is null or d<date '2000-01-01' or d>td then raise exception 'Choose a valid date up to today (IST)';end if;
 ts=d::timestamp at time zone 'Asia/Kolkata';te=(d+1)::timestamp at time zone 'Asia/Kolkata';asof=least(clock_timestamp(),te-interval '1 microsecond');
 status_known=asof>=o.dashboard_staff_history_since;
 k=case when p_action='summary' then 'summary' else coalesce(p_data->>'kind','') end;
 if p_action<>'summary' and not k=any(allowed) then raise exception 'Dashboard card access denied';end if;
 if k in ('active','inactive') and not status_known then raise exception 'Historical staff status was not recorded for this date';end if;
 if p_action='export' and (not can_export or k not in ('checked_in','checked_out')) then raise exception 'Report download permission required' using errcode='42501';end if;
 page_size=case when p_action='export' then 500 else 50 end;
 q=left(trim(coalesce(p_data->>'q','')),100);aft=left(coalesce(p_data->>'after',''),100);
 want_punch=k in ('checked_in','checked_out','late') or k='summary' and 'checked_in'=any(allowed);
 want_late=k='late' or k='summary' and 'late'=any(allowed);
 want_leave=k='leave' or k='summary' and 'leave'=any(allowed);
 with states as materialized(
   select distinct on(z.item_id) z.item_id,z.details->>'state' state from public.inlist_v2_audit z
   where status_known and z.org_id=p_org and z.action='dashboard:staff_state' and z.created_at<=asof
   order by z.item_id,z.created_at desc,z.id desc
 ), staff as materialized(
   select m.id,m.employee_code,m.name,m.department,m.designation,m.branch_id,st.state
   from public.inlist_v2_members m left join states st on st.item_id=m.id
   where m.org_id=p_org and (m.role<>'owner' or st.state in ('active','inactive','suspended'))
    and (k='summary' or (m.employee_code>aft and (q='' or m.employee_code ilike q||'%' or m.name ilike '%'||q||'%' or m.department ilike '%'||q||'%')))
 ), punch_candidates as materialized(
   select distinct p.member_id from public.inlist_v2_punches p where want_punch and p.org_id=p_org and p.punch_at>=ts and p.punch_at<te
 ), daily as materialized(
   select s.id member_id,min(p.punch_at) filter(where p.direction='in') punch_in,
      max(p.punch_at) filter(where p.direction='out') punch_out,
      min(p.punch_at) filter(where p.direction='in' and p.work_date=d) duty_in,
      bool_or(p.needs_review) review
   from punch_candidates c join staff s on s.id=c.member_id
   cross join lateral inlist_v2_private.effective_punches(p_org,s.id,d-1,d,false) p
   where p.punch_at>=ts and p.punch_at<te group by s.id
 ), approved_leave as materialized(
   select distinct on(r.member_id) r.member_id,coalesce(r.details->>'leave_type','Leave') leave_type,r.start_date leave_from,r.end_date leave_to
   from public.inlist_v2_requests r join staff s on s.id=r.member_id
   where want_leave and r.org_id=p_org and r.kind='leave' and r.status='approved' and not coalesce(r.details->>'earned_comp_off'='true',false)
   and d between r.start_date and r.end_date order by r.member_id,r.updated_at desc,r.id
 ), facts as(
   select s.*,b.name branch,p.punch_in,p.punch_out,p.duty_in,coalesce(p.review,false) review,r.start_at shift_start,r.shift_name,
    coalesce(gr.grace,0) late_grace,
    case when p.duty_in is not null and r.start_at is not null then greatest(0,ceil(extract(epoch from p.duty_in-r.start_at)/60)::int) end late_minutes,
    l.leave_type,l.leave_from,l.leave_to
   from staff s left join public.inlist_v2_branches b on b.id=s.branch_id and b.org_id=p_org
   left join daily p on p.member_id=s.id
   left join public.inlist_v2_rosters r on want_late and r.org_id=p_org and r.member_id=s.id and r.work_date=d and r.published and not r.is_weekly_off
   left join approved_leave l on l.member_id=s.id
   left join lateral(select case when z.data->>'late_grace'~'^[0-9]{1,3}$' then least(480,(z.data->>'late_grace')::int) else 0 end grace
      from public.inlist_v2_records z where want_late and p.duty_in is not null and r.start_at is not null
      and z.org_id=p_org and z.member_id=s.id and z.kind='salary' order by z.updated_at desc,z.id desc limit 1) gr on true
 ), qualified as(
   select f.* from facts f where
   k='active' and f.state='active' or k='inactive' and f.state in ('inactive','suspended')
   or k='checked_in' and f.punch_in is not null or k='checked_out' and f.punch_out is not null
   or k='late' and f.late_minutes>f.late_grace or k='leave' and f.leave_type is not null
 ), page_rows as(
   select * from qualified order by employee_code limit page_size+1
 )
 select case when k='summary' then(
  select jsonb_build_object('date',d,'allowed',allowed,'status_known',status_known,'status_since',o.dashboard_staff_history_since,
   'as_of',asof,'export_allowed',can_export,
   'active',case when status_known and 'active'=any(allowed) then count(*) filter(where f.state='active') end,
   'inactive',case when status_known and 'inactive'=any(allowed) then count(*) filter(where f.state in('inactive','suspended')) end,
   'checked_in',case when 'checked_in'=any(allowed) then count(*) filter(where f.punch_in is not null) end,
   'checked_out',case when 'checked_out'=any(allowed) then count(*) filter(where f.punch_out is not null) end,
   'late',case when 'late'=any(allowed) then count(*) filter(where f.late_minutes>f.late_grace) end,
   'leave',case when 'leave'=any(allowed) then count(*) filter(where f.leave_type is not null) end)
  from facts f
 ) else(
  select jsonb_build_object('date',d,'kind',k,'export_allowed',can_export,
    'rows',coalesce(jsonb_agg(jsonb_build_object(
     'employee_code',x.employee_code,'name',x.name,'department',x.department,'designation',x.designation,'branch',x.branch,
     'status',case when k in ('active','inactive') then x.state end,
     'punch_in',case when k='checked_in' then x.punch_in when k='late' then x.duty_in end,
     'punch_out',case when k='checked_out' then x.punch_out end,
     'review',case when k in ('checked_in','checked_out','late') then x.review end,
     'shift_start',case when k='late' then x.shift_start end,'shift_name',case when k='late' then x.shift_name end,
     'late_minutes',case when k='late' then x.late_minutes end,'late_grace',case when k='late' then x.late_grace end,
     'beyond_grace',case when k='late' then x.late_minutes-x.late_grace end,
     'leave_type',case when k='leave' then x.leave_type end,'leave_from',case when k='leave' then x.leave_from end,
     'leave_to',case when k='leave' then x.leave_to end) order by x.employee_code),'[]'::jsonb),
    'next',case when (select count(*) from page_rows)>page_size then max(x.employee_code) end)
  from(select * from page_rows order by employee_code limit page_size)x
 ) end into output;
 return output;
end $$;
revoke all on function public.inlist_v2_dashboard_history(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_dashboard_history(uuid,text,jsonb) to authenticated;
