-- Keep the existing audited manual and biometric correction paths.
-- Serialize Developer edits/adds for one employee and reject duplicate exact timestamps
-- before adding a new missing punch. Raw connector tables are never changed.
do $migration$
declare original text; changed text;
begin
 original=pg_get_functiondef('public.inlist_v2_control(uuid,text,jsonb)'::regprocedure);
 changed=replace(original,$old$   ts=(p_data->>'punch_at')::timestamptz; st=p_data->>'direction'; if ts is null or ts>now() or st not in ('in','out') then raise exception 'Invalid punch'; end if;
   insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source)$old$,$new$   if length(reason)>1000 then raise exception 'Audit reason must be at most 1000 characters';end if;
   ts=(p_data->>'punch_at')::timestamptz; st=p_data->>'direction';
   if ts is null or ts>now() or ts<timestamp '2000-01-01' at time zone 'Asia/Kolkata' or st is null or st not in ('in','out') then raise exception 'Invalid punch'; end if;
   perform pg_advisory_xact_lock(hashtextextended('developer-punch:'||p_org::text||':'||m.id::text,0));
   if exists(select from public.inlist_v2_punches ep where ep.org_id=p_org and ep.member_id=m.id and ep.punch_at=ts) then
    raise exception 'A punch already exists at this exact time. Open Biometric Punches and edit the existing record instead.';end if;
   insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source)$new$);
 if changed=original then raise exception 'Missing manual punch guard anchor';end if;execute changed;
 original=pg_get_functiondef('public.inlist_v2_developer_attendance(uuid,text,jsonb)'::regprocedure);
 changed=replace(original,$old$  select * into p from public.inlist_v2_punches where org_id=p_org and member_id=m.id and id=(p_data->>'punch_id')::uuid for update;$old$,$new$  perform pg_advisory_xact_lock(hashtextextended('developer-punch:'||p_org::text||':'||m.id::text,0));
  select * into p from public.inlist_v2_punches where org_id=p_org and member_id=m.id and id=(p_data->>'punch_id')::uuid for update;$new$);
 if changed=original then raise exception 'Missing biometric edit guard anchor';end if;
 original=changed;
 changed=replace(original,$old$'verified_manual',case when x.source='manual' then inlist_v2_private.payroll_manual_verified(x) else false end,'work_date'$old$,$new$'original_record',(select jsonb_build_object('punch_at',c.before_record->>'punch_at','direction',c.before_record->>'direction') from inlist_v2_private.developer_punch_corrections c where c.org_id=x.org_id and c.member_id=x.member_id and c.punch_id=x.id order by c.created_at,c.id limit 1),'verified_manual',case when x.source='manual' then inlist_v2_private.payroll_manual_verified(x) else false end,'work_date'$new$);
 if changed=original then raise exception 'Missing biometric original audit display anchor';end if;execute changed;
end $migration$;
