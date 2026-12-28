-- New fixed rupee amount per completed group of eligible late arrivals.
-- Explicit opt-in; existing salary records/payslips are not modified.
do $m$
declare d text;n text;
begin
 d=pg_get_functiondef('inlist_v2_private.payroll_salary_config(jsonb)'::regprocedure);
 n=replace(d,'late_daily numeric;','late_daily numeric;group_amount numeric;group_min int;');
 n=replace(n,$a$late_daily=coalesce(nullif(d->>'late_fixed_per_day','')::numeric,0);$a$,$b$late_daily=coalesce(nullif(d->>'late_fixed_per_day','')::numeric,0);
 group_amount=coalesce(nullif(d->>'late_group_amount','')::numeric,0);
 group_min=coalesce(nullif(d->>'late_group_min_minutes','')::int,15);
 if group_amount not between 0 and 100000 or group_min not between 1 and 480 or (group_amount>0 and (threshold=0 or penalty<>0)) then raise exception 'Fixed late group needs a positive count threshold, 1–480 minimum minutes and zero salary days cut';end if;$b$);
 n=replace(n,$a$'late_fixed_per_day',round(late_daily,2),$a$,$b$'late_fixed_per_day',round(late_daily,2),'late_group_amount',round(group_amount,2),'late_group_min_minutes',group_min,$b$);
 if n=d or position('group_amount=coalesce' in n)=0 or position('late_group_min_minutes'',group_min' in n)=0 then raise exception 'Salary config patch failed'; end if;
 execute n;
 d=pg_get_functiondef('inlist_v2_private.payroll_month(uuid,uuid,text)'::regprocedure);
 n=replace(d,$a$else 0 end late_minutes,$a$,$b$else 0 end late_minutes,
   coalesce((cfg->>'late_group_amount')::numeric>0 and threshold>0 and status='worked' and id is not null and not off and not holiday and not machine_review and extract(epoch from(pi-start_at))>=60*(cfg->>'late_group_min_minutes')::int,false) group_late,$b$);
 n=replace(n,$a$'late_days',count(*) filter(where late_minutes>0),'late_minutes',coalesce(sum(late_minutes),0),$a$,$b$'late_days',count(*) filter(where late_minutes>0),'late_minutes',coalesce(sum(late_minutes),0),'late_group_days',count(*) filter(where group_late),$b$);
 n=replace(n,$a$'late_minutes',late_minutes,'work_seconds'$a$,$b$'late_minutes',late_minutes,'late_group_eligible',group_late,'work_seconds'$b$);
 n=replace(n,$a$+late_daily*(stats->>'late_days')::numeric),2);$a$,$b$+late_daily*(stats->>'late_days')::numeric+case when threshold>0 then floor((stats->>'late_group_days')::numeric/threshold)*(cfg->>'late_group_amount')::numeric else 0 end),2);$b$);
 n=replace(n,$a$'late_fixed_per_day',late_daily,$a$,$b$'late_fixed_per_day',late_daily,'late_group_amount',cfg->'late_group_amount','late_group_min_minutes',cfg->'late_group_min_minutes','late_groups',case when threshold>0 and (cfg->>'late_group_amount')::numeric>0 then floor((stats->>'late_group_days')::numeric/threshold) else 0 end,$b$);
 if n=d or position('group_late,' in n)=0 or position('late_group_days' in n)=0 or position('late_group_eligible' in n)=0 or position('floor((stats->>''late_group_days'')' in n)=0 then raise exception 'Monthly attendance patch failed';end if;
 execute n;
 d=pg_get_functiondef('inlist_v2_private.payroll_range(uuid,uuid,date,date)'::regprocedure);
 n=replace(d,$a$coalesce((x->>'late_minutes')::int,0) lm,$a$,$b$coalesce((x->>'late_minutes')::int,0) lm,coalesce((x->>'late_group_eligible')::boolean,false) group_late,$b$);
 n=replace(n,$a$'late_days',count(*) filter(where lm>0),'late_minutes',coalesce(sum(lm),0),$a$,$b$'late_days',count(*) filter(where lm>0),'late_minutes',coalesce(sum(lm),0),'late_group_days',count(*) filter(where group_late),$b$);
 n=replace(n,$a$+(c->>'late_fixed_per_day')::numeric*(counts->>'late_days')::numeric),2);$a$,$b$+(c->>'late_fixed_per_day')::numeric*(counts->>'late_days')::numeric+case when (c->>'late_threshold')::int>0 then floor((counts->>'late_group_days')::numeric/(c->>'late_threshold')::numeric)*(c->>'late_group_amount')::numeric else 0 end),2);$b$);
 n=replace(n,$a$z=counts||jsonb_build_object('gross',gross,$a$,$b$z=counts||jsonb_build_object('late_groups',case when (c->>'late_threshold')::int>0 and (c->>'late_group_amount')::numeric>0 then floor((counts->>'late_group_days')::numeric/(c->>'late_threshold')::numeric) else 0 end,'gross',gross,$b$);
 n=replace(n,$a$'late_days','late_minutes','weekly_off_days'$a$,$b$'late_days','late_minutes','late_group_days','late_groups','weekly_off_days'$b$);
 n=replace(n,$a$'late_minutes',(x->>'late_minutes')::integer,'weekly_off_excess'$a$,$b$'late_minutes',(x->>'late_minutes')::integer,'late_group_eligible',coalesce((x->>'late_group_eligible')::boolean,false),'weekly_off_excess'$b$);
 n=replace(n,$a$coalesce((x->>'late_minutes')::integer,0)>0 or coalesce((x->>'weekly_off_excess')$a$,$b$coalesce((x->>'late_minutes')::integer,0)>0 or coalesce((x->>'late_group_eligible')::boolean,false) or coalesce((x->>'weekly_off_excess')$b$);
 n=replace(n,$a$'late_fixed_per_day',c->'late_fixed_per_day',$a$,$b$'late_fixed_per_day',c->'late_fixed_per_day','late_group_amount',c->'late_group_amount','late_group_min_minutes',c->'late_group_min_minutes',$b$);
 if n=d or position('group_late' in n)=0 or position('floor((counts->>''late_group_days'')' in n)=0 or position('late_group_days'',''late_groups' in n)=0 then raise exception 'Prorated payroll patch failed';end if;
 execute n;
 d=pg_get_functiondef('inlist_v2_private.payroll_full_cycle_range(uuid,uuid,date,date)'::regprocedure);
 n=replace(d,$a$coalesce((x->>'late_minutes')::int,0) lm,$a$,$b$coalesce((x->>'late_minutes')::int,0) lm,coalesce((x->>'late_group_eligible')::boolean,false) group_late,$b$);
 n=replace(n,$a$'late_days',count(*) filter(where lm>0),'late_minutes',coalesce(sum(lm),0),$a$,$b$'late_days',count(*) filter(where lm>0),'late_minutes',coalesce(sum(lm),0),'late_group_days',count(*) filter(where group_late),$b$);
 n=replace(n,$a$'date',dt,'late_minutes',lm,'weekly_off_excess'$a$,$b$'date',dt,'late_minutes',lm,'late_group_eligible',group_late,'weekly_off_excess'$b$);
 n=replace(n,'filter(where lm>0 or extra_off','filter(where lm>0 or group_late or extra_off');
 n=replace(n,$a$+(cfg->>'late_fixed_per_day')::numeric*(stats->>'late_days')::numeric),2);$a$,$b$+(cfg->>'late_fixed_per_day')::numeric*(stats->>'late_days')::numeric+case when (cfg->>'late_threshold')::int>0 then floor((stats->>'late_group_days')::numeric/(cfg->>'late_threshold')::numeric)*(cfg->>'late_group_amount')::numeric else 0 end),2);$b$);
 n=replace(n,$a$'late_fixed_per_day',cfg->'late_fixed_per_day',$a$,$b$'late_fixed_per_day',cfg->'late_fixed_per_day','late_group_amount',cfg->'late_group_amount','late_group_min_minutes',cfg->'late_group_min_minutes','late_groups',case when (cfg->>'late_threshold')::int>0 and (cfg->>'late_group_amount')::numeric>0 then floor((stats->>'late_group_days')::numeric/(cfg->>'late_threshold')::numeric) else 0 end,$b$);
 if n=d or position('group_late' in n)=0 or position('floor((stats->>''late_group_days'')' in n)=0 or position('late_group_eligible' in n)=0 then raise exception 'Full salary-cycle patch failed';end if;
 execute n;
end $m$;
