-- Synthetic salary-cycle verification. Run in BEGIN/ROLLBACK; never publish real salary.
do $test$
declare a uuid;owner_auth uuid;owner_email text;o uuid:=gen_random_uuid();m uuid:=gen_random_uuid();m2 uuid:=gen_random_uuid();b uuid:=gen_random_uuid();q jsonb;prorated jsonb;cfg jsonb;z jsonb;denied boolean;full_version text;
begin
 select u.id into a from auth.users u join public.inlist_v2_developers d on lower(d.email)=lower(u.email) where d.enabled and u.email_confirmed_at is not null limit 1;
 select u.id,u.email into owner_auth,owner_email from auth.users u where u.email_confirmed_at is not null and u.email is not null and not exists(select from public.inlist_v2_developers d where lower(d.email)=lower(u.email)) and not exists(select from inlist_v2_private.regional_developers r where lower(r.email)=lower(u.email)) limit 1;
 if a is null or owner_auth is null then raise exception 'Verified synthetic test context unavailable';end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,active,features,half_day_enabled) values(o,'QA-'||left(o::text,8),'QA full salary cycle','hospital',true,array['attendance','roster','payroll'],false);
 insert into public.inlist_v2_branches(id,org_id,code,name) values(b,o,'MAIN','Synthetic');
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,branch_id) values(m,o,'qa-full-cycle@example.invalid','QA01','Synthetic staff','employee',b);
 insert into public.inlist_v2_members(org_id,email,employee_code,name,role,auth_id,branch_id) values(o,owner_email,'OWNER','Synthetic owner','owner',owner_auth,b);
 perform set_config('request.jwt.claim.sub',owner_auth::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',owner_auth,'role','authenticated')::text,true);
 if public.inlist_v2_payroll_center(o,'capabilities','{}')->>'default_period_mode'<>'prorated' then raise exception 'Existing workspace default changed';end if;
 perform public.inlist_v2_payroll_center(o,'period_mode_set','{"period_mode":"full_cycle","reason":"Synthetic cutoff setting"}');
 if public.inlist_v2_payroll_center(o,'capabilities','{}')->>'default_period_mode'<>'full_cycle' then raise exception 'Owner default not saved';end if;
 cfg='{"basic":27000,"pay_basis":"working_off_only","weekly_off_limit":4,"weekly_off_penalty_mode":"none","late_grace":0}';
 perform public.inlist_v2_payroll_center(o,'salary_save',jsonb_build_object('member_id',m,'salary',cfg));
 -- 31 days, 4 scheduled paid offs, one missing day, 26 complete machine duties.
 insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off)
 select o,m,d::date,(d::date+case when d::date in('2026-11-28','2026-12-02','2026-12-09','2026-12-23') then time '00:00' else time '08:00' end) at time zone 'Asia/Kolkata',
 (d::date+case when d::date in('2026-11-28','2026-12-02','2026-12-09','2026-12-23') then time '00:01' else time '18:00' end) at time zone 'Asia/Kolkata',
 case when d::date in('2026-11-28','2026-12-02','2026-12-09','2026-12-23') then 'Weekly off' else 'General' end,true,d::date in('2026-11-28','2026-12-02','2026-12-09','2026-12-23')
 from generate_series(timestamp '2026-11-25',timestamp '2026-12-25',interval '1 day') d;
 insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source)
 select o,m,b,(d::date+t.tm) at time zone 'Asia/Kolkata',t.dir,'biometric'
 from generate_series(timestamp '2026-11-25',timestamp '2026-12-25',interval '1 day') d
 cross join(values(time '08:20','in'),(time '18:00','out')) t(tm,dir)
 where d::date not in('2026-11-25','2026-11-28','2026-12-02','2026-12-09','2026-12-23');
 q=public.inlist_v2_payroll_center(o,'calculate',jsonb_build_object('from','2026-11-25','to','2026-12-25','entries',jsonb_build_array(jsonb_build_object('member_id',m))))->'rows'->0;
 if q->>'period_mode'<>'full_cycle' or (q->>'base_gross')::numeric<>27000 or (q->>'day_rate')::numeric<>1000 or (q->>'weekly_off_days')::int<>4 or (q->>'complete_punch_days')::int<>26 or (q->>'lop_deduction')::numeric<>1000 or (q->>'late_days')::int<>26 or (q->>'late_deduction')::numeric<>0 or (q->>'suggested_net')::numeric<>26000 or (q->>'review_required')::int<>0 then raise exception 'Full cycle calculation failed: %',q;end if;
 if not exists(select from jsonb_array_elements(q->'adjustment_dates') x where x->>'date'='2026-11-25' and x->>'status'='absent') then raise exception 'Absence deduction detail missing';end if;
 full_version=q->>'version';
 prorated=public.inlist_v2_payroll_center(o,'calculate',jsonb_build_object('period_mode','prorated','from','2026-11-25','to','2026-12-25','entries',jsonb_build_array(jsonb_build_object('member_id',m))))->'rows'->0;
 if prorated->>'period_mode'<>'prorated' or (prorated->>'base_gross')::numeric=27000 or prorated->>'version'=full_version then raise exception 'Prorated selection or version failed';end if;
 denied=false;
 begin perform public.inlist_v2_payroll_center(o,'calculate',jsonb_build_object('period_mode','full_cycle','from','2026-12-25','to','2026-12-25','entries',jsonb_build_array(jsonb_build_object('member_id',m))));exception when others then denied=true;end;
 if not denied then raise exception 'One day accepted as full monthly cycle';end if;
 -- The correct 26-to-25 cycle excludes the prior month's 25th entirely.
 q=public.inlist_v2_payroll_center(o,'calculate',jsonb_build_object('period_mode','full_cycle','from','2026-11-26','to','2026-12-25','entries',jsonb_build_array(jsonb_build_object('member_id',m))))->'rows'->0;
 if (q->>'base_gross')::numeric<>27000 or (q->>'day_rate')::numeric<>round(27000.0/26,2) or (q->>'complete_punch_days')::int<>26 or (q->>'absent_days')::int<>0 or (q->>'suggested_net')::numeric<>27000 then raise exception '26-to-25 cycle not fully paid: %',q;end if;
 -- Separate employee: five offs across November and December count as
 -- five in one salary cycle (not a reset on December 1).
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,branch_id) values(m2,o,'qa-full-cycle2@example.invalid','QA02','Synthetic staff 2','employee',b);
 cfg='{"basic":26000,"pay_basis":"working_off_only","weekly_off_limit":4,"weekly_off_penalty_mode":"days","weekly_off_penalty_value":1}';
 perform public.inlist_v2_payroll_center(o,'salary_save',jsonb_build_object('member_id',m2,'salary',cfg));
 insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off)
 select o,m2,d::date,(d::date+case when d::date in('2026-11-28','2026-11-30','2026-12-02','2026-12-09','2026-12-23') then time '00:00' else time '08:00' end) at time zone 'Asia/Kolkata',
 (d::date+case when d::date in('2026-11-28','2026-11-30','2026-12-02','2026-12-09','2026-12-23') then time '00:01' else time '18:00' end) at time zone 'Asia/Kolkata',
 case when d::date in('2026-11-28','2026-11-30','2026-12-02','2026-12-09','2026-12-23') then 'Weekly off' else 'General' end,true,d::date in('2026-11-28','2026-11-30','2026-12-02','2026-12-09','2026-12-23')
 from generate_series(timestamp '2026-11-26',timestamp '2026-12-25',interval '1 day') d;
 insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source)
 select o,m2,b,(d::date+t.tm) at time zone 'Asia/Kolkata',t.dir,'biometric'
 from generate_series(timestamp '2026-11-26',timestamp '2026-12-25',interval '1 day') d cross join(values(time '08:00','in'),(time '18:00','out')) t(tm,dir)
 where d::date not in('2026-11-28','2026-11-30','2026-12-02','2026-12-09','2026-12-23');
 q=inlist_v2_private.payroll_quote(o,m2,'2026-11-26','2026-12-25',0,0,'full_cycle');
 if (q->>'weekly_off_days')::int<>5 or (q->>'weekly_off_excess_days')::int<>1 or (q->>'weekly_off_deduction')::numeric<>1000 or (q->>'suggested_net')::numeric<>25000 then raise exception 'Cycle-spanning weekly quota failed: %',q;end if;
 if exists(select from public.inlist_v2_records where org_id=o and kind='payslip') then raise exception 'No payslip should publish';end if;
 if has_function_privilege('anon','inlist_v2_private.payroll_full_cycle_range(uuid,uuid,date,date)','execute') or has_function_privilege('authenticated','inlist_v2_private.payroll_quote(uuid,uuid,date,date,numeric,numeric,text)','execute') then raise exception 'Private calculations exposed';end if;
end $test$;
select 'PASS: full 25–25 company cycle, exact daily rate, late zero, cycle monthly quota, prorated alternative, mode-specific quote versions' result;

