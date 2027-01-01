-- V96: recognize credible biometric endpoints on a published weekly off.
-- Prospective duty dates only. No roster or raw punch is edited, and the
-- existing CO policy/unique credit key/verified-minute rules remain authoritative.
create or replace function inlist_v2_private.weekly_off_shift_kind(
 p_day date,p_in timestamptz,p_out timestamptz)
returns text language sql immutable set search_path='' as $$
 select case
   when p_in is null or p_out is null or p_out-p_in<interval '2 hours' then null
   when (p_in at time zone 'Asia/Kolkata')::date=p_day
    and (p_out at time zone 'Asia/Kolkata')::date=p_day
    and (p_in at time zone 'Asia/Kolkata')::time between time '06:00' and time '10:00'
    and (p_out at time zone 'Asia/Kolkata')::time between time '12:00' and time '16:00'
    then 'Morning'
   when (p_in at time zone 'Asia/Kolkata')::date=p_day
    and (p_out at time zone 'Asia/Kolkata')::date=p_day
    and (p_in at time zone 'Asia/Kolkata')::time between time '12:00' and time '16:00'
    and (p_out at time zone 'Asia/Kolkata')::time between time '18:00' and time '22:00'
    then 'Evening'
   when (p_in at time zone 'Asia/Kolkata')::date=p_day
    and (p_out at time zone 'Asia/Kolkata')::date=p_day+1
    and (p_in at time zone 'Asia/Kolkata')::time between time '18:00' and time '22:00'
    and (p_out at time zone 'Asia/Kolkata')::time between time '06:00' and time '10:00'
    then 'Night'
   else null end
$$;
revoke all on function inlist_v2_private.weekly_off_shift_kind(date,timestamptz,timestamptz) from public,anon,authenticated;

-- Both read-time engines must recognize exactly the same biometric WO evidence.
-- Apply guarded source transformations to preserve existing payroll-specific
-- GPS, QR, manual correction, previous-night and duplicate grouping behavior.
do $migration$
declare f regprocedure; src text; modified text;
begin
 foreach f in array array['inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean)'::regprocedure,
 'inlist_v2_private.effective_payroll_punches(uuid,uuid,date,date,boolean)'::regprocedure] loop
 src=pg_get_functiondef(f);
 modified=replace(src,$old$ ), mapped as ($old$,$new$ ), off_roster as materialized (
   select r.work_date from public.inlist_v2_rosters r
   where r.org_id=p_org and r.member_id=p_member and r.published and r.is_weekly_off
     and r.work_date between greatest(date '2027-01-01',p_from-1) and p_to+1
 ), base_mapped as ($new$);
 if modified=src then raise exception 'WO patch: mapped CTE not found'; end if; src=modified;
 modified=replace(src,$old$ ), seq as ($old$,$new$ ), off_nights as materialized (
   -- First map by real published shifts. Only an isolated, bounded night pair
   -- on a WO date may claim the following morning's isolated scan cluster.
   -- Avoid claiming a next-day scheduled arrival, ambiguous extra scans,
   -- non-biometric sources, or explicitly corrected scans.
   select w.work_date night_day, b.first_at morning_start,b.last_at morning_end
   from off_roster w
   cross join lateral (
     select min(x.punch_at) first_at,max(x.punch_at) last_at,
       bool_and(x.auto) auto,count(distinct x.direction)=1 uniform
     from base_mapped x where x.duty=w.work_date
   ) a
   cross join lateral (
     select min(x.punch_at) first_at,max(x.punch_at) last_at,
       bool_and(x.auto) auto,count(distinct x.direction)=1 uniform,min(x.direction) dir
     from base_mapped x where x.duty=w.work_date+1
       and x.dt=w.work_date+1 and (x.punch_at at time zone 'Asia/Kolkata')::time<time '12:00'
   ) b
   left join roster next_roster on next_roster.work_date=w.work_date+1
   where a.auto and a.uniform and b.auto and b.uniform
     and a.last_at-a.first_at<=interval '2 minutes'
     and b.last_at-b.first_at<=interval '2 minutes'
     and inlist_v2_private.weekly_off_shift_kind(w.work_date,a.first_at,b.last_at)='Night'
     and (next_roster.start_at is null or next_roster.start_at>b.last_at+interval '2 hours')
     and b.last_at<=now()
     and (b.dir='out' or not exists(
       select 1 from base_mapped x where x.duty=w.work_date+1 and x.punch_at>b.last_at+interval '2 minutes'))
     and not exists(
       select 1 from public.inlist_v2_punches px
       where px.org_id=p_org and px.member_id=p_member and px.source<>'biometric'
       and px.punch_at>=a.first_at and px.punch_at<=b.last_at)
 ), mapped as (
   select x.id,x.org_id,x.member_id,x.branch_id,x.punch_at,x.direction,x.source,
      x.lat,x.lng,x.external_id,x.created_at,x.dt,x.auto,x.verified_manual,
      coalesce(n.night_day,x.duty) duty
   from base_mapped x left join off_nights n
     on x.duty=n.night_day+1 and x.dt=n.night_day+1
     and x.punch_at between n.morning_start and n.morning_end
 ), seq as ($new$);
 if modified=src then raise exception 'WO patch: seq CTE not found'; end if; src=modified;
 modified=replace(src,$old$ ), base_chosen as ($old$,$new$ ), off_facts as (
   select f.*,case when w.work_date is not null and f.n=2
     and f.all_auto and not f.day_mixed
     and max(f.last_at-f.first_at) over(partition by f.duty)<=interval '2 minutes'
     and f.day_last<=now()
     and not exists(select 1 from public.inlist_v2_punches px
       where px.org_id=p_org and px.member_id=p_member and px.source<>'biometric'
       and px.punch_at between f.day_first and f.day_last)
     then inlist_v2_private.weekly_off_shift_kind(f.duty,f.day_first,f.day_last) end wo_kind
   from facts f left join off_roster w on w.work_date=f.duty
 ), base_chosen as ($new$);
 if modified=src then raise exception 'WO patch: base_chosen CTE not found'; end if; src=modified;
 modified=replace(src,$old$   from facts f
 ), previous_duty as ($old$,$new$   from off_facts f
 ), previous_duty as ($new$);
 if modified=src then raise exception 'WO patch: base source not found'; end if; src=modified;
 -- A preceding unresolved duty must not be silently converted into a new morning
 -- arrival. Keep normal device direction in this rare ambiguous case for review.
 modified=replace(src,$old$ ), chosen as (
   select f.*,
     case$old$,$new$ ), wo_guard as (
   select f.*, f.wo_kind is not null and not coalesce(
     f.wo_kind='Morning' and (f.day_first_dir<>'in' or f.day_last_dir<>'out')
     and pr.last_at is not null
     and f.day_first-pr.last_at between interval '0 seconds' and interval '24 hours'
     and (pr.base_dir='in' or not pr.scheduled and pr.n=1 and pr.day_first_dir='out'),
     false) wo_accepted
   from base_chosen f left join previous_duty pr on pr.duty=f.duty-1
 ), chosen as (
   select f.*,
     case
       when f.wo_accepted then case when f.k=1 then 'in' else 'out' end
       when f.wo_kind is not null then f.first_dir$new$);
 if modified=src then raise exception 'WO patch: chosen guard not found'; end if; src=modified;
 modified=replace(src,$old$   from base_chosen f left join previous_duty pr on pr.duty=f.duty-1
 ), selected as ($old$,$new$   from wo_guard f left join previous_duty pr on pr.duty=f.duty-1
 ), selected as ($new$);
 if modified=src then raise exception 'WO patch: chosen source not found'; end if; src=modified;
 modified=replace(src,$old$(not c.scheduled and c.effective_dir is distinct from c.first_dir)$old$,$new$(not c.scheduled and not c.wo_accepted and c.effective_dir is distinct from c.first_dir) or (c.wo_kind is not null and not c.wo_accepted)$new$);
 if modified=src then raise exception 'WO patch: review gate not found'; end if;
 execute modified;
 end loop;
end $migration$;
revoke all on function inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean) from public,anon,authenticated;
revoke all on function inlist_v2_private.effective_payroll_punches(uuid,uuid,date,date,boolean) from public,anon,authenticated;
