-- V98: independent published team-roster read, existing roster edit, and
-- live duty-place permissions. New grants default OFF (no existing role/member
-- settings or roster/punch records are modified by this migration).
create function inlist_v2_private.manager_roster_view(a public.inlist_v2_members,m public.inlist_v2_members)
returns boolean language sql stable set search_path='' as $$
 select coalesce(a.role in ('admin','hr')
   and a.enabled and not a.suspended and a.staff_trashed_at is null
   and m.enabled and not m.suspended and m.staff_trashed_at is null
   and inlist_v2_private.member_feature_allowed(a,'roster')
   and inlist_v2_private.can_manage(a,m,'roster_view')
   and exists(select 1 from public.inlist_v2_organizations o where o.id=a.org_id and o.active
     and o.suspended_at is null and o.archived_at is null and 'roster'=any(o.features) and 'roster'=any(o.calendar_features)),false)
$$;
revoke all on function inlist_v2_private.manager_roster_view(public.inlist_v2_members,public.inlist_v2_members) from public,anon,authenticated;

-- Preserve every existing edit path and the approved-swap trigger. The new
-- view permission authorizes published roster reads, never a roster mutation.
do $m$
declare src text; revised text;
begin
 src=pg_get_functiondef('public.inlist_v2_snapshot(uuid)'::regprocedure);
 revised=replace(src,$old$or inlist_v2_private.can_manage(a,m,'roster'))),'[]'),$old$,$new$or inlist_v2_private.can_manage(a,m,'roster') or (r.published and inlist_v2_private.manager_roster_view(a,m)))),'[]'),$new$);
 if revised=src then raise exception 'V98 snapshot roster anchor missing';end if;
 execute revised;
 src=pg_get_functiondef('public.inlist_v2_action(text,uuid,jsonb)'::regprocedure);
 revised=replace(src,$old$if mid<>a.id and not inlist_v2_private.can_manage(a,m,f) then raise exception 'Calendar staff access denied'; end if;$old$,$new$if mid<>a.id and not inlist_v2_private.can_manage(a,m,f) and not (f='roster' and inlist_v2_private.manager_roster_view(a,m)) then raise exception 'Calendar staff access denied'; end if;$new$);
 if revised=src then raise exception 'V98 calendar read anchor missing';end if;
 src=revised;
 revised=replace(src,$old$elsif p_action='owner_settings' then
 if a.role<>'owner' then raise exception 'Owner required'; end if;$old$,$new$elsif p_action='owner_settings' then
 if a.role<>'owner' then raise exception 'Owner required'; end if;
 if p_data?'role_permissions' then
  -- The existing company role-permission field lock still applies to the UPDATE.
  if jsonb_typeof(p_data->'role_permissions') is distinct from 'object' then raise exception 'Invalid role permissions';end if;
  if exists(select from jsonb_each(p_data->'role_permissions') rr where rr.key not in ('admin','hr','incharge') or jsonb_typeof(rr.value) is distinct from 'array') then raise exception 'Invalid role permission structure';end if;
  if exists(select from jsonb_each(p_data->'role_permissions') rr where rr.key not in ('admin','hr') and (rr.value ?| array['roster_view','duty_places'])) then raise exception 'Admin or HR role required for these permissions';end if;
  if exists(select from jsonb_each(p_data->'role_permissions') rr where rr.key in ('admin','hr') and rr.value ? 'roster_view' and not coalesce((o.role_permissions->rr.key) ? 'roster_view',false)) and
     (not inlist_v2_private.member_feature_allowed(a,'roster') or not 'roster'=any(o.features) or not 'roster'=any(o.calendar_features)) then raise exception 'Developer must enable roster access first';end if;
  if exists(select from jsonb_each(p_data->'role_permissions') rr where rr.key in ('admin','hr') and rr.value ? 'duty_places' and not coalesce((o.role_permissions->rr.key) ? 'duty_places',false)) and
     (not inlist_v2_private.member_feature_allowed(a,'roster') or not inlist_v2_private.member_feature_allowed(a,'attendance') or not 'roster'=any(o.features) or not 'attendance'=any(o.features)) then raise exception 'Developer must enable attendance and roster first';end if;
 end if;$new$);
 if revised=src then raise exception 'V98 Owner role settings anchor missing';end if;
 execute revised;
 -- Existing Developer role defaults and individual override controls.
 src=pg_get_functiondef('public.inlist_v2_console(uuid,text,jsonb)'::regprocedure);
 revised=replace(src,$old$'geo','qr','biometric','notifications')) then raise exception 'Invalid permission';end if;$old$,$new$'geo','qr','biometric','notifications','roster_view','duty_places')) then raise exception 'Invalid permission';end if;
  if (cfg->'incharge') ?| array['roster_view','duty_places'] then raise exception 'Admin or HR role required for these permissions';end if;$new$);
 if revised=src then raise exception 'V98 Developer role defaults anchor missing';end if;
 execute revised;
 src=pg_get_functiondef('public.inlist_v2_developer_permissions(uuid,text,jsonb)'::regprocedure);
 revised=replace(src,$old$'geo','qr','biometric','notifications'];blocks text[];$old$,$new$'geo','qr','biometric','notifications','roster_view','duty_places'];blocks text[];$new$);
 if revised=src then raise exception 'V98 individual delegated permission anchor missing';end if;
 src=revised;
 revised=replace(src,$old$if p_action='get' then return jsonb_build_object('role',m.role,$old$,$new$if m.role not in ('admin','hr') then delegated=array_remove(array_remove(delegated,'roster_view'),'duty_places');end if;
 if p_action='get' then return jsonb_build_object('role',m.role,$new$);
 if revised=src then raise exception 'V98 individual role filter anchor missing';end if;
 execute revised;
end $m$;

-- Scope the existing V56 effective-punch calculation BEFORE reading other
-- staff's records. This private variant shares its exact duty-place logic;
-- the Owner endpoint and existing Owner permissions remain untouched.
do $m$
declare src text; revised text;
begin
 src=pg_get_functiondef('inlist_v2_private.owner_presence_rows(uuid,boolean,timestamptz)'::regprocedure);
 revised=replace(src,'owner_presence_rows(p_org uuid, p_roster boolean, p_now timestamp with time zone)','manager_presence_rows(p_org uuid, p_roster boolean, p_now timestamp with time zone, p_actor public.inlist_v2_members)');
 if revised=src then raise exception 'V98 presence signature missing';end if;
 src=revised;
 revised=replace(src,$old$and m.staff_trashed_at is null$old$,$new$and m.staff_trashed_at is null
  and p_actor.role in ('admin','hr') and inlist_v2_private.can_manage(p_actor,m,'duty_places')$new$);
 if revised=src then raise exception 'V98 presence scope missing';end if;
 execute revised;
end $m$;
revoke all on function inlist_v2_private.manager_presence_rows(uuid,boolean,timestamptz,public.inlist_v2_members) from public,anon,authenticated;

create function public.inlist_v2_manager_presence(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype;o public.inlist_v2_organizations%rowtype; dk text;pk text;q text;aft text;result jsonb;
begin
 if auth.uid() is null or inlist_v2_private.verified_email() is null then raise exception 'Verified sign in required';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=inlist_v2_private.verified_email() and enabled and not suspended and staff_trashed_at is null and role in ('admin','hr');
 if not found or a.branch_id is null then raise exception 'Admin or HR with assigned branch required';end if;
 select * into o from public.inlist_v2_organizations where id=p_org and active and archived_at is null and suspended_at is null;
 if not found or not 'attendance'=any(o.features) or not 'roster'=any(o.features)
    or not inlist_v2_private.member_feature_allowed(a,'attendance') or not inlist_v2_private.member_feature_allowed(a,'roster')
    or not inlist_v2_private.management_allowed(a,'duty_places') then raise exception 'Duty place visibility is not enabled for your account';end if;
 if p_action='summary' then
  with r as materialized(select * from inlist_v2_private.manager_presence_rows(p_org,true,now(),a)),
  depts as (select department_key,min(department) department,count(*) punched_in from r group by department_key),
  places as (select department_key,place_key,min(place) place,count(*) punched_in from r where place_key is not null group by department_key,place_key)
  select jsonb_build_object('presence_departments',coalesce(jsonb_agg(jsonb_build_object('key',d.department_key,'department',d.department,'punched_in',d.punched_in,
    'places',coalesce((select jsonb_agg(jsonb_build_object('key',p.place_key,'place',p.place,'punched_in',p.punched_in) order by p.punched_in desc,p.place) from places p where p.department_key=d.department_key),'[]'::jsonb))
   order by d.punched_in desc,d.department),'[]'::jsonb)) into result from depts d;
  return result;
 end if;
 if p_action is distinct from 'list' then raise exception 'Unknown duty place action';end if;
 dk=lower(btrim(coalesce(p_data->>'department_key','')));pk=nullif(lower(btrim(coalesce(p_data->>'place_key',''))),'');
 if length(dk) not between 1 and 200 or (pk is not null and length(pk)>200) then raise exception 'Invalid department or duty place';end if;
 q=left(trim(coalesce(p_data->>'q','')),100);aft=left(coalesce(p_data->>'after',''),60);
 with r as materialized(select * from inlist_v2_private.manager_presence_rows(p_org,true,now(),a)
  where department_key=dk and (pk is null or place_key=pk)
    and employee_code>aft and (q='' or employee_code ilike q||'%' or name ilike '%'||q||'%')
  order by employee_code limit 51), page as (select * from r order by employee_code limit 50)
 select jsonb_build_object('rows',coalesce(jsonb_agg(to_jsonb(p) - 'department_key' - 'place_key' order by p.employee_code),'[]'::jsonb),
 'next',case when (select count(*) from r)>50 then max(p.employee_code) end,'as_of',now()) into result from page p;
 return result;
end $$;
revoke all on function public.inlist_v2_manager_presence(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_manager_presence(uuid,text,jsonb) to authenticated;
