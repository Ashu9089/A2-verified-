-- Scoped deterministic staffing suggestions; never replace existing roster.
create or replace function public.inlist_v2_smart_roster(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype;o public.inlist_v2_organizations%rowtype; cfg jsonb;
 bid uuid; dep text; des text; place text; d0 date; d1 date; dy date; dt date:=(now() at time zone 'Asia/Kolkata')::date;
 spec record; need int; covered int; remaining int; sa timestamptz; ea timestamptz; cand record;
 pool int; suggested int; total int:=0; plan jsonb:='[]'; coverage jsonb:='[]'; result jsonb; part record; saved int:=0; notices int:=0; batch_result jsonb;
begin
 if auth.uid() is null or inlist_v2_private.verified_email() is null then raise exception 'Verified sign in required';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=inlist_v2_private.verified_email() and enabled and not suspended and staff_trashed_at is null;
 if not found or a.role not in ('owner','incharge') or not inlist_v2_private.management_allowed(a,'roster') then raise exception 'Roster management permission required';end if;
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
 for spec in select * from (values ('morning'),('evening'),('night'),('general')) q(typ) loop
  need=coalesce((cfg->>spec.typ)::int,0);
  if need not between 0 and 50 then raise exception 'Each shift target must be 0–50 employees';end if;
  total=total+need*(d1-d0+1);
 end loop;
 if total not between 1 and 600 then raise exception 'Select at least one staffing slot and at most 600 per preview';end if;
 select count(*) into pool from public.inlist_v2_members m where m.org_id=p_org and m.enabled and not m.suspended and m.staff_trashed_at is null and m.role<>'owner' and m.branch_id=bid and lower(trim(coalesce(m.department,'')))=lower(dep) and (des='' or lower(trim(coalesce(m.designation,'')))=lower(des)) and inlist_v2_private.can_manage(a,m,'roster');
 if pool>500 then raise exception 'Select a narrower department/designation (maximum 500 eligible staff)';end if;
 for dy in select d0+i from generate_series(0,d1-d0) i loop
  for spec in select * from (values ('morning','Morning',time '08:00',time '14:00'),('general','General Shift',time '10:00',time '19:00'),('evening','Evening',time '14:00',time '20:00'),('night','Night',time '20:00',time '08:00')) q(typ,label,starts,ends) loop
   need=coalesce((cfg->>spec.typ)::int,0);if need=0 then continue;end if;
   sa=(dy+spec.starts) at time zone 'Asia/Kolkata';ea=(dy+spec.ends+case when spec.ends<spec.starts then interval '1 day' else interval '0 days' end) at time zone 'Asia/Kolkata';
   -- Exact published matching full-shift assignments only; don't count draft or infer physical coverage.
   select count(distinct m.id) into covered from public.inlist_v2_members m join public.inlist_v2_rosters r on r.org_id=p_org and r.member_id=m.id and r.work_date=dy and r.published and not r.is_weekly_off
   cross join lateral jsonb_array_elements(coalesce(r.shift_blocks,'[]'::jsonb)) b
   where m.org_id=p_org and m.enabled and not m.suspended and m.staff_trashed_at is null and m.role<>'owner' and m.branch_id=bid
     and lower(trim(coalesce(m.department,'')))=lower(dep) and (des='' or lower(trim(coalesce(m.designation,'')))=lower(des)) and inlist_v2_private.can_manage(a,m,'roster')
     and lower(trim(coalesce(b->>'place','')))=lower(place) and b->>'type'=spec.typ and (b->>'start_at')::timestamptz<=sa and (b->>'end_at')::timestamptz>=ea
     and not exists(select 1 from public.inlist_v2_requests l where l.org_id=p_org and l.member_id=m.id and l.kind='leave' and l.status='approved' and not coalesce((l.details->>'earned_comp_off')::boolean,false) and l.start_date<=(ea at time zone 'Asia/Kolkata')::date and l.end_date>=dy);
   remaining=greatest(need-covered,0);suggested=0;
   if remaining>0 then
    for cand in
     select m.id,m.name,m.employee_code,
       (select count(*) from public.inlist_v2_rosters r where r.org_id=p_org and r.member_id=m.id and not r.is_weekly_off and r.work_date between d0-6 and d1)
       +(select count(*) from jsonb_array_elements(plan) j where j->>'member_id'=m.id::text) load
     from public.inlist_v2_members m where m.org_id=p_org and m.enabled and not m.suspended and m.staff_trashed_at is null and m.role<>'owner' and m.branch_id=bid
     and lower(trim(coalesce(m.department,'')))=lower(dep) and (des='' or lower(trim(coalesce(m.designation,'')))=lower(des)) and inlist_v2_private.can_manage(a,m,'roster')
     and not exists(select 1 from public.inlist_v2_requests l where l.org_id=p_org and l.member_id=m.id and l.kind='leave' and l.status='approved' and not coalesce((l.details->>'earned_comp_off')::boolean,false) and l.start_date<=(ea at time zone 'Asia/Kolkata')::date and l.end_date>=dy)
     and not exists(select 1 from public.inlist_v2_rosters r where r.org_id=p_org and r.member_id=m.id and (r.work_date=dy or (r.is_weekly_off and spec.ends<spec.starts and r.work_date=dy+1) or (not r.is_weekly_off and r.work_date between dy-2 and dy+2 and r.start_at<ea+interval '11 hours' and r.end_at>sa-interval '11 hours')))
     and not exists(select 1 from jsonb_array_elements(plan) j where j->>'member_id'=m.id::text and ((j->>'date')::date=dy or ((j->>'start_at')::timestamptz<ea+interval '11 hours' and (j->>'end_at')::timestamptz>sa-interval '11 hours')))
     -- Reject a new duty that would form seven consecutive rostered duty dates (draft or published).
     and not exists(select 1 from generate_series(-6,0) i where not exists(
      select 1 from generate_series(0,6) k where dy+i+k<>dy
      and not exists(select 1 from public.inlist_v2_rosters r where r.org_id=p_org and r.member_id=m.id and r.work_date=dy+i+k and not r.is_weekly_off)
      and not exists(select 1 from jsonb_array_elements(plan) j where j->>'member_id'=m.id::text and (j->>'date')::date=dy+i+k)))
     order by load,m.employee_code,m.id limit remaining
    loop
     plan=plan||jsonb_build_array(jsonb_build_object('member_id',cand.id,'employee_code',cand.employee_code,'name',cand.name,'date',dy,'start_at',sa,'end_at',ea,'shift',spec.label,'is_weekly_off',false,'shift_blocks',jsonb_build_array(jsonb_build_object('type',spec.typ,'place',place,'start_at',sa,'end_at',ea))));
     suggested=suggested+1;
    end loop;
   end if;
   coverage=coverage||jsonb_build_array(jsonb_build_object('date',dy,'shift',spec.label,'target',need,'existing',covered,'suggested',suggested,'gap',greatest(need-covered-suggested,0)));
  end loop;
 end loop;
 result=jsonb_build_object('plan',plan,'coverage',coverage,'eligible_staff',pool);
 if p_action='preview' then return result||jsonb_build_object('preview_hash',md5(result::text));end if;
 if p_data->>'preview_hash' is distinct from md5(result::text) then raise exception 'Roster, leave or staff changed; regenerate and review the suggestion';end if;
 if jsonb_array_length(plan)=0 then raise exception 'No new assignments to save';end if;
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
revoke all on function public.inlist_v2_smart_roster(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_smart_roster(uuid,text,jsonb) to authenticated;
