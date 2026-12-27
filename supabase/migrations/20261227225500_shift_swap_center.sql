-- Independent, opt-in Developer + Owner shift swap gates. No actual roster or requests changed.
create table if not exists inlist_v2_private.swap_policy(
 org_id uuid primary key references public.inlist_v2_organizations(id) on delete cascade,
 developer_enabled boolean not null default false,owner_enabled boolean not null default false,
 developer_monthly_max int not null default 31 check(developer_monthly_max between 0 and 31),
 owner_monthly_limit int not null default 4 check(owner_monthly_limit between 0 and 31),
 developer_advance_max int not null default 31 check(developer_advance_max between 0 and 366),
 owner_advance_days int not null default 7 check(owner_advance_days between 0 and 366),
 updated_at timestamptz not null default now()
);
create table if not exists inlist_v2_private.swap_staff(
 org_id uuid not null,member_id uuid primary key references public.inlist_v2_members(id) on delete cascade,
 monthly_limit int check(monthly_limit between 0 and 31),locked boolean not null default false,updated_at timestamptz not null default now()
);
alter table inlist_v2_private.swap_policy enable row level security;
alter table inlist_v2_private.swap_staff enable row level security;
revoke all on inlist_v2_private.swap_policy,inlist_v2_private.swap_staff from public,anon,authenticated;
create index if not exists swap_usage_requester_idx on public.inlist_v2_requests(org_id,member_id,start_date) where kind='swap' and status not in ('rejected','cancelled');
create index if not exists swap_usage_partner_idx on public.inlist_v2_requests(org_id,(details->>'partner_id'),start_date) where kind='swap' and status not in ('rejected','cancelled');

create or replace function inlist_v2_private.swap_policy_summary(p_org uuid,p_member uuid,p_day date)
returns jsonb language sql stable set search_path='' as $$
 select jsonb_build_object('developer_enabled',coalesce(p.developer_enabled,false),'owner_enabled',coalesce(p.owner_enabled,false),
 'developer_monthly_max',coalesce(p.developer_monthly_max,31),'owner_monthly_limit',coalesce(p.owner_monthly_limit,4),
 'developer_advance_max',coalesce(p.developer_advance_max,31),'owner_advance_days',coalesce(p.owner_advance_days,7),
 'advance_days',least(coalesce(p.developer_advance_max,31),coalesce(p.owner_advance_days,7)),
 'limit',least(coalesce(p.developer_monthly_max,31),coalesce(s.monthly_limit,p.owner_monthly_limit,4)),'override',s.monthly_limit,'locked',coalesce(s.locked,false),
 'used',(select count(*) from public.inlist_v2_requests r where r.org_id=p_org and r.kind='swap' and r.status not in ('rejected','cancelled') and r.start_date>=date_trunc('month',p_day)::date and r.start_date<(date_trunc('month',p_day)+interval '1 month')::date and (r.member_id=p_member or r.details->>'partner_id'=p_member::text)),
 'updated_at',p.updated_at)
 from (select 1) x left join inlist_v2_private.swap_policy p on p.org_id=p_org
 left join inlist_v2_private.swap_staff s on s.org_id=p_org and s.member_id=p_member
$$;
create or replace function inlist_v2_private.swap_roster_json(r public.inlist_v2_rosters)
returns jsonb language sql stable set search_path='' as $$
 select jsonb_build_object('member_id',r.member_id,'date',r.work_date,'shift_name',r.shift_name,'start_at',r.start_at,'end_at',r.end_at,'shift_blocks',r.shift_blocks,'version',md5(to_jsonb(r)::text))
$$;
-- Verify active staff, published duty, date window, no started duty or recorded punches,
-- approved leave, and both participants' one-date and calendar-month usage.
create or replace function inlist_v2_private.swap_member_duty(p_org uuid,p_member uuid,p_day date,p_except uuid default null)
returns public.inlist_v2_rosters language plpgsql set search_path='' as $$
declare r public.inlist_v2_rosters%rowtype; b jsonb; used int; td date:=(now() at time zone 'Asia/Kolkata')::date;
begin
 b=inlist_v2_private.swap_policy_summary(p_org,p_member,p_day);
 if not coalesce((b->>'developer_enabled')::boolean,false) or not coalesce((b->>'owner_enabled')::boolean,false) then raise exception 'Shift swap is disabled by Developer or Owner';end if;
 if p_day is null or p_day<td or p_day>td+(b->>'advance_days')::int then raise exception 'Date outside allowed shift swap advance window';end if;
 if not exists(select from public.inlist_v2_members m join public.inlist_v2_organizations o on o.id=m.org_id where m.id=p_member and m.org_id=p_org and m.role<>'owner' and m.enabled and not m.suspended and m.branch_id is not null and o.active and o.archived_at is null and o.suspended_at is null and 'roster'=any(o.features) and inlist_v2_private.member_feature_allowed(m,'roster')) then raise exception 'Staff is not eligible for shift swap';end if;
 if exists(select from public.inlist_v2_requests z where z.org_id=p_org and z.kind='swap' and z.status not in ('rejected','cancelled') and z.id is distinct from p_except and z.start_date=p_day and (z.member_id=p_member or z.details->>'partner_id'=p_member::text)) then raise exception 'One active shift swap per duty date is allowed';end if;
 select count(*)::int into used from public.inlist_v2_requests z where z.org_id=p_org and z.kind='swap' and z.status not in ('rejected','cancelled') and z.id is distinct from p_except and z.start_date>=date_trunc('month',p_day)::date and z.start_date<(date_trunc('month',p_day)+interval '1 month')::date and (z.member_id=p_member or z.details->>'partner_id'=p_member::text);
 if used>=(b->>'limit')::int then raise exception 'Monthly shift swap limit reached';end if;
 select * into r from public.inlist_v2_rosters z where z.org_id=p_org and z.member_id=p_member and z.work_date=p_day and z.published and not z.is_weekly_off;
 if not found then raise exception 'Published duty roster required on this date';end if;
 if r.start_at<=clock_timestamp() then raise exception 'Swap must be submitted and approved before both duties start';end if;
 if exists(select from public.inlist_v2_requests z where z.org_id=p_org and z.member_id=p_member and z.kind='leave' and z.status='approved' and not coalesce((z.details->>'earned_comp_off')::boolean,false) and p_day between z.start_date and z.end_date) then raise exception 'Staff is on approved leave';end if;
 if exists(select from public.inlist_v2_punches z where z.org_id=p_org and z.member_id=p_member and z.punch_at>=r.start_at-interval '2 hours' and z.punch_at<=r.end_at+interval '2 hours') then raise exception 'Attendance is already recorded for this duty';end if;
 return r;
end $$;
create or replace function inlist_v2_private.swap_check_pair(p_org uuid,p_member uuid,p_partner uuid,p_day date,p_own_version text,p_partner_version text,p_except uuid default null,p_require_version boolean default false)
returns jsonb language plpgsql set search_path='' as $$
declare a public.inlist_v2_rosters%rowtype;b public.inlist_v2_rosters%rowtype;va text;vb text;
begin
 if p_member is null or p_partner is null or p_member=p_partner or not exists(select from public.inlist_v2_members m join public.inlist_v2_members n on n.org_id=m.org_id and n.branch_id=m.branch_id where m.org_id=p_org and m.id=p_member and n.id=p_partner) then raise exception 'Choose a colleague in the same branch';end if;
 -- Serializes both participants' reservations even for opposite-direction requests.
 perform pg_advisory_xact_lock(hashtextextended('shift-swap:'||p_org::text,0));
 a=inlist_v2_private.swap_member_duty(p_org,p_member,p_day,p_except);
 b=inlist_v2_private.swap_member_duty(p_org,p_partner,p_day,p_except);
 va=md5(to_jsonb(a)::text);vb=md5(to_jsonb(b)::text);
 if p_require_version and (p_own_version is null or p_partner_version is null) then raise exception 'Preview both staff duty schedules before submitting';end if;
 if (p_own_version is not null and va<>p_own_version) or (p_partner_version is not null and vb<>p_partner_version) then raise exception 'One roster changed. Cancel and create a fresh swap request.';end if;
 if a.start_at=b.start_at and a.end_at=b.end_at and a.shift_name=b.shift_name and a.shift_blocks is not distinct from b.shift_blocks then raise exception 'Both duties are identical';end if;
 return jsonb_build_object('own',inlist_v2_private.swap_roster_json(a),'partner',inlist_v2_private.swap_roster_json(b),'cutoff',least(a.start_at,b.start_at));
end $$;

create or replace function public.inlist_v2_shift_swap(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype;m public.inlist_v2_members%rowtype;o public.inlist_v2_organizations%rowtype;
 r public.inlist_v2_rosters%rowtype;partner public.inlist_v2_rosters%rowtype;cfg inlist_v2_private.swap_policy%rowtype;
 e text;dev boolean;manage boolean;d date;mid uuid;reason text;q text;after_code text;lim int;adv int;v_max int;v_advance int;v_enabled boolean;lock_flag boolean;lim_text text;rows jsonb:='[]';next_code text;seen_count int:=0;c record;res jsonb;td date:=(now() at time zone 'Asia/Kolkata')::date;
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;e=inlist_v2_private.verified_email();if e is null then raise exception 'Verified email required';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 select * into o from public.inlist_v2_organizations where id=p_org and active and archived_at is null and suspended_at is null;if not found then raise exception 'Organization unavailable';end if;
 dev=coalesce((p_data->>'developer')::boolean,false);
 if dev then
  if not (coalesce(inlist_v2_private.is_verified_developer(),false) or (coalesce(inlist_v2_private.regional_can(p_org,'roster'),false) and coalesce(inlist_v2_private.regional_can(p_org,'company_settings'),false))) then raise exception 'Developer shift swap access denied';end if;
 else
  select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=e and enabled and not suspended;
  if not found or not 'roster'=any(o.features) or not inlist_v2_private.member_feature_allowed(a,'roster') then raise exception 'Roster access denied';end if;
 end if;
 manage=dev or a.role='owner';
 if p_action in ('policy','policy_save','staff','staff_save') then
  if not manage then raise exception 'Owner or Developer required';end if;
  if p_action='policy' then return inlist_v2_private.swap_policy_summary(p_org,null,td);end if;
  if p_action='staff' then
   q=left(trim(coalesce(p_data->>'q','')),100);after_code=coalesce(p_data->>'after','');
   return (select jsonb_build_object('rows',coalesce(jsonb_agg(to_jsonb(x) order by x.employee_code),'[]'::jsonb),'next',case when count(*)=50 then max(x.employee_code) end) from
    (select t.id,t.employee_code,t.name,t.department,t.enabled,s.monthly_limit,coalesce(s.locked,false) locked,
     inlist_v2_private.swap_policy_summary(p_org,t.id,td)->>'limit' effective_limit
     from public.inlist_v2_members t left join inlist_v2_private.swap_staff s on s.org_id=t.org_id and s.member_id=t.id where t.org_id=p_org and t.role<>'owner' and t.employee_code>after_code and (q='' or t.employee_code ilike q||'%' or t.name ilike '%'||q||'%') order by t.employee_code limit 50)x);
  end if;
  reason=trim(coalesce(p_data->>'reason',''));if length(reason)<3 then raise exception 'Audit reason required';end if;
  perform pg_advisory_xact_lock(hashtextextended('shift-swap:'||p_org::text,0));
  select * into cfg from inlist_v2_private.swap_policy where org_id=p_org for update;
  if p_action='policy_save' then
   if p_data?'expected_updated_at' and nullif(p_data->>'expected_updated_at','')::timestamptz is distinct from cfg.updated_at then raise exception 'Policy changed; open again';end if;
   v_enabled=coalesce((p_data->>'enabled')::boolean,false);
   lim=coalesce((p_data->>'monthly_limit')::int,-1);adv=coalesce((p_data->>'advance_days')::int,-1);
   if lim not between 0 and 31 or adv not between 0 and 366 then raise exception 'Invalid monthly limit or advance days';end if;
   if dev then
    insert into inlist_v2_private.swap_policy(org_id,developer_enabled,developer_monthly_max,developer_advance_max) values(p_org,v_enabled,lim,adv)
     on conflict(org_id) do update set developer_enabled=excluded.developer_enabled,developer_monthly_max=excluded.developer_monthly_max,developer_advance_max=excluded.developer_advance_max,updated_at=now();
   else
    v_max=coalesce(cfg.developer_monthly_max,31);v_advance=coalesce(cfg.developer_advance_max,31);
    if v_enabled and not coalesce(cfg.developer_enabled,false) then raise exception 'Developer must enable Shift Swap first';end if;
    if lim>v_max or adv>v_advance then raise exception 'Owner limit exceeds Developer maximum';end if;
    insert into inlist_v2_private.swap_policy(org_id,owner_enabled,owner_monthly_limit,owner_advance_days) values(p_org,v_enabled,lim,adv)
     on conflict(org_id) do update set owner_enabled=excluded.owner_enabled,owner_monthly_limit=excluded.owner_monthly_limit,owner_advance_days=excluded.owner_advance_days,updated_at=now();
   end if;
   res=inlist_v2_private.swap_policy_summary(p_org,null,td);
   insert into public.inlist_v2_audit(org_id,actor,action,details) values(p_org,auth.uid(),'shift_swap_policy',jsonb_build_object('developer',dev,'reason',left(reason,1000),'before',to_jsonb(cfg),'after',res));return res;
  else
   mid=(p_data->>'member_id')::uuid;select * into m from public.inlist_v2_members where org_id=p_org and id=mid and role<>'owner';if not found then raise exception 'Unknown staff';end if;
   if not dev and exists(select from inlist_v2_private.swap_staff s where s.org_id=p_org and s.member_id=mid and s.locked) then raise exception 'Individual shift swap limit locked by Developer';end if;
   lim=nullif(p_data->>'monthly_limit','')::int;lock_flag=case when dev then coalesce((p_data->>'locked')::boolean,false) else false end;
   if lim is not null and (lim<0 or lim>coalesce(cfg.developer_monthly_max,31)) then raise exception 'Staff limit exceeds Developer maximum';end if;
   insert into inlist_v2_private.swap_staff(org_id,member_id,monthly_limit,locked) values(p_org,mid,lim,lock_flag)
    on conflict(member_id) do update set monthly_limit=excluded.monthly_limit,locked=excluded.locked,updated_at=now();
   insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'shift_swap_staff_limit',mid,jsonb_build_object('limit',lim,'locked',lock_flag,'reason',left(reason,1000)));return jsonb_build_object('ok',true);
  end if;
 end if;
 if dev or a.role='owner' then raise exception 'Staff account required to apply';end if;
 d=(p_data->>'date')::date;
 if p_action='status' then return inlist_v2_private.swap_policy_summary(p_org,a.id,coalesce(d,td));end if;
 if p_action='search' then
  r=inlist_v2_private.swap_member_duty(p_org,a.id,d,null);
  q=left(trim(coalesce(p_data->>'q','')),100);after_code=coalesce(p_data->>'after','');
  -- Bounded same-branch search; return only public duty details, never phones/emails.
  for c in select t.id,t.employee_code,t.name,t.department from public.inlist_v2_members t join public.inlist_v2_rosters z on z.org_id=t.org_id and z.member_id=t.id and z.work_date=d and z.published and not z.is_weekly_off and z.start_at>clock_timestamp()
  where t.org_id=p_org and t.id<>a.id and t.branch_id=a.branch_id and t.enabled and not t.suspended and t.role<>'owner' and t.employee_code>after_code and (q='' or t.employee_code ilike q||'%' or t.name ilike '%'||q||'%') order by t.employee_code limit 50 loop
   next_code=c.employee_code;seen_count=seen_count+1;
   begin
    partner=inlist_v2_private.swap_member_duty(p_org,c.id,d,null);
    if r.start_at=partner.start_at and r.end_at=partner.end_at and r.shift_name=partner.shift_name and r.shift_blocks is not distinct from partner.shift_blocks then continue;end if;
    rows=rows||jsonb_build_array(jsonb_build_object('id',c.id,'employee_code',c.employee_code,'name',c.name,'department',c.department,'duty',inlist_v2_private.swap_roster_json(partner)));
   exception when raise_exception then null;end;
  end loop;
  return jsonb_build_object('own',inlist_v2_private.swap_roster_json(r),'rows',rows,'next',case when seen_count=50 then next_code end,'policy',inlist_v2_private.swap_policy_summary(p_org,a.id,d));
 elsif p_action='preview' then
  mid=(p_data->>'partner_id')::uuid;return inlist_v2_private.swap_check_pair(p_org,a.id,mid,d,null,null,null,false);
 end if;
 raise exception 'Unknown swap action';
end $$;
revoke all on function inlist_v2_private.swap_policy_summary(uuid,uuid,date),inlist_v2_private.swap_roster_json(public.inlist_v2_rosters),inlist_v2_private.swap_member_duty(uuid,uuid,date,uuid),inlist_v2_private.swap_check_pair(uuid,uuid,uuid,date,text,text,uuid,boolean) from public,anon,authenticated;
revoke all on function public.inlist_v2_shift_swap(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_shift_swap(uuid,text,jsonb) to authenticated;

-- Keep the current approval hierarchy and peer acceptance flow. Revalidate the
-- policy, participant usage, duty start and preview version on every acceptance
-- and approval; lock both roster records before the final exchange.
do $patch$
declare src text;modified text;
begin
 src=pg_get_functiondef('public.inlist_v2_action(text,uuid,jsonb)'::regprocedure);
 modified=replace(src,$old$ if (p_data->>'partner_id')::uuid=a.id or not exists(select from public.inlist_v2_members where id=(p_data->>'partner_id')::uuid and org_id=p_org and enabled) then raise exception 'Select valid swap partner'; end if;
 if d is null or d2<>d then raise exception 'Choose a single roster date for swapping'; end if;
 if not exists(select from public.inlist_v2_members z where z.org_id=p_org and z.id=(p_data->>'partner_id')::uuid and z.branch_id=a.branch_id) then raise exception 'Swap partner must be in the same branch'; end if;
 if (select count(*) from public.inlist_v2_rosters z where z.org_id=p_org and z.work_date=d and z.member_id in(a.id,(p_data->>'partner_id')::uuid) and z.published and not z.is_weekly_off)<>2 then raise exception 'Both staff need a published roster on that date'; end if;
 detail=jsonb_build_object('partner_id',p_data->>'partner_id','partner_accepted',false);$old$,$new$ if d is null or d2 is distinct from d then raise exception 'Choose a single roster date for swapping';end if;
 calc=inlist_v2_private.swap_check_pair(p_org,a.id,(p_data->>'partner_id')::uuid,d,p_data->>'own_version',p_data->>'partner_version',null,true);
 detail=jsonb_build_object('partner_id',((p_data->>'partner_id')::uuid)::text,'partner_accepted',false,'own_version',calc#>>'{own,version}','partner_version',calc#>>'{partner,version}','own_roster',calc->'own','partner_roster',calc->'partner','cutoff',calc->'cutoff');$new$);
 if src=modified then raise exception 'Expected swap submission source missing';end if;
 src=modified;
 modified=replace(src,$old$ elsif st='partner_accept' and r.kind in ('swap','leave') and r.details->>'partner_id'=a.id::text then update public.inlist_v2_requests set details=jsonb_set(details,'{partner_accepted}','true'),updated_at=now() where id=r.id; return '{"ok":true}';$old$,$new$ elsif st='partner_accept' and r.kind in ('swap','leave') and r.details->>'partner_id'=a.id::text then
 if r.kind='swap' then perform inlist_v2_private.swap_check_pair(p_org,r.member_id,a.id,r.start_date,r.details->>'own_version',r.details->>'partner_version',r.id,false);end if;
 update public.inlist_v2_requests set details=jsonb_set(details,'{partner_accepted}','true'),updated_at=now() where id=r.id; return '{"ok":true}';$new$);
 if src=modified then raise exception 'Expected partner acceptance source missing';end if;
 src=modified;
 modified=replace(src,$old$ elsif st='approved' then
 if (r.kind='swap' or r.kind='leave'$old$,$new$ elsif st='approved' then
 if r.kind='swap' then perform inlist_v2_private.swap_check_pair(p_org,r.member_id,(r.details->>'partner_id')::uuid,r.start_date,r.details->>'own_version',r.details->>'partner_version',r.id,false);end if;
 if (r.kind='swap' or r.kind='leave'$new$);
 if src=modified then raise exception 'Expected approval source missing';end if;
 src=modified;
 modified=replace(src,$old$ perform 1 from public.inlist_v2_rosters z where z.org_id=p_org and z.work_date=r.start_date and z.member_id in(r.member_id,(r.details->>'partner_id')::uuid) order by z.id for update;
 select * into swap_a$old$,$new$ perform 1 from public.inlist_v2_rosters z where z.org_id=p_org and z.work_date=r.start_date and z.member_id in(r.member_id,(r.details->>'partner_id')::uuid) order by z.id for update;
 perform inlist_v2_private.swap_check_pair(p_org,r.member_id,(r.details->>'partner_id')::uuid,r.start_date,r.details->>'own_version',r.details->>'partner_version',r.id,false);
 select * into swap_a$new$);
 if src=modified then raise exception 'Expected final swap lock source missing';end if;
 execute modified;
 src=pg_get_functiondef('public.inlist_v2_snapshot(uuid)'::regprocedure);
 modified=replace(src,$old$result=jsonb_build_object('me',to_jsonb(a),'org',to_jsonb(o),$old$,$new$result=jsonb_build_object('me',to_jsonb(a),'org',to_jsonb(o),'swap_policy',inlist_v2_private.swap_policy_summary(p_org,a.id,(now() at time zone 'Asia/Kolkata')::date),$new$);
 if src=modified then raise exception 'Expected snapshot source missing';end if;
 execute modified;
end $patch$;
