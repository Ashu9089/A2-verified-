-- One time-limited QR per branch, usable once for each direction by each staff
-- member. Legacy tokens/uses remain intact; only new 'both' tokens are redeemable.
alter table public.inlist_v2_qr_tokens drop constraint inlist_v2_qr_tokens_direction_check;
alter table public.inlist_v2_qr_tokens add constraint inlist_v2_qr_tokens_direction_check check(direction in('in','out','both'));
alter table public.inlist_v2_qr_uses add column direction text not null default 'legacy' check(direction in('legacy','in','out'));
alter table public.inlist_v2_qr_uses drop constraint inlist_v2_qr_uses_pkey;
alter table public.inlist_v2_qr_uses add primary key(token_id,member_id,direction);

-- Derive the next direction from the published roster duty date and effective
-- attendance, including prior overnight duty. No opposite timestamp is invented.
create function inlist_v2_private.qr_next_direction(p_org uuid,p_member uuid,p_at timestamptz)
returns text language plpgsql stable set search_path='' as $$
declare today_date date=(p_at at time zone 'Asia/Kolkata')::date;prev public.inlist_v2_rosters%rowtype;cur public.inlist_v2_rosters%rowtype;
 in_date date;out_date date;last_in_duty record;last_out_duty record;
begin
 select * into prev from public.inlist_v2_rosters where org_id=p_org and member_id=p_member and work_date=today_date-1 and published and not is_weekly_off;
 select * into cur from public.inlist_v2_rosters where org_id=p_org and member_id=p_member and work_date=today_date and published and not is_weekly_off;
 in_date=inlist_v2_private.attendance_duty_date(p_at,'in',prev.start_at,prev.end_at,cur.start_at,coalesce((cur.shift_blocks->0->>'end_at')::timestamptz,cur.end_at));
 out_date=inlist_v2_private.attendance_duty_date(p_at,'out',prev.start_at,prev.end_at,cur.start_at,coalesce((cur.shift_blocks->0->>'end_at')::timestamptz,cur.end_at));
 if exists(select from public.inlist_v2_punches p where p.org_id=p_org and p.member_id=p_member and p.punch_at<=p_at and p.punch_at>p_at-interval '2 minutes') then raise exception 'Punch recently recorded. Wait 2 minutes before scanning again';end if;
 select x.direction,x.needs_review,x.punch_at into last_out_duty from inlist_v2_private.effective_punches(p_org,p_member,out_date,out_date,false) x where x.punch_at<=p_at order by x.punch_at desc,x.id desc limit 1;
 if last_out_duty.direction='in' then
  if last_out_duty.needs_review then raise exception 'Attendance needs review; ask your Owner before QR punching';end if;
  if p_at-last_out_duty.punch_at>interval '36 hours' then raise exception 'Previous duty is incomplete; request correction';end if;
  return 'out';
 end if;
 select x.direction,x.needs_review into last_in_duty from inlist_v2_private.effective_punches(p_org,p_member,in_date,in_date,false) x where x.punch_at<=p_at order by x.punch_at desc,x.id desc limit 1;
 if last_in_duty.needs_review or last_in_duty.direction='in' then raise exception 'An open or ambiguous duty needs review; ask your Owner before QR punching';end if;
 return 'in';
end $$;
revoke all on function inlist_v2_private.qr_next_direction(uuid,uuid,timestamptz) from public,anon,authenticated;

-- Only a new, server-accepted geofence QR punch is salary-eligible.
-- Legacy records, published payslips and biometric/geo CO policy remain unchanged.
create index if not exists inlist_v2_audit_qr_payroll_idx on public.inlist_v2_audit(org_id,item_id) where action='punch' and details->>'qr_payroll_eligible'='true';
create function inlist_v2_private.payroll_qr_verified(punch public.inlist_v2_punches)
returns boolean language sql stable set search_path='' as $$
 select coalesce(punch.source='qr' and exists(select from public.inlist_v2_audit a where a.org_id=punch.org_id and a.item_id=punch.id and a.action='punch' and a.details->>'qr_payroll_eligible'='true' and a.details->>'member_id'=punch.member_id::text),false)
$$;
revoke all on function inlist_v2_private.payroll_qr_verified(public.inlist_v2_punches) from public,anon,authenticated;

create function public.inlist_v2_qr_source_summary(p_org uuid,p_day date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype;e text;td date=(now() at time zone 'Asia/Kolkata')::date;ts timestamptz;te timestamptz;
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 e=inlist_v2_private.verified_email();if e is null then raise exception 'Verified email required';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 select * into a from public.inlist_v2_members m where m.org_id=p_org and m.auth_id=auth.uid() and m.email=e and m.role='owner' and m.enabled and not m.suspended and m.staff_trashed_at is null;
 if not found or not inlist_v2_private.member_feature_allowed(a,'attendance') or not exists(select from public.inlist_v2_organizations o where o.id=p_org and o.active and o.archived_at is null and o.suspended_at is null and 'attendance'=any(o.features)) then raise exception 'Company Owner attendance permission required';end if;
 if p_day is null or p_day>td or p_day<td-366 then raise exception 'Choose an attendance date within the past year';end if;
 ts=p_day::timestamp at time zone 'Asia/Kolkata';te=(p_day+1)::timestamp at time zone 'Asia/Kolkata';
 return (with candidates as materialized(select distinct p.member_id from public.inlist_v2_punches p where p.org_id=p_org and p.punch_at>=ts and p.punch_at<te),
  ep as materialized(select x.* from candidates c cross join lateral inlist_v2_private.effective_punches(p_org,c.member_id,p_day-1,p_day,false) x where x.punch_at>=ts and x.punch_at<te),
  summary as(select s.source,count(ep.id) filter(where ep.direction='in') in_count,count(ep.id) filter(where ep.direction='out') out_count,count(distinct ep.member_id) filter(where ep.direction='in') in_staff,count(distinct ep.member_id) filter(where ep.direction='out') out_staff from unnest(array['biometric','geo','qr','manual']) s(source) left join ep on ep.source=s.source group by s.source)
  select jsonb_build_object('date',p_day,'rows',coalesce((select jsonb_agg(to_jsonb(t) order by t.source) from summary t),'[]'::jsonb),'total_staff',(select count(distinct member_id) from ep)));
end $$;
revoke all on function public.inlist_v2_qr_source_summary(uuid,date) from public,anon,authenticated;
grant execute on function public.inlist_v2_qr_source_summary(uuid,date) to authenticated;

do $patch$
declare src text;modified text;f regprocedure;
begin
 src=pg_get_functiondef('public.inlist_v2_action(text,uuid,jsonb)'::regprocedure);
 modified=replace(src,$old$insert into public.inlist_v2_qr_tokens(org_id,branch_id,direction,expires_at) values(p_org,b.id,p_data->>'direction',now()+interval '5 minutes') returning id into v_id;$old$,$new$if b.lat is null or b.lng is null or b.radius_m is null then raise exception 'Configure the branch geofence before generating QR';end if;
 if coalesce(p_data->>'valid_minutes','20') !~ '^[0-9]{1,4}$' then raise exception 'Choose QR validity between 1 and 1440 minutes';end if;
 n=coalesce((p_data->>'valid_minutes')::int,20);if n not between 1 and 1440 then raise exception 'Choose QR validity between 1 and 1440 minutes';end if;
 insert into public.inlist_v2_qr_tokens(org_id,branch_id,direction,expires_at) values(p_org,b.id,'both',clock_timestamp()+make_interval(mins=>n)) returning id into v_id;$new$);
 if modified=src then raise exception 'Expected QR creation branch not found';end if;src=modified;
 modified=replace(src,$old$dir=p_data->>'direction'; if dir not in ('in','out') then raise exception 'Invalid punch direction'; end if;$old$,$new$dir=p_data->>'direction';if (p_action='manual_punch' or nullif(p_data->>'token','') is null) and (dir is null or dir not in ('in','out')) then raise exception 'Invalid punch direction';end if;$new$);
 if modified=src then raise exception 'Expected punch direction guard not found';end if;src=modified;
 modified=replace(src,$old$select * into q from public.inlist_v2_qr_tokens where token=(p_data->>'token')::uuid and org_id=p_org and branch_id=b.id and expires_at>now() and direction=dir;
 if not found then raise exception 'Invalid or expired QR'; end if;
 insert into public.inlist_v2_qr_uses(token_id,member_id) values(q.id,a.id); k='qr';$old$,$new$perform pg_advisory_xact_lock(hashtextextended(a.id::text,0));
 ts=clock_timestamp();
 select * into q from public.inlist_v2_qr_tokens where token=(trim(p_data->>'token'))::uuid and org_id=p_org and branch_id=b.id and expires_at>ts and direction='both' for share;
 if not found then raise exception 'Invalid or expired QR. Generate a current two-way QR for your branch';end if;
 if b.lat is null or b.lng is null or b.radius_m is null then raise exception 'Branch location not configured';end if;
 if (p_data->>'consent')::boolean is distinct from true then raise exception 'Location permission required for QR attendance';end if;
 lat=(p_data->>'lat')::double precision;lng=(p_data->>'lng')::double precision;
 if lat is null or lng is null or lat not between -90 and 90 or lng not between -180 and 180 or (p_data->>'accuracy')::double precision is null or (p_data->>'accuracy')::double precision not between 0 and 100 then raise exception 'Precise location unavailable';end if;
 dist=6371000*2*asin(sqrt(least(1.0,power(sin(radians(lat-b.lat)/2),2)+cos(radians(b.lat))*cos(radians(lat))*power(sin(radians(lng-b.lng)/2),2))));
 if dist>b.radius_m then raise exception 'Outside authorized branch radius';end if;
 dir=inlist_v2_private.qr_next_direction(p_org,a.id,ts);
 insert into public.inlist_v2_qr_uses(token_id,member_id,direction) values(q.id,a.id,dir) on conflict do nothing;
 if not found then raise exception 'This QR was already used for your % punch. Ask your Owner for a new QR',upper(dir);end if;k='qr';$new$);
 if modified=src then raise exception 'Expected QR redeem branch not found';end if;src=modified;
 modified=replace(src,$old$if st=dir or (st is null and dir='out') then raise exception 'Punch sequence invalid'; end if;$old$,$new$if k<>'qr' and (st=dir or (st is null and dir='out')) then raise exception 'Punch sequence invalid';end if;$new$);
 if modified=src then raise exception 'Expected raw direction guard not found';end if;src=modified;
 modified=replace(src,$old$when p_action='punch' and k='geo' then jsonb_build_object('geo_payroll_eligible',true,'member_id',mid) when p_action='request_decide'$old$,$new$when p_action='punch' and k='geo' then jsonb_build_object('geo_payroll_eligible',true,'member_id',mid) when p_action='punch' and k='qr' then jsonb_build_object('qr_payroll_eligible',true,'member_id',mid,'direction',dir,'token_id',q.id) when p_action='request_decide'$new$);
 if modified=src then raise exception 'Expected GPS audit expression not found';end if;src=modified;
 modified=replace(src,$old$return jsonb_build_object('ok',true,'id',v_id);
end $function$$old$,$new$return jsonb_build_object('ok',true,'id',v_id)||case when p_action='punch' and k='qr' then jsonb_build_object('direction',dir,'source','qr') else '{}'::jsonb end;
end $function$$new$);
 if modified=src then raise exception 'Expected action result not found';end if;execute modified;

 -- Payroll accepts verified QR alongside biometric and allowed GPS and manual corrections.
 src=pg_get_functiondef('inlist_v2_private.effective_payroll_punches(uuid,uuid,date,date,boolean)'::regprocedure);
 modified=replace(src,$old$or inlist_v2_private.payroll_geo_verified(p))$old$,$new$or inlist_v2_private.payroll_geo_verified(p) or inlist_v2_private.payroll_qr_verified(p))$new$);
 if modified=src then raise exception 'Expected verified GPS source filter not found';end if;src=modified;
 modified=replace(src,$old$or b.source='geo') trusted$old$,$new$or b.source in('geo','qr')) trusted$new$);
 if modified=src then raise exception 'Expected payroll trust expression not found';end if;execute modified;
 -- Duplicate QR/biometric/GPS scans near the same direction count once, keeping recorded
 -- directions and the original biometric preference. CO's payroll filter excludes QR.
 foreach f in array array['inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean)'::regprocedure,'inlist_v2_private.effective_payroll_punches(uuid,uuid,date,date,boolean)'::regprocedure] loop
  src=pg_get_functiondef(f);
  modified=replace(src,$old$(p.source='manual' and p.prior_source='biometric' and (not p.prior_auto or p.verified_manual))$old$,$new$(p.source='manual' and p.prior_source='biometric' and (not p.prior_auto or p.verified_manual)) or (p.source='qr' and p.prior_source in('biometric','geo','qr')) or (p.prior_source='qr' and p.source in('biometric','geo'))$new$);
  if modified=src then raise exception 'Expected QR duplicate grouping expression not found';end if;execute modified;
 end loop;
 foreach f in array array['inlist_v2_private.payroll_quote(uuid,uuid,date,date,numeric,numeric)'::regprocedure,'inlist_v2_private.payroll_quote(uuid,uuid,date,date,numeric,numeric,text)'::regprocedure] loop
  src=pg_get_functiondef(f);
  modified=replace(src,'geo_count int;ignored int;','geo_count int;qr_count int;ignored int;');if modified=src then raise exception 'Expected quote declarations not found';end if;src=modified;
  modified=replace(src,$old$count(*) filter(where inlist_v2_private.payroll_geo_verified(p)),count(*) filter(where p.source<>'biometric' and not (p.source='manual' and inlist_v2_private.payroll_manual_verified(p)) and not inlist_v2_private.payroll_geo_verified(p)) into bio,corrections,geo_count,ignored$old$,$new$count(*) filter(where inlist_v2_private.payroll_geo_verified(p)),count(*) filter(where inlist_v2_private.payroll_qr_verified(p)),count(*) filter(where p.source<>'biometric' and not (p.source='manual' and inlist_v2_private.payroll_manual_verified(p)) and not inlist_v2_private.payroll_geo_verified(p) and not inlist_v2_private.payroll_qr_verified(p)) into bio,corrections,geo_count,qr_count,ignored$new$);
  if modified=src then raise exception 'Expected QR quote counters not found';end if;src=modified;
  modified=replace(src,'bio=0 and corrections=0 and geo_count=0 and','bio=0 and corrections=0 and geo_count=0 and qr_count=0 and');if modified=src then raise exception 'Expected quote review condition not found';end if;src=modified;
  modified=replace(src,$old$'verified_geo_punches',geo_count,'approved_correction_punches',corrections$old$,$new$'verified_geo_punches',geo_count,'verified_qr_punches',qr_count,'approved_correction_punches',corrections$new$);
  if modified=src then raise exception 'Expected quote metadata not found';end if;
  execute replace(modified,'biometric_geo_and_approved_corrections','biometric_geo_qr_and_approved_corrections');
 end loop;
end $patch$;
