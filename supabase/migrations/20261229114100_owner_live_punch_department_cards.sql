-- V56: actual open IN punch sessions, not roster-only headcount or GPS presence.
-- Use the existing effective punch interpreter and current published roster assignment.
-- Read-only; no punches, attendance, payroll, rosters or memberships are modified.
create function inlist_v2_private.owner_presence_rows(p_org uuid,p_roster boolean,p_now timestamptz)
returns table(employee_code text,name text,department text,department_key text,designation text,branch text,place text,place_key text,punch_in timestamptz,work_date date,review boolean)
language sql stable set search_path='' as $$
 with d as (select (p_now at time zone 'Asia/Kolkata')::date dt),
 candidates as materialized (
  select m.id,m.employee_code,m.name,m.department,m.designation,m.branch_id
  from public.inlist_v2_members m cross join d
  where m.org_id=p_org and m.role<>'owner' and m.enabled and not m.suspended and m.staff_trashed_at is null
  and exists(select 1 from public.inlist_v2_punches p where p.org_id=p_org and p.member_id=m.id
   and p.punch_at>=((d.dt-1)::timestamp at time zone 'Asia/Kolkata') and p.punch_at<=p_now)
 ), latest as materialized (
  select c.*,ep.punch_at,ep.work_date,ep.direction,ep.needs_review
  from candidates c cross join d cross join lateral (
   select e.punch_at,e.work_date,e.direction,e.needs_review
   from inlist_v2_private.effective_punches(p_org,c.id,d.dt-1,d.dt,false) e
   where e.punch_at<=p_now
   order by e.punch_at desc,(e.direction='out') desc,e.id desc limit 1
  ) ep
 ), open_sessions as materialized (
  select l.*,r.start_at,r.end_at,r.shift_blocks
  from latest l cross join d left join public.inlist_v2_rosters r on r.org_id=p_org and r.member_id=l.id and r.work_date=l.work_date and r.published and not r.is_weekly_off
  where l.direction='in' and l.punch_at>=p_now-interval '24 hours'
   and (l.work_date=d.dt or (l.work_date=d.dt-1 and r.end_at>=d.dt::timestamp at time zone 'Asia/Kolkata' and p_now<r.end_at+interval '2 hours'))
 ), labelled as (
  select x.*,coalesce(nullif(btrim(x.department),''),'Unassigned') dep,
    case when p_roster then coalesce(chosen.place,'Not assigned') end duty_place
  from open_sessions x
  left join lateral (
    select coalesce(nullif(btrim(b->>'place'),''),'Not assigned') place
    from jsonb_array_elements(case when jsonb_array_length(coalesce(x.shift_blocks,'[]'::jsonb))>0 then x.shift_blocks else '[]'::jsonb end) b
    cross join lateral (select coalesce((b->>'start_at')::timestamptz,x.start_at) st,coalesce((b->>'end_at')::timestamptz,x.end_at) en) t
    where p_roster and t.st<t.en
      and (p_now>=t.st and p_now<t.en or x.punch_at>=t.st and x.punch_at<t.en or x.punch_at between t.st-interval '4 hours' and t.st)
    order by (p_now>=t.st and p_now<t.en) desc,(x.punch_at>=t.st and x.punch_at<t.en) desc,abs(extract(epoch from x.punch_at-t.st)),t.st,place limit 1
  ) chosen on true
 )
 select x.employee_code,x.name,x.dep,lower(x.dep),x.designation,b.name,x.duty_place,lower(x.duty_place),x.punch_at,x.work_date,x.needs_review
 from labelled x left join public.inlist_v2_branches b on b.org_id=p_org and b.id=x.branch_id
$$;
revoke all on function inlist_v2_private.owner_presence_rows(uuid,boolean,timestamptz) from public,anon,authenticated;

create function inlist_v2_private.owner_presence_departments(p_org uuid,p_roster boolean,p_now timestamptz)
returns jsonb language sql stable set search_path='' as $$
 with r as materialized(select * from inlist_v2_private.owner_presence_rows(p_org,p_roster,p_now)),
 depts as (select department_key,min(department) department,count(*) punched_in from r group by department_key),
 places as (select department_key,place_key,min(place) place,count(*) punched_in from r where place_key is not null group by department_key,place_key)
 select coalesce(jsonb_agg(jsonb_build_object('key',d.department_key,'department',d.department,'punched_in',d.punched_in,
 'places',case when p_roster then coalesce((select jsonb_agg(jsonb_build_object('key',p.place_key,'place',p.place,'punched_in',p.punched_in) order by p.punched_in desc,p.place) from places p where p.department_key=d.department_key),'[]'::jsonb) end)
 order by d.punched_in desc,d.department),'[]'::jsonb) from depts d
$$;
revoke all on function inlist_v2_private.owner_presence_departments(uuid,boolean,timestamptz) from public,anon,authenticated;

-- Preserve the original summary for older cached clients and all six existing dashboard cards.
do $m$
declare source text; revised text;
begin
 source=pg_get_functiondef('public.inlist_v2_dashboard(uuid,text,jsonb)'::regprocedure);
 revised=replace(source,$old$'departments',case when 'active'=any(allowed) then inlist_v2_private.owner_department_breakdown(p_org,'roster'=any(o.features) and inlist_v2_private.member_feature_allowed(a,'roster'),now()) end,$old$,$new$'departments',case when 'active'=any(allowed) then inlist_v2_private.owner_department_breakdown(p_org,'roster'=any(o.features) and inlist_v2_private.member_feature_allowed(a,'roster'),now()) end,
   'presence_departments',case when 'active'=any(allowed) and 'checked_in'=any(allowed) then inlist_v2_private.owner_presence_departments(p_org,'roster'=any(o.features) and inlist_v2_private.member_feature_allowed(a,'roster'),now()) end,$new$);
 if revised=source then raise exception 'Owner dashboard presence summary anchor missing';end if;
 execute revised;
end $m$;
-- Narrow paginated detail endpoint: Owner must have both staff and attendance permissions.
create function public.inlist_v2_dashboard_presence(p_org uuid,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype;o public.inlist_v2_organizations%rowtype;roster_allowed boolean;dk text;pk text;q text;aft text;result jsonb;
begin
 if auth.uid() is null or inlist_v2_private.verified_email() is null then raise exception 'Verified sign in required';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=inlist_v2_private.verified_email() and enabled and not suspended and staff_trashed_at is null and role='owner';
 if not found then raise exception 'Company owner required';end if;
 select * into o from public.inlist_v2_organizations where id=p_org and active and archived_at is null and suspended_at is null;
 if not found or not 'attendance'=any(o.features) or not inlist_v2_private.member_feature_allowed(a,'employees') or not inlist_v2_private.member_feature_allowed(a,'attendance') then raise exception 'Live staff access denied';end if;
 roster_allowed='roster'=any(o.features) and inlist_v2_private.member_feature_allowed(a,'roster');
 dk=lower(btrim(coalesce(p_data->>'department_key','')));pk=nullif(lower(btrim(coalesce(p_data->>'place_key',''))),'');
 if length(dk) not between 1 and 200 or (pk is not null and (not roster_allowed or length(pk)>200)) then raise exception 'Department or duty place access denied';end if;
 q=left(trim(coalesce(p_data->>'q','')),100);aft=left(coalesce(p_data->>'after',''),60);
 with r as materialized(select * from inlist_v2_private.owner_presence_rows(p_org,roster_allowed,now())
  where department_key=dk and (pk is null or place_key=pk)
    and employee_code>aft and (q='' or employee_code ilike q||'%' or name ilike '%'||q||'%')
  order by employee_code limit 51), page as (select * from r order by employee_code limit 50)
 select jsonb_build_object('rows',coalesce(jsonb_agg(to_jsonb(p) - 'department_key' - 'place_key' order by p.employee_code),'[]'::jsonb),
 'next',case when (select count(*) from r)>50 then max(p.employee_code) end,'as_of',now()) into result from page p;
 return result;
end $$;
revoke all on function public.inlist_v2_dashboard_presence(uuid,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_dashboard_presence(uuid,jsonb) to authenticated;
