-- V63: developer final approval is an actual atomic roster exchange, not a status override.
-- This preserves colleague consent, existing eligibility, both original roster versions,
-- company scopes, request history and the approved-swap lock from V62.
create or replace function public.inlist_v2_developer_swap_approval(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 req public.inlist_v2_requests%rowtype;
 ra public.inlist_v2_rosters%rowtype; rb public.inlist_v2_rosters%rowtype;
 partner uuid; reason text; q text; filter text; page_no int; version text; pair jsonb;
 staff_a jsonb; staff_b jsonb; rows jsonb; actor_label text;
begin
 if auth.uid() is null or inlist_v2_private.verified_email() is null
 or not (coalesce(inlist_v2_private.is_verified_developer(),false)
 or (coalesce(inlist_v2_private.regional_can(p_org,'approvals'),false) and coalesce(inlist_v2_private.regional_can(p_org,'roster'),false))) then
  raise exception 'Developer approvals and roster permission required' using errcode='42501';
 end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 if not exists(select 1 from public.inlist_v2_organizations o where o.id=p_org and o.active and o.archived_at is null and o.suspended_at is null) then
  raise exception 'Organization unavailable';
 end if;
 if p_action='list' then
  q=left(trim(coalesce(p_data->>'q','')),100);
  filter=coalesce(p_data->>'status','pending');
  page_no=coalesce((p_data->>'page')::int,0);
  if page_no not between 0 and 10000 or filter not in ('pending','approved','all') then raise exception 'Invalid request review filter';end if;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.start_date,x.id),'[]'::jsonb) into rows
  from (select r.id,r.start_date,r.end_date,r.kind,r.status,r.created_at,
         a.employee_code,a.name,b.employee_code partner_code,b.name partner_name,
         coalesce(r.details->>'partner_accepted'='true',false) partner_accepted,
         coalesce(r.details->>'developer_final_approved'='true',false) developer_final_approved
        from public.inlist_v2_requests r
        join public.inlist_v2_members a on a.id=r.member_id and a.org_id=r.org_id
        left join public.inlist_v2_members b on b.id::text=r.details->>'partner_id' and b.org_id=r.org_id
        where r.org_id=p_org and r.kind='swap'
        and (filter='all' or filter='pending' and r.status in ('pending','manager_approved') or filter='approved' and r.status='approved')
        and (q='' or a.employee_code ilike q||'%' or a.name ilike '%'||q||'%' or b.employee_code ilike q||'%' or b.name ilike '%'||q||'%')
        order by r.start_date,r.id limit 51 offset page_no*50)x;
  return jsonb_build_object('rows',case when jsonb_array_length(rows)>50 then rows-50 else rows end,'more',jsonb_array_length(rows)>50);
 end if;
 if p_action is null or p_action not in ('preview','approve') then raise exception 'Unknown Developer Shift Swap action'; end if;
 select * into req from public.inlist_v2_requests where org_id=p_org and id=(p_data->>'id')::uuid and kind='swap' for update;
 if not found or req.status not in ('pending','manager_approved') then raise exception 'Shift swap is not pending'; end if;
 if req.details->>'partner_accepted' is distinct from 'true' then raise exception 'The swap colleague must Accept first';end if;
 if req.start_date is null or req.end_date is distinct from req.start_date then raise exception 'Only single-date shift swaps can be approved';end if;
 partner=(req.details->>'partner_id')::uuid;
 if partner is null or partner=req.member_id then raise exception 'Invalid shift swap colleague';end if;
 if exists(select 1 from public.inlist_v2_members m where m.org_id=p_org and m.id in(req.member_id,partner) and m.auth_id=auth.uid()) then
  raise exception 'A Developer cannot approve their own staff shift swap';
 end if;
 version=md5(to_jsonb(req)::text);
 if p_action='approve' then
  reason=trim(coalesce(p_data->>'reason',''));
  if p_data->>'confirmed' is distinct from 'true' or length(reason) not between 3 and 1000 then raise exception 'Confirm both rosters and enter an audit reason';end if;
  if p_data->>'version' is distinct from version then raise exception 'Request changed. Open the approval preview again.';end if;
 end if;
 -- Lock the same two duty rows in the same order as normal final approval.
 perform 1 from public.inlist_v2_rosters z where z.org_id=p_org and z.work_date=req.start_date
 and z.member_id in(req.member_id,partner) order by z.id for update;
 -- Reuse normal policy, eligibility, quota, leave, punch and cutoff validation;
 -- require the exact original versions that both colleagues agreed to.
 pair=inlist_v2_private.swap_check_pair(p_org,req.member_id,partner,req.start_date,
 req.details->>'own_version',req.details->>'partner_version',req.id,true);
 select * into ra from public.inlist_v2_rosters where org_id=p_org and member_id=req.member_id and work_date=req.start_date and published and not is_weekly_off;
 select * into rb from public.inlist_v2_rosters where org_id=p_org and member_id=partner and work_date=req.start_date and published and not is_weekly_off;
 if ra.id is null or rb.id is null then raise exception 'Published roster missing';end if;
 select jsonb_build_object('name',m.name,'employee_code',m.employee_code) into staff_a from public.inlist_v2_members m where m.org_id=p_org and m.id=req.member_id;
 select jsonb_build_object('name',m.name,'employee_code',m.employee_code) into staff_b from public.inlist_v2_members m where m.org_id=p_org and m.id=partner;
 if p_action='preview' then
  return pair||jsonb_build_object('id',req.id,'version',version,'date',req.start_date,'status',req.status,'reason',req.reason,
    'approval_mode',req.details->>'approval_mode','requester',staff_a,'colleague',staff_b);
 end if;
 -- Both shifts move together or neither moves. Keep the original request and actor audit.
 update public.inlist_v2_rosters set start_at=rb.start_at,end_at=rb.end_at,shift_name=rb.shift_name,shift_blocks=rb.shift_blocks where id=ra.id;
 update public.inlist_v2_rosters set start_at=ra.start_at,end_at=ra.end_at,shift_name=ra.shift_name,shift_blocks=ra.shift_blocks where id=rb.id;
 actor_label=case when inlist_v2_private.is_verified_developer() then 'Master Developer' else 'Regional Developer' end;
 update public.inlist_v2_requests set status='approved',updated_at=now(),decision_by=null,
 details=details||jsonb_build_object('developer_final_approved',true,'developer_final_label',actor_label)
 where id=req.id;
 perform inlist_v2_private.workflow_request_notice(p_org,req.member_id,req.id,'decision');
 perform inlist_v2_private.workflow_roster_notice(p_org,partner,array[req.start_date],'Shift swap approved');
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details)
 values(p_org,auth.uid(),'developer:swap_final_approved',req.id,jsonb_build_object(
  'reason',reason,'previous_status',req.status,'decision','approved','approval_mode',req.details->>'approval_mode',
  'requester_id',req.member_id,'partner_id',partner,'duty_date',req.start_date,'own_before',to_jsonb(ra),'partner_before',to_jsonb(rb),
  'own_after',inlist_v2_private.swap_roster_json((select z from public.inlist_v2_rosters z where z.id=ra.id)),
  'partner_after',inlist_v2_private.swap_roster_json((select z from public.inlist_v2_rosters z where z.id=rb.id))));
 return jsonb_build_object('ok',true,'id',req.id,'date',req.start_date,'status','approved');
end $$;
revoke all on function public.inlist_v2_developer_swap_approval(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_developer_swap_approval(uuid,text,jsonb) to authenticated;
