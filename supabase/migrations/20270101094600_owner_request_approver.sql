-- V99: show the recorded decision maker to the Owner on existing request lists.
-- No request status, attendance, leave balance, or historical record is changed.
-- New decisions include an immutable identity snapshot in the existing audit.
create index if not exists inlist_v2_request_decision_audit_idx
 on public.inlist_v2_audit(org_id,(coalesce(details->>'request_id',item_id::text)),created_at desc,id desc)
 where action in ('request_decide','swap_peer_approved','control:request_override','developer:swap_final_approved');

-- This helper is invoked only on server-held audit rows; do not expose raw audit
-- details, staff emails, or user UUIDs through the Owner request snapshot.
create function inlist_v2_private.request_decision_actor(e public.inlist_v2_audit)
returns jsonb language plpgsql stable set search_path='' as $$
declare captured jsonb; m public.inlist_v2_members%rowtype; st text;
begin
 st=coalesce(e.details->>'decision',e.details->>'status');
 if e.action in ('control:request_override','developer:swap_final_approved') then
  return jsonb_build_object('name',coalesce(e.details#>>'{decision_actor,name}','Developer'),'role',coalesce(e.details#>>'{decision_actor,role}','developer'),'employee_code',null,'decision',st,'at',e.created_at,'profile_only',false);
 end if;
 captured=e.details->'decision_actor';
 if jsonb_typeof(captured)='object' and nullif(captured->>'name','') is not null then
  return jsonb_build_object('name',captured->>'name','role',captured->>'role','employee_code',captured->>'employee_code','decision',st,'at',e.created_at,'profile_only',false);
 end if;
 -- Legacy records contain the auth actor ID, not a historical name snapshot.
 -- Resolve a unique same-company member; explicitly mark as current profile.
 select * into m from public.inlist_v2_members z where z.org_id=e.org_id and z.auth_id=e.actor
 and (select count(*) from public.inlist_v2_members zz where zz.org_id=e.org_id and zz.auth_id=e.actor)=1;
 if not found then return jsonb_build_object('decision',st,'at',e.created_at,'name',null,'profile_only',false);end if;
 return jsonb_build_object('name',m.name,'role',m.role,'employee_code',m.employee_code,'decision',st,'at',e.created_at,'profile_only',true);
end $$;
revoke all on function inlist_v2_private.request_decision_actor(public.inlist_v2_audit) from public,anon,authenticated;

create function inlist_v2_private.owner_request_decision(r public.inlist_v2_requests)
returns jsonb language plpgsql stable set search_path='' as $$
declare latest public.inlist_v2_audit%rowtype; prior public.inlist_v2_audit%rowtype; m public.inlist_v2_members%rowtype; current_actor jsonb; manager_actor jsonb; matched boolean=false;
begin
 if r.status not in ('approved','manager_approved','rejected','cancelled') then return null;end if;
 select * into latest from public.inlist_v2_audit e
 where e.org_id=r.org_id and coalesce(e.details->>'request_id',e.item_id::text)=r.id::text
 and e.action in ('request_decide','swap_peer_approved','control:request_override','developer:swap_final_approved')
 order by e.created_at desc,e.id desc limit 1;
 -- Match the current request's actor and decision to its newest event. A
 -- previous approval after reopening a request must never be shown as current.
 if found and coalesce(latest.details->>'decision',latest.details->>'status')=r.status
 and latest.created_at<=r.updated_at then
  if r.decision_by is null then
   matched=latest.action in ('control:request_override','developer:swap_final_approved') and latest.created_at=r.updated_at;
  else
   matched=latest.action in ('request_decide','swap_peer_approved') and
    (latest.details#>>'{decision_actor,member_id}'=r.decision_by::text or
     (not latest.details?'decision_actor' and exists(select 1 from public.inlist_v2_members x where x.org_id=r.org_id and x.id=r.decision_by and x.auth_id=latest.actor)));
  end if;
 end if;
 if matched then
  current_actor=inlist_v2_private.request_decision_actor(latest);
  -- Preserve the preceding manager review if the final approver differs. The
  -- immediately previous decision must be manager_approved: no reopened cycle.
  if r.status='approved' then
   select * into prior from public.inlist_v2_audit e where e.org_id=r.org_id and coalesce(e.details->>'request_id',e.item_id::text)=r.id::text
   and e.action in ('request_decide','swap_peer_approved','control:request_override','developer:swap_final_approved')
   and (e.created_at,e.id)<(latest.created_at,latest.id)
   order by e.created_at desc,e.id desc limit 1;
   if found and coalesce(prior.details->>'decision',prior.details->>'status')='manager_approved'
      and prior.action='request_decide' then manager_actor=inlist_v2_private.request_decision_actor(prior);end if;
  end if;
 elsif r.decision_by is not null then
  -- Some imported/legacy decisions have no matching audit time. Use only
  -- the recorded same-company member; do not fabricate an approval timestamp.
  select * into m from public.inlist_v2_members z where z.org_id=r.org_id and z.id=r.decision_by;
  if found then current_actor=jsonb_build_object('name',m.name,'role',m.role,'employee_code',m.employee_code,'decision',r.status,'at',null,'profile_only',true);end if;
 end if;
 return jsonb_build_object('current',current_actor,'manager_review',manager_actor);
end $$;
revoke all on function inlist_v2_private.owner_request_decision(public.inlist_v2_requests) from public,anon,authenticated;

do $m$
declare src text; revised text;
begin
 src=pg_get_functiondef('public.inlist_v2_action(text,uuid,jsonb)'::regprocedure);
 revised=replace(src,$old$when p_action='request_decide' then jsonb_build_object('request_id',r.id,'decision',st) else$old$,$new$when p_action='request_decide' then jsonb_build_object('request_id',r.id,'decision',st,'decision_actor',jsonb_build_object('member_id',a.id,'name',a.name,'role',a.role,'employee_code',a.employee_code)) else$new$);
 if revised=src then raise exception 'V99 decision audit anchor missing';end if;
 execute revised;

 src=pg_get_functiondef('inlist_v2_private.swap_peer_complete(uuid,uuid,uuid)'::regprocedure);
 revised=replace(src,$old$jsonb_build_object('request_id',req.id,'decision','approved','approval_mode','peer_only')$old$,$new$jsonb_build_object('request_id',req.id,'decision','approved','approval_mode','peer_only','decision_actor',(select jsonb_build_object('member_id',m.id,'name',m.name,'role',m.role,'employee_code',m.employee_code) from public.inlist_v2_members m where m.id=p_actor and m.org_id=p_org))$new$);
 if revised=src then raise exception 'V99 peer decision audit anchor missing';end if;
 execute revised;

 src=pg_get_functiondef('public.inlist_v2_control(uuid,text,jsonb)'::regprocedure);
 revised=replace(src,$old$jsonb_build_object('reason',reason,'status',st));$old$,$new$jsonb_build_object('reason',reason,'status',st)||case when p_action='request_override' then jsonb_build_object('decision_actor',jsonb_build_object('name',case when inlist_v2_private.is_verified_developer() then 'Master Developer' else 'Regional Developer' end,'role','developer')) else '{}'::jsonb end);$new$);
 if revised=src then raise exception 'V99 developer override audit anchor missing';end if;
 execute revised;

 src=pg_get_functiondef('public.inlist_v2_developer_swap_approval(uuid,text,jsonb)'::regprocedure);
 revised=replace(src,$old$'reason',reason,'previous_status',req.status,'decision','approved','approval_mode',$old$,$new$'reason',reason,'previous_status',req.status,'decision','approved','decision_actor',jsonb_build_object('name',case when inlist_v2_private.is_verified_developer() then 'Master Developer' else 'Regional Developer' end,'role','developer'),'approval_mode',$new$);
 if revised=src then raise exception 'V99 final swap audit anchor missing';end if;
 execute revised;

 src=pg_get_functiondef('public.inlist_v2_snapshot(uuid)'::regprocedure);
 revised=replace(src,$old$'requests',coalesce((select jsonb_agg(r order by r.created_at desc) from public.inlist_v2_requests r$old$,$new$'requests',coalesce((select jsonb_agg(case when a.role='owner' and not a.suspended and inlist_v2_private.member_feature_allowed(a,'approvals') then to_jsonb(r)||jsonb_build_object('decision_receipt',inlist_v2_private.owner_request_decision(r)) else to_jsonb(r) end order by r.created_at desc) from public.inlist_v2_requests r$new$);
 if revised=src then raise exception 'V99 Owner snapshot anchor missing';end if;
 execute revised;
end $m$;
