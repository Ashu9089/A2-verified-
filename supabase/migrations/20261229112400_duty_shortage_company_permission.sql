-- V55: Independent Duty Shortage Alerts permission, initially ON to preserve existing behavior.
-- Existing roster, staff, attendance, payroll, biometric sync, and staffing rules are unchanged.
-- Backup already exports this permission column with to_jsonb.
alter table inlist_v2_private.hr_extension_permissions add column duty_shortage boolean not null default true;

create or replace function inlist_v2_private.hr_extension_enabled(p_org uuid,p_key text)
returns boolean language sql stable set search_path='' as $$
 select coalesce((select case p_key when 'recruitment' then p.recruitment
 when 'branch_transfer' then p.branch_transfer when 'employee_feedback' then p.employee_feedback
 when 'smart_roster' then p.smart_roster
 when 'staff_lifecycle' then coalesce(p.staff_lifecycle,true)
 when 'duty_shortage' then coalesce(p.duty_shortage,true) else false end
 from public.inlist_v2_organizations o
 left join inlist_v2_private.hr_extension_permissions p on p.org_id=o.id
 where o.id=p_org and o.active and o.archived_at is null and o.suspended_at is null),false)
$$;
revoke all on function inlist_v2_private.hr_extension_enabled(uuid,text) from public,anon,authenticated;
create or replace function public.inlist_v2_hr_extension_permissions(p_org uuid,p_action text default 'get',p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare o public.inlist_v2_organizations%rowtype;m public.inlist_v2_members%rowtype;
 p inlist_v2_private.hr_extension_permissions%rowtype;dev boolean; flags jsonb;why text;
begin
 if auth.uid() is null or inlist_v2_private.verified_email() is null then raise exception 'Verified sign in required';end if;
 dev=coalesce(inlist_v2_private.is_verified_developer(),false);
 select * into o from public.inlist_v2_organizations where id=p_org;
 if not found then raise exception 'Company unavailable';end if;
 if not dev then
  select * into m from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid()
   and email=inlist_v2_private.verified_email() and enabled and not suspended and staff_trashed_at is null;
  if not found or not o.active or o.archived_at is not null or o.suspended_at is not null then raise exception 'Company access denied';end if;
 end if;
 if p_action='set' then
  if not dev then raise exception 'Master Developer required';end if;
  if not o.active or o.archived_at is not null or o.suspended_at is not null then raise exception 'Activate company first';end if;
  perform pg_advisory_xact_lock(hashtextextended(p_org::text||':hr_extension_permissions',0));
 elsif p_action is distinct from 'get' then raise exception 'Unknown permissions action';end if;
 select * into p from inlist_v2_private.hr_extension_permissions where org_id=p_org;
 flags=jsonb_build_object('recruitment',coalesce(p.recruitment,false),'branch_transfer',coalesce(p.branch_transfer,false),
 'employee_feedback',coalesce(p.employee_feedback,false),'smart_roster',coalesce(p.smart_roster,false),'staff_lifecycle',coalesce(p.staff_lifecycle,true),'duty_shortage',coalesce(p.duty_shortage,true));
 if p_action='get' then return jsonb_build_object('flags',flags,'company',o.name,'master',dev);end if;
 why=trim(coalesce(p_data->>'reason',''));
 if length(why) not between 3 and 500 then raise exception 'Audit reason required';end if;
 if p_data->'expected' is distinct from flags then raise exception 'Permissions changed; reopen and review';end if;
 if jsonb_typeof(p_data->'flags') is distinct from 'object' or exists (
 select 1 from jsonb_object_keys(flags) k where jsonb_typeof(p_data->'flags'->k) is distinct from 'boolean'
 ) or (select count(*) from jsonb_object_keys(p_data->'flags'))<>6 then raise exception 'Invalid permission values';end if;
 if p_data->'flags'=flags then return jsonb_build_object('flags',flags,'company',o.name,'master',dev);end if;
 insert into inlist_v2_private.hr_extension_permissions(org_id,recruitment,branch_transfer,employee_feedback,smart_roster,staff_lifecycle,duty_shortage)
 values(p_org,(p_data->'flags'->>'recruitment')::boolean,(p_data->'flags'->>'branch_transfer')::boolean,
 (p_data->'flags'->>'employee_feedback')::boolean,(p_data->'flags'->>'smart_roster')::boolean,(p_data->'flags'->>'staff_lifecycle')::boolean,(p_data->'flags'->>'duty_shortage')::boolean)
 on conflict(org_id) do update set recruitment=excluded.recruitment,branch_transfer=excluded.branch_transfer,
 employee_feedback=excluded.employee_feedback,smart_roster=excluded.smart_roster,staff_lifecycle=excluded.staff_lifecycle,duty_shortage=excluded.duty_shortage,updated_at=now();
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details)
 values(p_org,auth.uid(),'developer:hr_extension_permissions',p_org,jsonb_build_object('old',flags,'new',p_data->'flags','reason',why));
 return jsonb_build_object('flags',p_data->'flags','company',o.name,'master',dev);
end $$;
revoke all on function public.inlist_v2_hr_extension_permissions(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_hr_extension_permissions(uuid,text,jsonb) to authenticated;

create or replace function public.inlist_v2_duty_shortage(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype;o public.inlist_v2_organizations%rowtype; v_rule_id uuid; bid uuid; mid uuid; dep text; place text; typ text; st time; en time; mn int; dt date:=(now() at time zone 'Asia/Kolkata')::date; t timestamptz:=now(); want_leave boolean; result jsonb; rules jsonb;
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=inlist_v2_private.verified_email() and enabled and not suspended;
 if not found or a.role not in ('owner','incharge') or not inlist_v2_private.management_allowed(a,'roster') then raise exception 'Roster management permission required';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 select * into o from public.inlist_v2_organizations where id=p_org and active and archived_at is null and suspended_at is null;
 if not found or not 'roster'=any(o.features) then raise exception 'Roster disabled';end if;
 -- Serialize against the Master Developer permission switch, preserving saved rules.
 perform pg_advisory_xact_lock_shared(hashtextextended(p_org::text||':hr_extension_permissions',0));
 if not inlist_v2_private.hr_extension_enabled(p_org,'duty_shortage') then raise exception 'Duty Shortage Alerts disabled by Developer';end if;
 if p_action='save' then
  if a.role<>'owner' then raise exception 'Company Owner required';end if;
  v_rule_id=nullif(p_data->>'id','')::uuid;bid=nullif(p_data->>'branch_id','')::uuid;mid=nullif(p_data->>'manager_id','')::uuid;dep=trim(coalesce(p_data->>'department',''));place=trim(coalesce(p_data->>'duty_place',''));typ=lower(trim(coalesce(p_data->>'shift_type','')));st=(p_data->>'start_time')::time;en=(p_data->>'end_time')::time;mn=(p_data->>'minimum')::int;
  if length(dep) not between 1 and 100 or length(place) not between 1 and 150 or typ not in ('morning','evening','night','general','other') or st is null or en is null or st=en or st>=time '24:00' or en>=time '24:00' or mn is null or mn not between 1 and 1000 then raise exception 'Enter valid department, place, shift, times and minimum';end if;
  if not exists(select 1 from public.inlist_v2_branches where id=bid and org_id=p_org) then raise exception 'Branch outside company';end if;
  if mid is not null and not exists(select 1 from public.inlist_v2_members where id=mid and org_id=p_org and role='incharge' and enabled and not suspended and branch_id=bid) then raise exception 'Choose an active Incharge in this branch';end if;
  perform 1 from public.inlist_v2_organizations where id=p_org for update;
  if exists(select 1 from inlist_v2_private.duty_shortage_rules where org_id=p_org and id is distinct from v_rule_id and branch_id=bid and lower(department)=lower(dep) and lower(duty_place)=lower(place) and shift_type=typ and start_time=st and end_time=en and manager_id is not distinct from mid) then raise exception 'This rule already exists; edit it instead';end if;
  if v_rule_id is null then
   if (select count(*) from inlist_v2_private.duty_shortage_rules where org_id=p_org)>=100 then raise exception 'Maximum 100 staffing rules';end if;
   insert into inlist_v2_private.duty_shortage_rules(org_id,branch_id,department,duty_place,shift_type,start_time,end_time,minimum,manager_id,enabled) values(p_org,bid,dep,place,typ,st,en,mn,mid,coalesce((p_data->>'enabled')::boolean,true)) returning id into v_rule_id;
  else
   update inlist_v2_private.duty_shortage_rules set branch_id=bid,department=dep,duty_place=place,shift_type=typ,start_time=st,end_time=en,minimum=mn,manager_id=mid,enabled=coalesce((p_data->>'enabled')::boolean,true),updated_at=now() where id=v_rule_id and org_id=p_org;
   if not found then raise exception 'Rule not found in company';end if;
  end if;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'staffing_rule_save',v_rule_id,jsonb_build_object('minimum',mn,'department',dep,'duty_place',place));
  return jsonb_build_object('ok',true,'id',v_rule_id);
 end if;
 if p_action is distinct from 'summary' then raise exception 'Unknown shortage action';end if;
 want_leave='leave'=any(o.features) and inlist_v2_private.management_allowed(a,'leave');
 select coalesce(jsonb_agg(to_jsonb(x) order by x.department,x.duty_place,x.shift_type),'[]') into rules from inlist_v2_private.duty_shortage_rules x where x.org_id=p_org and (a.role='owner' or (x.manager_id=a.id and x.enabled and x.branch_id=a.branch_id));
 with rr as materialized(select x.*,b.name branch_name,m.name manager_name from inlist_v2_private.duty_shortage_rules x join public.inlist_v2_branches b on b.id=x.branch_id and b.org_id=p_org left join public.inlist_v2_members m on m.id=x.manager_id and m.org_id=p_org where x.org_id=p_org and x.enabled and (a.role='owner' or (x.manager_id=a.id and x.branch_id=a.branch_id))),
 wins0 as (select rr.*,d.duty_date,((d.duty_date+rr.start_time) at time zone 'Asia/Kolkata') ws,((d.duty_date+rr.end_time+case when rr.end_time<rr.start_time then interval '1 day' else interval '0' end) at time zone 'Asia/Kolkata') we from rr cross join lateral (values(dt),(dt-1)) d(duty_date)),
 wins as materialized(select * from wins0 where duty_date=dt or (ws<=t and t<we)),
 blocks0 as (select w.id rid,w.duty_date,w.ws,w.we,m.id member_id,coalesce((b->>'start_at')::timestamptz,r.start_at) bs,coalesce((b->>'end_at')::timestamptz,r.end_at) be
  from wins w join public.inlist_v2_members m on m.org_id=p_org and m.enabled and not m.suspended and m.role<>'owner' and m.branch_id=w.branch_id and lower(trim(coalesce(m.department,'')))=lower(w.department) and (w.manager_id is null or (m.manager_id=w.manager_id and m.role not in ('owner','admin','hr'))) and (a.role='owner' or inlist_v2_private.can_manage(a,m,'roster'))
  join public.inlist_v2_rosters r on r.org_id=p_org and r.member_id=m.id and r.published and not r.is_weekly_off and r.work_date between w.duty_date-1 and w.duty_date+1
  cross join lateral jsonb_array_elements(case when jsonb_array_length(coalesce(r.shift_blocks,'[]'::jsonb))>0 then r.shift_blocks else jsonb_build_array(jsonb_build_object('place','Not specified','type',case when lower(r.shift_name) like 'morning%' then 'morning' when lower(r.shift_name) like 'evening%' then 'evening' when lower(r.shift_name) like 'night%' then 'night' when lower(r.shift_name) like 'general%' then 'general' else 'other' end)) end) b
  where lower(trim(coalesce(nullif(b->>'place',''),'Not specified')))=lower(w.duty_place) and lower(coalesce(b->>'type','other'))=w.shift_type and (not want_leave or not exists(select 1 from public.inlist_v2_requests l where l.org_id=p_org and l.member_id=m.id and l.kind='leave' and l.status='approved' and not coalesce((l.details->>'earned_comp_off')::boolean,false) and r.work_date between l.start_date and l.end_date))),
 blocks as materialized(select rid,duty_date,member_id,greatest(ws,bs) bs,least(we,be) be from blocks0 where bs<be and bs<we and be>ws),
 points as (select id rid,duty_date,ws pt from wins union select rid,duty_date,bs from blocks union select b.rid,b.duty_date,b.be from blocks b join wins w on w.id=b.rid and w.duty_date=b.duty_date where b.be<w.we),
 coverage as (select p.rid,p.duty_date,p.pt,count(distinct b.member_id) n from points p left join blocks b on b.rid=p.rid and b.duty_date=p.duty_date and b.bs<=p.pt and p.pt<b.be group by p.rid,p.duty_date,p.pt),
 min_cov as (select rid,duty_date,min(n) worst from coverage group by rid,duty_date)
 select coalesce(jsonb_agg(jsonb_build_object('id',w.id,'department',w.department,'duty_place',w.duty_place,'branch',w.branch_name,'team',w.manager_name,'shift_type',w.shift_type,'date',w.duty_date,'start_at',w.ws,'end_at',w.we,'minimum',w.minimum,'scheduled_min',c.worst,'shortage',greatest(w.minimum-c.worst,0),'active_now',w.ws<=t and t<w.we,'scheduled_now',case when w.ws<=t and t<w.we then (select count(distinct b.member_id) from blocks b where b.rid=w.id and b.duty_date=w.duty_date and b.bs<=t and t<b.be) end) order by w.ws,w.department,w.duty_place),'[]') into result from wins w join min_cov c on c.rid=w.id and c.duty_date=w.duty_date;
 return jsonb_build_object('rows',result,'rules',rules,'leave_adjusted',want_leave,'as_of',t,'owner',a.role='owner');
end $$;
revoke all on function public.inlist_v2_duty_shortage(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_duty_shortage(uuid,text,jsonb) to authenticated;
