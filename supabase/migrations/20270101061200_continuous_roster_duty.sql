-- V97: supervisor-confirmed continuous overnight + next-date duty.
-- Read-time allocation only: the middle border is NOT a device scan; do not
-- write punches, generate missing timestamps, edit rosters, or publish pay.
-- The immutable, company-scoped approval events already belong to company backups.
create index if not exists inlist_v2_audit_continuous_duty_idx
 on public.inlist_v2_audit(org_id,item_id,(details->>'first_date'),created_at desc,id desc)
 where action in ('continuous_duty:approve','continuous_duty:revoke');

create or replace function inlist_v2_private.continuous_duty_candidate(p_org uuid,p_member uuid,p_first date)
returns jsonb language plpgsql stable set search_path='' set timezone='UTC' as $$
declare r public.inlist_v2_rosters%rowtype;s public.inlist_v2_rosters%rowtype; a jsonb;b jsonb;g jsonb;n int; first_at timestamptz;last_at timestamptz; boundary timestamptz;scan_ids jsonb; snapshot jsonb;
begin
 -- Includes New Year's night; older dates are intentionally unaffected.
 if p_first is null or p_first<date '2026-12-31' or p_first+1>(now() at time zone 'Asia/Kolkata')::date then return null;end if;
 select * into r from public.inlist_v2_rosters where org_id=p_org and member_id=p_member and work_date=p_first and published and not is_weekly_off;
 if not found then return null;end if;
 select * into s from public.inlist_v2_rosters where org_id=p_org and member_id=p_member and work_date=p_first+1 and published and not is_weekly_off;
 if not found then return null;end if;
 boundary=r.end_at;
 if r.start_at is null or r.end_at is null or s.start_at is null or s.end_at is null
 or r.end_at<=r.start_at or s.end_at<=s.start_at or r.end_at<>s.start_at
 or (r.start_at at time zone 'Asia/Kolkata')::date<>p_first
 or (boundary at time zone 'Asia/Kolkata')::date<>p_first+1
 or (s.end_at at time zone 'Asia/Kolkata')::date<>p_first+1
 or coalesce(jsonb_array_length(r.shift_blocks),0)>1 or coalesce(jsonb_array_length(s.shift_blocks),0)>1
 or s.end_at-r.start_at>interval '24 hours' then return null;end if;
 -- A holiday/leave or another distinct shift must be handled separately.
 if exists(select from public.inlist_v2_requests t where t.org_id=p_org and t.member_id=p_member and t.kind='leave' and t.status='approved' and t.start_date<=p_first+1 and t.end_date>=p_first)
 or exists(select from public.inlist_v2_records h where h.org_id=p_org and h.kind='holiday' and h.data->>'date' in(p_first::text,(p_first+1)::text))
 then return null;end if;
 -- A voided recorded scan in this window needs specific human review; do not
 -- let deleting an intermediate clock event manufacture an apparent continuous duty.
 if exists(select from inlist_v2_private.developer_punch_corrections c
  where c.org_id=p_org and c.member_id=p_member and c.after_record->>'voided'='true'
   and (c.before_record->>'punch_at')::timestamptz between r.start_at-interval '2 hours' and s.end_at+interval '2 hours'
   and not exists(select from public.inlist_v2_punches px where px.org_id=p_org and px.member_id=p_member and px.id=c.punch_id))
 then return null;end if;
 -- Exactly two genuine, isolated device clusters anywhere in this duty window.
 -- A real 8am exit/entry, any intermediate scan, mixed sources, explicit edits,
 -- or missing final scan make the candidate unavailable (normal logic continues).
 with raw as (
   select p.*, lag(p.punch_at) over(order by p.punch_at,p.id) prev,
   not exists(select from inlist_v2_private.developer_punch_corrections c where c.org_id=p.org_id and c.member_id=p.member_id and c.punch_id=p.id and not(c.after_record?'voided' or c.after_record?'restored')) untouched
   from public.inlist_v2_punches p where p.org_id=p_org and p.member_id=p_member
   and p.punch_at between r.start_at-interval '2 hours' and s.end_at+interval '2 hours'
 ), clustered as (
   select raw.*,sum(case when punch_at-prev<=interval '2 minutes' then 0 else 1 end) over(order by punch_at,id) grp from raw
 ), groups as (
   select grp,min(punch_at) first_at,max(punch_at) last_at,count(*)::int scans,
     jsonb_agg(id::text order by punch_at,id) scan_ids,
     (jsonb_agg(to_jsonb(clustered)-'grp'-'prev'-'untouched' order by punch_at,id))->0 first_row,
     (jsonb_agg(to_jsonb(clustered)-'grp'-'prev'-'untouched' order by punch_at desc,id desc))->0 last_row,
     bool_and(source='biometric' and untouched and punch_at<=now()) and count(distinct direction)=1 and max(punch_at)-min(punch_at)<=interval '2 minutes' valid
   from clustered group by grp
 ) select coalesce(jsonb_agg(to_jsonb(groups) order by grp),'[]'::jsonb),count(*) into g,n from groups;
 if n<>2 or not coalesce((g->0->>'valid')::boolean,false) or not coalesce((g->1->>'valid')::boolean,false) then return null;end if;
 a=g->0->'first_row';b=g->1->'last_row';first_at=(a->>'punch_at')::timestamptz;last_at=(b->>'punch_at')::timestamptz;
 if first_at>=boundary or last_at<=boundary or first_at not between r.start_at-interval '2 hours' and r.start_at+interval '2 hours'
 or last_at not between s.end_at-interval '2 hours' and s.end_at+interval '2 hours'
 or last_at-first_at>interval '24 hours' or a->>'branch_id' is distinct from b->>'branch_id'
 or exists(select from public.inlist_v2_rosters t where t.org_id=p_org and t.member_id=p_member and t.published and not t.is_weekly_off and t.work_date in(p_first-1,p_first+2) and t.start_at<last_at and t.end_at>first_at)
 then return null;end if;
 scan_ids=(g->0->'scan_ids')||(g->1->'scan_ids');
 snapshot=jsonb_build_object('first_date',p_first,'first_id',a->>'id','last_id',b->>'id',
 'first_at',first_at,'last_at',last_at,'boundary',boundary,'first_raw',a->>'direction','last_raw',b->>'direction',
 'branch_id',a->>'branch_id','first_scans',(g->0->>'scans')::int,'last_scans',(g->1->>'scans')::int,
 'scan_ids',scan_ids,'night_roster_start',r.start_at,'night_roster_end',r.end_at,'next_roster_start',s.start_at,'next_roster_end',s.end_at);
 return snapshot||jsonb_build_object('fingerprint',md5(jsonb_build_object('first_roster',to_jsonb(r),'next_roster',to_jsonb(s),'clusters',g)::text));
end $$;
revoke all on function inlist_v2_private.continuous_duty_candidate(uuid,uuid,date) from public,anon,authenticated;

-- Scope by exact org/member/date; any later punch/roster/leave edit invalidates
-- the approval automatically. A newer revocation masks all earlier approvals.
create or replace function inlist_v2_private.continuous_duty_approved(p_org uuid,p_member uuid,p_from date,p_to date)
returns table(approval_id text,first_date date,candidate jsonb)
language sql stable set search_path='' as $$
 with latest as materialized (
  select distinct on (v.details->>'first_date') v.id,v.action,v.details
  from public.inlist_v2_audit v where v.org_id=p_org and v.item_id=p_member
    and v.action in('continuous_duty:approve','continuous_duty:revoke')
    and v.details->>'first_date' between (p_from-1)::text and p_to::text
  order by v.details->>'first_date',v.created_at desc,v.id desc
 ), examined as materialized (
  select v.id,(v.details->>'first_date')::date day_key,v.details->>'fingerprint' fingerprint,
     inlist_v2_private.continuous_duty_candidate(p_org,p_member,(v.details->>'first_date')::date) c
  from latest v where v.action='continuous_duty:approve'
 )
 select id::text,day_key,c from examined where c is not null and c->>'fingerprint'=fingerprint
$$;
revoke all on function inlist_v2_private.continuous_duty_approved(uuid,uuid,date,date) from public,anon,authenticated;

create or replace function public.inlist_v2_continuous_duty(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype;m public.inlist_v2_members%rowtype;o public.inlist_v2_organizations%rowtype;
 d date; first_day date; today_ist date:=(now() at time zone 'Asia/Kolkata')::date; c jsonb; prior public.inlist_v2_audit%rowtype; why text; dev bool; new_id text;
begin
 if auth.uid() is null or inlist_v2_private.verified_email() is null then raise exception 'Verified login required';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 select * into o from public.inlist_v2_organizations where id=p_org and active and suspended_at is null and archived_at is null;
 if not found or not 'attendance'=any(o.features) or not 'attendance'=any(o.calendar_features) then raise exception 'Attendance not enabled';end if;
 select * into m from public.inlist_v2_members where org_id=p_org and id=(p_data->>'member_id')::uuid and staff_trashed_at is null;
 if not found or m.auth_id=auth.uid() then raise exception 'Staff must be reviewed by an authorized different person';end if;
 dev=inlist_v2_private.is_verified_developer();
 if not dev then
  select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=inlist_v2_private.verified_email() and enabled and not suspended and staff_trashed_at is null;
  if not found or a.id=m.id or not coalesce(inlist_v2_private.can_manage(a,m,'attendance'),false) then raise exception 'Attendance management permission required';end if;
 end if;
 d=(p_data->>'date')::date;
 if d is null or d>today_ist or d<date '2026-12-31' or p_action not in('preview','approve','revoke') or p_action is null then raise exception 'Invalid continuous duty date or action';end if;
 if p_action='preview' then
  foreach first_day in array array[d,d-1] loop
   c=inlist_v2_private.continuous_duty_candidate(p_org,m.id,first_day);
   select * into prior from public.inlist_v2_audit v where v.org_id=p_org and v.item_id=m.id and v.action in('continuous_duty:approve','continuous_duty:revoke') and v.details->>'first_date'=first_day::text order by v.created_at desc,v.id desc limit 1;
   if prior.action='continuous_duty:approve' then return jsonb_build_object('candidate',c,'first_date',first_day,'approved',true,'approval_id',prior.id::text,'stale',c is null or c->>'fingerprint' is distinct from prior.details->>'fingerprint');end if;
   if c is not null then return jsonb_build_object('candidate',c,'first_date',first_day,'approved',false,'can_approve',first_day>=today_ist-31);end if;
  end loop;
  return jsonb_build_object('candidate',null,'approved',false);
 end if;
 if d<today_ist-31 then raise exception 'Use Developer review for older payroll periods; this review window is 31 days';end if;
 if p_data->'confirmed' is distinct from 'true'::jsonb then raise exception 'Confirm the exact duty first';end if;
 why=trim(coalesce(p_data->>'reason',''));if length(why) not between 3 and 1000 then raise exception 'Record verified duty reason';end if;
 perform pg_advisory_xact_lock(hashtextextended('continuous-duty:'||p_org::text||':'||m.id::text||':'||d::text,0));
 perform pg_advisory_xact_lock(hashtextextended('developer-punch:'||p_org::text||':'||m.id::text,0));
 if exists(select from public.inlist_v2_requests t where t.org_id=p_org and t.member_id=m.id
    and t.kind in('correction','overtime') and t.status not in('rejected','cancelled')
    and t.start_date<=d+1 and coalesce(t.end_date,t.start_date)>=d)
 then raise exception 'Review existing correction or overtime requests on these two dates first';end if;
 select * into prior from public.inlist_v2_audit v where v.org_id=p_org and v.item_id=m.id and v.action in('continuous_duty:approve','continuous_duty:revoke') and v.details->>'first_date'=d::text order by v.created_at desc,v.id desc limit 1;
 if p_action='approve' then
  c=inlist_v2_private.continuous_duty_candidate(p_org,m.id,d);
  if c is null or c->>'fingerprint' is distinct from p_data->>'fingerprint' then raise exception 'Punches or roster changed; review again';end if;
  if prior.action='continuous_duty:approve' then
   if prior.details->>'fingerprint'=c->>'fingerprint' then return jsonb_build_object('ok',true,'id',prior.id::text);end if;
   raise exception 'Revoke stale prior approval before reviewing again';
  end if;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details,created_at)
   values(p_org,auth.uid(),'continuous_duty:approve',m.id,c||jsonb_build_object('reason',why,'calculated_boundary_only',true),clock_timestamp()) returning id::text into new_id;
 else
  if prior.action is distinct from 'continuous_duty:approve' or prior.id::text is distinct from p_data->>'approval_id' then raise exception 'Approval changed; review again';end if;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details,created_at)
   values(p_org,auth.uid(),'continuous_duty:revoke',m.id,jsonb_build_object('first_date',d,'approval_id',prior.id,'reason',why),clock_timestamp()) returning id::text into new_id;
 end if;
 return jsonb_build_object('ok',true,'id',new_id);
end $$;
revoke all on function public.inlist_v2_continuous_duty(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_continuous_duty(uuid,text,jsonb) to authenticated;

-- Keep old effective/roster direction algorithms exactly as they were. Only
-- replace the approved underlying clusters in their read-time result, using
-- actual source IDs for the real endpoints and a distinct calculated source
-- with ZERO recorded scans at the two sides of the shared roster boundary.
do $patch$
declare f regprocedure;src text;modified text;
begin
 foreach f in array array['inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean)'::regprocedure,
 'inlist_v2_private.effective_payroll_punches(uuid,uuid,date,date,boolean)'::regprocedure] loop
 src=pg_get_functiondef(f);
 modified=replace(src,$old$ )
 select s.* from selected s where s.work_date between p_from and p_to
 order by s.punch_at,s.id$old$,$new$ ), approved_continuous as materialized (
  select * from inlist_v2_private.continuous_duty_approved(p_org,p_member,p_from,p_to)
 ), allocated_continuous as (
  select v.id,p_org org_id,p_member member_id,(c.candidate->>'branch_id')::uuid branch_id,
   v.punch_at,v.direction,v.source,v.work_date,v.raw_direction,v.scan_count,v.inferred,false needs_review
  from approved_continuous c cross join lateral (values
   ((c.candidate->>'first_id')::uuid,(c.candidate->>'first_at')::timestamptz,'in'::text,'biometric'::text,c.first_date,c.candidate->>'first_raw',(c.candidate->>'first_scans')::int,c.candidate->>'first_raw'<>'in'),
   (md5(c.approval_id::text||':night-boundary')::uuid,(c.candidate->>'boundary')::timestamptz,'out','continuous_boundary',c.first_date,null::text,0,false),
   (md5(c.approval_id::text||':morning-boundary')::uuid,(c.candidate->>'boundary')::timestamptz,'in','continuous_boundary',c.first_date+1,null::text,0,false),
   ((c.candidate->>'last_id')::uuid,(c.candidate->>'last_at')::timestamptz,'out','biometric',c.first_date+1,c.candidate->>'last_raw',(c.candidate->>'last_scans')::int,c.candidate->>'last_raw'<>'out')
  ) v(id,punch_at,direction,source,work_date,raw_direction,scan_count,inferred)
 ), combined as (
  select s.* from selected s where not exists(select from approved_continuous c where c.candidate->'scan_ids' ? s.id::text)
  union all select * from allocated_continuous
 )
 select s.* from combined s where s.work_date between p_from and p_to
 order by s.punch_at,s.id$new$);
 if src=modified then raise exception 'Continuous duty effective result patch not applied';end if;
 execute modified;
 end loop;
 -- Annotate payroll daily snapshots explicitly; no calculation/formula changes.
 src=pg_get_functiondef('inlist_v2_private.payroll_month(uuid,uuid,text)'::regprocedure);
 modified=replace(src,$old$bool_or(inferred) machine_inferred,$old$,$new$bool_or(inferred) machine_inferred,bool_or(source='continuous_boundary') continuous_boundary,$new$);
 if src=modified then raise exception 'Continuous duty payroll aggregate missing';end if;src=modified;
 modified=replace(src,$old$coalesce(p.machine_inferred,false) machine_inferred,$old$,$new$coalesce(p.machine_inferred,false) machine_inferred,coalesce(p.continuous_boundary,false) continuous_boundary,$new$);
 if src=modified then raise exception 'Continuous duty payroll facts missing';end if;src=modified;
 modified=replace(src,$old$'machine_inferred',machine_inferred,$old$,$new$'machine_inferred',machine_inferred,'continuous_boundary',continuous_boundary,$new$);
 if src=modified then raise exception 'Continuous duty payroll disclosure missing';end if;
 execute modified;
end $patch$;
revoke all on function inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean) from public,anon,authenticated;
revoke all on function inlist_v2_private.effective_payroll_punches(uuid,uuid,date,date,boolean) from public,anon,authenticated;
revoke all on function inlist_v2_private.payroll_month(uuid,uuid,text) from public,anon,authenticated;

-- For contiguous night/day rosters, overtime must use the duty-specific
-- effective pair. The legacy raw 'end + 12 hours' search could mistakenly
-- award the next roster's scheduled morning time as previous-night OT.
do $otpatch$
declare src text;modified text;
begin
 src=pg_get_functiondef('inlist_v2_private.ot_calc(uuid,uuid,date)'::regprocedure);
 modified=replace(src,$old$min_required integer;$old$,$new$min_required integer; pair_count int; pair_ok boolean;$new$);
 if src=modified then raise exception 'Continuous duty OT declare missing';end if;src=modified;
 modified=replace(src,$old$ select min(punch_at) into a from public.inlist_v2_punches$old$,$new$ if p_date>=date '2026-12-31' and exists(
   select from public.inlist_v2_rosters r where r.org_id=p_org and r.member_id=p_member and r.published and not r.is_weekly_off
     and ((r.work_date=p_date+1 and (s.end_at at time zone 'Asia/Kolkata')::date=p_date+1 and r.start_at=s.end_at)
       or (r.work_date=p_date-1 and (r.end_at at time zone 'Asia/Kolkata')::date=p_date and r.end_at=s.start_at))
 ) then
   with scans as (select e.*,lead(direction) over w nd,lead(punch_at) over w nt,lag(direction) over w pd,lag(punch_at) over w pt
    from inlist_v2_private.effective_punches(p_org,p_member,p_date,p_date,false) e window w as(order by punch_at,id))
   select count(*),bool_and(not needs_review and coalesce(case when direction='in' then nd='out' and nt>punch_at else pd='in' and punch_at>pt end,false)),
      min(punch_at) filter(where direction='in'),max(punch_at) filter(where direction='out')
     into pair_count,pair_ok,a,b from scans;
   if pair_count<2 or not coalesce(pair_ok,false) then return jsonb_build_object('date',p_date,'error','Complete or approve the adjacent duty attendance before overtime');end if;
 else
 select min(punch_at) into a from public.inlist_v2_punches$new$);
 if src=modified then raise exception 'Continuous duty OT source missing';end if;src=modified;
 modified=replace(src,$old$ if a is null or b is null then$old$,$new$ end if;
 if a is null or b is null then$new$);
 if src=modified then raise exception 'Continuous duty OT branch missing';end if;execute modified;
end $otpatch$;
revoke all on function inlist_v2_private.ot_calc(uuid,uuid,date) from public,anon,authenticated;

-- Real punch dashboard counters must not count a calculated roster border as
-- a device scan. Keep duty_in available for roster-based lateness.
do $dashboard_patch$
declare f regprocedure;src text;modified text;
begin
 foreach f in array array['public.inlist_v2_dashboard(uuid,text,jsonb)'::regprocedure,'public.inlist_v2_dashboard_history(uuid,text,jsonb)'::regprocedure] loop
  src=pg_get_functiondef(f);
  modified=replace(src,$old$min(p.punch_at) filter(where p.direction='in') punch_in,$old$,$new$min(p.punch_at) filter(where p.direction='in' and p.source<>'continuous_boundary') punch_in,$new$);
  if src=modified then raise exception 'Dashboard IN aggregate not found';end if;src=modified;
  modified=replace(src,$old$max(p.punch_at) filter(where p.direction='out') punch_out,$old$,$new$max(p.punch_at) filter(where p.direction='out' and p.source<>'continuous_boundary') punch_out,$new$);
  if src=modified then raise exception 'Dashboard OUT aggregate not found';end if;execute modified;
 end loop;
 src=pg_get_functiondef('public.inlist_v2_qr_source_summary(uuid,date)'::regprocedure);
 modified=replace(src,$old$where x.punch_at>=ts and x.punch_at<te),$old$,$new$where x.punch_at>=ts and x.punch_at<te and x.source<>'continuous_boundary'),$new$);
 if src=modified then raise exception 'QR source summary aggregate not found';end if;execute modified;
end $dashboard_patch$;
