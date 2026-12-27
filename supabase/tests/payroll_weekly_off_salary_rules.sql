-- Synthetic payroll review only. Execute in BEGIN/ROLLBACK; do not publish.
do $test$
declare a uuid;em text;owner_auth uuid;owner_email text;o uuid:=gen_random_uuid();m uuid:=gen_random_uuid();m2 uuid:=gen_random_uuid();b uuid:=gen_random_uuid();j jsonb;c jsonb;q jsonb;denied boolean;
begin
 select u.id,u.email into a,em from auth.users u join public.inlist_v2_developers d on lower(d.email)=lower(u.email) where d.enabled and u.email_confirmed_at is not null limit 1;
 if a is null then raise exception 'No verified developer context';end if;
 select u.id,u.email into owner_auth,owner_email from auth.users u where u.email_confirmed_at is not null and u.email is not null and not exists(select from public.inlist_v2_developers d where lower(d.email)=lower(u.email)) and not exists(select from inlist_v2_private.regional_developers r where lower(r.email)=lower(u.email)) limit 1;
 if owner_auth is null then raise exception 'No verified ordinary owner test context';end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,features,active,max_staff,half_day_enabled) values
 (o,'QA-'||left(o::text,8),'QA payroll weekly rules','hospital',array['attendance','roster','payroll','notifications'],true,10,false);
 insert into public.inlist_v2_branches(id,org_id,code,name) values(b,o,'MAIN','Synthetic');
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,branch_id) values
 (m,o,'qa-pay-weekly@example.invalid','001','Synthetic worker','employee',b),
 (m2,o,'qa-pay-weekly2@example.invalid','002','Synthetic worker 2','employee',b);
 insert into public.inlist_v2_members(org_id,email,employee_code,name,role,auth_id,branch_id) values(o,owner_email,'OWNER','Synthetic owner','owner',owner_auth,b);
 perform set_config('request.jwt.claim.sub',owner_auth::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner_auth,'role','authenticated')::text,true);
 c=inlist_v2_private.payroll_salary_config('{"basic":12000}');
 if (c->>'gross')::numeric<>12000 or (c->>'ctc')::numeric<>12000 or (c->>'pf')::numeric<>0 or c->>'weekly_off_limit' is not null then raise exception 'Optional component defaults failed: %',c;end if;
 denied=false;begin perform inlist_v2_private.payroll_salary_config('{"basic":12000,"weekly_off_limit":4,"weekly_off_penalty_mode":"days","weekly_off_penalty_value":2}');exception when others then denied=true;end;
 if not denied then raise exception 'Invalid extra-off rule accepted';end if;
 c='{"basic":25000,"hra":3000,"allowances":2000,"gross":"","ctc":32000,"bonus":600,"pf":500,"other_deduction":200,"pay_basis":"calendar","late_grace":10,"late_threshold":3,"late_penalty_days":0.5,"late_per_minute":2,"late_fixed_per_day":50,"weekly_off_limit":4,"weekly_off_penalty_mode":"days","weekly_off_penalty_value":0.5}';
 perform public.inlist_v2_payroll_center(o,'salary_save',jsonb_build_object('member_id',m,'salary',c));
 j=public.inlist_v2_payroll_center(o,'salary_get',jsonb_build_object('member_id',m));
 if (j->'salary'->>'gross')::numeric<>30000 or (j->'salary'->>'weekly_off_limit')::int<>4 then raise exception 'Owner salary setup failed';end if;
 perform public.inlist_v2_payroll_center(o,'salary_copy',jsonb_build_object('source_member_id',m,'targets',jsonb_build_array(m2),'confirm',true));
 if (select (data->>'weekly_off_penalty_value')::numeric from public.inlist_v2_records where org_id=o and member_id=m2 and kind='salary')<>0.5 then raise exception 'Rule not copied';end if;
 -- Eight published OFF dates: one holiday overlaps, one is worked, so six
 -- actual non-holiday offs count. The fifth and sixth (29th, 30th) exceed 4.
 insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off)
 select o,m,d::date,
  (d::date+case when extract(day from d) in(1,6,8,15,22,23,29,30) then time '00:00' else time '08:00' end) at time zone 'Asia/Kolkata',
  (d::date+case when extract(day from d) in(1,6,8,15,22,23,29,30) then time '00:01' else time '18:00' end) at time zone 'Asia/Kolkata',
  case when extract(day from d) in(1,6,8,15,22,23,29,30) then 'Weekly off' else 'General' end,true,extract(day from d) in(1,6,8,15,22,23,29,30)
 from generate_series(timestamp '2026-11-01',timestamp '2026-11-30',interval '1 day') d;
 insert into public.inlist_v2_records(org_id,kind,title,data) values(o,'holiday','Synthetic holiday','{"date":"2026-11-06"}');
 -- Actual device swipes, 4 late arrivals but only 3 outside the 10-min grace.
 insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source)
 select o,m,b,(d::date+time '08:00'+make_interval(mins=>case extract(day from d)::int when 4 then 9 when 5 then 15 when 10 then 20 when 11 then 30 else 0 end)) at time zone 'Asia/Kolkata','in','biometric'
 from generate_series(timestamp '2026-11-01',timestamp '2026-11-30',interval '1 day') d where extract(day from d) not in (1,6,8,14,15,22,29,30);
 insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source)
 select o,m,b,(d::date+time '18:00') at time zone 'Asia/Kolkata','out','biometric'
 from generate_series(timestamp '2026-11-01',timestamp '2026-11-30',interval '1 day') d where extract(day from d) not in (1,6,8,14,15,22,29,30);
 -- A date with only GPS punches is absent in biometric payroll, not falsely worked.
 insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source) values
 (o,m,b,'2026-11-14 08:00+05:30','in','geo'),(o,m,b,'2026-11-14 18:00+05:30','out','geo');
 j=public.inlist_v2_payroll_center(o,'calculate',jsonb_build_object('from','2026-11-01','to','2026-11-30','entries',jsonb_build_array(jsonb_build_object('member_id',m))));
 q=j->'rows'->0;
 if q?'error' then raise exception 'Calculation failed: %',q;end if;
 if (q->>'late_days')::int<>3 or (q->>'late_minutes')::int<>35 or (q->>'late_deduction')::numeric<>720 then raise exception 'Late grace / fixed / occurrence / minute calculation failed: %',q;end if;
 if (q->>'weekly_off_days')::int<>7 or (q->>'weekly_off_counted_days')::int<>6 or (q->>'weekly_off_excess_days')::int<>2 or (q->>'weekly_off_deduction')::numeric<>1000 then raise exception 'Weekly-off quota calculation failed: %',q;end if;
 if (q->>'ignored_other_punches')::int<>2 or (q->>'absent_days')::int<>1 or (q->>'lop_deduction')::numeric<>1000 then raise exception 'Biometric source/absence regression: %',q;end if;
 if (q->>'gross')::numeric<>30600 or (q->>'period_ctc')::numeric<>32000 or (q->>'pf_component')::numeric<>500 or (q->>'suggested_deduction')::numeric<>3420 or (q->>'suggested_net')::numeric<>27180 then raise exception 'Salary components incorrect: %',q;end if;
 if (q->>'review_required')::int<>0 then raise exception 'Unexpected review: %',q;end if;
 if (select count(*) from jsonb_array_elements(q->'adjustment_dates') x where (x->>'weekly_off_excess')::boolean)<>2 then raise exception 'Missing adjustment dates';end if;
 -- Monthly allowance must still include completed offs before a custom slice.
 q=inlist_v2_private.payroll_range(o,m,'2026-11-01','2026-11-15');
 if (q->>'weekly_off_excess_days')::int<>0 then raise exception 'Allowance consumed too early';end if;
 q=inlist_v2_private.payroll_range(o,m,'2026-11-16','2026-11-30');
 if (q->>'weekly_off_excess_days')::int<>2 or (q->>'weekly_off_deduction')::numeric<>1000 then raise exception 'Custom period incorrectly resets allowance: %',q;end if;
 insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off) values
 (o,m,'2026-12-01','2026-12-01 00:00+05:30','2026-12-01 00:01+05:30','Weekly off',true,true),
 (o,m,'2026-12-02','2026-12-02 00:00+05:30','2026-12-02 00:01+05:30','Weekly off',true,true);
 q=inlist_v2_private.payroll_range(o,m,'2026-11-30','2026-12-02');
 if (q->>'weekly_off_excess_days')::int<>1 or (q->>'weekly_off_deduction')::numeric<>500 then raise exception 'Month boundary allowance incorrect: %',q;end if;
 -- Fixed rupee penalty mode and unchanged default if owner disables the rules.
 c=c||'{"weekly_off_penalty_mode":"amount","weekly_off_penalty_value":125}'::jsonb;
 perform public.inlist_v2_payroll_center(o,'salary_save',jsonb_build_object('member_id',m,'salary',c));
 q=inlist_v2_private.payroll_range(o,m,'2026-11-01','2026-11-30');
 if (q->>'weekly_off_deduction')::numeric<>250 then raise exception 'Fixed amount weekly penalty incorrect';end if;
 -- Exact user example: 26,000 monthly gross / (30 minus 4 allowed offs),
 -- with five rostered off dates; the fifth is a salary day, then deducted.
 perform public.inlist_v2_payroll_center(o,'salary_save',jsonb_build_object('member_id',m2,'salary','{"basic":26000,"pay_basis":"working_off_only","weekly_off_limit":4,"weekly_off_penalty_mode":"days"}'::jsonb));
 insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off)
 select o,m2,d::date,
  (d::date+case when extract(day from d) in(1,8,15,22,29) then time '00:00' else time '08:00' end) at time zone 'Asia/Kolkata',
  (d::date+case when extract(day from d) in(1,8,15,22,29) then time '00:01' else time '18:00' end) at time zone 'Asia/Kolkata',
  case when extract(day from d) in(1,8,15,22,29) then 'Weekly off' else 'General' end,true,extract(day from d) in(1,8,15,22,29)
 from generate_series(timestamp '2026-11-01',timestamp '2026-11-30',interval '1 day') d;
 insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source)
 select o,m2,b,(d::date+t.tm) at time zone 'Asia/Kolkata',t.dir,'biometric'
 from generate_series(timestamp '2026-11-01',timestamp '2026-11-30',interval '1 day') d
 cross join (values(time '08:00','in'),(time '18:00','out')) t(tm,dir)
 where extract(day from d) not in(1,8,15,22,29);
 q=inlist_v2_private.payroll_quote(o,m2,'2026-11-01','2026-11-30');
 if (q->>'day_rate')::numeric<>1000 or (q->>'working_salary_days')::int<>26 or (q->>'weekly_off_excess_days')::int<>1 or (q->>'weekly_off_deduction')::numeric<>1000 or (q->>'suggested_net')::numeric<>25000 then raise exception 'Exact 26000/26 day-rate example failed: %',q;end if;
 q=inlist_v2_private.payroll_quote(o,m2,'2026-11-29','2026-11-29');
 if (q->>'day_rate')::numeric<>1000 or (q->>'base_gross')::numeric<>1000 or (q->>'weekly_off_deduction')::numeric<>1000 or (q->>'suggested_net')::numeric<>0 then raise exception 'Extra off custom-period divisor failed: %',q;end if;
 q=inlist_v2_private.payroll_quote(o,m2,'2026-11-22','2026-11-22');
 if (q->>'base_gross')::numeric<>0 or (q->>'weekly_off_deduction')::numeric<>0 then raise exception 'Allowed weekly off wrongly deducted: %',q;end if;
 -- A single actual scan on an earlier weekly-off date makes later custom-period
 -- quota uncertain. Review it before publication rather than guessing.
 insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source) values(o,m,b,'2026-11-08 08:00+05:30','in','biometric');
 q=inlist_v2_private.payroll_range(o,m,'2026-11-29','2026-11-30');
 if (q->>'weekly_off_prior_review_count')::int<>1 or (q->>'review_required')::int<>1 or not exists(select from jsonb_array_elements(q->'adjustment_dates') z where (z->>'prior_off_review')::boolean and z->>'date'='2026-11-08') then raise exception 'Earlier off ambiguity not held for review: %',q;end if;
 c=c||'{"weekly_off_limit":null,"weekly_off_penalty_mode":"none","weekly_off_penalty_value":0,"late_fixed_per_day":0}'::jsonb;
 perform public.inlist_v2_payroll_center(o,'salary_save',jsonb_build_object('member_id',m,'salary',c));
 q=inlist_v2_private.payroll_range(o,m,'2026-11-01','2026-11-30');
 if (q->>'weekly_off_deduction')::numeric<>0 or (q->>'weekly_off_excess_days')::int<>0 or (q->>'late_deduction')::numeric<>570 then raise exception 'Default/no-new-penalty regression';end if;
 if exists(select from public.inlist_v2_records where org_id=o and kind='payslip') then raise exception 'No payslip should publish';end if;
 if has_function_privilege('anon','inlist_v2_private.payroll_range(uuid,uuid,date,date)','execute') or has_function_privilege('authenticated','inlist_v2_private.payroll_salary_config(jsonb)','execute') then raise exception 'Private computation exposed';end if;
end $test$;
select 'PASS: owner salary save/copy, optional fields, grace and fixed late charges, biometric-only attendance, weekly-off day/amount modes, partial/cross-month period, default no penalty' as result;
