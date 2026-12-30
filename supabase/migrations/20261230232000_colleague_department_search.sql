-- Handover and swap peers belong to the same company, branch, department and designation.
create function inlist_v2_private.same_workforce_colleague(a public.inlist_v2_members,b public.inlist_v2_members)
returns boolean language sql stable set search_path='' as $$
 select coalesce(a.id<>b.id and a.org_id=b.org_id and a.branch_id=b.branch_id
 and a.enabled and not a.suspended and a.staff_trashed_at is null
 and b.enabled and not b.suspended and b.staff_trashed_at is null and b.role<>'owner'
 and inlist_v2_private.swap_role_key(a.department)<>'' and inlist_v2_private.swap_role_key(a.department)=inlist_v2_private.swap_role_key(b.department)
 and inlist_v2_private.swap_role_key(a.designation)<>'' and inlist_v2_private.swap_role_key(a.designation)=inlist_v2_private.swap_role_key(b.designation),false)
$$;
revoke all on function inlist_v2_private.same_workforce_colleague(public.inlist_v2_members,public.inlist_v2_members) from public,anon,authenticated;

create function public.inlist_v2_handover_colleagues(p_org uuid,p_q text default '')
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype; e text;q text=lower(left(trim(coalesce(p_q,'')),100));
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 e=inlist_v2_private.verified_email();if e is null then raise exception 'Verified email required';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 select * into a from public.inlist_v2_members m where m.org_id=p_org and m.auth_id=auth.uid() and m.email=e and m.enabled and not m.suspended and m.staff_trashed_at is null;
 if not found or not inlist_v2_private.member_feature_allowed(a,'leave') or not exists(select from public.inlist_v2_organizations o where o.id=p_org and o.active and o.archived_at is null and o.suspended_at is null and 'leave'=any(o.features)) then raise exception 'Leave access denied';end if;
 return jsonb_build_object('profile_ready',inlist_v2_private.swap_role_key(a.department)<>'' and inlist_v2_private.swap_role_key(a.designation)<>'',
 'rows',coalesce((select jsonb_agg(to_jsonb(t) order by t.employee_code) from
  (select b.id,b.employee_code,b.name from public.inlist_v2_members b where b.org_id=p_org and b.branch_id=a.branch_id
   and inlist_v2_private.same_workforce_colleague(a,b) and (q='' or strpos(lower(b.employee_code),q)>0 or strpos(lower(b.name),q)>0 or strpos(lower(b.employee_code||' '||b.name),q)>0)
   order by b.employee_code limit 100)t),'[]'::jsonb));
end $$;
revoke all on function public.inlist_v2_handover_colleagues(uuid,text) from public,anon,authenticated;
grant execute on function public.inlist_v2_handover_colleagues(uuid,text) to authenticated;

-- Enforce new submissions and changed identities on the server, including old clients.
-- Unchanged historical requests, existing approval chains and optional no-colleague leave are not rewritten.
create function inlist_v2_private.guard_workforce_colleague()
returns trigger language plpgsql security definer set search_path='' as $$
declare partner uuid;
begin
 if new.kind not in ('leave','swap') then return new;end if;
 if tg_op='UPDATE' then
  if new.kind is not distinct from old.kind and new.org_id is not distinct from old.org_id and new.member_id is not distinct from old.member_id and (new.details->>'partner_id') is not distinct from (old.details->>'partner_id') then return new;end if;
 end if;
 partner=nullif(new.details->>'partner_id','')::uuid;
 if partner is null then return new;end if;
 perform 1 from public.inlist_v2_members m where m.org_id=new.org_id and m.id in(new.member_id,partner) order by m.id for share;
 if not exists(select from public.inlist_v2_members a join public.inlist_v2_members b on b.org_id=a.org_id where a.org_id=new.org_id and a.id=new.member_id and b.id=partner and inlist_v2_private.same_workforce_colleague(a,b)) then raise exception 'Choose an active colleague in the same department, designation and branch';end if;
 return new;
end $$;
revoke all on function inlist_v2_private.guard_workforce_colleague() from public,anon,authenticated;
create trigger inlist_v2_guard_workforce_colleague before insert or update of org_id,member_id,kind,details on public.inlist_v2_requests for each row execute function inlist_v2_private.guard_workforce_colleague();

-- Extend the existing bounded swap RPC and pair check rather than duplicating policy logic.
do $patch$
declare src text;modified text;
begin
 src=pg_get_functiondef('public.inlist_v2_shift_swap(uuid,text,jsonb)'::regprocedure);
 modified=replace(src,$old$if inlist_v2_private.swap_role_key(a.designation)='' then raise exception 'Ask your Owner to set your job designation before applying for Shift Swap';end if;$old$,$new$if inlist_v2_private.swap_role_key(a.designation)='' or inlist_v2_private.swap_role_key(a.department)='' then raise exception 'Ask your Owner to set your department and job designation before applying for Shift Swap';end if;$new$);
 if src=modified then raise exception 'Expected swap profile validation not found';end if;src=modified;
 modified=replace(src,$old$and inlist_v2_private.swap_role_key(t.designation)=inlist_v2_private.swap_role_key(a.designation)$old$,$new$and inlist_v2_private.same_workforce_colleague(a,t)$new$);
 if src=modified then raise exception 'Expected swap candidate filter not found';end if;src=modified;
 execute modified;
 src=pg_get_functiondef('inlist_v2_private.swap_check_pair(uuid,uuid,uuid,date,text,text,uuid,boolean)'::regprocedure);
 modified=replace(src,$old$inlist_v2_private.swap_role_key(m.designation)<>'' and inlist_v2_private.swap_role_key(m.designation)=inlist_v2_private.swap_role_key(n.designation)$old$,$new$inlist_v2_private.same_workforce_colleague(m,n)$new$);
 if src=modified then raise exception 'Expected swap pair validation not found';end if;
 execute replace(modified,'Choose a colleague with the same assigned job designation and branch','Choose an active colleague in the same department, designation and branch');
end $patch$;
