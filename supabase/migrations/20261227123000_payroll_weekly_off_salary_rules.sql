-- Staff-configured payroll rules. Existing salaries remain unchanged unless a
-- manager explicitly saves a new rule. Monthly weekly-off entitlement is
-- evaluated chronologically against completed published off dates, not Sundays
-- or arbitrary pay-period prorating. A worked off or company holiday is exempt.
-- All payroll amounts continue to use the effective biometric/approved-correction
-- **duty date**, including overnight shifts; no real salary is issued here.
CREATE OR REPLACE FUNCTION inlist_v2_private.payroll_salary_config(d jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare gross numeric;ctc numeric;basic numeric;hra numeric;allowance numeric;bonus numeric;fixed numeric;pf numeric;other_ded numeric;basis text;grace int;threshold int;penalty numeric;minute numeric;n numeric;late_daily numeric;off_limit integer;off_mode text;off_value numeric;
begin
 basic=coalesce(nullif(d->>'basic','')::numeric,0);hra=coalesce(nullif(d->>'hra','')::numeric,0);allowance=coalesce(nullif(d->>'allowances','')::numeric,0);
 gross=coalesce(nullif(d->>'gross','')::numeric,basic+hra+allowance);
 bonus=coalesce(nullif(d->>'bonus','')::numeric,0);ctc=coalesce(nullif(d->>'ctc','')::numeric,gross+bonus);
 fixed=coalesce(nullif(d->>'fixed','')::numeric,nullif(d->>'deduction','')::numeric,0);pf=coalesce(nullif(d->>'pf','')::numeric,0);other_ded=coalesce(nullif(d->>'other_deduction','')::numeric,0);
 foreach n in array array[gross,ctc,basic,hra,allowance,bonus,fixed,pf,other_ded] loop if n<0 or n>100000000 then raise exception 'Invalid salary amount';end if;end loop;
 if gross<=0 then raise exception 'Enter a positive monthly gross salary';end if;
 if ctc<gross+bonus then raise exception 'Monthly CTC must include gross plus recurring bonus';end if;
 if basic+hra+allowance>gross then raise exception 'Basic, HRA and allowances cannot exceed gross';end if;
 if fixed+pf+other_ded>gross then raise exception 'Monthly deductions cannot exceed gross';end if;
 basis=coalesce(d->>'pay_basis','rostered');grace=coalesce(nullif(d->>'late_grace','')::int,0);threshold=coalesce(nullif(d->>'late_threshold','')::int,0);
 penalty=coalesce(nullif(d->>'late_penalty_days','')::numeric,0);minute=coalesce(nullif(d->>'late_per_minute','')::numeric,0);
 late_daily=coalesce(nullif(d->>'late_fixed_per_day','')::numeric,0);
 off_limit=nullif(d->>'weekly_off_limit','')::integer;
 off_mode=coalesce(nullif(d->>'weekly_off_penalty_mode',''),'none');
 off_value=coalesce(nullif(d->>'weekly_off_penalty_value','')::numeric,0);
 if late_daily not between 0 and 100000 or (off_limit is not null and off_limit not between 0 and 31)
   or off_mode not in ('none','days','amount') or off_value<0 or (off_mode='none' and off_value<>0)
   or (off_mode<>'none' and (off_limit is null or off_value<=0))
   or (off_mode='days' and off_value>1) or (off_mode='amount' and off_value>100000000) then
   raise exception 'Invalid weekly-off or fixed late penalty. Set a monthly allowance and one valid deduction mode.';end if;
 if basis not in ('calendar','rostered') or grace not between 0 and 480 or threshold not between 0 and 100 or penalty not between 0 and 30 or minute not between 0 and 10000 then raise exception 'Invalid attendance or late rules';end if;
 return jsonb_build_object('gross',round(gross,2),'ctc',round(ctc,2),'basic',round(basic,2),'hra',round(hra,2),'allowances',round(allowance,2),'other_earnings',round(gross-basic-hra-allowance,2),'bonus',round(bonus,2),'fixed',round(fixed,2),'pf',round(pf,2),'other_deduction',round(other_ded,2),'deduction',round(fixed+pf+other_ded,2),'pay_basis',basis,'late_grace',grace,'late_threshold',threshold,'late_penalty_days',penalty,'late_per_minute',minute,'late_fixed_per_day',round(late_daily,2),'weekly_off_limit',off_limit,'weekly_off_penalty_mode',off_mode,'weekly_off_penalty_value',round(off_value,2));
end $function$
;
CREATE OR REPLACE FUNCTION inlist_v2_private.payroll_month(p_org uuid, p_member uuid, p_month text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 d date; finish date; cutoff date; s public.inlist_v2_records%rowtype;
 gross numeric; fixed numeric; grace int; threshold int; penalty numeric; per_minute numeric; divisor numeric; late_daily numeric; off_limit integer; off_mode text; off_value numeric; off_ded numeric; cfg jsonb;
 basis text; policy public.inlist_v2_organizations%rowtype; stats jsonb; rate numeric; lop_ded numeric; late_ded numeric; fixed_ded numeric; total numeric;
begin
 if coalesce(p_month,'') !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' then raise exception 'Invalid month'; end if;
 d=(p_month||'-01')::date; finish=(d+interval '1 month'-interval '1 day')::date;
 if d>(now() at time zone 'Asia/Kolkata')::date then raise exception 'Future payroll month'; end if;
 cutoff=least(finish,(now() at time zone 'Asia/Kolkata')::date-1);
 select * into s from public.inlist_v2_records where org_id=p_org and member_id=p_member and kind='salary' order by updated_at desc,id desc limit 1;
 if not found then raise exception 'Set salary first'; end if;
 cfg=inlist_v2_private.payroll_salary_config(s.data);
 gross=(cfg->>'gross')::numeric; fixed=(cfg->>'deduction')::numeric;
 grace=least(480,greatest(0,coalesce((s.data->>'late_grace')::int,0)));
 threshold=least(100,greatest(0,coalesce((s.data->>'late_threshold')::int,0)));
 penalty=least(30,greatest(0,coalesce((s.data->>'late_penalty_days')::numeric,0)));
 per_minute=least(10000,greatest(0,coalesce(nullif(s.data->>'late_per_minute','')::numeric,0)));
 late_daily=(cfg->>'late_fixed_per_day')::numeric; off_limit=(cfg->>'weekly_off_limit')::integer;off_mode=cfg->>'weekly_off_penalty_mode';off_value=(cfg->>'weekly_off_penalty_value')::numeric;
 basis=coalesce(s.data->>'pay_basis','rostered');
 select * into policy from public.inlist_v2_organizations where id=p_org;
 with days as (
  select dt::date work_day from generate_series(d::timestamp,finish::timestamp,interval '1 day') dt
 ), roster as (
  select z.* from public.inlist_v2_rosters z where z.org_id=p_org and z.member_id=p_member and z.published and z.work_date between d-1 and finish+1
 ), mapped as (
  select p.*,p.work_date work_day from inlist_v2_private.effective_punches(p_org,p_member,d,finish,true) p ), sequence as (
  select p.*,lead(direction) over w next_dir, lead(punch_at) over w next_ts,lag(direction) over w prev_dir,lag(punch_at) over w prev_ts
  from mapped p window w as(partition by work_day order by punch_at,id::text)
 ), aggregate_punch as (
  select work_day,count(*) n,bool_or(needs_review) machine_review,bool_or(inferred) machine_inferred,
   coalesce(sum(extract(epoch from (next_ts-punch_at))) filter(where direction='in' and next_dir='out' and next_ts>punch_at and next_ts-punch_at<=interval '36 hours'),0) pair_seconds,
   min(punch_at) filter(where direction='in') pi,max(punch_at) filter(where direction='in') latest_in,max(punch_at) filter(where direction='out') po,
   (array_agg(source order by punch_at,id::text) filter(where direction='in'))[1] first_in_source,
   (array_agg(source order by punch_at desc,id::text desc) filter(where direction='out'))[1] last_out_source,
   count(*) filter(where not coalesce(case when direction='in' then next_dir='out' and next_ts>punch_at and next_ts-punch_at<=interval '36 hours' else prev_dir='in' and punch_at>prev_ts and punch_at-prev_ts<=interval '36 hours' end,false)) unmatched
   from sequence group by work_day
 ), facts as (
  select dd.work_day,z.id,z.start_at,z.end_at,coalesce(z.is_weekly_off,false) off,
   coalesce(jsonb_array_length(z.shift_blocks),0) block_count,
   case when z.id is null or z.is_weekly_off then 0 when jsonb_array_length(z.shift_blocks)>0 then coalesce((select sum(extract(epoch from ((q->>'end_at')::timestamptz-(q->>'start_at')::timestamptz))) from jsonb_array_elements(z.shift_blocks) q),0) else extract(epoch from (z.end_at-z.start_at)) end shift_seconds,
   exists(select from public.inlist_v2_records h where h.org_id=p_org and h.kind='holiday' and h.data->>'date'=dd.work_day::text) holiday,
   (select req.details->>'leave_type' from public.inlist_v2_requests req where req.org_id=p_org and req.member_id=p_member and req.kind='leave' and req.status='approved' and not coalesce((req.details->>'earned_comp_off')::boolean,false) and dd.work_day between req.start_date and req.end_date order by req.updated_at desc,req.id limit 1) leave_type,
   p.n,p.pi,p.latest_in,p.po,p.first_in_source,p.last_out_source,p.unmatched,p.pair_seconds,coalesce(p.machine_review,false) machine_review,coalesce(p.machine_inferred,false) machine_inferred,
   exists(select from mapped x where x.work_day=dd.work_day and x.direction='out' and x.punch_at<=p.pi) leading_out,
   exists(select from mapped x where x.work_day=dd.work_day and x.direction='out' and x.punch_at<=p.pi and x.source<>'manual') leading_nonmanual
  from days dd left join roster z on z.work_date=dd.work_day left join aggregate_punch p on p.work_day=dd.work_day
 ), classified as (
  select *,case
    when work_day>cutoff or (id is not null and not off and end_at+interval '2 hours'>now()) then 'pending'
    when n>0 and (unmatched=0 or (block_count<=1 and pi is not null and po>latest_in and po-pi<=interval '36 hours' and (first_in_source='manual' or last_out_source='manual') and (not leading_out or (last_out_source='manual' and not leading_nonmanual)))) then 'worked'
    when n>0 then 'missing'
    when off then 'off'
    when holiday then 'holiday'
    when leave_type in ('CL','PL','OL','CO','CO Leave','Sick Leave') then 'paid'
    when leave_type in ('Unpaid Leave','LOP') then 'lop'
    when leave_type is not null then 'review_leave'
    else 'absent' end base_status
  from facts
 ), duration as (
  select *,case when base_status='worked' then case when unmatched=0 then pair_seconds else extract(epoch from (po-pi)) end else null end work_seconds from classified
 ), with_half as (
  select *,case when base_status='worked' and policy.half_day_enabled and work_day>=policy.half_day_from and id is not null and not off and not holiday and leave_type is null and shift_seconds>0
   then case when work_seconds*100>=shift_seconds*policy.full_day_min_pct then 'worked' when work_seconds*100>=shift_seconds*policy.half_day_min_pct then 'half_day' else 'short_hours' end
   else base_status end status from duration
 ), counted as (
  select *,case when status='worked' and id is not null and not off and not holiday then greatest(0,ceil(extract(epoch from (pi-start_at))/60)::int-grace) else 0 end late_minutes,
   (status='off' and not holiday) off_taken,
   (status='off' and not holiday and off_limit is not null and count(*) filter(where status='off' and not holiday) over(order by work_day rows between unbounded preceding and current row)>off_limit) off_excess
  from with_half
 )
 select jsonb_build_object(
  'calendar_days',count(*),'scheduled',count(*) filter(where not off and not holiday),
  'complete_punch_days',count(*) filter(where status='worked'),
  'half_day_days',count(*) filter(where status='half_day'),'short_hours_days',count(*) filter(where status='short_hours'),
  'paid_leave_days',count(*) filter(where status='paid'),
  'cl_days',count(*) filter(where status='paid' and leave_type='CL'),
  'pl_days',count(*) filter(where status='paid' and leave_type='PL'),
  'ol_days',count(*) filter(where status='paid' and leave_type='OL'),
  'co_days',count(*) filter(where status='paid' and leave_type in ('CO','CO Leave')),
  'sick_days',count(*) filter(where status='paid' and leave_type='Sick Leave'),
  'lop_days',count(*) filter(where status='lop'),'absent_days',count(*) filter(where status in ('absent','short_hours')),
  'partial_days_review',count(*) filter(where status='missing'),
  'late_days',count(*) filter(where late_minutes>0),'late_minutes',coalesce(sum(late_minutes),0),
  'weekly_off_days',count(*) filter(where status='off'),'weekly_off_counted_days',count(*) filter(where off_taken),'weekly_off_excess_days',count(*) filter(where off_excess),'rostered_off_days',count(*) filter(where off),
  'holiday_days',count(*) filter(where status='holiday'),'worked_off_holiday_days',count(*) filter(where status='worked' and (off or holiday)),
  'unassigned_days',0,'unrostered_worked_days',count(*) filter(where status='worked' and id is null and not holiday),
  'unknown_leave_days',count(*) filter(where status='review_leave'),'pending_days',count(*) filter(where status='pending'),
  'paid_days',count(*) filter(where status in ('worked','off','holiday','paid'))+0.5*count(*) filter(where status='half_day'),
  'review_required',count(*) filter(where status in ('missing','review_leave') or (status not in ('pending','absent') and machine_review) or (status='worked' and id is null and not holiday and (threshold>0 or per_minute>0 or late_daily>0 or (policy.half_day_enabled and work_day>=policy.half_day_from)))),
  'daily',jsonb_agg(jsonb_build_object('date',work_day,'status',status,'in',pi,'out',po,'weekly_off',off,'holiday',holiday,'weekly_off_excess',off_excess,'weekly_off_counted',off_taken,'leave_type',leave_type,'late_minutes',late_minutes,'work_seconds',work_seconds,'shift_seconds',shift_seconds,'machine_review',machine_review,'machine_inferred',machine_inferred,'needs_roster_review',(status='worked' and id is null and not holiday and (threshold>0 or per_minute>0 or late_daily>0 or (policy.half_day_enabled and work_day>=policy.half_day_from)))) order by work_day)
 ) into stats from counted;
 -- Calendar basis uses the full month; working-day basis includes unrostered days
 -- because the requested attendance policy counts an ordinary past day with no punch as absence.
 divisor=case when basis='calendar' then (stats->>'calendar_days')::numeric else (stats->>'scheduled')::numeric end;
 if divisor=0 then divisor=(stats->>'calendar_days')::numeric; end if;
 rate=gross/divisor;
 lop_ded=round(least(gross,rate*((stats->>'lop_days')::int+(stats->>'absent_days')::int+0.5*(stats->>'half_day_days')::int)),2);
 late_ded=round(least(gross-lop_ded,rate*(case when threshold>0 then floor((stats->>'late_days')::numeric/threshold)*penalty else 0 end)+per_minute*(stats->>'late_minutes')::numeric+late_daily*(stats->>'late_days')::numeric),2);
 off_ded=round(least(greatest(0,gross-lop_ded-late_ded),(stats->>'weekly_off_excess_days')::numeric*case off_mode when 'days' then rate*off_value when 'amount' then off_value else 0 end),2);
 fixed_ded=round(least(fixed,greatest(0,gross-lop_ded-late_ded-off_ded)),2);
 total=round(lop_ded+late_ded+off_ded+fixed_ded,2);
 return stats||jsonb_build_object('month',p_month,'gross',gross,'fixed_deduction',fixed_ded,'configured_fixed_deduction',fixed,
 'half_day_enabled',policy.half_day_enabled,'half_day_min_pct',policy.half_day_min_pct,'full_day_min_pct',policy.full_day_min_pct,'half_day_from',policy.half_day_from,'late_threshold',threshold,'late_penalty_days',penalty,'late_grace',grace,'late_per_minute',per_minute,'late_fixed_per_day',late_daily,'weekly_off_limit',off_limit,'weekly_off_penalty_mode',off_mode,'weekly_off_penalty_value',off_value,'weekly_off_deduction',off_ded,'attendance_deduction',lop_ded+late_ded+off_ded,'lop_deduction',lop_ded,'half_day_deduction',round(least(lop_ded,rate*0.5*(stats->>'half_day_days')::int),2),
 'late_deduction',late_ded,'pay_basis',basis,'day_rate',round(rate,2),'suggested_deduction',total,'suggested_net',greatest(0,round(gross-total,2)),'estimate',finish>cutoff);
end $function$
;
CREATE OR REPLACE FUNCTION inlist_v2_private.payroll_range(p_org uuid, p_member uuid, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 mo date; last_day date; lo date; hi date; c jsonb; z jsonb; daily jsonb;
 result jsonb:='{}'; counts jsonb; k text; numer numeric; denom numeric; daily_rate numeric;
 gross numeric; fixed numeric; lop numeric; late numeric; off_ded numeric; ded numeric; cut date; exception_dates jsonb:='[]'; prior_off_review int;
begin
 if p_from is null or p_to is null or p_to<p_from or p_to-p_from>365 or p_to>(now() at time zone 'Asia/Kolkata')::date then raise exception 'Select a valid payroll date range (up to 366 days, no future dates)'; end if;
 cut=(now() at time zone 'Asia/Kolkata')::date-1;
 for mo in select g::date from generate_series(date_trunc('month',p_from::timestamp),date_trunc('month',p_to::timestamp),interval '1 month') g loop
  last_day=(mo+interval '1 month - 1 day')::date; lo=greatest(mo,p_from); hi=least(last_day,p_to);
  c=inlist_v2_private.payroll_month(p_org,p_member,to_char(mo,'YYYY-MM'));
  if lo=mo and hi=last_day and hi<=cut then z=c-'daily';
  else
   daily=c->'daily';
   with d as (select x->>'status' st,x->>'leave_type' lt,(x->>'weekly_off')::boolean off,(x->>'holiday')::boolean hol,coalesce((x->>'late_minutes')::int,0) lm,(x->>'date')::date dt,coalesce((x->>'machine_review')::boolean,false) machine_review,coalesce((x->>'weekly_off_counted')::boolean,false) off_counted,coalesce((x->>'weekly_off_excess')::boolean,false) off_excess from jsonb_array_elements(daily) x where (x->>'date')::date between lo and hi)
   select jsonb_build_object(
    'calendar_days',count(*),'scheduled',count(*) filter(where not off and not hol),
    'complete_punch_days',count(*) filter(where st='worked'),'half_day_days',count(*) filter(where st='half_day'),'short_hours_days',count(*) filter(where st='short_hours'),'paid_leave_days',count(*) filter(where st='paid'),
    'cl_days',count(*) filter(where st='paid' and lt='CL'),'pl_days',count(*) filter(where st='paid' and lt='PL'),'ol_days',count(*) filter(where st='paid' and lt='OL'),
    'co_days',count(*) filter(where st='paid' and lt in ('CO','CO Leave')),'sick_days',count(*) filter(where st='paid' and lt='Sick Leave'),
    'lop_days',count(*) filter(where st='lop'),'absent_days',count(*) filter(where st in ('absent','short_hours')),'partial_days_review',count(*) filter(where st='missing'),
    'late_days',count(*) filter(where lm>0),'late_minutes',coalesce(sum(lm),0),
    'weekly_off_days',count(*) filter(where st='off'),'weekly_off_counted_days',count(*) filter(where off_counted),'weekly_off_excess_days',count(*) filter(where off_excess),'rostered_off_days',count(*) filter(where off),'holiday_days',count(*) filter(where st='holiday'),
    'worked_off_holiday_days',count(*) filter(where st='worked' and (off or hol)),
    'unassigned_days',0,'unknown_leave_days',count(*) filter(where st='review_leave'),'pending_days',count(*) filter(where st='pending'),
    'unrostered_worked_days',count(*) filter(where st='worked' and not hol and not exists(select from public.inlist_v2_rosters r where r.org_id=p_org and r.member_id=p_member and r.work_date=d.dt and r.published)),
    'review_required',count(*) filter(where st in ('missing','review_leave') or (st not in ('pending','absent') and machine_review) or (st='worked' and not hol and ((c->>'late_threshold')::int>0 or (c->>'late_per_minute')::numeric>0 or (c->>'late_fixed_per_day')::numeric>0 or ((c->>'half_day_enabled')::boolean and dt>=(c->>'half_day_from')::date)) and not exists(select from public.inlist_v2_rosters r where r.org_id=p_org and r.member_id=p_member and r.work_date=d.dt and r.published))),
    'paid_days',count(*) filter(where st in ('worked','off','holiday','paid'))+0.5*count(*) filter(where st='half_day')) into counts from d;
   denom=case when c->>'pay_basis'='calendar' or (c->>'scheduled')::numeric=0 then (c->>'calendar_days')::numeric else (c->>'scheduled')::numeric end;
   numer=case when c->>'pay_basis'='calendar' or (c->>'scheduled')::numeric=0 then (counts->>'calendar_days')::numeric else (counts->>'scheduled')::numeric end;
   daily_rate=(c->>'gross')::numeric/denom;
   gross=round(daily_rate*numer,2);
   lop=round(least(gross,daily_rate*((counts->>'lop_days')::int+(counts->>'absent_days')::int+0.5*(counts->>'half_day_days')::int)),2);
   late=round(least(gross-lop,daily_rate*(case when (c->>'late_threshold')::int>0 then floor((counts->>'late_days')::numeric/(c->>'late_threshold')::numeric)*(c->>'late_penalty_days')::numeric else 0 end)+(c->>'late_per_minute')::numeric*(counts->>'late_minutes')::numeric+(c->>'late_fixed_per_day')::numeric*(counts->>'late_days')::numeric),2);
   off_ded=round(least(greatest(0,gross-lop-late),(counts->>'weekly_off_excess_days')::numeric*case c->>'weekly_off_penalty_mode' when 'days' then daily_rate*(c->>'weekly_off_penalty_value')::numeric when 'amount' then (c->>'weekly_off_penalty_value')::numeric else 0 end),2);
   fixed=round(least(greatest(0,gross-lop-late-off_ded),(c->>'configured_fixed_deduction')::numeric*numer/denom),2); ded=round(lop+late+off_ded+fixed,2);
   z=counts||jsonb_build_object('gross',gross,'fixed_deduction',fixed,'lop_deduction',lop,'half_day_deduction',round(least(lop,daily_rate*0.5*(counts->>'half_day_days')::int),2),'late_deduction',late,'weekly_off_deduction',off_ded,'attendance_deduction',lop+late+off_ded,'suggested_deduction',ded,'suggested_net',greatest(0,round(gross-ded,2)),'day_rate',round(daily_rate,2));
  end if;
  -- A prior unresolved off within the same calendar month can change which
  -- off dates exceed the allowance in this custom period. Do not publish an
  -- uncertain deduction; require the operator to review the earlier duty.
  prior_off_review=0;
  if lo>mo and c->>'weekly_off_penalty_mode'<>'none' and (z->>'weekly_off_counted_days')::int>0 then
   select count(*) into prior_off_review from jsonb_array_elements(c->'daily') x
   where (x->>'date')::date<lo and coalesce((x->>'weekly_off')::boolean,false) and not coalesce((x->>'holiday')::boolean,false)
    and (x->>'status'='missing' or coalesce((x->>'machine_review')::boolean,false));
  end if;
  z=z||jsonb_build_object('weekly_off_prior_review_count',prior_off_review,'review_required',(z->>'review_required')::int+prior_off_review);
  foreach k in array array['calendar_days','scheduled','complete_punch_days','half_day_days','short_hours_days','paid_leave_days','cl_days','pl_days','ol_days','co_days','sick_days','lop_days','absent_days','partial_days_review','late_days','late_minutes','weekly_off_days','weekly_off_counted_days','weekly_off_excess_days','weekly_off_prior_review_count','rostered_off_days','holiday_days','worked_off_holiday_days','unassigned_days','unknown_leave_days','pending_days','unrostered_worked_days','review_required','paid_days','gross','fixed_deduction','lop_deduction','half_day_deduction','late_deduction','weekly_off_deduction','attendance_deduction','suggested_deduction','suggested_net'] loop
   result=result||jsonb_build_object(k,coalesce((result->>k)::numeric,0)+coalesce((z->>k)::numeric,0));
  end loop;
  -- Only dates affecting a deduction or a review are carried to the quote.
  select exception_dates||coalesce(jsonb_agg(jsonb_build_object('date',x->>'date','late_minutes',(x->>'late_minutes')::integer,'weekly_off_excess',coalesce((x->>'weekly_off_excess')::boolean,false),'status',x->>'status','machine_review',coalesce((x->>'machine_review')::boolean,false),'needs_roster_review',coalesce((x->>'needs_roster_review')::boolean,false),'prior_off_review',(x->>'date')::date<lo) order by x->>'date'),'[]') into exception_dates
  from jsonb_array_elements(c->'daily') x where ((x->>'date')::date between lo and hi
   and (coalesce((x->>'late_minutes')::integer,0)>0 or coalesce((x->>'weekly_off_excess')::boolean,false) or coalesce((x->>'machine_review')::boolean,false) or coalesce((x->>'needs_roster_review')::boolean,false) or x->>'status' in ('missing','review_leave')))
   or (prior_off_review>0 and (x->>'date')::date<lo and coalesce((x->>'weekly_off')::boolean,false) and not coalesce((x->>'holiday')::boolean,false) and (x->>'status'='missing' or coalesce((x->>'machine_review')::boolean,false)));
  result=result||jsonb_build_object('pay_basis',c->>'pay_basis','half_day_enabled',c->'half_day_enabled','half_day_min_pct',c->'half_day_min_pct','full_day_min_pct',c->'full_day_min_pct','half_day_from',c->'half_day_from','late_grace',c->'late_grace','late_threshold',c->'late_threshold','late_penalty_days',c->'late_penalty_days','late_per_minute',c->'late_per_minute','late_fixed_per_day',c->'late_fixed_per_day','weekly_off_limit',c->'weekly_off_limit','weekly_off_penalty_mode',c->'weekly_off_penalty_mode','weekly_off_penalty_value',c->'weekly_off_penalty_value','day_rate',case when date_trunc('month',p_from::timestamp)=date_trunc('month',p_to::timestamp) then z->'day_rate' else null end);
 end loop;
 return result||jsonb_build_object('adjustment_dates',exception_dates,'from',p_from,'to',p_to,'estimate',p_to>cut or (result->>'pending_days')::int>0,'publish_month',case when p_from=date_trunc('month',p_from::timestamp)::date and p_to=(p_from+interval '1 month - 1 day')::date and p_to<=cut then to_char(p_from,'YYYY-MM') else null end);
end $function$
;
revoke all on function inlist_v2_private.payroll_salary_config(jsonb) from public,anon,authenticated;
revoke all on function inlist_v2_private.payroll_month(uuid,uuid,text) from public,anon,authenticated;
revoke all on function inlist_v2_private.payroll_range(uuid,uuid,date,date) from public,anon,authenticated;

