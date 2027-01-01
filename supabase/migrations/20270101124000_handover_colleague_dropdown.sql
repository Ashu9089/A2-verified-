-- V102: paged eligible colleagues for the Leave Apply dropdown.
-- The original search RPC remains unchanged for older clients.
create function public.inlist_v2_handover_colleagues_page(p_org uuid,p_after_code text default null,p_after_id uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype; e text; result jsonb;
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 e=inlist_v2_private.verified_email();if e is null then raise exception 'Verified email required';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 select * into a from public.inlist_v2_members m where m.org_id=p_org and m.auth_id=auth.uid() and m.email=e and m.enabled and not m.suspended and m.staff_trashed_at is null;
 if not found or not inlist_v2_private.member_feature_allowed(a,'leave') or not exists(select from public.inlist_v2_organizations o where o.id=p_org and o.active and o.archived_at is null and o.suspended_at is null and 'leave'=any(o.features)) then raise exception 'Leave access denied';end if;
 if not inlist_v2_private.leave_handover_required(a) then return jsonb_build_object('required',false,'profile_ready',true,'rows','[]'::jsonb,'next',null);end if;
 if (p_after_code is null)<>(p_after_id is null) or length(p_after_code)>100 then raise exception 'Invalid colleague page';end if;
 with candidates as (
  select b.id,b.employee_code,b.name from public.inlist_v2_members b
  where b.org_id=p_org and b.branch_id=a.branch_id and inlist_v2_private.same_workforce_colleague(a,b)
   and (p_after_id is null or (b.employee_code,b.id)>(p_after_code,p_after_id))
  order by b.employee_code,b.id limit 101
 ), shown as (select * from candidates order by employee_code,id limit 100)
 select jsonb_build_object('required',true,'profile_ready',inlist_v2_private.swap_role_key(a.department)<>'' and inlist_v2_private.swap_role_key(a.designation)<>'',
  'rows',coalesce((select jsonb_agg(to_jsonb(t) order by t.employee_code,t.id) from shown t),'[]'::jsonb),
  'next',case when (select count(*) from candidates)>100 then (select jsonb_build_object('employee_code',employee_code,'id',id) from shown order by employee_code desc,id desc limit 1) else null end) into result;
 return result;
end $$;
revoke all on function public.inlist_v2_handover_colleagues_page(uuid,text,uuid) from public,anon,authenticated;
grant execute on function public.inlist_v2_handover_colleagues_page(uuid,text,uuid) to authenticated;
