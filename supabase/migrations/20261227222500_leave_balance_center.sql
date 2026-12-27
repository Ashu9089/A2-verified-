-- Opt-in leave entitlements. No existing policy, leave, payroll or punch data is rewritten.
create table if not exists inlist_v2_private.leave_policy(
 org_id uuid primary key references public.inlist_v2_organizations(id) on delete cascade,
 enabled boolean not null default false, owner_edit boolean not null default true,
 effective_on date not null default ((now() at time zone 'Asia/Kolkata')::date),
 rules_on date not null default ((now() at time zone 'Asia/Kolkata')::date), co_on date not null default ((now() at time zone 'Asia/Kolkata')::date), lapse_on date not null default ((now() at time zone 'Asia/Kolkata')::date),
 rules jsonb not null default '[]', co_automatic boolean not null default false,
 co_min_minutes int not null default 360 check(co_min_minutes between 1 and 1440),
 co_lapse_days int not null default 0 check(co_lapse_days between 0 and 31),
 co_grace_months int not null default 1 check(co_grace_months between 1 and 12),
 unpaid_when_empty boolean not null default false, updated_at timestamptz not null default now()
);
create table if not exists inlist_v2_private.leave_staff(
 org_id uuid not null, member_id uuid primary key references public.inlist_v2_members(id) on delete cascade,
 joining_date date, checked_at timestamptz
);
create table if not exists inlist_v2_private.leave_operations(
 org_id uuid not null,member_id uuid not null references public.inlist_v2_members(id) on delete cascade,op_id uuid not null,
 action text not null,created_at timestamptz not null default now(), primary key(member_id,op_id)
);
alter table inlist_v2_private.leave_operations enable row level security;
revoke all on inlist_v2_private.leave_operations from public,anon,authenticated;
create table if not exists inlist_v2_private.leave_manager_permission(
 org_id uuid not null,member_id uuid primary key references public.inlist_v2_members(id) on delete cascade,
 enabled boolean not null default false,updated_at timestamptz not null default now()
);
alter table inlist_v2_private.leave_manager_permission enable row level security;
revoke all on inlist_v2_private.leave_manager_permission from public,anon,authenticated;
create table if not exists inlist_v2_private.leave_lots(
 id uuid primary key default gen_random_uuid(),org_id uuid not null,member_id uuid not null references public.inlist_v2_members(id) on delete cascade,
 leave_type text not null check(leave_type in ('CL','PL','OL','CO Leave','Sick Leave','Other')),
 credit_key text not null, earned_on date not null, expires_on date, amount int not null check(amount between 1 and 366),
 deducted int not null default 0 check(deducted>=0 and deducted<=amount), source text not null check(source in ('rule','manual','biometric')),
 reason text, created_at timestamptz not null default now(),unique(member_id,credit_key)
);
create index if not exists leave_lots_member_type_idx on inlist_v2_private.leave_lots(org_id,member_id,leave_type,earned_on);
create table if not exists inlist_v2_private.leave_use(
 id bigint generated always as identity primary key,lot_id uuid not null references inlist_v2_private.leave_lots(id) on delete cascade,
 request_id uuid not null references public.inlist_v2_requests(id) on delete cascade,
 duty_date date not null,released_at timestamptz,created_at timestamptz not null default now()
);
create index if not exists leave_use_lot_active_idx on inlist_v2_private.leave_use(lot_id) where released_at is null;
create index if not exists leave_use_request_active_idx on inlist_v2_private.leave_use(request_id) where released_at is null;
create unique index if not exists leave_use_active_day_idx on inlist_v2_private.leave_use(request_id,duty_date) where released_at is null;
create table if not exists inlist_v2_private.leave_lapse(
 org_id uuid not null,member_id uuid not null references public.inlist_v2_members(id) on delete cascade,period date not null,
 amount int not null,created_at timestamptz not null default now(),primary key(member_id,period)
);
alter table inlist_v2_private.leave_policy enable row level security;
alter table inlist_v2_private.leave_staff enable row level security;
alter table inlist_v2_private.leave_lots enable row level security;
alter table inlist_v2_private.leave_use enable row level security;
alter table inlist_v2_private.leave_lapse enable row level security;
revoke all on inlist_v2_private.leave_policy,inlist_v2_private.leave_staff,inlist_v2_private.leave_lots,inlist_v2_private.leave_use,inlist_v2_private.leave_lapse from public,anon,authenticated;

create or replace function inlist_v2_private.leave_lock(p_member uuid) returns void language sql set search_path='' as $$
 select pg_advisory_xact_lock(hashtextextended('leave-balance:'||p_member::text,0))
$$;
create or replace function inlist_v2_private.leave_type(p_type text) returns text language sql immutable set search_path='' as $$
 select case p_type when 'CO' then 'CO Leave' when 'LOP' then 'Unpaid Leave' else p_type end
$$;
create or replace function inlist_v2_private.leave_lot_free(p_id uuid) returns int language sql stable set search_path='' as $$
 select l.amount-l.deducted-(select count(*)::int from inlist_v2_private.leave_use u where u.lot_id=l.id and u.released_at is null) from inlist_v2_private.leave_lots l where l.id=p_id
$$;
create or replace function inlist_v2_private.leave_day_chargeable(p_org uuid,p_member uuid,p_day date) returns boolean language sql stable set search_path='' as $$
 select not exists(select from public.inlist_v2_rosters r where r.org_id=p_org and r.member_id=p_member and r.work_date=p_day and r.published and r.is_weekly_off)
 and not exists(select from public.inlist_v2_records r where r.org_id=p_org and r.kind='holiday' and r.data->>'date'=p_day::text)
$$;
-- Only chronological, complete effective machine pairs count; ambiguous scans and GPS/manual-only do not earn CO.
create or replace function inlist_v2_private.leave_co_minutes(p_org uuid,p_member uuid,p_from date,p_to date)
returns table(work_day date,minutes int) language sql stable set search_path='' as $$
 with p as (select ep.*,lead(direction) over w nd,lead(punch_at) over w nt,lag(direction) over w pd,lag(punch_at) over w pt
 from inlist_v2_private.effective_punches(p_org,p_member,p_from,p_to,true) ep window w as(partition by work_date order by punch_at,id)),
 good as (select p.work_date, floor(sum(extract(epoch from nt-punch_at)) filter(where direction='in' and nd='out' and nt>punch_at)/60)::int mins
 from p group by p.work_date having count(*)>=2 and bool_and(source='biometric' and not needs_review)
 and bool_and(coalesce(case when direction='in' then nd='out' and nt>punch_at and nt<=now() and nt-punch_at<=interval '36 hours' when direction='out' then pd='in' and punch_at>pt and punch_at-pt<=interval '36 hours' else false end,false)))
 select g.work_date,g.mins from good g where g.mins>0 and not inlist_v2_private.leave_day_chargeable(p_org,p_member,g.work_date)
$$;

-- Reconciliation is idempotent, restricted to policy activation onwards. Existing grants survive policy edits.
create or replace function inlist_v2_private.leave_reconcile(p_org uuid,p_member uuid,p_today date default ((now() at time zone 'Asia/Kolkata')::date))
returns void language plpgsql security definer set search_path='' as $$
declare cfg inlist_v2_private.leave_policy%rowtype; joined date; cadence text; bucket date; period_end date; due date; t text; rule jsonb;
 l record; c record; available int; want int; used int; lapse_total int; first_period date; cutoff date;
begin
 perform inlist_v2_private.leave_lock(p_member);
 select * into cfg from inlist_v2_private.leave_policy where org_id=p_org and enabled;
 if not found or cfg.effective_on>p_today then return;end if;
 if not exists(select from public.inlist_v2_members m where m.org_id=p_org and m.id=p_member and m.enabled and not m.suspended and m.role<>'owner') then return;end if;
 select joining_date into joined from inlist_v2_private.leave_staff where org_id=p_org and member_id=p_member;
 if joined is not null then
  foreach cadence in array array['monthly','yearly'] loop
   first_period=case when cadence='monthly' then date_trunc('month',cfg.rules_on)::date else date_trunc('year',cfg.rules_on)::date end;
   for bucket in select x::date from generate_series(first_period::timestamp,p_today::timestamp,case when cadence='monthly' then interval '1 month' else interval '1 year' end)x loop
    period_end=(bucket+case when cadence='monthly' then interval '1 month' else interval '1 year' end)::date;
    for t in select distinct x->>'type' from jsonb_array_elements(cfg.rules)x where x->>'cadence'=cadence loop
     -- Credit once for the bucket at first qualifying date, using highest eligible tier then.
     select min(greatest(bucket,cfg.rules_on,joined+(make_interval(months=>(x->>'months')::int))))::date into due
     from jsonb_array_elements(cfg.rules)x where x->>'type'=t and x->>'cadence'=cadence;
     if due is null or due>=period_end or due>p_today then continue;end if;
     select x into rule from jsonb_array_elements(cfg.rules)x where x->>'type'=t and x->>'cadence'=cadence
      and (joined+make_interval(months=>(x->>'months')::int))::date<=due order by (x->>'months')::int desc limit 1;
     if not found then continue;end if;
     insert into inlist_v2_private.leave_lots(org_id,member_id,leave_type,credit_key,earned_on,expires_on,amount,source,reason)
     values(p_org,p_member,t,'rule:'||t||':'||cadence||':'||bucket,due,case when not coalesce((rule->>'carry')::boolean,true) then period_end end,(rule->>'days')::int,'rule','Tenure-based '||cadence||' entitlement') on conflict(member_id,credit_key) do nothing;
    end loop;
   end loop;
  end loop;
 end if;
 if cfg.co_automatic then
  for c in select * from inlist_v2_private.leave_co_minutes(p_org,p_member,greatest(cfg.co_on,p_today-62),p_today) where minutes>=cfg.co_min_minutes loop
   insert into inlist_v2_private.leave_lots(org_id,member_id,leave_type,credit_key,earned_on,amount,source,reason)
   values(p_org,p_member,'CO Leave','co:'||c.work_day,c.work_day,1,'biometric','Verified off / holiday duty: '||c.minutes||' minutes') on conflict(member_id,credit_key) do nothing;
  end loop;
 end if;
 -- Complete-month CO lapse, at most the configured number of unused old credits, only if no approved CO was taken that month.
 if cfg.co_lapse_days>0 then
  for bucket in select x::date from generate_series(date_trunc('month',cfg.lapse_on)::timestamp,(date_trunc('month',p_today)-interval '1 month')::timestamp,interval '1 month')x loop
   if exists(select from inlist_v2_private.leave_lapse e where e.member_id=p_member and e.period=bucket) then continue;end if;
   period_end=(bucket+interval '1 month')::date;
   cutoff=(bucket+interval '1 month'-make_interval(months=>cfg.co_grace_months))::date;
   want=cfg.co_lapse_days;lapse_total=0;
   if not exists(select from public.inlist_v2_requests r where r.org_id=p_org and r.member_id=p_member and r.kind='leave' and r.status='approved' and inlist_v2_private.leave_type(r.details->>'leave_type')='CO Leave' and not coalesce((r.details->>'earned_comp_off')::boolean,false) and r.start_date<period_end and r.end_date>=bucket) then
    for l in select id from inlist_v2_private.leave_lots where org_id=p_org and member_id=p_member and leave_type='CO Leave' and earned_on<cutoff order by earned_on,id loop
     available=greatest(0,inlist_v2_private.leave_lot_free(l.id));used=least(want,available);
     if used>0 then update inlist_v2_private.leave_lots set deducted=deducted+used where id=l.id;lapse_total=lapse_total+used;want=want-used;end if;
     exit when want=0;
    end loop;
   end if;
   insert into inlist_v2_private.leave_lapse(org_id,member_id,period,amount) values(p_org,p_member,bucket,lapse_total) on conflict do nothing;
  end loop;
 end if;
 insert into inlist_v2_private.leave_staff(org_id,member_id,checked_at) values(p_org,p_member,now()) on conflict(member_id) do update set checked_at=excluded.checked_at;
end $$;

create or replace function inlist_v2_private.leave_balance(p_org uuid,p_member uuid,p_for date)
returns jsonb language sql stable set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('type',t.typ,'credited',coalesce(v.credited,0),'reserved',coalesce(v.reserved,0),'deducted',coalesce(v.deducted,0),
 'available',coalesce(v.available,0),'expired',coalesce(v.expired,0)) order by t.pos),'[]'::jsonb)
 from unnest(array['CL','PL','OL','CO Leave','Sick Leave','Other']) with ordinality t(typ,pos)
 left join lateral(select sum(l.amount) credited,sum(l.deducted) deducted,
 sum(l.amount-l.deducted-inlist_v2_private.leave_lot_free(l.id)) reserved,
 sum(greatest(0,inlist_v2_private.leave_lot_free(l.id))) filter(where l.earned_on<=(now() at time zone 'Asia/Kolkata')::date and (l.expires_on is null or p_for<l.expires_on)) available,
 sum(greatest(0,inlist_v2_private.leave_lot_free(l.id))) filter(where l.expires_on is not null and p_for>=l.expires_on) expired
 from inlist_v2_private.leave_lots l where l.org_id=p_org and l.member_id=p_member and l.leave_type=t.typ)v on true
$$;

-- A pending request reserves each chargeable duty date. Rejection/cancellation releases unused credit.
-- A direct API caller cannot bypass the checks or mark Other leave paid by providing a client flag.
create or replace function inlist_v2_private.leave_reserve(p_request public.inlist_v2_requests)
returns void language plpgsql security definer set search_path='' as $$
declare cfg inlist_v2_private.leave_policy%rowtype; typ text; d date; lot uuid; cnt int:=0; today_date date:=(now() at time zone 'Asia/Kolkata')::date;
begin
 perform inlist_v2_private.leave_lock(p_request.member_id);
 perform inlist_v2_private.leave_reconcile(p_request.org_id,p_request.member_id,today_date);
 select * into cfg from inlist_v2_private.leave_policy where org_id=p_request.org_id;
 typ=inlist_v2_private.leave_type(p_request.details->>'leave_type');
 if typ is null or typ not in ('CL','PL','OL','CO Leave','Sick Leave','Other','Unpaid Leave') then raise exception 'Select an available leave type';end if;
 if p_request.end_date<p_request.start_date or p_request.end_date-p_request.start_date>366 then raise exception 'Invalid leave dates';end if;
 for d in select p_request.start_date+i from generate_series(0,p_request.end_date-p_request.start_date)i loop
  if not inlist_v2_private.leave_day_chargeable(p_request.org_id,p_request.member_id,d) then continue;end if;
  cnt=cnt+1;
  if typ='Unpaid Leave' then
   if coalesce(cfg.unpaid_when_empty,false) and exists(select from inlist_v2_private.leave_lots l where l.org_id=p_request.org_id and l.member_id=p_request.member_id and l.earned_on<=today_date and (l.expires_on is null or d<l.expires_on) and inlist_v2_private.leave_lot_free(l.id)>0) then
    raise exception 'Paid leave balance is available. Use available CL, PL, OL, CO or other paid leave before unpaid leave.';
   end if;
  else
   if exists(select from inlist_v2_private.leave_use u where u.request_id=p_request.id and u.duty_date=d and u.released_at is null)then continue;end if;
   select id into lot from inlist_v2_private.leave_lots l where org_id=p_request.org_id and member_id=p_request.member_id and leave_type=typ
    and earned_on<=today_date and (expires_on is null or d<expires_on) and inlist_v2_private.leave_lot_free(id)>0
    order by expires_on nulls last,earned_on,id limit 1;
   if not found then raise exception 'Insufficient % balance for selected duty dates',typ;end if;
   insert into inlist_v2_private.leave_use(lot_id,request_id,duty_date) values(lot,p_request.id,d);
  end if;
 end loop;
 if cnt=0 then raise exception 'Selected dates are already weekly offs or holidays; no leave required';end if;
end $$;

create or replace function inlist_v2_private.leave_mark_managed() returns trigger language plpgsql security definer set search_path='' as $$
declare enabled boolean;
begin
 if new.kind<>'leave' and (tg_op='INSERT' or old.kind<>'leave') then return new;end if;
 if tg_op='INSERT' then
  new.details=coalesce(new.details,'{}')-'balance_managed';
  select p.enabled and p.effective_on<=(now() at time zone 'Asia/Kolkata')::date into enabled from inlist_v2_private.leave_policy p where p.org_id=new.org_id;
  if coalesce(enabled,false) then
   if coalesce((new.details->>'earned_comp_off')::boolean,false) then raise exception 'CO is credited automatically from verified duty records';end if;
   new.details=new.details||jsonb_build_object('balance_managed',true,'leave_type',inlist_v2_private.leave_type(new.details->>'leave_type'));
  end if;
 elsif coalesce((old.details->>'balance_managed')::boolean,false) then
  if new.org_id<>old.org_id or new.member_id<>old.member_id or new.start_date<>old.start_date or new.end_date<>old.end_date or new.details->>'leave_type' is distinct from old.details->>'leave_type' or new.kind<>old.kind then raise exception 'Cancel managed leave and create a new request to change its dates or type';end if;
  new.details=new.details||jsonb_build_object('balance_managed',true);
 else
  new.details=coalesce(new.details,'{}')-'balance_managed';
 end if;
 return new;
end $$;
create or replace function inlist_v2_private.leave_apply_balance() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.kind<>'leave' or not coalesce((new.details->>'balance_managed')::boolean,false) then return new;end if;
 if tg_op='INSERT' then
  if new.status in ('pending','manager_approved','approved') then perform inlist_v2_private.leave_reserve(new);end if;
 elsif new.status is distinct from old.status then
  perform inlist_v2_private.leave_lock(new.member_id);
  if new.status in ('rejected','cancelled') then
   update inlist_v2_private.leave_use set released_at=now() where request_id=new.id and released_at is null;
  elsif old.status in ('rejected','cancelled') and new.status in ('pending','manager_approved','approved') then perform inlist_v2_private.leave_reserve(new);
  elsif new.status='approved' and inlist_v2_private.leave_type(new.details->>'leave_type')<>'Unpaid Leave' then
   update inlist_v2_private.leave_use set released_at=now() where request_id=new.id and released_at is null and not inlist_v2_private.leave_day_chargeable(new.org_id,new.member_id,duty_date);
   perform inlist_v2_private.leave_reserve(new);
  end if;
 end if;
 return new;
end $$;
create trigger inlist_v2_leave_mark_managed before insert or update on public.inlist_v2_requests for each row execute function inlist_v2_private.leave_mark_managed();
create trigger inlist_v2_leave_apply_balance after insert or update of status on public.inlist_v2_requests for each row execute function inlist_v2_private.leave_apply_balance();

create or replace function public.inlist_v2_leave_center(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype; m public.inlist_v2_members%rowtype; o public.inlist_v2_organizations%rowtype; cfg inlist_v2_private.leave_policy%rowtype;
 e text; dev boolean; manage boolean; delegated boolean; team_target boolean; mid uuid; q text; after_code text; target_date date; td date:=(now() at time zone 'Asia/Kolkata')::date;
 r jsonb; rule jsonb; rule_set jsonb; typ text; amount int; reason text; joined date; expires date; take int; l record; left_amt int;
 old_cfg jsonb; new_cfg jsonb; v_op_id uuid; en boolean; co_en boolean; owner_can boolean; min_mins int; lapse int; grace int; unpaid_gate boolean;
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;e=inlist_v2_private.verified_email();if e is null then raise exception 'Verified email required';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 select * into o from public.inlist_v2_organizations where id=p_org and active and archived_at is null and suspended_at is null;
 if not found then raise exception 'Organization unavailable';end if;
 dev=coalesce((p_data->>'developer')::boolean,false);
 if dev then
  if not (coalesce(inlist_v2_private.is_verified_developer(),false) or (coalesce(inlist_v2_private.regional_can(p_org,'company_settings'),false) and coalesce(inlist_v2_private.regional_can(p_org,'approvals'),false))) then raise exception 'Developer leave policy access denied';end if;
 else
  select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=e and enabled and not suspended;
  if not found or not 'leave'=any(o.features) or not inlist_v2_private.member_feature_allowed(a,'leave') then raise exception 'Leave feature unavailable';end if;
 end if;
 manage=dev or a.role='owner';
 delegated=not dev and not manage and exists(select from inlist_v2_private.leave_manager_permission p where p.org_id=p_org and p.member_id=a.id and p.enabled);

 if p_action='policy_save' then select * into cfg from inlist_v2_private.leave_policy where org_id=p_org for update;
 elsif p_action in ('joining','grant','deduct','delegate') then select * into cfg from inlist_v2_private.leave_policy where org_id=p_org for share;
 else select * into cfg from inlist_v2_private.leave_policy where org_id=p_org;end if;
 if p_action='policy' then
  if not manage then raise exception 'Owner or Developer required';end if;
  return jsonb_build_object('policy',case when cfg.org_id is not null then to_jsonb(cfg) else jsonb_build_object('enabled',false,'owner_edit',true,'effective_on',td,'rules','[]'::jsonb,'co_automatic',false,'co_min_minutes',360,'co_lapse_days',0,'co_grace_months',1,'unpaid_when_empty',false) end,'can_edit',dev or coalesce(cfg.owner_edit,true));
 elsif p_action='policy_save' then
  if not manage or (not dev and not coalesce(cfg.owner_edit,true)) then raise exception 'Leave policy editing locked by Developer';end if;
  reason=trim(coalesce(p_data->>'reason',''));if length(reason)<3 then raise exception 'Audit reason required';end if;
  if p_data?'expected_updated_at' and nullif(p_data->>'expected_updated_at','')::timestamptz is distinct from cfg.updated_at then raise exception 'Policy changed; reopen and review';end if;
  rule_set=coalesce(p_data->'rules','[]');
  if jsonb_typeof(rule_set) is distinct from 'array' or jsonb_array_length(rule_set)>36 then raise exception 'Maximum 36 tenure rules';end if;
  for rule in select value from jsonb_array_elements(rule_set) loop
   if coalesce(rule->>'type','') not in ('CL','PL','OL','CO Leave','Sick Leave','Other') or coalesce(rule->>'cadence','') not in ('monthly','yearly') or coalesce((rule->>'months')::int,-1) not between 0 and 600 or coalesce((rule->>'days')::int,0) not between 1 and 366 or jsonb_typeof(rule->'carry') is distinct from 'boolean' then raise exception 'Invalid tenure rule';end if;
  end loop;
  if exists(select from jsonb_array_elements(rule_set)x group by x->>'type',x->>'cadence',x->>'months' having count(*)>1) then raise exception 'Duplicate leave tenure tier';end if;
  en=coalesce((p_data->>'enabled')::boolean,false);co_en=coalesce((p_data->>'co_automatic')::boolean,false);
  owner_can=case when dev then coalesce((p_data->>'owner_edit')::boolean,true) else coalesce(cfg.owner_edit,true) end;
  min_mins=coalesce((p_data->>'co_min_minutes')::int,360);lapse=coalesce((p_data->>'co_lapse_days')::int,0);grace=coalesce((p_data->>'co_grace_months')::int,1);unpaid_gate=coalesce((p_data->>'unpaid_when_empty')::boolean,false);
  if min_mins not between 1 and 1440 or lapse not between 0 and 31 or grace not between 1 and 12 then raise exception 'Invalid CO rule';end if;
  old_cfg=to_jsonb(cfg);
  insert into inlist_v2_private.leave_policy as lp(org_id,enabled,owner_edit,effective_on,rules_on,co_on,lapse_on,rules,co_automatic,co_min_minutes,co_lapse_days,co_grace_months,unpaid_when_empty)
  values(p_org,en,owner_can,td,td,td,td,rule_set,co_en,min_mins,lapse,grace,unpaid_gate)
  on conflict(org_id) do update set enabled=excluded.enabled,owner_edit=excluded.owner_edit,
  effective_on=case when lp.enabled is distinct from en then td else lp.effective_on end,
  rules_on=case when lp.enabled is distinct from en or lp.rules is distinct from rule_set then td else lp.rules_on end,
  co_on=case when lp.enabled is distinct from en or lp.co_automatic is distinct from co_en or lp.co_min_minutes is distinct from min_mins then td else lp.co_on end,
  lapse_on=case when lp.enabled is distinct from en or lp.co_lapse_days is distinct from lapse or lp.co_grace_months is distinct from grace then td else lp.lapse_on end,
  rules=rule_set,co_automatic=co_en,co_min_minutes=min_mins,co_lapse_days=lapse,co_grace_months=grace,unpaid_when_empty=unpaid_gate,updated_at=now()
  returning to_jsonb(lp) into new_cfg;
  insert into public.inlist_v2_audit(org_id,actor,action,details) values(p_org,auth.uid(),'leave_policy_save',jsonb_build_object('reason',left(reason,1000),'before',old_cfg,'after',new_cfg));
  return jsonb_build_object('policy',new_cfg);
 elsif p_action='staff' then
  if not manage and not delegated then raise exception 'Leave Balance Management permission required';end if;
  q=left(trim(coalesce(p_data->>'q','')),100);after_code=coalesce(p_data->>'after','');
  return (select jsonb_build_object('rows',coalesce(jsonb_agg(to_jsonb(x) order by x.employee_code),'[]'::jsonb),'next',case when count(*)=50 then max(x.employee_code) end) from
   (select t.id,t.employee_code,t.name,t.department,t.enabled,t.suspended,s.joining_date,
    case when manage then coalesce((select p.enabled from inlist_v2_private.leave_manager_permission p where p.org_id=p_org and p.member_id=t.id),false) else false end manager_permission,
    case when manage then (select count(*) from public.inlist_v2_members sub where sub.org_id=p_org and sub.manager_id=t.id and sub.enabled and not sub.suspended and sub.id<>t.id) else 0 end report_count
    from public.inlist_v2_members t left join inlist_v2_private.leave_staff s on s.member_id=t.id and s.org_id=t.org_id
    where t.org_id=p_org and t.role<>'owner' and (manage or (t.manager_id=a.id and t.id<>a.id and t.enabled and not t.suspended)) and t.employee_code>after_code and (q='' or t.employee_code ilike q||'%' or t.name ilike '%'||q||'%') order by t.employee_code limit 50)x);
 end if;
 mid=coalesce(nullif(p_data->>'member_id','')::uuid,a.id);
 select * into m from public.inlist_v2_members where org_id=p_org and id=mid and role<>'owner';
 if not found then raise exception 'Staff balance access denied';end if;
 team_target=delegated and mid<>a.id and m.manager_id=a.id and m.enabled and not m.suspended;
 if not manage and a.id<>mid and not coalesce(team_target,false) then raise exception 'Staff balance access denied';end if;
 if p_action='balance' then
  perform inlist_v2_private.leave_reconcile(p_org,mid,td);
  target_date=coalesce(nullif(p_data->>'for_date','')::date,td);
  if target_date<td-366 or target_date>td+366 then raise exception 'Balance preview date out of range';end if;
  select joining_date into joined from inlist_v2_private.leave_staff s where s.org_id=p_org and member_id=mid;
  return jsonb_build_object('managed',coalesce(cfg.enabled,false),'can_manage_team',delegated,'can_edit',dev or (coalesce(cfg.owner_edit,true) and (manage or coalesce(team_target,false))),'locked',coalesce(cfg.unpaid_when_empty,false),'joining_date',joined,'as_of',target_date,'balances',inlist_v2_private.leave_balance(p_org,mid,target_date),
   'lapses',coalesce((select jsonb_agg(to_jsonb(z) order by z.period desc) from (select x.period,x.amount from inlist_v2_private.leave_lapse x where x.org_id=p_org and x.member_id=mid and x.amount>0 order by x.period desc limit 12)z),'[]'::jsonb),
   'history',coalesce((select jsonb_agg(to_jsonb(x) order by x.earned_on desc,x.created_at desc) from (select ll.leave_type,ll.earned_on,ll.expires_on,ll.amount,ll.deducted,ll.source,case when manage or coalesce(team_target,false) or ll.source<>'manual' then ll.reason else 'Manual entitlement' end as reason,ll.created_at,inlist_v2_private.leave_lot_free(ll.id) available from inlist_v2_private.leave_lots ll where ll.org_id=p_org and ll.member_id=mid order by ll.earned_on desc,ll.created_at desc limit 50)x),'[]'::jsonb));
 end if;
 if (not manage and not coalesce(team_target,false)) or (not dev and not coalesce(cfg.owner_edit,true)) then raise exception 'Leave entitlement editing locked or not permitted';end if;
 reason=trim(coalesce(p_data->>'reason',''));if length(reason)<3 then raise exception 'Audit reason required';end if;
 perform inlist_v2_private.leave_lock(mid);
 if p_action='delegate' then
  if not manage then raise exception 'Only Owner or Developer may delegate';end if;
  if coalesce((p_data->>'enabled')::boolean,false) and (not m.enabled or m.suspended or not inlist_v2_private.member_feature_allowed(m,'leave') or not exists(select from public.inlist_v2_members sub where sub.org_id=p_org and sub.manager_id=mid and sub.id<>mid and sub.enabled and not sub.suspended)) then raise exception 'Select an active reporting manager with direct staff and leave access';end if;
  insert into inlist_v2_private.leave_manager_permission(org_id,member_id,enabled) values(p_org,mid,coalesce((p_data->>'enabled')::boolean,false)) on conflict(member_id) do update set enabled=excluded.enabled,updated_at=now();
 elsif p_action='joining' then
  joined=(p_data->>'joining_date')::date;if joined is null or joined>td or joined<date '1900-01-01' then raise exception 'Enter actual joining date';end if;
  insert into inlist_v2_private.leave_staff(org_id,member_id,joining_date,checked_at) values(p_org,mid,joined,null) on conflict(member_id) do update set joining_date=excluded.joining_date,checked_at=null;
  perform inlist_v2_private.leave_reconcile(p_org,mid,td);
 elsif p_action in ('grant','deduct') then
  if not coalesce(cfg.enabled,false) then raise exception 'Enable company leave policy first';end if;
  typ=inlist_v2_private.leave_type(p_data->>'type');amount=coalesce((p_data->>'days')::int,0);expires=nullif(p_data->>'expires_on','')::date;
  if coalesce(typ,'') not in ('CL','PL','OL','CO Leave','Sick Leave','Other') or amount not between 1 and 366 or (expires is not null and expires<=td) then raise exception 'Select valid leave days and expiry';end if;
  v_op_id=coalesce(nullif(p_data->>'operation_id','')::uuid,gen_random_uuid());
  insert into inlist_v2_private.leave_operations(org_id,member_id,op_id,action) values(p_org,mid,v_op_id,p_action) on conflict(member_id,op_id) do nothing;
  if not found then return jsonb_build_object('ok',true,'repeat',true);end if;
  perform inlist_v2_private.leave_reconcile(p_org,mid,td);
  if p_action='grant' then
   insert into inlist_v2_private.leave_lots(org_id,member_id,leave_type,credit_key,earned_on,expires_on,amount,source,reason)
    values(p_org,mid,typ,'manual:'||v_op_id,td,expires,amount,'manual',left(reason,1000));
  else
   left_amt=amount;
   for l in select id from inlist_v2_private.leave_lots where org_id=p_org and member_id=mid and leave_type=typ and earned_on<=td and (expires_on is null or expires_on>td) order by expires_on nulls last,earned_on,id loop
    take=least(left_amt,greatest(0,inlist_v2_private.leave_lot_free(l.id)));if take>0 then update inlist_v2_private.leave_lots set deducted=deducted+take where id=l.id;left_amt=left_amt-take;end if;exit when left_amt=0;
   end loop;
   if left_amt>0 then raise exception 'Not enough unreserved leave to deduct';end if;
  end if;
 else raise exception 'Unknown leave action';end if;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'leave_'||p_action,mid,jsonb_build_object('reason',left(reason,1000),'type',typ,'amount',amount,'joining_date',joined,'expires_on',expires,'operation_id',v_op_id,'delegated',case when p_action='delegate' then (p_data->>'enabled')::boolean end));
 return jsonb_build_object('ok',true);
end $$;

-- Periodic reconciliation, bounded work. A balance view/request also recalculates immediately.
create or replace function inlist_v2_private.leave_tick() returns int language plpgsql security definer set search_path='' as $$
declare r record;n int:=0;
begin
 for r in select m.org_id,m.id from public.inlist_v2_members m join inlist_v2_private.leave_policy p on p.org_id=m.org_id and p.enabled
 join public.inlist_v2_organizations o on o.id=m.org_id and o.active and o.archived_at is null and o.suspended_at is null and 'leave'=any(o.features)
 left join inlist_v2_private.leave_staff s on s.member_id=m.id where m.enabled and not m.suspended and m.role<>'owner'
 and (s.checked_at is null or s.checked_at<now()-interval '1 hour') order by s.checked_at nulls first,m.id limit 15 loop
  begin perform inlist_v2_private.leave_reconcile(r.org_id,r.id);n=n+1;exception when others then raise warning 'Leave reconciliation failed: %',sqlstate;end;
 end loop;return n;
end $$;
revoke all on function inlist_v2_private.leave_lock(uuid),inlist_v2_private.leave_type(text),inlist_v2_private.leave_lot_free(uuid),inlist_v2_private.leave_day_chargeable(uuid,uuid,date),inlist_v2_private.leave_co_minutes(uuid,uuid,date,date),inlist_v2_private.leave_reconcile(uuid,uuid,date),inlist_v2_private.leave_balance(uuid,uuid,date),inlist_v2_private.leave_reserve(public.inlist_v2_requests),inlist_v2_private.leave_mark_managed(),inlist_v2_private.leave_apply_balance(),inlist_v2_private.leave_tick() from public,anon,authenticated;
revoke all on function public.inlist_v2_leave_center(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_leave_center(uuid,text,jsonb) to authenticated;
-- Preserve legacy entitlement/earned-CO validation until a company explicitly opts in.
do $legacy$
declare src text; modified text;
begin
 src=pg_get_functiondef('inlist_v2_private.validate_new_leave()'::regprocedure);
 modified=replace(src,$old$ lt=coalesce(new.details->>'leave_type','Unpaid Leave');$old$,$new$ if exists(select from inlist_v2_private.leave_policy p where p.org_id=new.org_id and p.enabled and p.effective_on<=(now() at time zone 'Asia/Kolkata')::date) then
  return new; -- the following managed trigger validates and reserves paid credits transactionally
 end if;
 lt=coalesce(new.details->>'leave_type','Unpaid Leave');$new$);
 if src=modified then raise exception 'Expected legacy leave validation not found';end if;
 execute modified;
end $legacy$;
-- Recognize opted-in Other leave as paid only with the server-managed reservation marker; preserve legacy Other review.
do $patch$
declare src text;modified text;
begin
 src=pg_get_functiondef('inlist_v2_private.payroll_month(uuid,uuid,text)'::regprocedure);
 modified=replace(src,$old$(select req.details->>'leave_type' from public.inlist_v2_requests req$old$,$new$(select case when req.details->>'leave_type'='Other' and coalesce((req.details->>'balance_managed')::boolean,false) then 'Other (Paid)' else req.details->>'leave_type' end from public.inlist_v2_requests req$new$);
 if src=modified then raise exception 'Expected payroll leave field missing';end if;
 src=modified;modified=replace(src,$old$when leave_type in ('CL','PL','OL','CO','CO Leave','Sick Leave') then 'paid'$old$,$new$when leave_type in ('CL','PL','OL','CO','CO Leave','Sick Leave','Other (Paid)') then 'paid'$new$);
 if src=modified then raise exception 'Expected paid leave classification missing';end if;
 execute modified;
end $patch$;
select cron.schedule('inlist-v2-leave-balance','*/5 * * * *','select inlist_v2_private.leave_tick()');
