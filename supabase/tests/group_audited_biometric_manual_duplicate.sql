-- Synthetic paired attendance regression. Run inside BEGIN/ROLLBACK.
do $test$
declare a uuid;o uuid:=gen_random_uuid();m uuid:=gen_random_uuid();p uuid:=gen_random_uuid();p2 uuid:=gen_random_uuid();j jsonb;v text;
begin
 select u.id into a from auth.users u join public.inlist_v2_developers d on lower(d.email)=lower(u.email) where d.enabled and u.email_confirmed_at is not null limit 1;
 if a is null then raise exception 'No verified developer test context';end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,active,features) values(o,'QA-'||left(o::text,8),'QA corrected duplicate','hospital',true,array['attendance','roster']);
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role) values(m,o,'qa-punch-pair@example.invalid','QA01','Synthetic staff','employee');
 insert into public.inlist_v2_punches(org_id,member_id,punch_at,direction,source) values
 (o,m,'2026-12-18 10:27:20+05:30','in','biometric'),
 (o,m,'2026-12-18 14:26:00+05:30','out','manual');
 insert into public.inlist_v2_punches(id,org_id,member_id,punch_at,direction,source) values(p,o,m,'2026-12-18 14:26:26+05:30','in','biometric');
 select md5(to_jsonb(z)::text) into v from public.inlist_v2_punches z where z.id=p;
 perform public.inlist_v2_developer_attendance(o,'edit',jsonb_build_object('member_id',m,'punch_id',p,'version',v,'punch_at','2026-12-18 14:26:26+05:30','direction','out','reason','Synthetic direction correction'));
 select jsonb_agg(to_jsonb(z) order by z.punch_at) into j from inlist_v2_private.effective_punches(o,m,'2026-12-18','2026-12-18',false) z;
 if jsonb_array_length(j)<>2 or j->0->>'direction'<>'in' or j->1->>'direction'<>'out' or j->1->>'id'<>p::text or (j->1->>'scan_count')::int<>2 or (j->1->>'needs_review')::boolean then raise exception 'Corrected biometric/manual duplicate not grouped: %',j;end if;
 if (select count(*) from public.inlist_v2_punches where org_id=o)<>3 or not exists(select from inlist_v2_private.developer_punch_corrections x where x.punch_id=p and x.before_record->>'direction'='in' and x.after_record->>'direction'='out') then raise exception 'Raw/audit history lost';end if;
 select jsonb_agg(to_jsonb(z) order by z.punch_at) into j from inlist_v2_private.effective_punches(o,m,'2026-12-18','2026-12-18',true) z;
 if jsonb_array_length(j)<>2 or j->1->>'id'<>p::text then raise exception 'Biometric-only payroll regression';end if;
 -- An explicit opposing direction at the same minute stays distinct.
 insert into public.inlist_v2_punches(org_id,member_id,punch_at,direction,source) values(o,m,'2026-12-19 14:26:00+05:30','out','manual');
 insert into public.inlist_v2_punches(id,org_id,member_id,punch_at,direction,source) values(p2,o,m,'2026-12-19 14:26:26+05:30','out','biometric');
 select md5(to_jsonb(z)::text) into v from public.inlist_v2_punches z where z.id=p2;
 perform public.inlist_v2_developer_attendance(o,'edit',jsonb_build_object('member_id',m,'punch_id',p2,'version',v,'punch_at','2026-12-19 14:26:26+05:30','direction','in','reason','Synthetic opposing correction'));
 select jsonb_agg(to_jsonb(z) order by z.punch_at) into j from inlist_v2_private.effective_punches(o,m,'2026-12-19','2026-12-19',false) z;
 if jsonb_array_length(j)<>2 or j->0->>'direction'<>'out' or j->1->>'direction'<>'in' then raise exception 'Opposite directions erroneously merged';end if;
 if has_function_privilege('anon','inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean)','execute') or has_function_privilege('authenticated','inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean)','execute') then raise exception 'Private helper exposed';end if;
end $test$;
select 'PASS: same-direction audited duplicate grouped; opposing punches and original audit retained' result;
