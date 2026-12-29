-- Isolated synthetic fixture; never execute against live employee attendance.
do $qa$
declare o uuid:=gen_random_uuid();m uuid:=gen_random_uuid();normal uuid:=gen_random_uuid();night uuid:=gen_random_uuid();
 scheduled uuid:=gen_random_uuid();lateonly uuid:=gen_random_uuid();shortpair uuid:=gen_random_uuid();edited uuid:=gen_random_uuid();schedulednight uuid:=gen_random_uuid();oldpair uuid:=gen_random_uuid();
 p uuid:=gen_random_uuid();a uuid:=gen_random_uuid();j jsonb;q jsonb;
begin
 -- LH127 pattern: previous duty ended by a separated second raw IN;
 -- today's first machine OUT is actually a plausible morning arrival.
 insert into public.inlist_v2_punches(org_id,member_id,punch_at,direction,source) values
 (o,m,'2026-12-28 08:28:02+05:30','in','biometric'),(o,m,'2026-12-28 16:10:40+05:30','in','biometric'),
 (o,m,'2026-12-29 08:27:05+05:30','out','biometric'),(o,m,'2026-12-29 08:27:18+05:30','out','biometric');
 select jsonb_agg(to_jsonb(ep) order by ep.punch_at) into j from inlist_v2_private.effective_punches(o,m,'2026-12-29','2026-12-29',false) ep;
 if jsonb_array_length(j) is distinct from 1 or j->0->>'direction' is distinct from 'in' or j->0->>'raw_direction' is distinct from 'out'
 or (j->0->>'needs_review')::boolean is distinct from true or (j->0->>'scan_count')::int is distinct from 2
 or (j->0->>'punch_at')::timestamptz is distinct from '2026-12-29 08:27:05+05:30'::timestamptz then raise exception 'Isolated reversed morning control failed: %',j;end if;
 insert into public.inlist_v2_punches(org_id,member_id,punch_at,direction,source) values(o,m,'2026-12-29 16:10:40+05:30','in','biometric');
 select jsonb_agg(to_jsonb(ep) order by ep.punch_at) into j from inlist_v2_private.effective_punches(o,m,'2026-12-29','2026-12-29',true) ep;
 if jsonb_array_length(j) is distinct from 2 or j->0->>'direction' is distinct from 'in' or j->1->>'direction' is distinct from 'out'
 or (j->0->>'needs_review')::boolean is distinct from true or (j->1->>'needs_review')::boolean is distinct from true
 or j->1->>'raw_direction' is distinct from 'in' then raise exception 'Reversed daytime pair / payroll review failed: %',j;end if;
 select jsonb_agg(to_jsonb(ep) order by ep.punch_at) into q from inlist_v2_private.effective_punches(o,m,'2026-12-28','2026-12-29',true) ep where ep.work_date='2026-12-29';
 if q is distinct from j then raise exception 'Day/month range inconsistency';end if;
 if (select count(*) from public.inlist_v2_punches where org_id=o and member_id=m)<>5 then raise exception 'Raw machine scans changed';end if;
 insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off,shift_blocks) values
 (o,scheduled,'2026-12-29','2026-12-29 14:00+05:30','2026-12-29 20:00+05:30','Evening',true,false,'[]'),
 (o,schedulednight,'2026-12-28','2026-12-28 20:00+05:30','2026-12-29 08:00+05:30','Night',true,false,'[]');
 insert into public.inlist_v2_punches(org_id,member_id,punch_at,direction,source) values
 (o,normal,'2026-12-29 08:01+05:30','in','biometric'),(o,normal,'2026-12-29 17:01+05:30','out','biometric'),
 (o,night,'2026-12-28 20:00+05:30','in','biometric'),(o,night,'2026-12-29 08:00+05:30','out','biometric'),(o,night,'2026-12-29 20:00+05:30','in','biometric'),
 (o,scheduled,'2026-12-29 14:03+05:30','out','biometric'),(o,scheduled,'2026-12-29 20:02+05:30','in','biometric'),
 (o,schedulednight,'2026-12-28 20:02+05:30','in','biometric'),(o,schedulednight,'2026-12-29 08:01+05:30','out','biometric'),
 (o,lateonly,'2026-12-29 18:01+05:30','out','biometric'),
 (o,shortpair,'2026-12-29 08:00+05:30','out','biometric'),(o,shortpair,'2026-12-29 08:06+05:30','in','biometric'),
 (o,oldpair,'2026-12-27 08:01+05:30','out','biometric'),(o,oldpair,'2026-12-27 18:01+05:30','in','biometric');
 insert into public.inlist_v2_punches(id,org_id,member_id,punch_at,direction,source) values(p,o,edited,'2026-12-29 08:00+05:30','out','biometric');
 insert into inlist_v2_private.developer_punch_corrections(org_id,member_id,punch_id,actor,before_record,after_record,reason)
 values(o,edited,p,a,'{"direction":"in"}','{"direction":"out"}','QA confirmed actual OUT');
 if exists(select from inlist_v2_private.effective_punches(o,normal,'2026-12-29','2026-12-29',false) ep where ep.direction<>ep.raw_direction or ep.needs_review)
 then raise exception 'Correct original IN/OUT was changed';end if;
 if exists(select from inlist_v2_private.effective_punches(o,night,'2026-12-29','2026-12-29',false) ep where ep.direction<>ep.raw_direction)
 then raise exception 'Unrostered previous-night open IN falsely closed/reversed';end if;
 select jsonb_agg(to_jsonb(ep) order by ep.punch_at) into q from inlist_v2_private.effective_punches(o,scheduled,'2026-12-29','2026-12-29',true) ep;
 if jsonb_array_length(q) is distinct from 2 or q->0->>'direction' is distinct from 'in' or q->1->>'direction' is distinct from 'out' or exists(select from jsonb_array_elements(q) ep where (ep->>'needs_review')::boolean) then raise exception 'Scheduled evening direction logic regressed: %',q;end if;
 if not exists(select from inlist_v2_private.effective_punches(o,schedulednight,'2026-12-28','2026-12-29',false) ep where ep.work_date='2026-12-28' and ep.direction='out' and ep.punch_at='2026-12-29 08:01+05:30') then raise exception 'Published overnight exit changed';end if;
 if exists(select from inlist_v2_private.effective_punches(o,lateonly,'2026-12-29','2026-12-29',false) ep where ep.direction<>'out') then raise exception 'Unrostered isolated evening exit changed';end if;
 if exists(select from inlist_v2_private.effective_punches(o,shortpair,'2026-12-29','2026-12-29',false) ep where ep.direction<>ep.raw_direction) then raise exception 'Short reversed scan pair falsely completed';end if;
 if exists(select from inlist_v2_private.effective_punches(o,oldpair,'2026-12-27','2026-12-27',false) ep where ep.direction<>ep.raw_direction) then raise exception 'Earlier payroll period unexpectedly restyled';end if;
 if exists(select from inlist_v2_private.effective_punches(o,edited,'2026-12-29','2026-12-29',false) ep where ep.direction<>'out') then raise exception 'Explicit Developer correction overwritten by inference';end if;
 if has_function_privilege('anon','inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean)','execute') or has_function_privilege('authenticated','inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean)','execute') then raise exception 'Private helper exposed';end if;
end $qa$;
