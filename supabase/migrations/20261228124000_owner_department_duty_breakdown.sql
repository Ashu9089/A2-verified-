-- Owner dashboard department headcount and scheduled duty locations. Counts use
-- active staff, exact IST shift intervals incl overnight, not physical location.
create or replace function inlist_v2_private.owner_department_breakdown(p_org uuid,p_roster boolean,p_now timestamptz default now())
returns jsonb language sql stable set search_path='' as $$
 with staff as materialized (
  select m.id,lower(coalesce(nullif(btrim(m.department),''),'unassigned')) dept_key,
   coalesce(nullif(btrim(m.department),''),'Unassigned') dept,m.enabled and not m.suspended active
  from public.inlist_v2_members m where m.org_id=p_org and m.role<>'owner'
 ), day_bounds as (
  select (p_now at time zone 'Asia/Kolkata')::date dt,
   ((p_now at time zone 'Asia/Kolkata')::date)::timestamp at time zone 'Asia/Kolkata' day_start,
   (((p_now at time zone 'Asia/Kolkata')::date)+1)::timestamp at time zone 'Asia/Kolkata' day_end
 ), shift_blocks as (
  select s.id,s.dept_key,coalesce(nullif(btrim(b->>'place'),''),'Not specified') place,
   coalesce((b->>'start_at')::timestamptz,r.start_at) st,coalesce((b->>'end_at')::timestamptz,r.end_at) en,
   d.day_start,d.day_end
  from staff s join public.inlist_v2_rosters r on r.org_id=p_org and r.member_id=s.id
  cross join day_bounds d
  cross join lateral jsonb_array_elements(case when jsonb_array_length(coalesce(r.shift_blocks,'[]'::jsonb))>0 then r.shift_blocks else jsonb_build_array(jsonb_build_object('start_at',r.start_at,'end_at',r.end_at,'place','Not specified')) end) b
  where p_roster and s.active and r.published and not r.is_weekly_off and r.work_date between d.dt-1 and d.dt
 ), eligible as (
  select id,dept_key,lower(place) place_key,place,st<=p_now and p_now<en current_duty
  from shift_blocks where en>st and st<day_end and en>day_start
 ), places as (
  select dept_key,place_key,min(place) place,count(distinct id) scheduled_today,count(distinct id) filter(where current_duty) scheduled_now
  from eligible group by dept_key,place_key
 ), current_dept as (
  select dept_key,count(distinct id) scheduled_today,count(distinct id) filter(where current_duty) scheduled_now from eligible group by dept_key
 ), depts as (
  select dept_key,min(dept) department,count(*) total,count(*) filter(where active) active,count(*) filter(where not active) inactive
  from staff group by dept_key
 )
 select coalesce(jsonb_agg(jsonb_build_object('department',d.department,'active',d.active,'inactive',d.inactive,'total',d.total,
 'scheduled_today',case when p_roster then coalesce(c.scheduled_today,0) end,'scheduled_now',case when p_roster then coalesce(c.scheduled_now,0) end,
 'places',case when p_roster then coalesce((select jsonb_agg(jsonb_build_object('place',p.place,'scheduled_today',p.scheduled_today,'scheduled_now',p.scheduled_now) order by p.place_key) from places p where p.dept_key=d.dept_key),'[]'::jsonb) end)
 order by d.dept_key),'[]'::jsonb) from depts d left join current_dept c using(dept_key)
$$;
revoke all on function inlist_v2_private.owner_department_breakdown(uuid,boolean,timestamptz) from public,anon,authenticated;
do $m$
declare d text;n text;
begin
 d=pg_get_functiondef('public.inlist_v2_dashboard(uuid,text,jsonb)'::regprocedure);
 n=replace(d,$a$'active',case when 'active'=any(allowed) then count(*) filter(where f.active) end,$a$,$b$'active',case when 'active'=any(allowed) then count(*) filter(where f.active) end,
   'departments',case when 'active'=any(allowed) then inlist_v2_private.owner_department_breakdown(p_org,'roster'=any(o.features) and inlist_v2_private.member_feature_allowed(a,'roster'),now()) end,$b$);
 if n=d then raise exception 'Department summary patch anchor missing';end if;
 execute n;
end $m$;
