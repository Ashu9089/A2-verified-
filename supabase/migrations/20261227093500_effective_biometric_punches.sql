-- Interpret machine events for attendance, without rewriting or deleting originals.
-- A duplicate group is a burst of scans up to 2 minutes apart, bounded to a
-- roster duty date. Explicit non-biometric and developer-edited punches remain distinct.
create or replace function inlist_v2_private.effective_punches(p_org uuid,p_member uuid,p_from date,p_to date,p_payroll boolean default false)
returns table(id uuid,org_id uuid,member_id uuid,branch_id uuid,punch_at timestamptz,direction text,source text,work_date date,
 raw_direction text,scan_count integer,inferred boolean,needs_review boolean)
language sql stable set search_path='' as $$
 with raw as (
   select p.*, (p.punch_at at time zone 'Asia/Kolkata')::date dt,
     p.source='biometric' and not exists(select from inlist_v2_private.developer_punch_corrections c where c.org_id=p.org_id and c.member_id=p.member_id and c.punch_id=p.id) auto
   from public.inlist_v2_punches p
   where p.org_id=p_org and p.member_id=p_member and p.punch_at>=((p_from-1)::timestamp at time zone 'Asia/Kolkata')
     and p.punch_at<((p_to+3)::timestamp at time zone 'Asia/Kolkata')
     and (not p_payroll or p.source='biometric' or (p.source='manual' and exists(select from public.inlist_v2_requests rr where rr.org_id=p.org_id and rr.member_id=p.member_id and rr.kind='correction' and rr.status='approved' and p.external_id='correction:'||rr.id::text)))
 ), roster as materialized (
   select r.* from public.inlist_v2_rosters r where r.org_id=p_org and r.member_id=p_member and r.published and not r.is_weekly_off and r.work_date between p_from-2 and p_to+2
 ), mapped as (
   select p.*,case
     -- Wrongly tagged IN at the previous night's end: prefer the closer
     -- roster endpoint; at a simultaneous shift handover keep the raw direction.
     when p.auto and pr.end_at is not null and (pr.end_at at time zone 'Asia/Kolkata')::date=p.dt
       and p.punch_at between pr.end_at-interval '4 hours' and pr.end_at+interval '4 hours'
       and (cr.start_at is null or abs(extract(epoch from p.punch_at-pr.end_at))<abs(extract(epoch from p.punch_at-cr.start_at)))
       and (cr.end_at is null or abs(extract(epoch from p.punch_at-pr.end_at))<=abs(extract(epoch from p.punch_at-cr.end_at))) then p.dt-1
     else inlist_v2_private.attendance_duty_date(p.punch_at,p.direction,pr.start_at,pr.end_at,cr.start_at,coalesce((cr.shift_blocks->0->>'end_at')::timestamptz,cr.end_at)) end duty
   from raw p left join roster pr on pr.work_date=p.dt-1 left join roster cr on cr.work_date=p.dt
 ), seq as (
   select p.*, lag(p.punch_at) over w prior_at,lag(p.auto) over w prior_auto
   from mapped p window w as(partition by p.duty order by p.punch_at,p.id)
 ), bucketed as (
   select p.*,sum(case when p.auto and p.prior_auto and p.punch_at-p.prior_at<=interval '2 minutes' then 0 else 1 end)
     over(partition by p.duty order by p.punch_at,p.id) grp from seq p
 ), groups as (
   select b.duty,b.grp,min(b.punch_at) first_at,max(b.punch_at) last_at,
     (array_agg(b.direction order by b.punch_at,b.id))[1] first_dir,
     count(*)::integer scans,bool_and(b.auto) auto,
     count(distinct b.direction)>1 mixed
   from bucketed b group by b.duty,b.grp
 ), facts as (
   select g.*,count(*) over w n,row_number() over(partition by g.duty order by g.grp) k,
     bool_and(g.auto) over w all_auto,
     min(g.first_at) over w day_first,max(g.last_at) over w day_last,
     first_value(g.first_dir) over(partition by g.duty order by g.grp rows between unbounded preceding and unbounded following) day_first_dir,
     last_value(g.first_dir) over(partition by g.duty order by g.grp rows between unbounded preceding and unbounded following) day_last_dir,
     r.start_at,r.end_at,coalesce(jsonb_array_length(r.shift_blocks),0) blocks,
     r.id is not null scheduled
   from groups g left join roster r on r.work_date=g.duty
   window w as(partition by g.duty)
 ), chosen as (
   select f.*,
     case
       when not f.auto then f.first_dir
       -- Single published duty: two separated, credible endpoint scans.
       -- Never collapse double shifts into a single pair.
       when f.scheduled and f.blocks<=1 and f.n=2 and f.all_auto and f.day_last-f.day_first>=interval '2 hours'
        and f.day_first between f.start_at-interval '4 hours' and f.start_at+least(interval '4 hours',(f.end_at-f.start_at)/2)
        and f.day_last between f.end_at-least(interval '4 hours',(f.end_at-f.start_at)/2) and f.end_at+interval '4 hours'
        then case when f.k=1 then 'in' else 'out' end
       -- Without a roster, two same-direction *daytime* scan groups can be a
       -- likely day shift. Show the interpretation, but require payroll review.
       when not f.scheduled and f.n=2 and f.all_auto and f.day_first_dir=f.day_last_dir
        and f.day_last-f.day_first between interval '4 hours' and interval '18 hours'
        and (f.day_first at time zone 'Asia/Kolkata')::time between time '05:00' and time '12:00'
        and (f.day_last at time zone 'Asia/Kolkata')::time>=time '13:00'
        then case when f.k=1 then 'in' else 'out' end
       -- An isolated scan close to just one endpoint can be labelled correctly,
       -- but remains a missed punch; no opposite timestamp is generated.
       when f.scheduled and f.blocks<=1 and f.n=1 and
         abs(extract(epoch from f.first_at-f.start_at))<=7200 and abs(extract(epoch from f.first_at-f.end_at))>7200 then 'in'
       when f.scheduled and f.blocks<=1 and f.n=1 and
         abs(extract(epoch from f.last_at-f.end_at))<=7200 and abs(extract(epoch from f.last_at-f.start_at))>7200 then 'out'
       else f.first_dir end effective_dir
   from facts f
 ), selected as (
   select distinct on (c.duty,c.grp) b.id,b.org_id,b.member_id,b.branch_id,b.punch_at,
     c.effective_dir direction,b.source,c.duty work_date,b.direction raw_direction,c.scans scan_count,
     c.effective_dir is distinct from b.direction or c.effective_dir is distinct from c.first_dir or c.mixed inferred,
     (c.last_at-c.first_at>interval '5 minutes') or (not c.scheduled and c.effective_dir is distinct from c.first_dir) or
       (c.mixed and not (c.scheduled and c.blocks<=1 and c.n=2 and c.all_auto and c.day_last-c.day_first>=interval '2 hours'
        and c.day_first between c.start_at-interval '4 hours' and c.start_at+least(interval '4 hours',(c.end_at-c.start_at)/2)
        and c.day_last between c.end_at-least(interval '4 hours',(c.end_at-c.start_at)/2) and c.end_at+interval '4 hours')) needs_review
   from chosen c join bucketed b on b.duty=c.duty and b.grp=c.grp
   order by c.duty,c.grp,case when c.effective_dir='in' then b.punch_at end asc,
     case when c.effective_dir='out' then b.punch_at end desc,b.id
 )
 select s.* from selected s where s.work_date between p_from and p_to
 order by s.punch_at,s.id
$$;
revoke all on function inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean) from public,anon,authenticated;

do $m$
declare olddef text; def text; n text;
begin
 olddef=pg_get_functiondef('public.inlist_v2_action(text,uuid,jsonb)'::regprocedure);
 def=replace(olddef,$old$'punches',case when f='attendance' then coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'punch_at',p.punch_at,'direction',p.direction,'source',p.source,'branch_id',p.branch_id,'work_date',inlist_v2_private.member_attendance_duty_date(p.org_id,p.member_id,p.punch_at,p.direction)) order by p.punch_at,p.id) from public.inlist_v2_punches p where p.org_id=p_org and p.member_id=mid and p.punch_at>=((d-1)::timestamp at time zone 'Asia/Kolkata') and p.punch_at<((d2+3)::timestamp at time zone 'Asia/Kolkata')),'[]') else '[]'::jsonb end$old$,
 $new$'punches',case when f='attendance' then coalesce((select jsonb_agg(to_jsonb(p) order by p.punch_at,p.id) from inlist_v2_private.effective_punches(p_org,mid,d,d2,false) p),'[]') else '[]'::jsonb end$new$);
 if olddef=def then raise exception 'Calendar patch not installed';end if;
 execute def;
 olddef=pg_get_functiondef('inlist_v2_private.payroll_month(uuid,uuid,text)'::regprocedure);
 n=substring(olddef from position(' ), raw as (' in olddef) for position(' ), sequence as (' in olddef)-position(' ), raw as (' in olddef));
 if n is null or length(n)<100 then raise exception 'Payroll source patch not installed';end if;
 def=replace(olddef,n,$new$ ), mapped as (
  select p.*,p.work_date work_day from inlist_v2_private.effective_punches(p_org,p_member,d,finish,true) p$new$);
 def=replace(def,'select work_day,count(*) n,','select work_day,count(*) n,bool_or(needs_review) machine_review,bool_or(inferred) machine_inferred,');
 def=replace(def,'p.unmatched,p.pair_seconds,','p.unmatched,p.pair_seconds,coalesce(p.machine_review,false) machine_review,coalesce(p.machine_inferred,false) machine_inferred,');
 def=replace(def,$old$'review_required',count(*) filter(where status in ('missing','review_leave') or$old$,$new$'review_required',count(*) filter(where status in ('missing','review_leave') or (status not in ('pending','absent') and machine_review) or$new$);
 def=replace(def,$old$'work_seconds',work_seconds,'shift_seconds',shift_seconds$old$,$new$'work_seconds',work_seconds,'shift_seconds',shift_seconds,'machine_review',machine_review,'machine_inferred',machine_inferred$new$);
 if def=olddef or position('machine_inferred' in def)=0 or position('machine_review,coalesce' in def)=0 then raise exception 'Payroll normalization patch incomplete';end if;
 execute def;
 olddef=pg_get_functiondef('inlist_v2_private.payroll_range(uuid,uuid,date,date)'::regprocedure);
 def=replace(olddef,$old$(x->>'date')::date dt from jsonb_array_elements(daily)$old$,$new$(x->>'date')::date dt,coalesce((x->>'machine_review')::boolean,false) machine_review from jsonb_array_elements(daily)$new$);
 def=replace(def,$old$'review_required',count(*) filter(where st in ('missing','review_leave') or$old$,$new$'review_required',count(*) filter(where st in ('missing','review_leave') or (st not in ('pending','absent') and machine_review) or$new$);
 if olddef=def or position('machine_review' in def)=0 then raise exception 'Payroll range patch not installed';end if;
 execute def;
 -- Dashboard cards use effective directions but still report actual calendar timestamps.
 olddef=pg_get_functiondef('public.inlist_v2_dashboard(uuid,text,jsonb)'::regprocedure);
 n=substring(olddef from position(' ), daily as (' in olddef) for position(' ), approved_leave as (' in olddef)-position(' ), daily as (' in olddef));
 if n is null or length(n)<100 then raise exception 'Dashboard source patch not installed';end if;
 def=replace(olddef,n,$new$ ), daily as (
  select p.member_id,min(p.punch_at) filter(where p.direction='in') punch_in,max(p.punch_at) filter(where p.direction='out') punch_out,
    min(p.punch_at) filter(where p.direction='in' and want_late and p.work_date=d) duty_in
  from staff s cross join lateral inlist_v2_private.effective_punches(p_org,s.id,d-1,d,false) p
  where want_punch and s.active and p.punch_at>=ts and p.punch_at<te
  group by p.member_id$new$);
 if olddef=def then raise exception 'Dashboard normalization patch not installed';end if;
 execute def;
 -- Owner's searchable live staff list must use the same directions.
 olddef=pg_get_functiondef('public.inlist_v2_control(uuid,text,jsonb)'::regprocedure);
 def=replace(olddef,$old$from public.inlist_v2_punches p where p.org_id=p_org and p.member_id=mm.id and p.punch_at>=ts and p.punch_at<te$old$,$new$from inlist_v2_private.effective_punches(p_org,mm.id,d-1,d,false) p where p.punch_at>=ts and p.punch_at<te$new$);
 if olddef=def then raise exception 'Staff control patch not installed';end if;
 execute def;
 -- Individual home cards: overlay effective rows for the current member only;
 -- raw organization snapshot/report remains evidence for original machine events.
 olddef=pg_get_functiondef('public.inlist_v2_snapshot(uuid)'::regprocedure);
 def=replace(olddef,$old$'own_punch_state',(select direction from public.inlist_v2_punches p where p.org_id=p_org and p.member_id=a.id order by p.punch_at desc limit 1),$old$,
 $new$'own_punch_state',(select direction from public.inlist_v2_punches p where p.org_id=p_org and p.member_id=a.id order by p.punch_at desc limit 1),
 'own_effective_today',case when inlist_v2_private.member_feature_allowed(a,'attendance') and (a.role<>'employee' or ('attendance'=any(o.features) and 'attendance'=any(o.calendar_features) and 'attendance'=any(o.employee_calendar_features))) then coalesce((select jsonb_agg(to_jsonb(p) order by p.punch_at desc,p.id) from inlist_v2_private.effective_punches(p_org,a.id,(now() at time zone 'Asia/Kolkata')::date-1,(now() at time zone 'Asia/Kolkata')::date,false) p where (p.punch_at at time zone 'Asia/Kolkata')::date=(now() at time zone 'Asia/Kolkata')::date),'[]') else '[]'::jsonb end,$new$);
 if olddef=def then raise exception 'Own punch state patch not installed';end if;
 execute def;
 -- Developer can inspect normalized rows alongside the immutable original event
 -- list and edit the raw record only through the existing audited action.
 olddef=pg_get_functiondef('public.inlist_v2_developer_attendance(uuid,text,jsonb)'::regprocedure);
 def=replace(olddef,$old$return jsonb_build_object('rows',case when inlist_v2_private.regional_can(p_org,'attendance')$old$,
 $new$return jsonb_build_object('effective_rows',case when inlist_v2_private.regional_can(p_org,'attendance') then coalesce((select jsonb_agg(to_jsonb(p) order by p.punch_at,p.id) from inlist_v2_private.effective_punches(p_org,m.id,d,d2,false) p),'[]') else '[]'::jsonb end,'rows',case when inlist_v2_private.regional_can(p_org,'attendance')$new$);
 if olddef=def then raise exception 'Developer effective view patch not installed';end if;
 execute def;
 -- Report Center late results follow the normalized duty; the event export
 -- remains raw by design so machine evidence is always available.
 olddef=pg_get_functiondef('public.inlist_v2_report(uuid,jsonb)'::regprocedure);
 def=replace(olddef,$old$from public.inlist_v2_punches p2 where k='late' and p2.org_id=p_org and p2.member_id=m.id and p2.direction='in' and p2.punch_at>=r.start_at-interval '4 hours' and p2.punch_at<=r.end_at$old$,
 $new$from inlist_v2_private.effective_punches(p_org,m.id,r.work_date,r.work_date,false) p2 where k='late' and p2.direction='in' and p2.punch_at>=r.start_at-interval '4 hours' and p2.punch_at<=r.end_at$new$);
 if olddef=def then raise exception 'Late report patch not installed';end if;
 def=replace(def,'"Direction","Source"]','"Recorded direction (raw)","Source"]');
 execute def;
end $m$;
