-- Live company dashboard: one authorized, server-side source for cards and drill-downs.
-- No salary amounts, personal contact data or other organizations' records are returned.
create or replace function public.inlist_v2_dashboard(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare
 a public.inlist_v2_members%rowtype; o public.inlist_v2_organizations%rowtype; e text;
 d date; dt date:=(now() at time zone 'Asia/Kolkata')::date; ts timestamptz; te timestamptz;
 k text; q text; aft text; allowed text[]:='{}'; want_punch boolean; want_late boolean; want_leave boolean;
 result jsonb;
begin
 perform inlist_v2_private.assert_workspace_available(p_org);
 e=inlist_v2_private.verified_email();
 if e is null then raise exception 'Verified email required';end if;
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=e and enabled and not suspended and role='owner';
 if not found then raise exception 'Company owner required';end if;
 select * into o from public.inlist_v2_organizations where id=p_org and active and archived_at is null and suspended_at is null;
 if not found then raise exception 'Organization access denied';end if;
 if inlist_v2_private.member_feature_allowed(a,'employees') then allowed=allowed||array['active','inactive'];end if;
 if 'attendance'=any(o.features) and inlist_v2_private.member_feature_allowed(a,'attendance') then allowed=allowed||array['checked_in','checked_out','late'];end if;
 if 'leave'=any(o.features) and inlist_v2_private.member_feature_allowed(a,'leave') then allowed=allowed||array['leave'];end if;
 if p_action is null or p_action not in ('summary','list') then raise exception 'Unknown dashboard action';end if;
 k=case when p_action='summary' then 'summary' else coalesce(p_data->>'kind','') end;
 if p_action='list' and not k=any(allowed) then raise exception 'Dashboard card access denied';end if;
 d=coalesce(nullif(p_data->>'date','')::date,dt);
 if d not between dt-1 and dt then raise exception 'Refresh dashboard for the current date';end if;
 ts=d::timestamp at time zone 'Asia/Kolkata';te=(d+1)::timestamp at time zone 'Asia/Kolkata';
 q=left(trim(coalesce(p_data->>'q','')),100);aft=left(coalesce(p_data->>'after',''),60);
 want_punch=k in ('checked_in','checked_out','late') or k='summary' and 'checked_in'=any(allowed);
 want_late=k='late' or k='summary' and 'late'=any(allowed);
 want_leave=k='leave' or k='summary' and 'leave'=any(allowed);
 with staff as materialized (
  select m.id,m.employee_code,m.name,m.department,m.designation,m.branch_id,m.role,m.enabled,m.suspended,(m.enabled and not m.suspended) active
  from public.inlist_v2_members m
  where m.org_id=p_org and m.role<>'owner'
    and (k='summary' or (m.employee_code>aft and (q='' or m.employee_code ilike q||'%' or m.name ilike '%'||q||'%' or m.department ilike '%'||q||'%')))
    and (k='summary' or k='inactive' and (not m.enabled or m.suspended) or k<>'inactive' and m.enabled and not m.suspended)
 ), roster as materialized (
  select r.member_id,r.work_date,r.start_at,r.end_at,r.shift_name,coalesce((r.shift_blocks->0->>'end_at')::timestamptz,r.end_at) first_end
  from public.inlist_v2_rosters r join staff s on s.id=r.member_id and s.active
  where want_late and r.org_id=p_org and r.published and not r.is_weekly_off and r.work_date between d-1 and d
 ), daily as (
  select p.member_id,min(p.punch_at) filter(where p.direction='in') punch_in,max(p.punch_at) filter(where p.direction='out') punch_out,
   min(p.punch_at) filter(where p.direction='in' and want_late and
     inlist_v2_private.attendance_duty_date(p.punch_at,p.direction,pr.start_at,pr.end_at,cr.start_at,cr.first_end)=d) duty_in
  from public.inlist_v2_punches p join staff s on s.id=p.member_id and s.active
  left join roster pr on pr.member_id=p.member_id and pr.work_date=d-1
  left join roster cr on cr.member_id=p.member_id and cr.work_date=d
  where want_punch and p.org_id=p_org and p.punch_at>=ts and p.punch_at<te
  group by p.member_id
 ), approved_leave as (
  select distinct on(r.member_id) r.member_id,coalesce(r.details->>'leave_type','Leave') leave_type,r.start_date leave_from,r.end_date leave_to
  from public.inlist_v2_requests r join staff s on s.id=r.member_id and s.active
  where want_leave and r.org_id=p_org and r.kind='leave' and r.status='approved' and not coalesce((r.details->>'earned_comp_off')::boolean,false)
   and d between r.start_date and r.end_date
  order by r.member_id,r.updated_at desc,r.id
 ), facts as (
  select s.*,b.name branch,p.punch_in,p.punch_out,p.duty_in,cr.start_at shift_start,cr.shift_name,
   coalesce(gr.grace,0) late_grace,
   case when p.duty_in is not null and cr.start_at is not null then greatest(0,ceil(extract(epoch from p.duty_in-cr.start_at)/60)::int) end late_minutes,
   l.leave_type,l.leave_from,l.leave_to
  from staff s
  left join public.inlist_v2_branches b on b.org_id=p_org and b.id=s.branch_id
  left join daily p on p.member_id=s.id
  left join roster cr on cr.member_id=s.id and cr.work_date=d
  left join approved_leave l on l.member_id=s.id
  left join lateral(
   select case when (z.data->>'late_grace')~'^[0-9]{1,3}$' then least(480,(z.data->>'late_grace')::int) else 0 end grace
   from public.inlist_v2_records z where want_late and s.active and p.duty_in is not null and cr.start_at is not null
      and z.org_id=p_org and z.member_id=s.id and z.kind='salary'
   order by z.updated_at desc,z.id desc limit 1
  ) gr on true
 ), qualified as (
  select f.*,greatest(0,f.late_minutes-f.late_grace) beyond_grace from facts f
  where (k='active' and f.active) or (k='inactive' and not f.active)
   or (k='checked_in' and f.active and f.punch_in is not null) or (k='checked_out' and f.active and f.punch_out is not null)
   or (k='leave' and f.active and f.leave_type is not null) or (k='late' and f.active and f.late_minutes>f.late_grace)
 ), page_rows as (
  select * from qualified order by employee_code limit 51
 )
 select case when k='summary' then (
  select jsonb_build_object('date',d,'allowed',allowed,
   'active',case when 'active'=any(allowed) then count(*) filter(where f.active) end,
   'inactive',case when 'inactive'=any(allowed) then count(*) filter(where not f.active) end,
   'checked_in',case when 'checked_in'=any(allowed) then count(*) filter(where f.active and f.punch_in is not null) end,
   'checked_out',case when 'checked_out'=any(allowed) then count(*) filter(where f.active and f.punch_out is not null) end,
   'leave',case when 'leave'=any(allowed) then count(*) filter(where f.active and f.leave_type is not null) end,
   'late',case when 'late'=any(allowed) then count(*) filter(where f.active and f.late_minutes>f.late_grace) end)
   from facts f
 ) else (
   select jsonb_build_object('date',d,'kind',k,'rows',coalesce(jsonb_agg(jsonb_build_object(
    'employee_code',x.employee_code,'name',x.name,'department',x.department,'designation',x.designation,'branch',x.branch,
    'status',case when x.suspended then 'Suspended' when x.active then 'Active' else 'Inactive' end,
    'punch_in',case when k='checked_in' then x.punch_in when k='late' then x.duty_in end,
    'punch_out',case when k='checked_out' then x.punch_out end,
    'shift_start',case when k='late' then x.shift_start end,'shift_name',case when k='late' then x.shift_name end,
    'late_minutes',case when k='late' then x.late_minutes end,'late_grace',case when k='late' then x.late_grace end,
    'beyond_grace',case when k='late' then x.beyond_grace end,
    'leave_type',case when k='leave' then x.leave_type end,'leave_from',case when k='leave' then x.leave_from end,'leave_to',case when k='leave' then x.leave_to end
   ) order by x.employee_code),'[]'::jsonb),'next',case when (select count(*) from page_rows)>50 then max(x.employee_code) end)
   from (select * from page_rows order by employee_code limit 50) x
 ) end into result;
 return result;
end $$;
revoke all on function public.inlist_v2_dashboard(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_dashboard(uuid,text,jsonb) to authenticated;

