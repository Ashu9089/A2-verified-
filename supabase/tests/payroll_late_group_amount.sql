-- Synthetic staff/duties in one rollback transaction; no published salary.
do $test$
declare a uuid;em text;o uuid:=gen_random_uuid();m uuid:=gen_random_uuid();b uuid:=gen_random_uuid();c jsonb;q jsonb;denied boolean;
begin
 select u.id,u.email into a,em from auth.users u join public.inlist_v2_developers d on lower(d.email)=lower(u.email) where d.enabled and u.email_confirmed_at is not null limit 1;
 if a is null then raise exception 'No verified developer test context';end if;
 perform set_config('request.jwt.claim.sub',a::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,features,active,max_staff,half_day_enabled) values(o,'QA-'||left(o::text,8),'QA late groups','hospital',array['attendance','roster','payroll'],true,10,false);
 insert into public.inlist_v2_branches(id,org_id,code,name) values(b,o,'MAIN','Synthetic');
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,branch_id) values(m,o,'qa-late-group@example.invalid','001','Synthetic worker','employee',b);
 c='{"gross":30000,"pay_basis":"calendar","late_grace":15,"late_threshold":3,"late_penalty_days":0,"late_group_amount":100,"late_group_min_minutes":15,"late_fixed_per_day":0,"late_per_minute":0}'::jsonb;
 perform public.inlist_v2_payroll_center(o,'salary_save',jsonb_build_object('member_id',m,'salary',c));
 q=public.inlist_v2_payroll_center(o,'salary_get',jsonb_build_object('member_id',m));
 if (q#>>'{salary,late_group_amount}')::numeric<>100 or (q#>>'{salary,late_group_min_minutes}')::int<>15 then raise exception 'Settings not saved';end if;
 denied=false;begin perform inlist_v2_private.payroll_salary_config(c||'{"late_penalty_days":1}'::jsonb);exception when others then denied=true;end;if not denied then raise exception 'Double group penalty allowed';end if;
 insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off)
 select o,m,d::date,(d::date+time '08:00') at time zone 'Asia/Kolkata',(d::date+time '18:00') at time zone 'Asia/Kolkata','General',true,false
 from generate_series(timestamp '2026-11-26',timestamp '2026-12-25',interval '1 day') d;
 insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source)
 select o,m,b,(d::date+time '08:00'+case when d::date in ('2026-11-26','2026-11-30','2026-12-01','2026-12-05','2026-12-12','2026-12-18') then interval '15 minutes' when d::date='2026-12-02' then interval '14 minutes 59 seconds' else interval '0' end) at time zone 'Asia/Kolkata','in','biometric'
 from generate_series(timestamp '2026-11-26',timestamp '2026-12-25',interval '1 day') d;
 insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source)
 select o,m,b,(d::date+time '18:00') at time zone 'Asia/Kolkata','out','biometric'
 from generate_series(timestamp '2026-11-26',timestamp '2026-12-25',interval '1 day') d;
 q=inlist_v2_private.payroll_full_cycle_range(o,m,'2026-11-26','2026-12-25');
 if (q->>'late_group_days')::int<>6 or (q->>'late_groups')::int<>2 or (q->>'late_deduction')::numeric<>200 or (q->>'suggested_net')::numeric<>29800 then raise exception 'Full-cycle 6 => 200 failed %',q;end if;
 q=inlist_v2_private.payroll_range(o,m,'2026-11-26','2026-11-30');
 if (q->>'late_group_days')::int<>2 or (q->>'late_deduction')::numeric<>0 then raise exception 'Two late => zero failed %',q;end if;
 q=inlist_v2_private.payroll_range(o,m,'2026-12-01','2026-12-12');
 if (q->>'late_group_days')::int<>3 or (q->>'late_deduction')::numeric<>100 then raise exception 'Three late => 100 failed %',q;end if;
 q=inlist_v2_private.payroll_range(o,m,'2026-11-26','2026-12-25');
 if (q->>'late_group_days')::int<>6 or (q->>'late_groups')::int<>1 or (q->>'late_deduction')::numeric<>100 then raise exception 'Prorated separate calendar group failed %',q;end if;
end $test$;
select 'PASS: 14:59 excluded, exact 15 included, 2/3/6 thresholds, cross-month full-cycle and separate proration' as result;
