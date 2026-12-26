-- Roster duty date is distinct from actual punch timestamp. No punch is edited or invented.
create or replace function inlist_v2_private.attendance_duty_date(
 at_time timestamptz, direction text, prev_start timestamptz, prev_end timestamptz,
 cur_start timestamptz, cur_first_end timestamptz)
returns date language plpgsql immutable set search_path='' as $$
declare dt date:=(at_time at time zone 'Asia/Kolkata')::date;
begin
 if prev_start is null or prev_end is null or (prev_end at time zone 'Asia/Kolkata')::date<>dt
    or at_time<prev_start or at_time>prev_end+interval '4 hours' then return dt;end if;
 if direction='in' then
  if at_time>=prev_end then return dt;end if;
  if cur_start is not null and at_time>=cur_start-interval '4 hours'
    and abs(extract(epoch from at_time-cur_start))<=abs(extract(epoch from at_time-prev_start)) then return dt;end if;
 elsif direction='out' and cur_start is not null and at_time>=cur_start and cur_first_end is not null
  and abs(extract(epoch from at_time-cur_first_end))<abs(extract(epoch from at_time-prev_end)) then return dt;
 end if;
 return dt-1;
end $$;
revoke all on function inlist_v2_private.attendance_duty_date(timestamptz,text,timestamptz,timestamptz,timestamptz,timestamptz) from public,anon,authenticated;

-- Internal only; callers already perform organization/member authorization. Index-backed
-- lookups of two published roster dates, never rely on the device's calendar date alone.
create or replace function inlist_v2_private.member_attendance_duty_date(p_org uuid,p_member uuid,p_at timestamptz,p_dir text)
returns date language sql stable set search_path='' as $$
 select inlist_v2_private.attendance_duty_date(p_at,p_dir,pr.start_at,pr.end_at,cr.start_at,
  coalesce((cr.shift_blocks->0->>'end_at')::timestamptz,cr.end_at))
 from (select (p_at at time zone 'Asia/Kolkata')::date dt) t
 left join public.inlist_v2_rosters pr on pr.org_id=p_org and pr.member_id=p_member and pr.work_date=t.dt-1 and pr.published and not pr.is_weekly_off
 left join public.inlist_v2_rosters cr on cr.org_id=p_org and cr.member_id=p_member and cr.work_date=t.dt and cr.published and not cr.is_weekly_off
$$;
revoke all on function inlist_v2_private.member_attendance_duty_date(uuid,uuid,timestamptz,text) from public,anon,authenticated;

do $m$
declare olddef text; newdef text;
begin
 olddef=pg_get_functiondef('inlist_v2_private.payroll_month(uuid,uuid,text)'::regprocedure);
 newdef=replace(olddef,$old$case when prev.id is not null and not prev.is_weekly_off and (prev.end_at at time zone 'Asia/Kolkata')::date=p.dt
    and p.punch_at between prev.start_at and prev.end_at+interval '4 hours'
    and (cur.id is null or cur.is_weekly_off or p.punch_at<cur.start_at) then prev.work_date else p.dt end work_day$old$,
 $new$inlist_v2_private.attendance_duty_date(p.punch_at,p.direction,
    case when not prev.is_weekly_off then prev.start_at end,case when not prev.is_weekly_off then prev.end_at end,
    case when not cur.is_weekly_off then cur.start_at end,
    case when not cur.is_weekly_off then coalesce((cur.shift_blocks->0->>'end_at')::timestamptz,cur.end_at) end) work_day$new$);
 if newdef=olddef then raise exception 'Cannot install payroll duty date';end if;
 execute newdef;

 olddef=pg_get_functiondef('public.inlist_v2_action(text,uuid,jsonb)'::regprocedure);
 newdef=replace(olddef,$old$'direction',p.direction,'source',p.source,'branch_id',p.branch_id) order by p.punch_at,p.id$old$,
 $new$'direction',p.direction,'source',p.source,'branch_id',p.branch_id,'work_date',inlist_v2_private.member_attendance_duty_date(p.org_id,p.member_id,p.punch_at,p.direction)) order by p.punch_at,p.id$new$);
 if olddef=newdef then raise exception 'Cannot install calendar duty date';end if;
 olddef=newdef;
 newdef=replace(olddef,$old$'end_at',z.end_at,'is_weekly_off',z.is_weekly_off,'published',z.published,'shift_blocks',z.shift_blocks)$old$,
 $new$'end_at',z.end_at,'shift_name',z.shift_name,'is_weekly_off',z.is_weekly_off,'published',z.published,'shift_blocks',z.shift_blocks)$new$);
 if olddef=newdef then raise exception 'Cannot install calendar shift label';end if;
 olddef=newdef;
 newdef=replace(olddef,$old$(ts at time zone 'Asia/Kolkata')::date<>d or ts>now() or ts<now()-make_interval(days=>o.edit_days) or coalesce(dir,'') not in ('in','out') then raise exception 'Choose an actual punch time within the permitted correction window'$old$,
 $new$ts>now() or ts<now()-make_interval(days=>o.edit_days) or coalesce(dir,'') not in ('in','out') or
    inlist_v2_private.member_attendance_duty_date(p_org,a.id,ts,dir) is distinct from d
    then raise exception 'Choose the actual punch time for this roster duty date (next day for overnight), within the permitted correction window'$new$);
 if olddef=newdef then raise exception 'Cannot install overnight correction validation';end if;
 execute newdef;

 olddef=pg_get_functiondef('public.inlist_v2_developer_attendance(uuid,text,jsonb)'::regprocedure);
 newdef=replace(olddef,$old$to_jsonb(x)||jsonb_build_object('version',md5(to_jsonb(x)::text)) order by x.punch_at desc,x.id) from (select * from public.inlist_v2_punches where org_id=p_org and member_id=m.id and punch_at>=ts and punch_at<te order by punch_at desc,id limit 1000)x$old$,
 $new$to_jsonb(x)||jsonb_build_object('version',md5(to_jsonb(x)::text),'work_date',inlist_v2_private.member_attendance_duty_date(x.org_id,x.member_id,x.punch_at,x.direction)) order by x.punch_at desc,x.id) from (select pp.* from public.inlist_v2_punches pp where pp.org_id=p_org and pp.member_id=m.id and pp.punch_at>=ts and pp.punch_at<te+interval '1 day' and inlist_v2_private.member_attendance_duty_date(pp.org_id,pp.member_id,pp.punch_at,pp.direction) between d and d2 order by pp.punch_at desc,pp.id limit 1000)x$new$);
 if olddef=newdef then raise exception 'Cannot install developer duty date filter';end if;
 execute newdef;
end $m$;

