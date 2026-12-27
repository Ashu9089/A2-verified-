-- Restrict swap to matching staff designation, disjoint duty types, and an
-- explicitly configured approval chain. Existing policies remain enabled as-is,
-- but the default approval chain requires the colleague before any approver.
alter table inlist_v2_private.swap_policy
 add column if not exists developer_allow_skip_manager boolean not null default false,
 add column if not exists developer_allow_peer_final boolean not null default false,
 add column if not exists owner_approval_mode text not null default 'manager_owner' check(owner_approval_mode in ('manager_owner','owner_only','peer_only'));

create or replace function inlist_v2_private.swap_role_key(p text) returns text language sql immutable set search_path='' as $$
 select regexp_replace(lower(btrim(coalesce(p,''))),'[[:space:]]+',' ','g')
$$;
create or replace function inlist_v2_private.swap_shift_kind(p text) returns text language sql immutable set search_path='' as $$
 select case when x in ('m','morning') or x~'(^|[^a-z])morning([^a-z]|$)' then 'morning'
 when x in ('e','evening','afternoon') or x~'(^|[^a-z])(evening|afternoon)([^a-z]|$)' then 'evening'
 when x in ('n','night','overnight') or x~'(^|[^a-z])(night|overnight)([^a-z]|$)' then 'night'
 when x in ('g','general') or x~'(^|[^a-z])general([^a-z]|$)' then 'general'
 when x in ('other','other shift') then 'other' when x='' then 'unknown' else 'custom:'||x end
 from (select inlist_v2_private.swap_role_key(p) x)z
$$;
create or replace function inlist_v2_private.swap_shift_types(r public.inlist_v2_rosters) returns text[] language sql immutable set search_path='' as $$
 with labels as (
 select coalesce(nullif(b->>'type',''),nullif(b->>'name',''),r.shift_name) label
 from jsonb_array_elements(case when jsonb_typeof(r.shift_blocks)='array' then r.shift_blocks else '[]'::jsonb end)b
 union all
 select x from regexp_split_to_table(coalesce(r.shift_name,''),'[+&/,]')x
 where case when jsonb_typeof(r.shift_blocks)='array' then jsonb_array_length(r.shift_blocks)=0 else true end
 )
 select coalesce(array_agg(distinct inlist_v2_private.swap_shift_kind(label)),array['unknown']) from labels
$$;
create or replace function inlist_v2_private.swap_effective_mode(p_org uuid) returns text language sql stable set search_path='' as $$
 select coalesce((select case
 when p.owner_approval_mode='peer_only' and p.developer_allow_peer_final then 'peer_only'
 when p.owner_approval_mode='owner_only' and (p.developer_allow_skip_manager or p.developer_allow_peer_final) then 'owner_only'
 else 'manager_owner' end from inlist_v2_private.swap_policy p where p.org_id=p_org),'manager_owner')
$$;
create or replace function inlist_v2_private.swap_request_mode(p_req public.inlist_v2_requests) returns text language plpgsql stable set search_path='' as $$
declare mode text:=coalesce(p_req.details->>'approval_mode','manager_owner');
begin
 if mode not in ('manager_owner','owner_only','peer_only') then raise exception 'Invalid swap approval route';end if;
 if mode<>'manager_owner' and mode<>inlist_v2_private.swap_effective_mode(p_req.org_id) then raise exception 'Swap approval permission changed. Cancel and create a fresh request.';end if;
 return mode;
end $$;
revoke all on function inlist_v2_private.swap_role_key(text),inlist_v2_private.swap_shift_kind(text),inlist_v2_private.swap_shift_types(public.inlist_v2_rosters),inlist_v2_private.swap_effective_mode(uuid),inlist_v2_private.swap_request_mode(public.inlist_v2_requests) from public,anon,authenticated;

do $patch$
declare src text;modified text;
begin
 src=pg_get_functiondef('inlist_v2_private.swap_policy_summary(uuid,uuid,date)'::regprocedure);
 modified=replace(src,$old$'updated_at',p.updated_at)$old$,$new$'developer_allow_skip_manager',coalesce(p.developer_allow_skip_manager,false),'developer_allow_peer_final',coalesce(p.developer_allow_peer_final,false),'owner_approval_mode',coalesce(p.owner_approval_mode,'manager_owner'),'approval_mode',inlist_v2_private.swap_effective_mode(p_org),'updated_at',p.updated_at)$new$);
 if src=modified then raise exception 'Expected swap summary source missing';end if;execute modified;
 src=pg_get_functiondef('inlist_v2_private.swap_check_pair(uuid,uuid,uuid,date,text,text,uuid,boolean)'::regprocedure);
 modified=replace(src,$old$ perform pg_advisory_xact_lock(hashtextextended('shift-swap:'||p_org::text,0));
 a=inlist_v2_private.swap_member_duty$old$,$new$ perform pg_advisory_xact_lock(hashtextextended('shift-swap:'||p_org::text,0));
 perform 1 from public.inlist_v2_members m where m.org_id=p_org and m.id in (p_member,p_partner) order by m.id for share;
 if not exists(select from public.inlist_v2_members m join public.inlist_v2_members n on n.org_id=m.org_id and n.branch_id=m.branch_id
  where m.org_id=p_org and m.id=p_member and n.id=p_partner and inlist_v2_private.swap_role_key(m.designation)<>'' and inlist_v2_private.swap_role_key(m.designation)=inlist_v2_private.swap_role_key(n.designation)) then raise exception 'Choose a colleague with the same assigned job designation and branch';end if;
 a=inlist_v2_private.swap_member_duty$new$);
 if src=modified then raise exception 'Expected swap pair lock source missing';end if;src=modified;
 modified=replace(src,$old$ if a.start_at=b.start_at and a.end_at=b.end_at and a.shift_name=b.shift_name and a.shift_blocks is not distinct from b.shift_blocks then raise exception 'Both duties are identical';end if;$old$,$new$ if inlist_v2_private.swap_shift_types(a)&&inlist_v2_private.swap_shift_types(b) then raise exception 'Choose a colleague on a different shift type';end if;$new$);
 if src=modified then raise exception 'Expected identical roster validation missing';end if;execute modified;

 src=pg_get_functiondef('public.inlist_v2_shift_swap(uuid,text,jsonb)'::regprocedure);
 modified=replace(src,$old$   res=inlist_v2_private.swap_policy_summary(p_org,null,td);$old$,$new$   if dev then
    update inlist_v2_private.swap_policy set developer_allow_skip_manager=coalesce((p_data->>'allow_skip_manager')::boolean,cfg.developer_allow_skip_manager,false),
     developer_allow_peer_final=coalesce((p_data->>'allow_peer_final')::boolean,cfg.developer_allow_peer_final,false) where org_id=p_org;
   else
    lim_text=coalesce(p_data->>'approval_mode',cfg.owner_approval_mode,'manager_owner');
    if lim_text not in ('manager_owner','owner_only','peer_only') or
     (lim_text='owner_only' and not (coalesce(cfg.developer_allow_skip_manager,false) or coalesce(cfg.developer_allow_peer_final,false))) or
     (lim_text='peer_only' and not coalesce(cfg.developer_allow_peer_final,false)) then raise exception 'Developer has not allowed this approval shortcut';end if;
    update inlist_v2_private.swap_policy set owner_approval_mode=lim_text where org_id=p_org;
   end if;
   res=inlist_v2_private.swap_policy_summary(p_org,null,td);$new$);
 if src=modified then raise exception 'Expected swap policy save source missing';end if;src=modified;
 modified=replace(src,$old$ if p_action='search' then
  r=inlist_v2_private.swap_member_duty(p_org,a.id,d,null);$old$,$new$ if p_action='search' then
  if inlist_v2_private.swap_role_key(a.designation)='' then raise exception 'Ask your Owner to set your job designation before applying for Shift Swap';end if;
  r=inlist_v2_private.swap_member_duty(p_org,a.id,d,null);$new$);
 if src=modified then raise exception 'Expected swap search source missing';end if;src=modified;
 modified=replace(src,$old$for c in select t.id,t.employee_code,t.name,t.department from public.inlist_v2_members t join public.inlist_v2_rosters z$old$,$new$for c in select t.id,t.employee_code,t.name,t.department,t.designation from public.inlist_v2_members t join public.inlist_v2_rosters z$new$);
 if src=modified then raise exception 'Expected swap candidate source missing';end if;src=modified;
 modified=replace(src,$old$and t.branch_id=a.branch_id and t.enabled and not t.suspended and t.role<>'owner' and t.employee_code>after_code$old$,$new$and t.branch_id=a.branch_id and inlist_v2_private.swap_role_key(t.designation)=inlist_v2_private.swap_role_key(a.designation)
   and not (inlist_v2_private.swap_shift_types(r)&&inlist_v2_private.swap_shift_types(z)) and t.enabled and not t.suspended and t.role<>'owner' and t.employee_code>after_code$new$);
 if src=modified then raise exception 'Expected swap candidate filter missing';end if;src=modified;
 modified=replace(src,$old$if r.start_at=partner.start_at and r.end_at=partner.end_at and r.shift_name=partner.shift_name and r.shift_blocks is not distinct from partner.shift_blocks then continue;end if;$old$,$new$if inlist_v2_private.swap_shift_types(r)&&inlist_v2_private.swap_shift_types(partner) then continue;end if;$new$);
 if src=modified then raise exception 'Expected swap search shift validation missing';end if;src=modified;
 modified=replace(src,$old$'department',c.department,'duty'$old$,$new$'department',c.department,'designation',c.designation,'duty'$new$);
 if src=modified then raise exception 'Expected swap candidate designation response missing';end if;src=modified;
 modified=replace(src,$old$return jsonb_build_object('own',inlist_v2_private.swap_roster_json(r),'rows',rows,$old$,$new$return jsonb_build_object('own',inlist_v2_private.swap_roster_json(r),'designation',a.designation,'rows',rows,$new$);
 if src=modified then raise exception 'Expected swap search response missing';end if;execute modified;
end $patch$;

-- Only called inside the authenticated, authorized colleague-accept branch
-- when BOTH developer permission and owner's selected route explicitly allow it.
create or replace function inlist_v2_private.swap_peer_complete(p_org uuid,p_id uuid,p_actor uuid)
returns void language plpgsql set search_path='' as $$
declare req public.inlist_v2_requests%rowtype;ra public.inlist_v2_rosters%rowtype;rb public.inlist_v2_rosters%rowtype;
begin
 select * into req from public.inlist_v2_requests where id=p_id and org_id=p_org for update;
 if not found or req.kind<>'swap' or req.status<>'pending' or req.details->>'partner_id' is distinct from p_actor::text or not coalesce((req.details->>'partner_accepted')::boolean,false) or inlist_v2_private.swap_request_mode(req)<>'peer_only' then raise exception 'Colleague-only approval is not authorized';end if;
 if not exists(select from public.inlist_v2_members m where m.org_id=p_org and m.id=p_actor and m.auth_id=auth.uid() and m.email=inlist_v2_private.verified_email() and m.enabled and not m.suspended) then raise exception 'Only the verified swap colleague can complete this request';end if;
 perform 1 from public.inlist_v2_rosters z where z.org_id=p_org and z.work_date=req.start_date and z.member_id in(req.member_id,p_actor) order by z.id for update;
 perform inlist_v2_private.swap_check_pair(p_org,req.member_id,p_actor,req.start_date,req.details->>'own_version',req.details->>'partner_version',req.id,false);
 select * into ra from public.inlist_v2_rosters where org_id=p_org and member_id=req.member_id and work_date=req.start_date and published and not is_weekly_off;
 select * into rb from public.inlist_v2_rosters where org_id=p_org and member_id=p_actor and work_date=req.start_date and published and not is_weekly_off;
 if ra.id is null or rb.id is null then raise exception 'Published roster missing';end if;
 update public.inlist_v2_rosters set start_at=rb.start_at,end_at=rb.end_at,shift_name=rb.shift_name,shift_blocks=rb.shift_blocks where id=ra.id;
 update public.inlist_v2_rosters set start_at=ra.start_at,end_at=ra.end_at,shift_name=ra.shift_name,shift_blocks=ra.shift_blocks where id=rb.id;
 update public.inlist_v2_requests set status='approved',updated_at=now(),decision_by=p_actor where id=req.id;
 perform inlist_v2_private.workflow_roster_notice(p_org,p_actor,array[req.start_date],'Shift swap approved');
 perform inlist_v2_private.workflow_request_notice(p_org,req.member_id,req.id,'decision');
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'swap_peer_approved',req.id,jsonb_build_object('request_id',req.id,'decision','approved','approval_mode','peer_only'));
end $$;
revoke all on function inlist_v2_private.swap_peer_complete(uuid,uuid,uuid) from public,anon,authenticated;

do $patch$
declare src text;modified text;
begin
 src=pg_get_functiondef('public.inlist_v2_action(text,uuid,jsonb)'::regprocedure);
 modified=replace(src,$old$ if mid is not null and not exists(select from public.inlist_v2_members z where z.id=mid and z.org_id=p_org and z.enabled and inlist_v2_private.can_manage(z,a,'approvals')) then mid=null; end if;
 if k in ('correction','leave','swap') and exists($old$,$new$ if mid is not null and not exists(select from public.inlist_v2_members z where z.id=mid and z.org_id=p_org and z.enabled and inlist_v2_private.can_manage(z,a,'approvals')) then mid=null; end if;
 if k='swap' then
  st=inlist_v2_private.swap_effective_mode(p_org);
  if st='manager_owner' and (mid is null or mid=a.id) then raise exception 'Assign an authorized reporting manager or enable a Developer-approved shortcut';end if;
  if st<>'manager_owner' then mid=null;end if;
  detail=detail||jsonb_build_object('approval_mode',st);
 end if;
 if k in ('correction','leave','swap') and exists($new$);
 if src=modified then raise exception 'Expected reporting manager source missing';end if;src=modified;
 modified=replace(src,$old$ if mid is not null then perform inlist_v2_private.workflow_request_notice(p_org,mid,v_id,'pending');else for x in select id from public.inlist_v2_members where org_id=p_org and role='owner' and enabled and id<>a.id loop perform inlist_v2_private.workflow_request_notice(p_org,x.id,v_id,'pending');end loop;end if;$old$,$new$ if k<>'swap' then
  if mid is not null then perform inlist_v2_private.workflow_request_notice(p_org,mid,v_id,'pending');else for x in select id from public.inlist_v2_members where org_id=p_org and role='owner' and enabled and id<>a.id loop perform inlist_v2_private.workflow_request_notice(p_org,x.id,v_id,'pending');end loop;end if;
 end if;$new$);
 if src=modified then raise exception 'Expected request notification source missing';end if;src=modified;

 modified=replace(src,$old$ elsif st='partner_accept' and r.kind in ('swap','leave') and r.details->>'partner_id'=a.id::text then
 if r.kind='swap' then perform inlist_v2_private.swap_check_pair(p_org,r.member_id,a.id,r.start_date,r.details->>'own_version',r.details->>'partner_version',r.id,false);end if;
 update public.inlist_v2_requests set details=jsonb_set(details,'{partner_accepted}','true'),updated_at=now() where id=r.id; return '{"ok":true}';$old$,$new$ elsif st='partner_accept' and r.kind in ('swap','leave') and r.details->>'partner_id'=a.id::text then
 if r.kind='swap' then
  if coalesce((r.details->>'partner_accepted')::boolean,false) then return '{"ok":true}';end if;
  k=inlist_v2_private.swap_request_mode(r);
  perform inlist_v2_private.swap_check_pair(p_org,r.member_id,a.id,r.start_date,r.details->>'own_version',r.details->>'partner_version',r.id,false);
  if k='manager_owner' and not exists(select from public.inlist_v2_members z where z.org_id=p_org and z.id=r.manager_id and z.enabled and not z.suspended and inlist_v2_private.can_manage(z,m,'approvals')) then raise exception 'Reporting manager is no longer authorized; cancel and reapply';end if;
  update public.inlist_v2_requests set details=jsonb_set(details,'{partner_accepted}','true'),updated_at=now() where id=r.id;
  if k='peer_only' then perform inlist_v2_private.swap_peer_complete(p_org,r.id,a.id);
  elsif k='manager_owner' then perform inlist_v2_private.workflow_request_notice(p_org,r.manager_id,r.id,'pending');
  else for x in select id from public.inlist_v2_members where org_id=p_org and role='owner' and enabled and not suspended and id<>r.member_id loop perform inlist_v2_private.workflow_request_notice(p_org,x.id,r.id,'pending');end loop;end if;
  return '{"ok":true}';
 end if;
 update public.inlist_v2_requests set details=jsonb_set(details,'{partner_accepted}','true'),updated_at=now() where id=r.id; return '{"ok":true}';$new$);
 if src=modified then raise exception 'Expected colleague acceptance source missing';end if;src=modified;

 modified=replace(src,$old$ elsif st='approved' then
 if r.kind='swap' then perform inlist_v2_private.swap_check_pair(p_org,r.member_id,(r.details->>'partner_id')::uuid,r.start_date,r.details->>'own_version',r.details->>'partner_version',r.id,false);end if;
 if (r.kind='swap' or r.kind='leave' and coalesce((r.details->>'handover_required')::boolean,false)) and not coalesce((r.details->>'partner_accepted')::boolean,false) and a.role not in ('owner','admin') then raise exception 'Partner must accept before approval'; end if;
 if r.manager_id is not null and r.status='pending' and a.id=r.manager_id and a.role<>'owner' then st='manager_approved';
 elsif a.role not in ('owner','admin','hr') or r.manager_id is not null and r.status='pending' and a.role<>'owner' then raise exception 'Manager approval required'; end if;
 elsif st<>'rejected'$old$,$new$ elsif st='approved' then
 if r.kind='swap' then
  if not coalesce((r.details->>'partner_accepted')::boolean,false) then raise exception 'The swap colleague must accept before any approval';end if;
  k=inlist_v2_private.swap_request_mode(r);
  perform inlist_v2_private.swap_check_pair(p_org,r.member_id,(r.details->>'partner_id')::uuid,r.start_date,r.details->>'own_version',r.details->>'partner_version',r.id,false);
  if k='peer_only' then raise exception 'Colleague-only swap is finalized at acceptance';
  elsif k='owner_only' then if a.role<>'owner' then raise exception 'Owner final approval required';end if;
  elsif r.status='pending' and a.id=r.manager_id and a.role<>'owner' then st='manager_approved';
  elsif a.role='owner' and (r.status='manager_approved' or (r.status='pending' and a.id=r.manager_id)) then null;
  else raise exception 'Reporting manager approval must precede Owner final approval';end if;
 else
  if r.kind='leave' and coalesce((r.details->>'handover_required')::boolean,false) and not coalesce((r.details->>'partner_accepted')::boolean,false) and a.role not in ('owner','admin') then raise exception 'Partner must accept before approval'; end if;
  if r.manager_id is not null and r.status='pending' and a.id=r.manager_id and a.role<>'owner' then st='manager_approved';
  elsif a.role not in ('owner','admin','hr') or r.manager_id is not null and r.status='pending' and a.role<>'owner' then raise exception 'Manager approval required'; end if;
 end if;
 elsif st<>'rejected'$new$);
 if src=modified then raise exception 'Expected approval hierarchy source missing';end if;execute modified;

 src=pg_get_functiondef('inlist_v2_private.notify_owner_request()'::regprocedure);
 modified=replace(src,$old$if new.manager_id is not null and exists$old$,$new$if new.kind<>'swap' and new.manager_id is not null and exists$new$);
 if src=modified then raise exception 'Expected owner-copy trigger source missing';end if;execute modified;
end $patch$;
