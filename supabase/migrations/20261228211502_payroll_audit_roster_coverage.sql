-- Read-only diagnostic for payroll calculations. Does not change quotes, version
-- fingerprints, deductions, attendance statuses or publish/replace behavior.
do $patch$
declare olddef text; newdef text;
begin
 olddef=pg_get_functiondef('public.inlist_v2_payroll_center(uuid,text,jsonb)'::regprocedure);
 newdef=replace(olddef,$old$    v=inlist_v2_private.payroll_quote(p_org,target,d1,d2,coalesce((entry->>'extra_bonus')::numeric,0),coalesce((entry->>'extra_deduction')::numeric,0),period_mode);
    if p_action='publish' then$old$,$new$    v=inlist_v2_private.payroll_quote(p_org,target,d1,d2,coalesce((entry->>'extra_bonus')::numeric,0),coalesce((entry->>'extra_deduction')::numeric,0),period_mode);
    if p_action='calculate' then
     v=v||jsonb_build_object('unrostered_completed_unexcused_days',(
      select count(*) from generate_series(greatest(d1,coalesce((select joining_date from inlist_v2_private.leave_staff where org_id=p_org and member_id=target),d1)),least(d2,(now() at time zone 'Asia/Kolkata')::date-1),interval '1 day') g(day)
      where not exists(select 1 from public.inlist_v2_rosters rr where rr.org_id=p_org and rr.member_id=target and rr.work_date=g.day::date and rr.published)
      and not exists(select 1 from public.inlist_v2_requests lr where lr.org_id=p_org and lr.member_id=target and lr.kind='leave' and lr.status='approved' and not coalesce((lr.details->>'earned_comp_off')::boolean,false) and g.day::date between lr.start_date and lr.end_date)
      and not exists(select 1 from public.inlist_v2_records hr where hr.org_id=p_org and hr.kind='holiday' and hr.data->>'date'=g.day::date::text)
     ));
    end if;
    if p_action='publish' then$new$);
 if newdef=olddef then raise exception 'Authorized payroll calculate anchor not found';end if;
 execute newdef;
end $patch$;
