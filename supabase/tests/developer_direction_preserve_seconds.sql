-- Synthetic attendance correction form/API regression. Run in BEGIN/ROLLBACK.
do $test$
declare a uuid;o uuid:=gen_random_uuid();m uuid:=gen_random_uuid();p uuid:=gen_random_uuid();p2 uuid:=gen_random_uuid();j jsonb;v text;corrected timestamptz;
begin
 select u.id into a from auth.users u join public.inlist_v2_developers d on lower(d.email)=lower(u.email) where d.enabled and u.email_confirmed_at is not null limit 1;
 if a is null then raise exception 'No verified developer context';end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,active,features) values(o,'QA-'||left(o::text,8),'QA exact seconds correction','hospital',true,array['attendance','roster']);
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role) values(m,o,'qa-seconds@example.invalid','QA001','Synthetic employee','employee');
 insert into public.inlist_v2_punches(org_id,member_id,punch_at,direction,source) values
 (o,m,'2026-12-18 10:27:20+05:30','in','biometric'),(o,m,'2026-12-18 14:26:00+05:30','out','manual'),
 (o,m,'2026-12-19 10:27:20+05:30','in','biometric'),(o,m,'2026-12-19 14:26:00+05:30','out','manual');
 insert into public.inlist_v2_punches(id,org_id,member_id,punch_at,direction,source) values
 (p,o,m,'2026-12-18 14:26:26+05:30','in','biometric'),(p2,o,m,'2026-12-19 14:26:26+05:30','in','biometric');
 select md5(to_jsonb(z)::text) into v from public.inlist_v2_punches z where z.id=p;
 -- Direction-only ignores any accidental time sent by a client.
 perform public.inlist_v2_developer_attendance(o,'edit',jsonb_build_object('member_id',m,'punch_id',p,'version',v,'edit_mode','direction_only','punch_at','2026-12-18 14:26:00+05:30','direction','out','reason','Synthetic direction edit'));
 if not exists(select from public.inlist_v2_punches z where z.id=p and z.direction='out' and z.punch_at='2026-12-18 14:26:26+05:30') then raise exception 'Direction-only lost seconds';end if;
 if not exists(select from inlist_v2_private.developer_punch_corrections x where x.punch_id=p and x.before_record->>'punch_at'=x.after_record->>'punch_at') then raise exception 'Audit timestamp mismatch';end if;
 select jsonb_agg(to_jsonb(z) order by z.punch_at) into j from inlist_v2_private.effective_punches(o,m,'2026-12-18','2026-12-18',false) z;
 if jsonb_array_length(j)<>2 or j->1->>'id'<>p::text or (j->1->>'scan_count')::int<>2 then raise exception 'Manual duplicate pairing failed';end if;
 -- Old cached form's truncated minute with a changed direction cannot cause
 -- a collision with the existing manual OUT.
 select md5(to_jsonb(z)::text) into v from public.inlist_v2_punches z where z.id=p2;
 perform public.inlist_v2_developer_attendance(o,'edit',jsonb_build_object('member_id',m,'punch_id',p2,'version',v,'punch_at','2026-12-19 14:26:00+05:30','direction','out','reason','Synthetic legacy direction edit'));
 if not exists(select from public.inlist_v2_punches z where z.id=p2 and z.direction='out' and z.punch_at='2026-12-19 14:26:26+05:30') then raise exception 'Legacy direction edit lost seconds';end if;
 select md5(to_jsonb(z)::text) into v from public.inlist_v2_punches z where z.id=p2;
 perform public.inlist_v2_developer_attendance(o,'edit',jsonb_build_object('member_id',m,'punch_id',p2,'version',v,'edit_mode','date_time','punch_at','2026-12-19 14:27:05+05:30','direction','out','reason','Synthetic explicit seconds edit'));
 if not exists(select from public.inlist_v2_punches z where z.id=p2 and z.punch_at='2026-12-19 14:27:05+05:30') then raise exception 'Explicit time correction failed';end if;
 if (select count(*) from public.inlist_v2_punches where org_id=o)<>6 then raise exception 'Recorded evidence changed count';end if;
end $test$;
select 'PASS: direction-only seconds, cached UI protection, intentional seconds edit, duplicate pairing and audit' result;

