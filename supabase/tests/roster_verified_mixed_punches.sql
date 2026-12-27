-- Synthetic fixture only. Execute in a transaction and roll back.
do $test$
declare a uuid;o uuid:=gen_random_uuid();m uuid:=gen_random_uuid();b uuid:=gen_random_uuid();j jsonb;q jsonb;v uuid; edit_id uuid; ver text;
begin
 select u.id into a from auth.users u join public.inlist_v2_developers d on lower(d.email)=lower(u.email) where d.enabled and u.email_confirmed_at is not null limit 1;
 if a is null then raise exception 'No verified developer test context';end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,active,features,half_day_enabled) values(o,'QA-'||left(o::text,8),'QA roster verified mixed','hospital',true,array['attendance','roster','payroll'],false);
 insert into public.inlist_v2_branches(id,org_id,code,name) values(b,o,'MAIN','Synthetic');
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,branch_id) values(m,o,'qa-roster-mixed@example.invalid','QA01','Synthetic staff','employee',b);
 insert into public.inlist_v2_records(org_id,member_id,kind,title,data) values(o,m,'salary','Synthetic salary',inlist_v2_private.payroll_salary_config('{"gross":20000,"ctc":20000}'));
 insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off)
 select o,m,d::date,(d::date::text||' 08:00+05:30')::timestamptz,(d::date::text||' 18:00+05:30')::timestamptz,'General',true,false from generate_series(date '2026-12-10',date '2026-12-14',interval '1 day') d;
 insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off)
 values(o,m,'2026-12-15','2026-12-15 20:00+05:30','2026-12-16 08:00+05:30','Night',true,false);
 insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source) values
 (o,m,b,'2026-12-10 08:01:13+05:30','out','biometric'),
 (o,m,b,'2026-12-11 18:01:00+05:30','in','biometric'),
 (o,m,b,'2026-12-12 08:01:00+05:30','out','biometric'),
 (o,m,b,'2026-12-12 18:01:00+05:30','out','manual'),
 (o,m,b,'2026-12-13 08:01:00+05:30','out','biometric'),
 (o,m,b,'2026-12-14 08:01:00+05:30','out','biometric'),
 (o,m,b,'2026-12-15 20:02:00+05:30','out','biometric');
 perform public.inlist_v2_control(o,'punch_add',jsonb_build_object('member_id',m,'punch_at','2026-12-10 18:00:00+05:30','direction','out','reason','Synthetic confirmed exit'));
 perform public.inlist_v2_control(o,'punch_add',jsonb_build_object('member_id',m,'punch_at','2026-12-11 08:00:00+05:30','direction','in','reason','Synthetic confirmed entry'));
 perform public.inlist_v2_control(o,'punch_add',jsonb_build_object('member_id',m,'punch_at','2026-12-13 18:00:00+05:30','direction','in','reason','Synthetic deliberately wrong endpoint'));
 perform public.inlist_v2_control(o,'punch_add',jsonb_build_object('member_id',m,'punch_at','2026-12-16 08:00:00+05:30','direction','out','reason','Synthetic confirmed overnight exit'));
 for v in select id from public.inlist_v2_punches where org_id=o and punch_at='2026-12-14 08:01:00+05:30' loop edit_id=v;end loop;
 select md5(to_jsonb(p)::text) into ver from public.inlist_v2_punches p where p.id=edit_id;
 perform public.inlist_v2_developer_attendance(o,'edit',jsonb_build_object('member_id',m,'punch_id',edit_id,'version',ver,'direction','in','edit_mode','direction_only','reason','Synthetic actual machine entry'));
 if not exists(select from public.inlist_v2_punches where id=edit_id and source='biometric' and direction='in' and punch_at='2026-12-14 08:01:00+05:30') then raise exception 'Biometric correction lost actual source/time';end if;
 j=public.inlist_v2_developer_attendance(o,'list',jsonb_build_object('member_id',m,'from','2026-12-10','to','2026-12-16'));
 if not exists(select from jsonb_array_elements(j->'rows') x where x->>'id'=edit_id::text and (x->>'developer_corrected')::boolean and x->>'source'='biometric') then raise exception 'Biometric correction not identified';end if;
 select jsonb_agg(to_jsonb(p) order by p.punch_at) into j from inlist_v2_private.effective_punches(o,m,'2026-12-10','2026-12-11',true) p;
 if jsonb_array_length(j)<>4 or j->0->>'direction'<>'in' or j->1->>'direction'<>'out' or j->2->>'direction'<>'in' or j->3->>'direction'<>'out' or exists(select from jsonb_array_elements(j) x where (x->>'needs_review')::boolean) then raise exception 'Verified roster pair failed: %',j;end if;
 q=inlist_v2_private.payroll_quote(o,m,'2026-12-10','2026-12-11');
 if (q->>'complete_punch_days')::int<>2 or (q->>'review_required')::int<>0 then raise exception 'Verified roster payroll failed: %',q;end if;
 q=inlist_v2_private.payroll_quote(o,m,'2026-12-12','2026-12-14');
 if (q->>'partial_days_review')::int<>3 or (q->>'complete_punch_days')::int<>0 then raise exception 'Unverified, conflicting or isolated punch turned into worked: %',q;end if;
 q=inlist_v2_private.payroll_quote(o,m,'2026-12-15','2026-12-15');
 if (q->>'complete_punch_days')::int<>1 or (q->>'review_required')::int<>0 then raise exception 'Verified overnight manual exit not counted: %',q;end if;
 if (select count(*) from public.inlist_v2_punches where org_id=o)<>11 then raise exception 'Original records lost';end if;
end $test$;
select 'PASS: mixed verified endpoints, overnight, unverified/conflicting/single punch guards, biometric source and audit retained' result;
