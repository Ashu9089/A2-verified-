-- Monthly pay cycles may cross calendar-month boundaries. Full-cycle mode
-- pays one agreed monthly gross/CTC/recurring bonus, and evaluates attendance,
-- allowed weekly offs and deductions inside the chosen completed cycle only.
-- Existing companies default to the original prorated calculation.
alter table public.inlist_v2_organizations add column if not exists payroll_default_period_mode text not null default 'prorated'
 check(payroll_default_period_mode in ('prorated','full_cycle'));

create or replace function inlist_v2_private.payroll_full_cycle_range(p_org uuid,p_member uuid,p_from date,p_to date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare cfg jsonb; s public.inlist_v2_records%rowtype; o public.inlist_v2_organizations%rowtype; stats jsonb;
 off_limit int;off_mode text;off_value numeric;basis text;gross numeric;fixed numeric;divisor numeric;rate numeric;lop numeric;late numeric;off_ded numeric;fixed_ded numeric;total numeric;
begin
 if p_from is null or p_to is null or p_to-p_from not between 27 and 31 or p_to>(now() at time zone 'Asia/Kolkata')::date then raise exception 'Full monthly salary requires a 28–32 day inclusive cycle. Use prorated mode for other ranges.';end if;
 select * into s from public.inlist_v2_records where org_id=p_org and member_id=p_member and kind='salary' order by updated_at desc,id desc limit 1;
 if not found then raise exception 'Set salary first';end if;
 select * into o from public.inlist_v2_organizations where id=p_org;
 cfg=inlist_v2_private.payroll_salary_config(s.data);
 off_limit=(cfg->>'weekly_off_limit')::int;off_mode=cfg->>'weekly_off_penalty_mode';off_value=(cfg->>'weekly_off_penalty_value')::numeric;
 basis=cfg->>'pay_basis';gross=(cfg->>'gross')::numeric;fixed=(cfg->>'deduction')::numeric;
 with months as materialized (
   select inlist_v2_private.payroll_month(p_org,p_member,to_char(g,'YYYY-MM')) j
   from generate_series(date_trunc('month',p_from::timestamp),date_trunc('month',p_to::timestamp),interval '1 month') g
 ), days as (
   select (x->>'date')::date dt,x->>'status' st,x->>'leave_type' lt,(x->>'weekly_off')::boolean off,(x->>'holiday')::boolean hol,
    coalesce((x->>'late_minutes')::int,0) lm,coalesce((x->>'machine_review')::boolean,false) machine_review,
    coalesce((x->>'needs_roster_review')::boolean,false) needs_roster_review
   from months cross join lateral jsonb_array_elements(j->'daily') x
   where (x->>'date')::date between p_from and p_to
 ), counted as (
   select d.*,
    (st='off' and not hol) off_taken,
    (st='off' and not hol and off_limit is not null and count(*) filter(where st='off' and not hol) over(order by dt rows between unbounded preceding and current row)>off_limit) extra_off,
    (off and not hol and (off_limit is null or count(*) filter(where off and not hol) over(order by dt rows between unbounded preceding and current row)<=off_limit)) salary_off_excluded
   from days d
 )
 select jsonb_build_object(
   'calendar_days',count(*),'scheduled',count(*) filter(where not off and not hol),'working_salary_days',count(*) filter(where not salary_off_excluded),
   'complete_punch_days',count(*) filter(where st='worked'),'half_day_days',count(*) filter(where st='half_day'),'short_hours_days',count(*) filter(where st='short_hours'),
   'paid_leave_days',count(*) filter(where st='paid'),'cl_days',count(*) filter(where st='paid' and lt='CL'),'pl_days',count(*) filter(where st='paid' and lt='PL'),'ol_days',count(*) filter(where st='paid' and lt='OL'),'co_days',count(*) filter(where st='paid' and lt in('CO','CO Leave')),'sick_days',count(*) filter(where st='paid' and lt='Sick Leave'),
   'lop_days',count(*) filter(where st='lop'),'absent_days',count(*) filter(where st in ('absent','short_hours')),'partial_days_review',count(*) filter(where st='missing'),
   'late_days',count(*) filter(where lm>0),'late_minutes',coalesce(sum(lm),0),
   'weekly_off_days',count(*) filter(where st='off'),'weekly_off_counted_days',count(*) filter(where off_taken),'weekly_off_excess_days',count(*) filter(where extra_off),'weekly_off_prior_review_count',0,'rostered_off_days',count(*) filter(where off),
   'holiday_days',count(*) filter(where st='holiday'),'worked_off_holiday_days',count(*) filter(where st='worked' and (off or hol)),
   'unassigned_days',0,'unknown_leave_days',count(*) filter(where st='review_leave'),'pending_days',count(*) filter(where st='pending'),
   'unrostered_worked_days',count(*) filter(where st='worked' and not hol and not exists(select from public.inlist_v2_rosters r where r.org_id=p_org and r.member_id=p_member and r.work_date=dt and r.published)),
   'review_required',count(*) filter(where st in ('missing','review_leave') or (st not in ('pending','absent') and machine_review) or needs_roster_review),
   'paid_days',count(*) filter(where st in('worked','off','holiday','paid'))+0.5*count(*) filter(where st='half_day'),
   'adjustment_dates',coalesce(jsonb_agg(jsonb_build_object('date',dt,'late_minutes',lm,'weekly_off_excess',extra_off,'status',st,'machine_review',machine_review,'needs_roster_review',needs_roster_review,'prior_off_review',false) order by dt)
      filter(where lm>0 or extra_off or machine_review or needs_roster_review or st in ('missing','review_leave','absent','lop','half_day','short_hours')),'[]')
 ) into stats from counted;
 divisor=case basis when 'working_off_only' then (stats->>'working_salary_days')::numeric when 'calendar' then (stats->>'calendar_days')::numeric else (stats->>'scheduled')::numeric end;
 if divisor=0 then divisor=(stats->>'calendar_days')::numeric;end if;
 rate=gross/divisor;
 lop=round(least(gross,rate*((stats->>'lop_days')::int+(stats->>'absent_days')::int+0.5*(stats->>'half_day_days')::int)),2);
 late=round(least(gross-lop,rate*(case when (cfg->>'late_threshold')::int>0 then floor((stats->>'late_days')::numeric/(cfg->>'late_threshold')::numeric)*(cfg->>'late_penalty_days')::numeric else 0 end)+(cfg->>'late_per_minute')::numeric*(stats->>'late_minutes')::numeric+(cfg->>'late_fixed_per_day')::numeric*(stats->>'late_days')::numeric),2);
 off_ded=round(least(greatest(0,gross-lop-late),(stats->>'weekly_off_excess_days')::numeric*case off_mode when 'days' then rate*off_value when 'amount' then off_value else 0 end),2);
 fixed_ded=round(least(fixed,greatest(0,gross-lop-late-off_ded)),2);
 total=round(lop+late+off_ded+fixed_ded,2);
 return stats||jsonb_build_object('from',p_from,'to',p_to,'period_mode','full_cycle','gross',gross,'fixed_deduction',fixed_ded,'lop_deduction',lop,
 'half_day_deduction',round(least(lop,rate*0.5*(stats->>'half_day_days')::int),2),'late_deduction',late,'weekly_off_deduction',off_ded,'attendance_deduction',lop+late+off_ded,'suggested_deduction',total,'suggested_net',greatest(0,round(gross-total,2)),
 'day_rate',round(rate,2),'pay_basis',basis,'half_day_enabled',o.half_day_enabled,'half_day_min_pct',o.half_day_min_pct,'full_day_min_pct',o.full_day_min_pct,'half_day_from',o.half_day_from,
 'late_grace',cfg->'late_grace','late_threshold',cfg->'late_threshold','late_penalty_days',cfg->'late_penalty_days','late_per_minute',cfg->'late_per_minute','late_fixed_per_day',cfg->'late_fixed_per_day',
 'weekly_off_limit',off_limit,'weekly_off_penalty_mode',off_mode,'weekly_off_penalty_value',off_value,'estimate',p_to>=(now() at time zone 'Asia/Kolkata')::date or (stats->>'pending_days')::int>0,'publish_month',null);
end $$;
revoke all on function inlist_v2_private.payroll_full_cycle_range(uuid,uuid,date,date) from public,anon,authenticated;

CREATE OR REPLACE FUNCTION inlist_v2_private.payroll_quote(p_org uuid, p_member uuid, d1 date, d2 date, extra_bonus numeric, extra_ded numeric, period_mode text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r public.inlist_v2_records%rowtype;m public.inlist_v2_members%rowtype;config jsonb;c jsonb;factor numeric;rec_bonus numeric;earnings numeric;deduction numeric;extra_applied numeric;bio int;corrections int;ignored int;unmapped int;review int;fixed_applied numeric;f1 numeric;f2 numeric;f3 numeric;
begin
 if extra_bonus is null or extra_ded is null or extra_bonus not between 0 and 100000000 or extra_ded not between 0 and 100000000 then raise exception 'Invalid adjustment';end if;
 select * into m from public.inlist_v2_members where org_id=p_org and id=p_member;if not found then raise exception 'Employee not found';end if;
 select * into r from public.inlist_v2_records where org_id=p_org and member_id=p_member and kind='salary' order by updated_at desc,id desc limit 1;
 if not found then raise exception 'Set salary first';end if;
 config=inlist_v2_private.payroll_salary_config(r.data);
 if period_mode='full_cycle' then c=inlist_v2_private.payroll_full_cycle_range(p_org,p_member,d1,d2);
 elsif period_mode='prorated' then c=inlist_v2_private.payroll_range(p_org,p_member,d1,d2);
 else raise exception 'Invalid payroll period mode';end if;
 c=c||jsonb_build_object('period_mode',period_mode);
 factor=(c->>'gross')::numeric/(config->>'gross')::numeric;
 rec_bonus=round((config->>'bonus')::numeric*factor,2);
 earnings=round((c->>'gross')::numeric+rec_bonus+round(extra_bonus,2),2);
 extra_applied=least(round(extra_ded,2),greatest(0,earnings-(c->>'suggested_deduction')::numeric));
 deduction=round((c->>'suggested_deduction')::numeric+extra_applied,2);
 fixed_applied=(c->>'fixed_deduction')::numeric;
 f1=least(fixed_applied,round((config->>'fixed')::numeric*factor,2));
 f2=least(greatest(0,fixed_applied-f1),round((config->>'pf')::numeric*factor,2));f3=greatest(0,fixed_applied-f1-f2);
 select count(*) filter(where p.source='biometric'),count(*) filter(where p.source='manual' and inlist_v2_private.payroll_manual_verified(p)),count(*) filter(where p.source<>'biometric' and not (p.source='manual' and inlist_v2_private.payroll_manual_verified(p))) into bio,corrections,ignored
 from public.inlist_v2_punches p where p.org_id=p_org and p.member_id=p_member and p.punch_at>=d1::timestamp at time zone 'Asia/Kolkata' and p.punch_at<(d2+1)::timestamp at time zone 'Asia/Kolkata';
 select count(*) into unmapped from inlist_v2_private.biometric_inbox i join inlist_v2_private.biometric_links l on l.id=i.link_id and l.org_id=p_org and l.enabled where i.employee_code=m.employee_code and i.mapped_member is null and i.punched_at>=d1::timestamp at time zone 'Asia/Kolkata' and i.punched_at<(d2+1)::timestamp at time zone 'Asia/Kolkata';
 review=(c->>'review_required')::int+case when unmapped>0 then 1 else 0 end+case when bio=0 and corrections=0 and (c->>'absent_days')::int>0 then 1 else 0 end;
 c=c||jsonb_build_object('id',m.id,'employee_code',m.employee_code,'name',m.name,'department',m.department,'salary_config',config,
 'base_gross',(c->>'gross')::numeric,'gross',earnings,'monthly_ctc',(config->>'ctc')::numeric,'period_ctc',round((config->>'ctc')::numeric*factor,2),
 'base_salary_period',round((config->>'basic')::numeric*factor,2),'hra_period',round((config->>'hra')::numeric*factor,2),'allowances_period',round((config->>'allowances')::numeric*factor,2),
 'recurring_bonus',rec_bonus,'extra_bonus',round(extra_bonus,2),'bonus_total',rec_bonus+round(extra_bonus,2),'fixed_component',f1,'pf_component',f2,'other_fixed_component',f3,
 'extra_deduction_requested',round(extra_ded,2),'extra_deduction',extra_applied,'suggested_deduction',deduction,'suggested_net',greatest(0,round(earnings-deduction,2)),
 'biometric_punches',bio,'approved_correction_punches',corrections,'ignored_other_punches',ignored,'unmapped_biometric',unmapped,'review_required',review,
 'attendance_source','biometric_and_approved_corrections','salary_updated_at',r.updated_at);
 return c||jsonb_build_object('version',encode(extensions.digest(c::text,'sha256'),'hex'));
end $function$
;

do $m$
declare olddef text; d text;
begin
 olddef=pg_get_functiondef('public.inlist_v2_payroll_center(uuid,text,jsonb)'::regprocedure);
 d=replace(olddef,$old$range_start date;range_end date;$old$,$new$range_start date;range_end date;period_mode text;$new$);
 d=replace(d,$old$'departments',case when manager then$old$,$new$'default_period_mode',case when manager then o.payroll_default_period_mode else null end,'departments',case when manager then$new$);
 d=replace(d,$old$ if p_action in ('slip_get','slip_pdf') then$old$,
 $new$ if p_action='period_mode_set' then
   if not publisher then raise exception 'Owner or payroll Developer required';end if;
   period_mode=p_data->>'period_mode';notes=trim(coalesce(p_data->>'reason',''));
   if coalesce(period_mode,'') not in ('prorated','full_cycle') or length(notes) not between 3 and 1000 then raise exception 'Choose a payroll period mode and reason';end if;
   update public.inlist_v2_organizations set payroll_default_period_mode=period_mode where id=p_org;
   insert into public.inlist_v2_audit(org_id,actor,action,details) values(p_org,auth.uid(),'payroll:period_mode',jsonb_build_object('previous',o.payroll_default_period_mode,'period_mode',period_mode,'reason',notes));
   return jsonb_build_object('ok',true,'default_period_mode',period_mode);
 end if;
 if p_action in ('slip_get','slip_pdf') then$new$);
 d=replace(d,$old$if jsonb_typeof(p_data->'entries')<>'array' or jsonb_array_length(p_data->'entries') not between 1 and 25$old$,
 $new$period_mode=coalesce(nullif(p_data->>'period_mode',''),case when o.payroll_default_period_mode='full_cycle' and d2-d1 between 27 and 31 then 'full_cycle' else 'prorated' end);
  if period_mode not in ('prorated','full_cycle') or (period_mode='full_cycle' and d2-d1 not between 27 and 31) then raise exception 'Full monthly salary needs a 28–32 day inclusive cycle. Choose prorated for other ranges.';end if;
  if jsonb_typeof(p_data->'entries')<>'array' or jsonb_array_length(p_data->'entries') not between 1 and 25$new$);
 d=replace(d,$old$coalesce((entry->>'extra_deduction')::numeric,0));$old$,$new$coalesce((entry->>'extra_deduction')::numeric,0),period_mode);$new$);
 if olddef=d or position('period_mode_set' in d)=0 or position('period_mode);' in d)=0 then raise exception 'Payroll Center mode patch incomplete';end if;
 execute d;
 olddef=pg_get_functiondef('inlist_v2_private.payroll_range(uuid,uuid,date,date)'::regprocedure);
 d=replace(olddef,$old$x->>'status' in ('missing','review_leave')))$old$,$new$x->>'status' in ('missing','review_leave','absent','lop','half_day','short_hours')))$new$);
 if olddef=d then raise exception 'Dated deduction detail patch missing';end if;
 execute d;
end $m$;
revoke all on function inlist_v2_private.payroll_quote(uuid,uuid,date,date,numeric,numeric,text) from public,anon,authenticated;

