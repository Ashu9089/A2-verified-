-- Run in BEGIN/ROLLBACK only; synthetic employees and no publication.
do $test$
declare a uuid;o uuid:=gen_random_uuid();m uuid:=gen_random_uuid();b uuid:=gen_random_uuid();j jsonb;q jsonb;v uuid;
begin
 select u.id into a from auth.users u join public.inlist_v2_developers d on lower(d.email)=lower(u.email) where d.enabled and u.email_confirmed_at is not null limit 1;
 if a is null then raise exception 'No verified developer test context';end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,active,features,half_day_enabled) values(o,'QA-'||left(o::text,8),'QA verified developer payroll','hospital',true,array['attendance','roster','payroll'],false);
 insert into public.inlist_v2_branches(id,org_id,code,name) values(b,o,'MAIN','Synthetic');
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,branch_id) values(m,o,'qa-verified-payroll@example.invalid','QA01','Synthetic staff','employee',b);
 insert into public.inlist_v2_records(org_id,member_id,kind,title,data) values(o,m,'salary','Synthetic salary',inlist_v2_private.payroll_salary_config('{"gross":20000,"ctc":20000}'));
 insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source) values
 (o,m,b,'2026-12-17 10:30:13+05:30','in','biometric'),
 (o,m,b,'2026-12-18 10:30:00+05:30','in','biometric'),
 (o,m,b,'2026-12-18 18:00:00+05:30','out','manual'),
 (o,m,b,'2026-12-19 10:30:00+05:30','in','biometric'),
 (o,m,b,'2026-12-19 18:00:26+05:30','out','biometric');
 j=public.inlist_v2_control(o,'punch_add',jsonb_build_object('member_id',m,'punch_at','2026-12-17 18:00:00+05:30','direction','out','reason','Synthetic verified correction for real missing exit'));
 v=(j->>'id')::uuid;
 if not exists(select from public.inlist_v2_punches p where p.id=v and inlist_v2_private.payroll_manual_verified(p)) then raise exception 'Developer audited punch not verified';end if;
 q=inlist_v2_private.payroll_quote(o,m,'2026-12-17','2026-12-17');
 if (q->>'complete_punch_days')::int<>1 or (q->>'approved_correction_punches')::int<>1 or (q->>'partial_days_review')::int<>0 or (q->>'review_required')::int<>0 then raise exception 'Developer correction not included in payroll: %',q;end if;
 q=inlist_v2_private.payroll_quote(o,m,'2026-12-18','2026-12-18');
 if (q->>'partial_days_review')::int<>1 or (q->>'approved_correction_punches')::int<>0 or (q->>'ignored_other_punches')::int<>1 then raise exception 'Unverified manual punch bypassed payroll: %',q;end if;
 perform public.inlist_v2_control(o,'punch_add',jsonb_build_object('member_id',m,'punch_at','2026-12-19 18:00:00+05:30','direction','out','reason','Synthetic redundant authorized correction'));
 select jsonb_agg(to_jsonb(p) order by p.punch_at) into j from inlist_v2_private.effective_punches(o,m,'2026-12-19','2026-12-19',true) p;
 if jsonb_array_length(j)<>2 or j->1->>'source'<>'biometric' or (j->1->>'scan_count')::int<>2 then raise exception 'Verified manual and actual biometric duplicate not grouped: %',j;end if;
 q=inlist_v2_private.payroll_quote(o,m,'2026-12-19','2026-12-19');
 if (q->>'complete_punch_days')::int<>1 or (q->>'review_required')::int<>0 then raise exception 'Duplicate creates incorrect review: %',q;end if;
 if (select count(*) from public.inlist_v2_punches where org_id=o)<>7 then raise exception 'Source punch history changed';end if;
 if exists(select from public.inlist_v2_records where org_id=o and kind='payslip') then raise exception 'No real payslip should publish';end if;
 if has_function_privilege('anon','inlist_v2_private.payroll_manual_verified(public.inlist_v2_punches)','execute') or has_function_privilege('authenticated','inlist_v2_private.payroll_manual_verified(public.inlist_v2_punches)','execute') then raise exception 'Private helper exposed';end if;
end $test$;
select 'PASS: audited Developer manual correction counted, unverified manual ignored, duplicate grouped, history retained' result;
