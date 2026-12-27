-- Recommended one-day rate: monthly gross / (calendar days minus the allowed
-- published non-holiday weekly offs). Holidays remain paid salary days.
-- This basis is opt-in for existing staff; existing calendar/rostered bases
-- retain their behavior. Extra offs stay in the denominator as unpaid days.
do $m$
declare olddef text;def text;
begin
 olddef=pg_get_functiondef('inlist_v2_private.payroll_salary_config(jsonb)'::regprocedure);
 def=replace(olddef,$old$basis not in ('calendar','rostered')$old$,$new$basis not in ('calendar','rostered','working_off_only')$new$);
 def=replace(def,$old$off_value=coalesce(nullif(d->>'weekly_off_penalty_value','')::numeric,0);$old$,$new$off_value=coalesce(nullif(d->>'weekly_off_penalty_value','')::numeric,case when off_mode='days' then 1 else 0 end);$new$);
 if olddef=def or position('working_off_only' in def)=0 then raise exception 'Could not extend day-rate config';end if;
 execute def;
 olddef=pg_get_functiondef('inlist_v2_private.payroll_month(uuid,uuid,text)'::regprocedure);
 def=replace(olddef,$old$(status='off' and not holiday) off_taken,$old$,
 $new$(status='off' and not holiday) off_taken,
   (off and not holiday and (off_limit is null or count(*) filter(where off and not holiday) over(order by work_day rows between unbounded preceding and current row)<=off_limit)) salary_off_excluded,$new$);
 def=replace(def,$old$'calendar_days',count(*),'scheduled',count(*) filter(where not off and not holiday),$old$,
 $new$'calendar_days',count(*),'scheduled',count(*) filter(where not off and not holiday),'working_salary_days',count(*) filter(where not salary_off_excluded),$new$);
 def=replace(def,$old$'weekly_off_counted',off_taken,$old$,$new$'weekly_off_counted',off_taken,'salary_off_excluded',salary_off_excluded,$new$);
 def=replace(def,$old$divisor=case when basis='calendar' then (stats->>'calendar_days')::numeric else (stats->>'scheduled')::numeric end;$old$,
 $new$divisor=case when basis='calendar' then (stats->>'calendar_days')::numeric when basis='working_off_only' then (stats->>'working_salary_days')::numeric else (stats->>'scheduled')::numeric end;$new$);
 if olddef=def or position('salary_off_excluded' in def)=0 or position('working_off_only' in def)=0 then raise exception 'Could not extend monthly rate';end if;
 execute def;
 olddef=pg_get_functiondef('inlist_v2_private.payroll_range(uuid,uuid,date,date)'::regprocedure);
 def=replace(olddef,$old$coalesce((x->>'weekly_off_excess')::boolean,false) off_excess from jsonb_array_elements(daily)$old$,
 $new$coalesce((x->>'weekly_off_excess')::boolean,false) off_excess,coalesce((x->>'salary_off_excluded')::boolean,false) salary_off_excluded from jsonb_array_elements(daily)$new$);
 def=replace(def,$old$'calendar_days',count(*),'scheduled',count(*) filter(where not off and not hol),$old$,
 $new$'calendar_days',count(*),'scheduled',count(*) filter(where not off and not hol),'working_salary_days',count(*) filter(where not salary_off_excluded),$new$);
 def=replace(def,$old$denom=case when c->>'pay_basis'='calendar' or (c->>'scheduled')::numeric=0 then (c->>'calendar_days')::numeric else (c->>'scheduled')::numeric end;
   numer=case when c->>'pay_basis'='calendar' or (c->>'scheduled')::numeric=0 then (counts->>'calendar_days')::numeric else (counts->>'scheduled')::numeric end;$old$,
 $new$denom=case when c->>'pay_basis'='working_off_only' then case when (c->>'working_salary_days')::numeric=0 then (c->>'calendar_days')::numeric else (c->>'working_salary_days')::numeric end when c->>'pay_basis'='calendar' or (c->>'scheduled')::numeric=0 then (c->>'calendar_days')::numeric else (c->>'scheduled')::numeric end;
   numer=case when c->>'pay_basis'='working_off_only' then case when (c->>'working_salary_days')::numeric=0 then (counts->>'calendar_days')::numeric else (counts->>'working_salary_days')::numeric end when c->>'pay_basis'='calendar' or (c->>'scheduled')::numeric=0 then (counts->>'calendar_days')::numeric else (counts->>'scheduled')::numeric end;$new$);
 def=replace(def,$old$array['calendar_days','scheduled','complete_punch_days'$old$,$new$array['calendar_days','scheduled','working_salary_days','complete_punch_days'$new$);
 if olddef=def or position('working_off_only' in def)=0 or position('working_salary_days' in def)=0 then raise exception 'Could not extend custom-period rate';end if;
 execute def;
end $m$;
