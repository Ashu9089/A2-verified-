-- V81: self-service correction choices from the same effective duty-date attendance.
-- No punch is manufactured, edited or approved by this preview.
create or replace function inlist_v2_private.missed_punch_choices(p_org uuid,p_member uuid,p_from date,p_to date,p_edit_days integer,p_except uuid default null)
returns jsonb language plpgsql stable set search_path='' as $$
declare
 td date:=(now() at time zone 'Asia/Kolkata')::date;
 earliest date:=((now()-make_interval(days=>p_edit_days)) at time zone 'Asia/Kolkata')::date;
 d date; r public.inlist_v2_rosters%rowtype; all_p jsonb; ps jsonb; p jsonb; result jsonb:='[]';
 pairs int; missing int; open_at timestamptz; leading_out timestamptz; last_missing_in timestamptz; first_in timestamptz; last_in timestamptz; last_out timestamptz; first_out timestamptz;
 at_time timestamptz; first_manual boolean; last_manual boolean; prior_out_manual boolean; scheduled boolean; single_duty boolean; off_day boolean; wanted text; suggested timestamptz; bound_at timestamptz; state text; n int;
begin
 if p_from is null or p_to is null or p_to<p_from or p_to-p_from>31 then raise exception 'Choose one month';end if;
 if p_to<earliest or p_from>td then return result;end if;
 p_from=greatest(p_from,earliest);p_to=least(p_to,td);
 select coalesce(jsonb_agg(to_jsonb(x) order by x.punch_at,x.id),'[]') into all_p from inlist_v2_private.effective_punches(p_org,p_member,p_from,p_to,false) x where x.punch_at<=now();
 for d in select g::date from generate_series(p_from::timestamp,p_to::timestamp,interval '1 day') g loop
   select * into r from public.inlist_v2_rosters z where z.org_id=p_org and z.member_id=p_member and z.work_date=d and z.published;
   off_day=coalesce(r.is_weekly_off,false) or exists(select 1 from public.inlist_v2_records z where z.org_id=p_org and z.kind='holiday' and z.data->>'date'=d::text);
   scheduled=r.id is not null and not off_day;
   single_duty=not scheduled or coalesce(jsonb_array_length(r.shift_blocks),0)<=1;
   select coalesce(jsonb_agg(x order by (x->>'punch_at')::timestamptz,x->>'id'),'[]') into ps from jsonb_array_elements(all_p) x where x->>'work_date'=d::text;
   pairs=0;missing=0;open_at=null;leading_out=null;last_missing_in=null;first_in=null;last_in=null;first_out=null;last_out=null;first_manual=false;last_manual=false;prior_out_manual=true;
   for p in select value from jsonb_array_elements(ps) loop
     at_time=(p->>'punch_at')::timestamptz;
     if p->>'direction'='in' then
       if first_in is null then first_in=at_time;first_manual=p->>'source'='manual';end if;
       last_in=at_time;
       if open_at is not null then missing=missing+1;last_missing_in=open_at;end if;
       open_at=at_time;
     elsif p->>'direction'='out' then
       if first_out is null then first_out=at_time;end if;
       last_out=at_time;last_manual=p->>'source'='manual';
       if first_in is null or at_time<=first_in then prior_out_manual=prior_out_manual and p->>'source'='manual';end if;
       if open_at is not null and at_time>open_at and at_time-open_at<=interval '36 hours' then pairs=pairs+1;open_at=null;
       else
         if open_at is not null then missing=missing+1;last_missing_in=open_at;open_at=null;end if;
         missing=missing+1;leading_out=at_time;
       end if;
     end if;
   end loop;
   if open_at is not null then missing=missing+1;last_missing_in=open_at;end if;
   -- Match the calendar's single-duty verified/manual endpoint display rule.
   if single_duty and (first_manual or last_manual) and first_in is not null and last_out>last_in and last_out-first_in<=interval '36 hours'
      and (first_out>first_in or (last_manual and prior_out_manual)) then pairs=greatest(pairs,1);missing=0;end if;
   if pairs>0 and missing=0 then continue;end if;
   if exists(select 1 from public.inlist_v2_requests z where z.org_id=p_org and z.member_id=p_member and z.kind='correction' and z.status not in ('rejected','cancelled') and z.id is distinct from p_except and z.start_date<=d and coalesce(z.end_date,z.start_date)>=d) then continue;end if;
   wanted=null;suggested=null;bound_at=null;n=jsonb_array_length(ps);state=case when n=0 then 'No punch' else 'Missed punch' end;
   if off_day then state=case when coalesce(r.is_weekly_off,false) then 'Weekly off' else 'Holiday' end;
   elsif scheduled and single_duty and missing=1 then
     if last_missing_in is not null and leading_out is null then wanted='out';suggested=r.end_at;bound_at=last_missing_in;
     elsif leading_out is not null and last_missing_in is null then wanted='in';suggested=r.start_at;bound_at=leading_out;end if;
   end if;
   -- Suggest roster times only when already elapsed, in the permitted window,
   -- and in the correct order. Staff can provide the actual time instead.
   if suggested is not null and (suggested>now() or suggested<now()-make_interval(days=>p_edit_days) or
      (wanted='in' and suggested>=bound_at) or (wanted='out' and suggested<=bound_at)) then suggested=null;end if;
   result=result||jsonb_build_array(jsonb_build_object('date',d,'label',state,'direction',wanted,'suggested_at',suggested,'bound_at',bound_at,'shift',case when scheduled then r.shift_name end,'overnight',scheduled and (r.end_at at time zone 'Asia/Kolkata')::date>d,'punches',coalesce((select jsonb_agg(jsonb_build_object('direction',x->>'direction','at',x->>'punch_at')) from jsonb_array_elements(ps) x),'[]')));
 end loop;
 return result;
end $$;
revoke all on function inlist_v2_private.missed_punch_choices(uuid,uuid,date,date,integer,uuid) from public,anon,authenticated;

-- Existing authenticated action entry point: all requests remain self-only.
-- Existing date/time, duplicate, role, approval and notification checks remain.
do $migration$
declare original text; changed text;
begin
 original=pg_get_functiondef('public.inlist_v2_action(text,uuid,jsonb)'::regprocedure);
 changed=replace(original,$old$if p_action='calendar_read' then$old$,$new$if p_action='missed_punch_choices' then
 if mid<>a.id or not 'attendance'=any(o.features) or not inlist_v2_private.member_feature_allowed(a,'attendance') then raise exception 'Attendance access denied';end if;
 if coalesce(p_data->>'month','') !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' then raise exception 'Invalid month';end if;
 d=(p_data->>'month'||'-01')::date;d2=(d+interval '1 month'-interval '1 day')::date;
 if d<date '2000-01-01' or d>date '2100-01-01' then raise exception 'Invalid month';end if;
 return jsonb_build_object('rows',inlist_v2_private.missed_punch_choices(p_org,a.id,d,d2,o.edit_days,null));
 elsif p_action='calendar_read' then$new$);
 if changed=original then raise exception 'Missing calendar action anchor';end if;original=changed;
 changed=replace(original,$old$then raise exception 'Choose the actual punch time for this roster duty date (next day for overnight), within the permitted correction window'; end if;
 end if;$old$,$new$then raise exception 'Choose the actual punch time for this roster duty date (next day for overnight), within the permitted correction window'; end if;
  calc=inlist_v2_private.missed_punch_choices(p_org,a.id,d,d,o.edit_days,null)->0;
  if calc is null then raise exception 'Date is complete, already requested or outside the correction window';end if;
  if calc->>'direction' is not null and dir<>calc->>'direction' then raise exception 'Select the missing punch direction';end if;
  if calc->>'bound_at' is not null and ((dir='in' and ts>=(calc->>'bound_at')::timestamptz) or (dir='out' and ts<=(calc->>'bound_at')::timestamptz)) then raise exception 'Enter actual time in the correct order';end if;
 end if;$new$);
 if changed=original then raise exception 'Missing correction validation anchor';end if;original=changed;
 changed=replace(original,$old$then raise exception 'Correction outside allowed window or invalid'; end if;
 insert into public.inlist_v2_punches$old$,$new$then raise exception 'Correction outside allowed window or invalid'; end if;
 calc=inlist_v2_private.missed_punch_choices(p_org,r.member_id,r.start_date,r.start_date,o.edit_days,r.id)->0;
 if calc is null then raise exception 'Attendance is now complete or correction date no longer eligible';end if;
 if calc->>'direction' is not null and dir<>calc->>'direction' then raise exception 'Missing punch direction changed; reject and reapply';end if;
 if calc->>'bound_at' is not null and ((dir='in' and ts>=(calc->>'bound_at')::timestamptz) or (dir='out' and ts<=(calc->>'bound_at')::timestamptz)) then raise exception 'Requested time no longer matches recorded attendance';end if;
 insert into public.inlist_v2_punches$new$);
 if changed=original then raise exception 'Missing correction approval anchor';end if;
 execute changed;
end $migration$;
