-- Calendar display permissions, independent of recording punches and management roles.
alter table public.inlist_v2_members
 add column if not exists employee_attendance_calendar_override boolean,
 add column if not exists employee_roster_calendar_override boolean;

create or replace function inlist_v2_private.employee_calendar_allowed(a public.inlist_v2_members,o public.inlist_v2_organizations,f text)
returns boolean language sql stable set search_path='' as $$
 select coalesce(a.org_id=o.id and f in ('attendance','roster')
 and f=any(o.features) and f=any(o.calendar_features)
 and inlist_v2_private.member_feature_allowed(a,f)
 and (a.role<>'employee' or coalesce(case f when 'attendance' then a.employee_attendance_calendar_override when 'roster' then a.employee_roster_calendar_override end,f=any(o.employee_calendar_features))),false)
$$;
revoke all on function inlist_v2_private.employee_calendar_allowed(public.inlist_v2_members,public.inlist_v2_organizations,text) from public,anon,authenticated;

create or replace function inlist_v2_private.guard_employee_calendar_override()
returns trigger language plpgsql set search_path='' as $$
begin
 if (tg_op='INSERT' and (new.employee_attendance_calendar_override is not null or new.employee_roster_calendar_override is not null))
 or (tg_op='UPDATE' and (new.employee_attendance_calendar_override is distinct from old.employee_attendance_calendar_override or new.employee_roster_calendar_override is distinct from old.employee_roster_calendar_override)) then
  if not inlist_v2_private.is_verified_developer() and not exists(
   select from public.inlist_v2_members a join public.inlist_v2_organizations o on o.id=a.org_id
   where a.org_id=new.org_id and a.auth_id=auth.uid() and a.email=inlist_v2_private.verified_email()
    and a.role='owner' and a.enabled and not a.suspended and a.staff_trashed_at is null
    and o.active and o.archived_at is null and o.suspended_at is null
    and not ('employee_calendar_features'=any(o.developer_locked_fields))
  ) then raise exception 'Employee calendar permission requires authorized Owner or Master Developer';end if;
 end if;
 return new;
end $$;
revoke all on function inlist_v2_private.guard_employee_calendar_override() from public,anon,authenticated;
drop trigger if exists inlist_v2_employee_calendar_override_guard on public.inlist_v2_members;
create trigger inlist_v2_employee_calendar_override_guard before insert or update on public.inlist_v2_members
 for each row execute function inlist_v2_private.guard_employee_calendar_override();

create or replace function public.inlist_v2_employee_calendar_access(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare o public.inlist_v2_organizations%rowtype; m public.inlist_v2_members%rowtype; dev boolean; f text; mode text; target uuid; val boolean; q text; offn int; rowsj jsonb; total int; n int; why text; prev boolean; beforedefault boolean; defaults text[];
begin
 dev=inlist_v2_private.is_verified_developer();
 if not coalesce(dev,false) and not exists(select from public.inlist_v2_members a where a.org_id=p_org and a.auth_id=auth.uid() and a.email=inlist_v2_private.verified_email() and a.role='owner' and a.enabled and not a.suspended and a.staff_trashed_at is null) then raise exception 'Owner or Master Developer required';end if;
 select * into o from public.inlist_v2_organizations where id=p_org and active and archived_at is null and suspended_at is null for update;
 if not found then raise exception 'Company unavailable';end if;
 if p_action='list' then
  q=left(trim(coalesce(p_data->>'search','')),100);
  offn=greatest(0,coalesce((p_data->>'offset')::int,0));
  select count(*) into total from public.inlist_v2_members x where x.org_id=p_org and x.role='employee' and x.staff_trashed_at is null and (q='' or strpos(lower(x.employee_code),lower(q))>0 or strpos(lower(x.name),lower(q))>0);
  select coalesce(jsonb_agg(to_jsonb(x)), '[]') into rowsj from (
    select x.id,x.employee_code,x.name,x.department,x.enabled,x.suspended,x.employee_attendance_calendar_override as attendance_override,x.employee_roster_calendar_override as roster_override,
    inlist_v2_private.employee_calendar_allowed(x,o,'attendance') as attendance,inlist_v2_private.employee_calendar_allowed(x,o,'roster') as roster,
    not inlist_v2_private.member_feature_allowed(x,'attendance') as attendance_blocked,not inlist_v2_private.member_feature_allowed(x,'roster') as roster_blocked
    from public.inlist_v2_members x where x.org_id=p_org and x.role='employee' and x.staff_trashed_at is null and (q='' or strpos(lower(x.employee_code),lower(q))>0 or strpos(lower(x.name),lower(q))>0)
    order by x.employee_code,x.id limit 50 offset offn
  ) x;
  return jsonb_build_object('company',o.name,'allowed',array(select k from unnest(o.calendar_features) k where k=any(o.features)),'defaults',o.employee_calendar_features,'locked',not dev and 'employee_calendar_features'=any(o.developer_locked_fields),'rows',rowsj,'total',total,'offset',offn);
 end if;
 if p_action is null or p_action not in ('save_all','save_staff') then raise exception 'Unknown calendar permission action';end if;
 if not dev and 'employee_calendar_features'=any(o.developer_locked_fields) then raise exception 'Calendar permissions are locked by Developer';end if;
 f=p_data->>'kind'; mode=p_data->>'mode'; why=trim(coalesce(p_data->>'reason',''));
 if f is null or f not in ('attendance','roster') or mode is null or mode not in ('allow','deny','inherit') or length(why) not between 3 and 1000 then raise exception 'Select calendar, permission and audit reason';end if;
 val=case mode when 'allow' then true when 'deny' then false else null end;
 if val is true and not (f=any(o.features) and f=any(o.calendar_features)) then raise exception 'Developer must first enable this company calendar';end if;
 beforedefault=f=any(o.employee_calendar_features);
 if p_action='save_all' then
  if val is null or (p_data->>'confirmed')::boolean is distinct from true then raise exception 'Confirm All Staff permission reset';end if;
  defaults=array(select k from unnest(o.employee_calendar_features) k where k<>f);
  if val then defaults=array_append(defaults,f);end if;
  update public.inlist_v2_organizations set employee_calendar_features=defaults where id=p_org;
  if f='attendance' then update public.inlist_v2_members set employee_attendance_calendar_override=null where org_id=p_org and role='employee' and staff_trashed_at is null and employee_attendance_calendar_override is not null;
  else update public.inlist_v2_members set employee_roster_calendar_override=null where org_id=p_org and role='employee' and staff_trashed_at is null and employee_roster_calendar_override is not null;end if;
  get diagnostics n=row_count;
 else
  target=(p_data->>'member_id')::uuid;
  select * into m from public.inlist_v2_members where org_id=p_org and id=target and role='employee' and staff_trashed_at is null for update;
  if not found then raise exception 'Employee unavailable';end if;
  prev=case f when 'attendance' then m.employee_attendance_calendar_override else m.employee_roster_calendar_override end;
  if val is true and not inlist_v2_private.member_feature_allowed(m,f) then raise exception 'Developer has blocked this feature for the account';end if;
  if f='attendance' then update public.inlist_v2_members set employee_attendance_calendar_override=val where id=target;
  else update public.inlist_v2_members set employee_roster_calendar_override=val where id=target;end if;
  n=1;
 end if;
 insert into public.inlist_v2_audit(org_id,actor,action,details) values(p_org,auth.uid(),'employee_calendar:'||p_action,jsonb_build_object('feature',f,'member_id',target,'previous_override',prev,'previous_default',beforedefault,'mode',mode,'reason',why,'updated',n,'developer',dev));
 return jsonb_build_object('ok',true,'updated',n);
end $$;
revoke all on function public.inlist_v2_employee_calendar_access(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_employee_calendar_access(uuid,text,jsonb) to authenticated;

-- Patch only the current read gates, preserving other newer roster and attendance logic.
do $$
declare original text; changed text;
begin
 original=pg_get_functiondef('public.inlist_v2_action(text,uuid,jsonb)'::regprocedure);
 changed=replace(original,$old$if a.role='employee' and not f=any(o.employee_calendar_features) then raise exception 'Owner has not granted employee calendar access'; end if;$old$,$new$if a.role='employee' and not inlist_v2_private.employee_calendar_allowed(a,o,f) then raise exception 'Owner or Developer has not granted employee calendar access'; end if;$new$);
 if changed=original then raise exception 'Calendar read gate changed; review migration';end if;
 execute changed;
 original=pg_get_functiondef('public.inlist_v2_snapshot(uuid)'::regprocedure);
 changed=replace(original,$old$('attendance'=any(o.features) and 'attendance'=any(o.calendar_features) and 'attendance'=any(o.employee_calendar_features))$old$,$new$inlist_v2_private.employee_calendar_allowed(a,o,'attendance')$new$);
 if changed=original then raise exception 'Attendance snapshot gate changed';end if;
 original=changed;
 changed=replace(original,$old$('roster'=any(o.features) and 'roster'=any(o.calendar_features) and 'roster'=any(o.employee_calendar_features))$old$,$new$inlist_v2_private.employee_calendar_allowed(a,o,'roster')$new$);
 if changed=original or changed like '%=any(o.employee_calendar_features)%' then raise exception 'Roster snapshot gate changed';end if;
 execute changed;
end $$;
