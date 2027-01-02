-- V110: individually granted department roster template and reviewed CSV import.
-- Existing report and ordinary roster import permissions are unchanged.
do $patch$
declare src text;changed text;
begin
 src=pg_get_functiondef('public.inlist_v2_register_report(uuid,text,jsonb)'::regprocedure);
 changed=replace(src,$old$array['attendance','roster']::text[]$old$,$new$array['attendance','roster','department_roster']::text[]$new$);
 if src=changed then raise exception 'Register permission anchor missing';end if;src=changed;
 changed=replace(src,$old$  update public.inlist_v2_members set developer_matrix_reports=flags where org_id=p_org and id=mid;$old$,$new$  -- An older V109 browser cannot silently clear or grant the new import switch.
  if p_data->'department_roster_explicit' is distinct from 'true'::jsonb then
   flags=array_remove(flags,'department_roster');
   if 'department_roster'=any(before_flags) then flags=array_append(flags,'department_roster');end if;
   select coalesce(array_agg(x order by x),'{}') into flags from unnest(flags)x;
  end if;
  update public.inlist_v2_members set developer_matrix_reports=flags where org_id=p_org and id=mid;$new$);
 if changed=src then raise exception 'Register save anchor missing';end if;execute changed;
end $patch$;

create or replace function public.inlist_v2_department_roster_import(p_org uuid,p_action text,p_data jsonb default '{}')
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype;o public.inlist_v2_organizations%rowtype;e text;dep text;month_key text;d1 date;d2 date;begin_month date;end_month date;rows jsonb;j jsonb;code text;d date;eligible uuid;
begin
 if auth.uid() is null then raise exception 'Verified login required';end if;
 e=inlist_v2_private.verified_email();if e is null then raise exception 'Verified login required';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=e and enabled and not suspended and staff_trashed_at is null and role in ('owner','admin','hr','incharge') for share;
 if not found or not ('department_roster'=any(a.developer_matrix_reports)) then raise exception 'Developer department roster import permission required';end if;
 select * into o from public.inlist_v2_organizations where id=p_org and active and archived_at is null and suspended_at is null;
 if not found or not 'roster'=any(o.features) or not 'roster'=any(o.calendar_features) or not inlist_v2_private.management_allowed(a,'roster') or not inlist_v2_private.member_feature_allowed(a,'roster') then raise exception 'Roster management permission required';end if;
 if p_action='departments' then
  return jsonb_build_object('departments',coalesce((select jsonb_agg(z.department order by z.department) from (select distinct m.department from public.inlist_v2_members m where m.org_id=p_org and m.role<>'owner' and m.enabled and not m.suspended and m.staff_trashed_at is null and nullif(trim(m.department),'') is not null and inlist_v2_private.can_manage(a,m,'roster'))z),'[]'::jsonb));
 end if;
 dep=p_data->>'department';if dep is null or length(trim(dep)) not between 1 and 100 then raise exception 'Choose department';end if;
 month_key=p_data->>'month';if month_key is null or month_key !~ '^20[0-9]{2}-(0[1-9]|1[0-2])$' then raise exception 'Select roster month';end if;
 begin_month=(month_key||'-01')::date;end_month=(begin_month+interval '1 month'-interval '1 day')::date;d1=coalesce(nullif(p_data->>'from','')::date,begin_month);d2=coalesce(nullif(p_data->>'to','')::date,end_month);
 if d1<begin_month or d2>end_month or d2<d1 then raise exception 'Choose dates within selected roster month';end if;
 if p_action='template' then
  select coalesce(jsonb_agg(to_jsonb(z) order by z.employee_code),'[]'::jsonb) into rows from (
   select m.employee_code,m.name,m.department from public.inlist_v2_members m
   where m.org_id=p_org and m.department=dep and m.role<>'owner' and m.enabled and not m.suspended and m.staff_trashed_at is null and inlist_v2_private.can_manage(a,m,'roster') and (coalesce(p_data->>'q','')='' or m.employee_code ilike '%'||left(p_data->>'q',100)||'%' or m.name ilike '%'||left(p_data->>'q',100)||'%') and m.employee_code>coalesce(p_data->>'after','') order by m.employee_code limit 100
  )z;
  return jsonb_build_object('rows',rows,'next',case when jsonb_array_length(rows)=100 then rows->-1->>'employee_code' end);
 end if;
 if p_action not in ('preview','save') or jsonb_typeof(p_data->'rows') is distinct from 'array' or jsonb_array_length(p_data->'rows') not between 1 and (case when p_action='preview' then 500 else 200 end) then raise exception 'Invalid roster import request';end if;
 -- All employee/date scope checks happen again on save. Prevent concurrent
 -- employee department changes while the existing atomic import writes rosters.
 for j in select value from jsonb_array_elements(p_data->'rows') loop
  code=upper(trim(coalesce(j->>'employee_code','')));d=(j->>'date')::date;
  if d is null or d<d1 or d>d2 then raise exception 'Date outside selected department template range';end if;
  select m.id into eligible from public.inlist_v2_members m where m.org_id=p_org and m.employee_code=code and m.department=dep and m.enabled and not m.suspended and m.staff_trashed_at is null and m.role<>'owner' and inlist_v2_private.can_manage(a,m,'roster') for share;
  if not found then raise exception 'Employee % is outside the selected department or roster scope',code;end if;
 end loop;
 return public.inlist_v2_roster_import(p_org,p_action,p_data);
end $$;
revoke all on function public.inlist_v2_department_roster_import(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_department_roster_import(uuid,text,jsonb) to authenticated;
