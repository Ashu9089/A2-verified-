-- Run in an explicit rollback-only transaction, after the migration.
do $test$
declare o uuid:=gen_random_uuid();m uuid:=gen_random_uuid();m2 uuid:=gen_random_uuid();b uuid:=gen_random_uuid();
 j jsonb; x jsonb; q int; orig int; a uuid; em text; yesterday date:=(now() at time zone 'Asia/Kolkata')::date-1;
begin
 select u.id,u.email into a,em from auth.users u join public.inlist_v2_developers d on lower(d.email)=lower(u.email) where d.enabled and u.email_confirmed_at is not null limit 1;
 if a is null then raise exception 'No verified developer test context';end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,features,calendar_features,active,max_staff)
 values(o,'QA-'||left(o::text,8),'QA biometric normalization','hospital',array['attendance','roster','payroll'],array['attendance','roster'],true,20);
 insert into public.inlist_v2_members(org_id,auth_id,email,employee_code,name,role) values(o,a,em,'OWNER','Synthetic owner','owner');
 insert into public.inlist_v2_branches(id,org_id,code,name) values(b,o,'MAIN','Synthetic');
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,branch_id) values
 (m,o,'qa-one@example.invalid','001','Synthetic one','employee',b),
 (m2,o,'qa-two@example.invalid','002','Synthetic two','employee',b);
 insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published) values
 (o,m,'2026-12-18','2026-12-18 08:00+05:30','2026-12-18 18:00+05:30','General',true),
 (o,m,'2026-12-19','2026-12-19 20:00+05:30','2026-12-20 08:00+05:30','Night',true),
 (o,m,'2026-12-20','2026-12-20 20:00+05:30','2026-12-21 08:00+05:30','Night',true),
 (o,m,'2026-12-21','2026-12-21 08:00+05:30','2026-12-21 14:00+05:30','Morning',true),
 (o,m,'2026-12-22','2026-12-22 08:00+05:30','2026-12-22 18:00+05:30','General',true),
 (o,m,'2026-12-23','2026-12-23 08:00+05:30','2026-12-23 18:00+05:30','General',true);
 -- Day: three near-identical scans each, all labelled IN.
 insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source)
 select o,m,b,t::timestamptz,d,'biometric' from (values
 ('2026-12-18 08:00:00+05:30','in'),('2026-12-18 08:00:20+05:30','in'),('2026-12-18 08:00:40+05:30','in'),
 ('2026-12-18 18:00:00+05:30','in'),('2026-12-18 18:00:20+05:30','in'),('2026-12-18 18:00:40+05:30','in'),
 -- Night machine inverted: OUT on arrival, IN following morning.
 ('2026-12-19 20:00:00+05:30','out'),('2026-12-19 20:00:30+05:30','out'),
 ('2026-12-20 08:00:00+05:30','in'),('2026-12-20 08:00:30+05:30','in'),
 -- Next night's correct pair; next-day morning duty has a separate IN.
 ('2026-12-20 20:00:00+05:30','in'),('2026-12-21 08:00:00+05:30','out'),
 ('2026-12-21 08:00:20+05:30','in'),('2026-12-21 14:00:00+05:30','out'),
 -- Genuine single scan, tag wrong and near end of duty.
 ('2026-12-22 18:00:00+05:30','in'),
 -- Genuine short / conflicting scans are NOT auto-completed.
 ('2026-12-23 08:00:00+05:30','in'),('2026-12-23 08:10:00+05:30','in'),
 -- No roster: two well-separated daytime events same direction, review.
 ('2026-12-24 08:00:00+05:30','out'),('2026-12-24 18:00:00+05:30','out'),
 -- No roster: possible overnight handoff, do not reinterpret reversed pair.
 ('2026-12-25 08:00:00+05:30','out'),('2026-12-25 20:00:00+05:30','in')
 ) q(t,d);
 select count(*) into orig from public.inlist_v2_punches where org_id=o;
 select jsonb_agg(to_jsonb(p) order by p.punch_at) into j from inlist_v2_private.effective_punches(o,m,'2026-12-18','2026-12-25',false) p;
 select jsonb_agg(z order by z->>'punch_at') into x from jsonb_array_elements(j) z where z->>'work_date'='2026-12-18';
 if jsonb_array_length(x)<>2 or x->0->>'direction'<>'in' or x->1->>'direction'<>'out' or x->1->>'raw_direction'<>'in' or (x->0->>'scan_count')::int<>3 or (x->1->>'scan_count')::int<>3 or (x->1->>'needs_review')::boolean then raise exception 'Day normalization failed: %',x;end if;
 select jsonb_agg(z order by z->>'punch_at') into x from jsonb_array_elements(j) z where z->>'work_date'='2026-12-19';
 if jsonb_array_length(x)<>2 or x->0->>'direction'<>'in' or x->1->>'direction'<>'out' or x->1->>'raw_direction'<>'in' then raise exception 'Night inversion failed: %',x;end if;
 select count(*) into q from jsonb_array_elements(j) z where z->>'work_date'='2026-12-20' and z->>'direction'='out';
 if q<>1 then raise exception 'Night handover failed: %',j;end if;
 select count(*) into q from jsonb_array_elements(j) z where z->>'work_date'='2026-12-21' and z->>'direction'='in';
 if q<>1 then raise exception 'Morning handover failed: %',j;end if;
 select jsonb_agg(z) into x from jsonb_array_elements(j) z where z->>'work_date'='2026-12-22';
 if jsonb_array_length(x)<>1 or x->0->>'direction'<>'out' then raise exception 'Single punch must remain single: %',x;end if;
 select count(*) into q from jsonb_array_elements(j) z where z->>'work_date'='2026-12-23' and z->>'direction'='out';
 if q<>0 then raise exception 'Short repeat falsely completed';end if;
 select count(*) into q from jsonb_array_elements(j) z where z->>'work_date'='2026-12-24' and z->>'direction'='in' and (z->>'needs_review')::boolean;
 if q<>1 then raise exception 'Unrostered inference needs review';end if;
 select count(*) into q from jsonb_array_elements(j) z where z->>'work_date'='2026-12-25' and z->>'direction'<>z->>'raw_direction';
 if q<>0 then raise exception 'Unrostered overnight falsely inferred';end if;
 insert into public.inlist_v2_records(org_id,member_id,kind,title,data) values(o,m,'salary','Synthetic salary',inlist_v2_private.payroll_salary_config('{"gross":20000,"ctc":20000}'));
 j=inlist_v2_private.payroll_month(o,m,'2026-12');
 select z into x from jsonb_array_elements(j->'daily') z where z->>'date'='2026-12-18';
 if x->>'status'<>'worked' or not (x->>'machine_inferred')::boolean then raise exception 'Payroll day failed: %',x;end if;
 select z into x from jsonb_array_elements(j->'daily') z where z->>'date'='2026-12-19';
 if x->>'status'<>'worked' then raise exception 'Payroll night failed: %',x;end if;
 select z into x from jsonb_array_elements(j->'daily') z where z->>'date'='2026-12-22';
 if x->>'status'<>'missing' then raise exception 'Payroll single scan false completion: %',x;end if;
 x=inlist_v2_private.payroll_range(o,m,'2026-12-24','2026-12-24');
 if (x->>'review_required')::int<>1 then raise exception 'Unrostered inferred day must block salary publication: %',x;end if;
 select count(*) into q from public.inlist_v2_punches where org_id=o;
 if q<>orig then raise exception 'Raw punches changed';end if;
 -- A scoped authenticated owner reads the real RPCs, not just the helper.
 j=public.inlist_v2_action('calendar_read',o,jsonb_build_object('view','attendance','month','2026-12','member_id',m));
 select count(*) into q from jsonb_array_elements(j->'punches') z where z->>'work_date'='2026-12-18';
 if q<>2 then raise exception 'Calendar RPC failed: %',q;end if;
 if (yesterday>'2026-12-25'::date) then
  insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published) values
    (o,m,yesterday,(yesterday+time '08:00') at time zone 'Asia/Kolkata',(yesterday+time '18:00') at time zone 'Asia/Kolkata','General',true);
  insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source) values
    (o,m,b,(yesterday+time '08:00') at time zone 'Asia/Kolkata','in','biometric'),
    (o,m,b,(yesterday+time '18:00') at time zone 'Asia/Kolkata','in','biometric');
  x=public.inlist_v2_dashboard(o,'summary',jsonb_build_object('date',yesterday));
  if (x->>'checked_in')::int<>1 or (x->>'checked_out')::int<>1 then raise exception 'Dashboard summary not normalized: %',x;end if;
  x=public.inlist_v2_dashboard(o,'list',jsonb_build_object('kind','checked_out','date',yesterday));
  if jsonb_array_length(x->'rows')<>1 then raise exception 'Dashboard drilldown failed: %',x;end if;
 end if;
 if exists(select from inlist_v2_private.effective_punches(o,m2,'2026-12-18','2026-12-25',false)) then raise exception 'Member isolation failed';end if;
 if has_function_privilege('anon','inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean)','execute') or has_function_privilege('authenticated','inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean)','execute') then raise exception 'Private helper exposed';end if;
 raise notice 'PASS synthetic day, duplicate burst, reversed night, next shift, single, ambiguous/no roster, payroll, raw retention and isolation';
end $test$;
select 'PASS: normalized biometric test suite' as result;
