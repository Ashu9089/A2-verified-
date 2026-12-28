-- Master developer-only reversible membership removal. No user or workforce records are deleted.
alter table public.inlist_v2_members add column if not exists staff_trashed_at timestamptz;
alter table public.inlist_v2_members add constraint inlist_v2_staff_trash_inactive
 check (staff_trashed_at is null or (not enabled and suspended and role<>'owner'));
create index if not exists inlist_v2_staff_trash_org_idx on public.inlist_v2_members(org_id,employee_code) where staff_trashed_at is not null;

create or replace function public.inlist_v2_staff_trash(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare m public.inlist_v2_members%rowtype; mid uuid; why text; q text; rows jsonb;
begin
 if auth.uid() is null or not coalesce(inlist_v2_private.is_verified_developer(),false) then raise exception 'Master Developer required'; end if;
 if not exists(select from public.inlist_v2_organizations o where o.id=p_org) then raise exception 'Company unavailable';end if;
 if p_action='list' then
  q=left(trim(coalesce(p_data->>'q','')),100);
  select coalesce(jsonb_agg(to_jsonb(x) order by x.employee_code),'[]'::jsonb) into rows
  from (select id,employee_code,name,role,department,staff_trashed_at from public.inlist_v2_members
        where org_id=p_org and staff_trashed_at is not null
        and (q='' or employee_code ilike q||'%' or name ilike '%'||q||'%')
        and employee_code>coalesce(p_data->>'after','') order by employee_code limit 50)x;
  return jsonb_build_object('rows',rows);
 end if;
 if p_action not in ('get','trash','restore') then raise exception 'Unknown staff Trash action';end if;
 mid=nullif(p_data->>'member_id','')::uuid;
 select * into m from public.inlist_v2_members where org_id=p_org and id=mid for update;
 if not found or m.role='owner' then raise exception 'Non-owner staff account required';end if;
 if p_action='get' then return jsonb_build_object('member',jsonb_build_object('id',m.id,'name',m.name,'employee_code',m.employee_code,'staff_trashed_at',m.staff_trashed_at));end if;
 why=trim(coalesce(p_data->>'reason',''));
 if length(why) not between 3 and 1000 or p_data->'confirmed' is distinct from 'true'::jsonb or p_data->>'employee_code' is distinct from m.employee_code then raise exception 'Confirmation and matching Employee ID required';end if;
 if p_action='trash' then
  if m.staff_trashed_at is not null then raise exception 'Staff already in Trash';end if;
  if exists(select from public.inlist_v2_members x where x.org_id=p_org and x.manager_id=m.id and x.id<>m.id and x.enabled and not x.suspended) then raise exception 'Reassign active direct reports before moving their manager to Trash';end if;
  update public.inlist_v2_members set staff_trashed_at=now(),enabled=false,suspended=true where org_id=p_org and id=m.id;
 else
  if m.staff_trashed_at is null then raise exception 'Staff is not in Trash';end if;
  -- Restored accounts remain inactive; explicit activation is a separate capacity-checked action.
  update public.inlist_v2_members set staff_trashed_at=null,enabled=false,suspended=false where org_id=p_org and id=m.id;
 end if;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details)
 values(p_org,auth.uid(),'developer:staff_'||p_action,m.id,jsonb_build_object('reason',why,'employee_code',m.employee_code,'previous_enabled',m.enabled,'previous_suspended',m.suspended));
 return jsonb_build_object('ok',true,'member_id',m.id,'action',p_action);
end $$;
revoke all on function public.inlist_v2_staff_trash(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_staff_trash(uuid,text,jsonb) to authenticated;

-- Patch just the live directory branches; preserve historical attendance/payroll/report queries.
do $$
declare src text; old text; new text; changed text; spec record;
begin
 for spec in select * from (values
  ('public.inlist_v2_control(uuid,text,jsonb)', $old$where mm.org_id=p_org and (dev or mm.role<>'owner'$old$, $new$where mm.org_id=p_org and mm.staff_trashed_at is null and (dev or mm.role<>'owner'$new$),
  ('public.inlist_v2_developer_platform(uuid,text,jsonb)', $old$m.branch_id,m.manager_id from public.inlist_v2_members m where m.org_id=p_org and (q=''$old$, $new$m.branch_id,m.manager_id from public.inlist_v2_members m where m.org_id=p_org and m.staff_trashed_at is null and (q=''$new$),
  ('public.inlist_v2_report(uuid,jsonb)', $old$from public.inlist_v2_members m left join public.inlist_v2_branches b on b.org_id=p_org and b.id=m.branch_id where m.org_id=p_org and (dev or$old$, $new$from public.inlist_v2_members m left join public.inlist_v2_branches b on b.org_id=p_org and b.id=m.branch_id where m.org_id=p_org and m.staff_trashed_at is null and (dev or$new$),
  ('public.inlist_v2_snapshot(uuid)', $old$'manager_id',m.manager_id,'enabled',m.enabled) end order by m.name)$old$, $new$'manager_id',m.manager_id,'enabled',m.enabled,'staff_trashed_at',m.staff_trashed_at) end order by m.name)$new$),
  ('public.inlist_v2_snapshot(uuid)', $old$order by (mm.id=a.id) desc,(mm.id=a.manager_id) desc,mm.employee_code limit 1000$old$, $new$order by (mm.staff_trashed_at is null) desc,(mm.id=a.id) desc,(mm.id=a.manager_id) desc,mm.employee_code limit 1000$new$),
  ('public.inlist_v2_dashboard(uuid,text,jsonb)', $old$where m.org_id=p_org and m.role<>'owner'
    and (k='summary'$old$, $new$where m.org_id=p_org and m.role<>'owner' and m.staff_trashed_at is null
    and (k='summary'$new$)
 ) t(fn,old_text,new_text) loop
  src=pg_get_functiondef(spec.fn::regprocedure);old=spec.old_text;new=spec.new_text;
  if (length(src)-length(replace(src,old,'')))/length(old)<>1 then raise exception 'Unexpected directory definition: %',spec.fn;end if;
  changed=replace(src,old,new);execute changed;
 end loop;
end $$;
