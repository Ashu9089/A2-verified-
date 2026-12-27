-- Move the already effective date window exclusively to Developer control.
-- Existing policies are not rewritten. The guard aborts if the cutover would widen one.
alter table inlist_v2_private.swap_policy
 alter column developer_advance_max set default 7,
 add column if not exists developer_date_from date,
 add column if not exists developer_date_through date,
 add constraint swap_developer_date_window_check check(developer_date_from is null or developer_date_through is null or developer_date_through>=developer_date_from);

do $guard$
begin
 if exists(select from inlist_v2_private.swap_policy where developer_advance_max>owner_advance_days) then
  raise exception 'Existing swap windows differ; reconcile explicitly before enabling Developer-only mode';
 end if;
end $guard$;


do $patch$
declare src text;modified text;
begin
 src=pg_get_functiondef('inlist_v2_private.swap_policy_summary(uuid,uuid,date)'::regprocedure);
 modified=replace(src,$old$'developer_advance_max',coalesce(p.developer_advance_max,31),'owner_advance_days',coalesce(p.owner_advance_days,7),
 'advance_days',least(coalesce(p.developer_advance_max,31),coalesce(p.owner_advance_days,7)),$old$,$new$'developer_advance_max',coalesce(p.developer_advance_max,7),'owner_advance_days',coalesce(p.developer_advance_max,7),
 'advance_days',coalesce(p.developer_advance_max,7),'date_from',p.developer_date_from,'date_through',p.developer_date_through,$new$);
 if src=modified then raise exception 'Expected swap date summary missing';end if;execute modified;
 src=pg_get_functiondef('inlist_v2_private.swap_member_duty(uuid,uuid,date,uuid)'::regprocedure);
 modified=replace(src,$old$if p_day is null or p_day<td or p_day>td+(b->>'advance_days')::int then raise exception 'Date outside allowed shift swap advance window';end if;$old$,$new$if p_day is null or p_day<td or p_day>td+(b->>'advance_days')::int
 or ((b->>'date_from') is not null and p_day<(b->>'date_from')::date)
 or ((b->>'date_through') is not null and p_day>(b->>'date_through')::date) then raise exception 'Date outside Developer allowed shift swap window';end if;$new$);
 if src=modified then raise exception 'Expected swap date validation missing';end if;execute modified;

 src=pg_get_functiondef('public.inlist_v2_shift_swap(uuid,text,jsonb)'::regprocedure);
 modified=replace(src,$old$v_advance int;v_enabled boolean;$old$,$new$v_advance int;window_from date;window_through date;v_enabled boolean;$new$);
 if src=modified then raise exception 'Expected swap settings declarations missing';end if;src=modified;
 modified=replace(src,$old$lim=coalesce((p_data->>'monthly_limit')::int,-1);adv=coalesce((p_data->>'advance_days')::int,-1);
   if lim not between 0 and 31 or adv not between 0 and 366 then raise exception 'Invalid monthly limit or advance days';end if;$old$,$new$lim=coalesce((p_data->>'monthly_limit')::int,-1);
   adv=case when dev then coalesce((p_data->>'advance_days')::int,-1) else coalesce(cfg.developer_advance_max,7) end;
   if lim not between 0 and 31 or (dev and adv not between 0 and 366) then raise exception 'Invalid monthly limit or advance days';end if;$new$);
 if src=modified then raise exception 'Expected advance-days validation source missing';end if;src=modified;
 modified=replace(src,$old$    v_max=coalesce(cfg.developer_monthly_max,31);v_advance=coalesce(cfg.developer_advance_max,31);
    if v_enabled and not coalesce(cfg.developer_enabled,false) then raise exception 'Developer must enable Shift Swap first';end if;
    if lim>v_max or adv>v_advance then raise exception 'Owner limit exceeds Developer maximum';end if;
    insert into inlist_v2_private.swap_policy(org_id,owner_enabled,owner_monthly_limit,owner_advance_days) values(p_org,v_enabled,lim,adv)
     on conflict(org_id) do update set owner_enabled=excluded.owner_enabled,owner_monthly_limit=excluded.owner_monthly_limit,owner_advance_days=excluded.owner_advance_days,updated_at=now();$old$,$new$    v_max=coalesce(cfg.developer_monthly_max,31);
    if v_enabled and not coalesce(cfg.developer_enabled,false) then raise exception 'Developer must enable Shift Swap first';end if;
    if lim>v_max then raise exception 'Owner limit exceeds Developer maximum';end if;
    -- Ignore old-client date fields; only the Developer branch writes date limits.
    insert into inlist_v2_private.swap_policy(org_id,owner_enabled,owner_monthly_limit) values(p_org,v_enabled,lim)
     on conflict(org_id) do update set owner_enabled=excluded.owner_enabled,owner_monthly_limit=excluded.owner_monthly_limit,updated_at=now();$new$);
 if src=modified then raise exception 'Expected Owner limit write source missing';end if;src=modified;
 modified=replace(src,$old$   if dev then
    update inlist_v2_private.swap_policy set developer_allow_skip_manager=$old$,$new$   if dev then
    window_from=case when p_data?'date_from' then nullif(p_data->>'date_from','')::date else cfg.developer_date_from end;
    window_through=case when p_data?'date_through' then nullif(p_data->>'date_through','')::date else cfg.developer_date_through end;
    if window_from is not null and window_through is not null and window_through<window_from then raise exception 'Through date must not be earlier than From date';end if;
    update inlist_v2_private.swap_policy set developer_date_from=window_from,developer_date_through=window_through where org_id=p_org;
    update inlist_v2_private.swap_policy set developer_allow_skip_manager=$new$);
 if src=modified then raise exception 'Expected Developer policy source missing';end if;execute modified;
end $patch$;
