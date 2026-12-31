-- V95: configurable duty windows, real clock-time coverage and optional weekly-off suggestions. Existing classic RPC unchanged.
create or replace function public.inlist_v2_smart_roster_coverage(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype;o public.inlist_v2_organizations%rowtype; cfg jsonb;
 bid uuid; dep text; des text; place text; d0 date; d1 date; dy date; dt date:=(now() at time zone 'Asia/Kolkata')::date;
 spec record; need int; covered int; remaining int; sa timestamptz; ea timestamptz; cand record;
 pool int; suggested int; max_minutes int; continuous_min int; slots jsonb:='[]'; proposed_off int:=0; missing_off int:=0; clock_gaps jsonb:='[]'; clock_start timestamptz; clock_end timestamptz; existing_blocks jsonb:='[]'; eligible jsonb:='[]'; off_date date; week_start date; total int:=0; plan jsonb:='[]'; coverage jsonb:='[]'; result jsonb; part record; saved int:=0; notices int:=0; batch_result jsonb;
begin
 if auth.uid() is null or inlist_v2_private.verified_email() is null then raise exception 'Verified sign in required';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=inlist_v2_private.verified_email() and enabled and not suspended and staff_trashed_at is null;
 if not found or a.role not in ('owner','incharge') or not inlist_v2_private.member_feature_allowed(a,'roster') or not inlist_v2_private.management_allowed(a,'roster') then raise exception 'Roster management permission required';end if;
 select * into o from public.inlist_v2_organizations where id=p_org and active and archived_at is null and suspended_at is null;
 if not found or not 'roster'=any(o.features) or not 'roster'=any(o.calendar_features) or not coalesce(inlist_v2_private.hr_extension_enabled(p_org,'smart_roster'),false) then raise exception 'Smart Roster is not enabled for this company';end if;
 if p_action not in ('preview','save') or p_action is null then raise exception 'Unknown Smart Roster action';end if;
 if p_action='save' then
  if p_data->'confirmed' is distinct from 'true'::jsonb then raise exception 'Review and confirm the exact preview';end if;
  perform pg_advisory_xact_lock(hashtextextended(p_org::text||':hr_extension_permissions',0));
  perform pg_advisory_xact_lock(hashtextextended(p_org::text||':roster-import',0));
  if not coalesce(inlist_v2_private.hr_extension_enabled(p_org,'smart_roster'),false) then raise exception 'Smart Roster is not enabled for this company';end if;
 end if;
 cfg=p_data->'config';bid=nullif(cfg->>'branch_id','')::uuid;dep=trim(coalesce(cfg->>'department',''));des=trim(coalesce(cfg->>'designation',''));place=trim(coalesce(cfg->>'place',''));
 d0=(cfg->>'from')::date;d1=(cfg->>'through')::date;
 if d0 is null or d1 is null or d0<dt+1 or d1<d0 or d1-d0>30 or d1>dt+366 then raise exception 'Choose 1–31 future duty dates, starting tomorrow or later';end if;
 if not exists(select 1 from public.inlist_v2_branches where id=bid and org_id=p_org) then raise exception 'Branch outside company';end if;
 if length(dep) not between 1 and 100 or length(des)>100 or length(place) not between 1 and 150 then raise exception 'Exact department and duty place required';end if;
 max_minutes=coalesce((cfg->>'max_minutes')::int,360);continuous_min=coalesce((cfg->>'continuous_min')::int,1);
 if max_minutes not between 60 and 720 or continuous_min not between 0 and 50 then raise exception 'Duty limit must be 60–720 minutes and continuous minimum 0–50';end if;
 for spec in select * from (values ('morning','morning','Morning'),('evening','evening','Evening'),('night','night','Night'),('night2','night','Night 2'),('general','general','General Shift')) q(key,typ,label) loop
  need=coalesce((cfg->>spec.key)::int,0);
  if need not between 0 and 50 then raise exception 'Each shift target must be 0–50 employees';end if;
  if need=0 then continue;end if;
  if coalesce(cfg->>(spec.key||'_start'),'') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or coalesce(cfg->>(spec.key||'_end'),'') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then raise exception 'Enter valid start and end times for each enabled shift';end if;
  sa=(d0+(cfg->>(spec.key||'_start'))::time) at time zone 'Asia/Kolkata';
  ea=(d0+(cfg->>(spec.key||'_end'))::time) at time zone 'Asia/Kolkata';
  if ea<sa then ea=ea+interval '1 day';end if;
  if ea<=sa or ea-sa>max_minutes*interval '1 minute' then raise exception 'An enabled shift exceeds the selected duty hours limit';end if;
  slots=slots||jsonb_build_array(jsonb_build_object('key',spec.key,'typ',spec.typ,'label',spec.label,'starts',cfg->>(spec.key||'_start'),'ends',cfg->>(spec.key||'_end'),'need',need));
  total=total+need*(d1-d0+1);
 end loop;
 if total not between 1 and 600 then raise exception 'Select at least one staffing slot and at most 600 per preview';end if;
 select count(*) into pool from public.inlist_v2_members m where m.org_id=p_org and m.enabled and not m.suspended and m.staff_trashed_at is null and m.role<>'owner' and m.branch_id=bid and lower(trim(coalesce(m.department,'')))=lower(dep) and (des='' or lower(trim(coalesce(m.designation,'')))=lower(des)) and inlist_v2_private.can_manage(a,m,'roster');
 if pool>100 then raise exception 'Select a narrower department/designation (maximum 100 eligible staff)';end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'name',m.name,'employee_code',m.employee_code) order by m.employee_code,m.id),'[]') into eligible
 from public.inlist_v2_members m where m.org_id=p_org and m.enabled and not m.suspended and m.staff_trashed_at is null and m.role<>'owner' and m.branch_id=bid and lower(trim(coalesce(m.department,'')))=lower(dep) and (des='' or lower(trim(coalesce(m.designation,'')))=lower(des)) and inlist_v2_private.can_manage(a,m,'roster');
 clock_start=d0::timestamp at time zone 'Asia/Kolkata';clock_end=(d1+1)::timestamp at time zone 'Asia/Kolkata';
 -- Count actual published matching place blocks, including the prior calendar day's overnight duty; never count draft rows.
 select coalesce(jsonb_agg(jsonb_build_object('member_id',r.member_id,'start_at',b->>'start_at','end_at',b->>'end_at') order by r.member_id,b->>'start_at',b->>'end_at'),'[]') into existing_blocks
 from public.inlist_v2_rosters r cross join lateral jsonb_array_elements(coalesce(r.shift_blocks,'[]')) b
 where r.org_id=p_org and r.work_date between d0-1 and d1 and r.published and not r.is_weekly_off
 and exists(select 1 from jsonb_array_elements(eligible) m where m->>'id'=r.member_id::text)
 and lower(trim(coalesce(b->>'place','')))=lower(place)
 and (b->>'end_at')::timestamptz>(b->>'start_at')::timestamptz
 and not exists(select 1 from public.inlist_v2_requests l where l.org_id=p_org and l.member_id=r.member_id and l.kind='leave' and l.status='approved' and not coalesce((l.details->>'earned_comp_off')::boolean,false) and l.start_date<=(((b->>'end_at')::timestamptz-interval '1 microsecond') at time zone 'Asia/Kolkata')::date and l.end_date>=((b->>'start_at')::timestamptz at time zone 'Asia/Kolkata')::date);

 for dy in select d0+i from generate_series(0,d1-d0) i loop
  for spec in select * from jsonb_to_recordset(slots) as q(key text,typ text,label text,starts time,ends time,need int) order by starts,key loop
   need=spec.need;
   sa=(dy+spec.starts) at time zone 'Asia/Kolkata';ea=(dy+spec.ends+case when spec.ends<spec.starts then interval '1 day' else interval '0 days' end) at time zone 'Asia/Kolkata';
   select count(distinct b->>'member_id') into covered from jsonb_array_elements(existing_blocks) b where (b->>'start_at')::timestamptz<=sa and (b->>'end_at')::timestamptz>=ea;
   remaining=greatest(need-covered,0);suggested=0;
   if remaining>0 then
    for cand in
     select m.id,m.name,m.employee_code,
       (select count(*) from public.inlist_v2_rosters r where r.org_id=p_org and r.member_id=m.id and not r.is_weekly_off and r.work_date between d0-6 and d1)
       +(select count(*) from jsonb_array_elements(plan) j where j->>'member_id'=m.id::text) load
     from public.inlist_v2_members m where m.org_id=p_org and m.enabled and not m.suspended and m.staff_trashed_at is null and m.role<>'owner' and m.branch_id=bid
     and lower(trim(coalesce(m.department,'')))=lower(dep) and (des='' or lower(trim(coalesce(m.designation,'')))=lower(des)) and inlist_v2_private.can_manage(a,m,'roster')
     and not exists(select 1 from public.inlist_v2_requests l where l.org_id=p_org and l.member_id=m.id and l.kind='leave' and l.status='approved' and not coalesce((l.details->>'earned_comp_off')::boolean,false) and l.start_date<=((ea-interval '1 microsecond') at time zone 'Asia/Kolkata')::date and l.end_date>=dy)
     and not exists(select 1 from public.inlist_v2_rosters r where r.org_id=p_org and r.member_id=m.id and (r.work_date=dy or (r.is_weekly_off and ea>(dy+1)::timestamp at time zone 'Asia/Kolkata' and r.work_date=dy+1) or (not r.is_weekly_off and r.work_date between dy-2 and dy+2 and r.start_at<ea+interval '11 hours' and r.end_at>sa-interval '11 hours')))
     and not exists(select 1 from jsonb_array_elements(plan) j where j->>'member_id'=m.id::text and ((j->>'date')::date=dy or ((j->>'start_at')::timestamptz<ea+interval '11 hours' and (j->>'end_at')::timestamptz>sa-interval '11 hours')))
     -- Reject a new duty that would form seven consecutive rostered duty dates (draft or published).
     and not exists(select 1 from generate_series(-6,0) i where not exists(
      select 1 from generate_series(0,6) k where dy+i+k<>dy
      and not exists(select 1 from public.inlist_v2_rosters r where r.org_id=p_org and r.member_id=m.id and r.work_date=dy+i+k and not r.is_weekly_off)
      and not exists(select 1 from jsonb_array_elements(plan) j where j->>'member_id'=m.id::text and (j->>'date')::date=dy+i+k)))
     -- An employee whose previous overnight duty spilled into today cannot have a full calendar-day WO today.
     -- Prefer assigning that employee to a sufficiently rested later shift, leaving full-day rest opportunities for others.
     order by (exists(select 1 from public.inlist_v2_rosters r where r.org_id=p_org and r.member_id=m.id and r.work_date=dy-1 and not r.is_weekly_off and r.end_at>(dy::timestamp at time zone 'Asia/Kolkata'))
      or exists(select 1 from jsonb_array_elements(plan) j where j->>'member_id'=m.id::text and (j->>'date')::date=dy-1 and (j->>'end_at')::timestamptz>(dy::timestamp at time zone 'Asia/Kolkata'))) desc,
     load,m.employee_code,m.id limit remaining
    loop
     plan=plan||jsonb_build_array(jsonb_build_object('member_id',cand.id,'employee_code',cand.employee_code,'name',cand.name,'date',dy,'start_at',sa,'end_at',ea,'shift',spec.label,'is_weekly_off',false,'shift_blocks',jsonb_build_array(jsonb_build_object('type',spec.typ,'place',place,'start_at',sa,'end_at',ea))));
     suggested=suggested+1;
    end loop;
   end if;
   coverage=coverage||jsonb_build_array(jsonb_build_object('date',dy,'shift',spec.label,'start_at',sa,'end_at',ea,'target',need,'existing',covered,'suggested',suggested,'gap',greatest(need-covered-suggested,0)));
  end loop;
 end loop;
 -- Weekly off: suggest at most one per complete Monday–Sunday week per scheduled employee, only a genuinely duty-free calendar day.
 -- Do not create WO for partial boundary weeks; do not override an existing row, a leave day or an overnight spill.
 if coalesce((cfg->>'weekly_off')::boolean,false) then
  for cand in select * from jsonb_to_recordset(eligible) as m(id uuid,name text,employee_code text) loop
   for week_start in select d0+i from generate_series(0,d1-d0) i where extract(isodow from d0+i)=1 and d0+i+6<=d1 loop
    if not exists(select 1 from jsonb_array_elements(plan) j where j->>'member_id'=cand.id::text and not (j->>'is_weekly_off')::boolean and (j->>'date')::date between week_start and week_start+6) then continue;end if;
    if exists(select 1 from public.inlist_v2_rosters r where r.org_id=p_org and r.member_id=cand.id and r.is_weekly_off and r.work_date between week_start and week_start+6) then continue;end if;
    off_date=null;
    select week_start+i into off_date from generate_series(0,6) i
     where not exists(select 1 from public.inlist_v2_rosters r where r.org_id=p_org and r.member_id=cand.id and (r.work_date=week_start+i or (not r.is_weekly_off and r.work_date between week_start+i-1 and week_start+i+1 and r.start_at<((week_start+i+1)::timestamp at time zone 'Asia/Kolkata') and r.end_at>((week_start+i)::timestamp at time zone 'Asia/Kolkata'))))
     and not exists(select 1 from jsonb_array_elements(plan) j where j->>'member_id'=cand.id::text and ((j->>'date')::date=week_start+i or ((j->>'start_at')::timestamptz<((week_start+i+1)::timestamp at time zone 'Asia/Kolkata') and (j->>'end_at')::timestamptz>((week_start+i)::timestamp at time zone 'Asia/Kolkata'))))
     and not exists(select 1 from public.inlist_v2_requests l where l.org_id=p_org and l.member_id=cand.id and l.kind='leave' and l.status='approved' and not coalesce((l.details->>'earned_comp_off')::boolean,false) and l.start_date<=week_start+i and l.end_date>=week_start+i)
     order by i limit 1;
    if off_date is null then missing_off=missing_off+1;continue;end if;
    if jsonb_array_length(plan)>=900 then raise exception 'Too many proposed rows; shorten date range';end if;
    plan=plan||jsonb_build_array(jsonb_build_object('member_id',cand.id,'employee_code',cand.employee_code,'name',cand.name,'date',off_date,'shift','Weekly Off','is_weekly_off',true,'shift_blocks','[]'::jsonb));
    proposed_off=proposed_off+1;
   end loop;
  end loop;
 end if;
 -- Exact time boundaries, including midnight and any custom shift start/end, rather than just slot counts.
 -- Minimum is optional for departments which do not operate 24 hours.
 if continuous_min>0 then
  with blocks as (
   select (b->>'member_id')::uuid mid,(b->>'start_at')::timestamptz st,(b->>'end_at')::timestamptz en from jsonb_array_elements(existing_blocks) b
   union all
   select (b->>'member_id')::uuid,(b->>'start_at')::timestamptz,(b->>'end_at')::timestamptz from jsonb_array_elements(plan) b where not (b->>'is_weekly_off')::boolean
  ), edges as (
   select (d0+i)::timestamp at time zone 'Asia/Kolkata' t from generate_series(0,d1-d0+1) i
   union select greatest(st,clock_start) from blocks where en>clock_start and st<clock_end
   union select least(en,clock_end) from blocks where en>clock_start and st<clock_end
  ), intervals as (select t st,lead(t) over(order by t) en from edges),
  cell as (select i.st,i.en,(select count(distinct b.mid) from blocks b where b.st<=i.st and b.en>=i.en) covered from intervals i where i.en>i.st)
  select coalesce(jsonb_agg(jsonb_build_object('start_at',cell.st,'end_at',cell.en,'covered',cell.covered,'target',continuous_min,'gap',continuous_min-cell.covered) order by cell.st),'[]') into clock_gaps from cell where cell.covered<continuous_min;
 end if;
 result=jsonb_build_object('plan',plan,'coverage',coverage,'eligible_staff',pool,'clock_gaps',clock_gaps,'continuous_min',continuous_min,'proposed_off',proposed_off,'missing_off',missing_off);
 if p_action='preview' then return result||jsonb_build_object('preview_hash',md5(result::text));end if;
 if p_data->>'preview_hash' is distinct from md5(result::text) then raise exception 'Roster, leave or staff changed; regenerate and review the suggestion';end if;
 if jsonb_array_length(plan)=0 then raise exception 'No new assignments to save';end if;
 if coalesce((p_data->>'published')::boolean,false) and (jsonb_array_length(clock_gaps)>0 or missing_off>0 or exists(select 1 from jsonb_array_elements(coverage) j where (j->>'gap')::int>0)) then raise exception 'Unresolved staffing or weekly-off gaps; save a draft for correction';end if;
 -- Atomic existing safe importer; no replacement, no writes until confirmed.
 -- At most six distinct members per importer call (6 * 31 = 186 rows).
 -- Whole transaction is atomic, and every employee appears in only one batch.
 for part in with members as (select member_id,(row_number() over(order by member_id)-1)/6 grp from (select distinct j->>'member_id' member_id from jsonb_array_elements(plan) j) mm)
  select m.grp,jsonb_agg(j order by j->>'member_id',j->>'date') rows from jsonb_array_elements(plan) j join members m on m.member_id=j->>'member_id' group by m.grp order by m.grp
 loop
  batch_result=public.inlist_v2_roster_import(p_org,'save',jsonb_build_object('rows',part.rows,'published',coalesce((p_data->>'published')::boolean,false),'replace_existing',false,'confirmed',true));
  saved=saved+(batch_result->>'saved')::int;notices=notices+coalesce((batch_result->>'notified')::int,0);
 end loop;
 return jsonb_build_object('saved',saved,'notified',notices,'published',coalesce((p_data->>'published')::boolean,false));
end $$;
revoke all on function public.inlist_v2_smart_roster_coverage(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_smart_roster_coverage(uuid,text,jsonb) to authenticated;
