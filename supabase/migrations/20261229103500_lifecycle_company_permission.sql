-- V54: existing Onboarding & Exit access stays ON until Master turns it OFF.
-- No operational feature flags, member, attendance, payroll, roster or biometric records are changed.
-- The existing V5 backup exports this column automatically via to_jsonb.
alter table inlist_v2_private.hr_extension_permissions add column staff_lifecycle boolean not null default true;

create or replace function inlist_v2_private.hr_extension_enabled(p_org uuid,p_key text)
returns boolean language sql stable set search_path='' as $$
 select coalesce((select case p_key when 'recruitment' then p.recruitment
 when 'branch_transfer' then p.branch_transfer when 'employee_feedback' then p.employee_feedback
 when 'smart_roster' then p.smart_roster
 when 'staff_lifecycle' then coalesce(p.staff_lifecycle,true) else false end
 from public.inlist_v2_organizations o
 left join inlist_v2_private.hr_extension_permissions p on p.org_id=o.id
 where o.id=p_org and o.active and o.archived_at is null and o.suspended_at is null),false)
$$;
revoke all on function inlist_v2_private.hr_extension_enabled(uuid,text) from public,anon,authenticated;
create or replace function public.inlist_v2_hr_extension_permissions(p_org uuid,p_action text default 'get',p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare o public.inlist_v2_organizations%rowtype;m public.inlist_v2_members%rowtype;
 p inlist_v2_private.hr_extension_permissions%rowtype;dev boolean; flags jsonb;why text;
begin
 if auth.uid() is null or inlist_v2_private.verified_email() is null then raise exception 'Verified sign in required';end if;
 dev=coalesce(inlist_v2_private.is_verified_developer(),false);
 select * into o from public.inlist_v2_organizations where id=p_org;
 if not found then raise exception 'Company unavailable';end if;
 if not dev then
  select * into m from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid()
   and email=inlist_v2_private.verified_email() and enabled and not suspended and staff_trashed_at is null;
  if not found or not o.active or o.archived_at is not null or o.suspended_at is not null then raise exception 'Company access denied';end if;
 end if;
 if p_action='set' then
  if not dev then raise exception 'Master Developer required';end if;
  if not o.active or o.archived_at is not null or o.suspended_at is not null then raise exception 'Activate company first';end if;
  perform pg_advisory_xact_lock(hashtextextended(p_org::text||':hr_extension_permissions',0));
 elsif p_action is distinct from 'get' then raise exception 'Unknown permissions action';end if;
 select * into p from inlist_v2_private.hr_extension_permissions where org_id=p_org;
 flags=jsonb_build_object('recruitment',coalesce(p.recruitment,false),'branch_transfer',coalesce(p.branch_transfer,false),
 'employee_feedback',coalesce(p.employee_feedback,false),'smart_roster',coalesce(p.smart_roster,false),'staff_lifecycle',coalesce(p.staff_lifecycle,true));
 if p_action='get' then return jsonb_build_object('flags',flags,'company',o.name,'master',dev);end if;
 why=trim(coalesce(p_data->>'reason',''));
 if length(why) not between 3 and 500 then raise exception 'Audit reason required';end if;
 if p_data->'expected' is distinct from flags then raise exception 'Permissions changed; reopen and review';end if;
 if jsonb_typeof(p_data->'flags') is distinct from 'object' or exists (
 select 1 from jsonb_object_keys(flags) k where jsonb_typeof(p_data->'flags'->k) is distinct from 'boolean'
 ) or (select count(*) from jsonb_object_keys(p_data->'flags'))<>5 then raise exception 'Invalid permission values';end if;
 if p_data->'flags'=flags then return jsonb_build_object('flags',flags,'company',o.name,'master',dev);end if;
 insert into inlist_v2_private.hr_extension_permissions(org_id,recruitment,branch_transfer,employee_feedback,smart_roster,staff_lifecycle)
 values(p_org,(p_data->'flags'->>'recruitment')::boolean,(p_data->'flags'->>'branch_transfer')::boolean,
 (p_data->'flags'->>'employee_feedback')::boolean,(p_data->'flags'->>'smart_roster')::boolean,(p_data->'flags'->>'staff_lifecycle')::boolean)
 on conflict(org_id) do update set recruitment=excluded.recruitment,branch_transfer=excluded.branch_transfer,
 employee_feedback=excluded.employee_feedback,smart_roster=excluded.smart_roster,staff_lifecycle=excluded.staff_lifecycle,updated_at=now();
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details)
 values(p_org,auth.uid(),'developer:hr_extension_permissions',p_org,jsonb_build_object('old',flags,'new',p_data->'flags','reason',why));
 return jsonb_build_object('flags',p_data->'flags','company',o.name,'master',dev);
end $$;
revoke all on function public.inlist_v2_hr_extension_permissions(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_hr_extension_permissions(uuid,text,jsonb) to authenticated;

create or replace function public.inlist_v2_staff_lifecycle(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 a public.inlist_v2_members%rowtype;m public.inlist_v2_members%rowtype;o public.inlist_v2_organizations%rowtype;
 src public.inlist_v2_members%rowtype;dest public.inlist_v2_members%rowtype;
 v inlist_v2_private.staff_lifecycle%rowtype;
 master boolean;own boolean;can_pay boolean;can_join boolean;mid uuid;from_id uuid;to_id uuid;today_ist date:=(now() at time zone 'Asia/Kolkata')::date;
 q text;after_code text;st text;why text;n text;joined date;exitdt date;raw_join text;version text;payload jsonb;rows jsonb;preview jsonb;
 chain_ids uuid[];chain_root boolean;ids uuid[];selected_rows jsonb;blocked int;total int;skip_count int;batch_count int;
 gross numeric;other numeric;ded numeric;net numeric;settlement_state text;reference text;existing boolean;
 on_keys text[]:=array['identity','address','qualification','bank','tax','orientation','policy','biometric'];
 ex_keys text[]:=array['notice','handover','assets','documents','accounts','relieving'];
begin
 if auth.uid() is null or inlist_v2_private.verified_email() is null then raise exception 'Verified sign-in required';end if;
 master=coalesce(inlist_v2_private.is_verified_developer(),false) and coalesce((p_data->>'developer')::boolean,false);
 select * into o from public.inlist_v2_organizations where id=p_org and active and archived_at is null and suspended_at is null;
 if not found then raise exception 'Company unavailable';end if;
 if not master then
  perform inlist_v2_private.assert_workspace_available(p_org);
  select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=inlist_v2_private.verified_email() and enabled and not suspended and staff_trashed_at is null;
  if not found or a.role not in ('owner','admin','hr') or not inlist_v2_private.management_allowed(a,'employees') then raise exception 'Employee management access required';end if;
  -- Lock against concurrent permission changes; any previously started operation finishes before OFF is saved.
  perform pg_advisory_xact_lock_shared(hashtextextended(p_org::text||':hr_extension_permissions',0));
  if not inlist_v2_private.hr_extension_enabled(p_org,'staff_lifecycle') then raise exception 'Onboarding & Exit Center disabled by Developer';end if;
 end if;
 own=master or a.role='owner';
 can_pay=own or ('payroll'=any(o.features) and inlist_v2_private.management_allowed(a,'payroll'));
 can_join=master or (a.role='owner' and coalesce((select lp.owner_edit from inlist_v2_private.leave_policy lp where lp.org_id=p_org),true));
 q=left(trim(coalesce(p_data->>'q','')),100);after_code=left(coalesce(p_data->>'after',''),60);st=coalesce(p_data->>'status','all');

 if p_action='list' then
  if st not in ('all','active','inactive','exit','onboarding') then raise exception 'Invalid status';end if;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.employee_code),'[]') into rows from (
   select t.id,t.employee_code,t.name,t.department,t.role,t.enabled,t.suspended,b.name branch,ls.joining_date,vv.exit_date,
        case when vv.member_id is null then false else true end tracked,
        coalesce((select count(*) from jsonb_each(vv.onboarding) e where e.value='true'::jsonb),0) processed,
        coalesce((select count(*) from public.inlist_v2_members sub where sub.org_id=p_org and sub.manager_id=t.id and sub.enabled and not sub.suspended and sub.staff_trashed_at is null and (own or (sub.id<>a.id and inlist_v2_private.can_manage(a,sub,'employees')))),0) as report_count
   from public.inlist_v2_members t left join inlist_v2_private.staff_lifecycle vv on vv.org_id=p_org and vv.member_id=t.id
   left join inlist_v2_private.leave_staff ls on ls.org_id=p_org and ls.member_id=t.id
   left join public.inlist_v2_branches b on b.org_id=p_org and b.id=t.branch_id
   where t.org_id=p_org and t.role<>'owner' and t.staff_trashed_at is null and (own or (t.id<>a.id and inlist_v2_private.can_manage(a,t,'employees')))
   and (q='' or t.employee_code ilike q||'%' or t.name ilike '%'||q||'%' or t.department ilike '%'||q||'%')
   and t.employee_code>after_code and (st='all' or st='active' and t.enabled and not t.suspended or st='inactive' and (not t.enabled or t.suspended) or st='exit' and vv.exit_date is not null or st='onboarding' and (ls.joining_date is null or vv.member_id is null or coalesce((select count(*) from jsonb_each(vv.onboarding) e where e.value='true'::jsonb),0)<8))
   order by t.employee_code limit 50)x;
  return jsonb_build_object('rows',rows,'owner',own,'can_pay',can_pay,'can_join',can_join);
 end if;

 if p_action='manager_choices' then
  from_id=nullif(p_data->>'from_id','')::uuid;
  select * into src from public.inlist_v2_members t where t.org_id=p_org and t.id=from_id and t.role<>'employee' and t.staff_trashed_at is null;
  if not found or (not own and (src.id=a.id or not inlist_v2_private.can_manage(a,src,'employees'))) then raise exception 'Reporting manager outside your scope';end if;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.employee_code),'[]') into rows from
   (select t.id,t.employee_code,t.name,t.role,b.name branch from public.inlist_v2_members t left join public.inlist_v2_branches b on b.org_id=p_org and b.id=t.branch_id
    where t.org_id=p_org and t.id<>from_id and t.role in ('owner','admin','hr','incharge') and t.enabled and not t.suspended and t.staff_trashed_at is null
    and (own or (t.id<>a.id and inlist_v2_private.can_manage(a,t,'employees')))
    and (q='' or t.employee_code ilike q||'%' or t.name ilike '%'||q||'%') and t.employee_code>after_code order by t.employee_code limit 50)x;
  return jsonb_build_object('rows',rows,'source',jsonb_build_object('id',src.id,'name',src.name,'employee_code',src.employee_code));
 end if;

 if p_action in ('manager_preview','manager_apply') then
  from_id=nullif(p_data->>'from_id','')::uuid;to_id=nullif(p_data->>'to_id','')::uuid;
  if from_id is null or to_id is null or from_id=to_id then raise exception 'Choose two different reporting managers';end if;
  -- Serialize lifecycle reassignments per company and lock involved rows on application.
  -- Other existing profile editor updates also take member-row locks.
  if p_action='manager_apply' then
   perform pg_advisory_xact_lock(hashtextextended('staff-lifecycle-manager:'||p_org::text,0));
   perform 1 from public.inlist_v2_members t where t.org_id=p_org and (t.id in (from_id,to_id) or t.manager_id=from_id) order by t.id for update;
  end if;
  select * into src from public.inlist_v2_members t where t.org_id=p_org and t.id=from_id and t.role<>'employee' and t.staff_trashed_at is null;
  if not found or (not own and (src.id=a.id or not inlist_v2_private.can_manage(a,src,'employees'))) then raise exception 'Reporting manager outside your scope';end if;
  select * into dest from public.inlist_v2_members t where t.org_id=p_org and t.id=to_id and t.role in ('owner','admin','hr','incharge') and t.enabled and not t.suspended and t.staff_trashed_at is null;
  if not found or (not own and (dest.id=a.id or not inlist_v2_private.can_manage(a,dest,'employees'))) then raise exception 'Choose an active reporting manager within your scope';end if;
  -- UNION terminates even on a pre-existing cycle. The chain must lead to a root.
  with recursive c(id) as (select to_id union select t.manager_id from public.inlist_v2_members t join c on c.id=t.id where t.org_id=p_org and t.manager_id is not null)
  select array_agg(id),exists(select from public.inlist_v2_members t join c on c.id=t.id where t.org_id=p_org and t.manager_id is null) into chain_ids,chain_root from c;
  if not chain_root then raise exception 'Destination reporting hierarchy is cyclic or incomplete';end if;
  if p_action='manager_apply' then
   perform 1 from public.inlist_v2_members t where t.org_id=p_org and t.id=any(chain_ids) order by t.id for update;
   with recursive c(id) as (select to_id union select t.manager_id from public.inlist_v2_members t join c on c.id=t.id where t.org_id=p_org and t.manager_id is not null)
   select array_agg(id),exists(select from public.inlist_v2_members t join c on c.id=t.id where t.org_id=p_org and t.manager_id is null) into ids,chain_root from c;
   if not chain_root or not (chain_ids@>ids and chain_ids<@ids) then raise exception 'Reporting hierarchy changed; preview again';end if;
  end if;
  with scoped as (
   select t.id,t.employee_code,t.name,t.branch_id,t.role,t.manager_id,t.enabled,t.suspended,t.developer_locked_fields,
    case when not t.enabled or t.suspended then 'inactive'
     when 'manager_id'=any(coalesce(t.developer_locked_fields,'{}'::text[])) then 'developer_locked'
     when t.id=any(chain_ids) then 'would_create_cycle'
     when dest.role<>'owner' and (t.branch_id is null or dest.branch_id is distinct from t.branch_id) then 'different_branch'
     else 'eligible' end as eligibility
   from public.inlist_v2_members t where t.org_id=p_org and t.manager_id=from_id and t.role<>'owner' and t.staff_trashed_at is null and (own or (t.id<>a.id and inlist_v2_private.can_manage(a,t,'employees')))
  ), batch as (select * from scoped where eligibility='eligible' order by employee_code limit 100)
  select coalesce((select jsonb_agg(jsonb_build_object('id',id,'employee_code',employee_code,'name',name,'branch_id',branch_id,'role',role) order by employee_code) from batch),'[]'),
   coalesce((select array_agg(id order by employee_code) from batch),'{}'::uuid[]),
   (select count(*)::int from scoped), (select count(*)::int from scoped where eligibility<>'eligible')
   into selected_rows,ids,total,blocked;
  batch_count=cardinality(ids);skip_count=total-blocked-batch_count;
  preview=jsonb_build_object('source',jsonb_build_object('id',src.id,'name',src.name,'employee_code',src.employee_code),'destination',jsonb_build_object('id',dest.id,'name',dest.name,'employee_code',dest.employee_code,'branch_id',dest.branch_id,'role',dest.role),'rows',selected_rows,'count',batch_count,'blocked',blocked,'more',skip_count,'visible_total',total);
  version=md5(preview::text||coalesce((select string_agg(t.id::text||':'||coalesce(t.manager_id::text,''),',' order by t.id) from public.inlist_v2_members t where t.org_id=p_org and t.id=any(chain_ids)),''));
  if p_action='manager_preview' then return preview||jsonb_build_object('version',version);end if;
  why=trim(coalesce(p_data->>'reason',''));
  if p_data->'confirmed' is distinct from 'true'::jsonb or p_data->>'version' is distinct from version or length(why) not between 3 and 500 or batch_count<1 then raise exception 'Explicit confirmation and current preview required; review again';end if;
  update public.inlist_v2_members set manager_id=to_id where org_id=p_org and id=any(ids) and manager_id=from_id;
  get diagnostics batch_count=row_count;
  if batch_count<>cardinality(ids) then raise exception 'Staff changed; preview again';end if;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'lifecycle_manager_reassign',from_id,jsonb_build_object('new_manager_id',to_id,'member_ids',to_jsonb(ids),'count',batch_count,'reason',why));
  return jsonb_build_object('ok',true,'count',batch_count,'blocked',blocked,'more',skip_count);
 end if;

 if p_action is null or p_action not in ('get','join','onboard','exit','settlement') then raise exception 'Unknown employee lifecycle action';end if;
 mid=nullif(p_data->>'member_id','')::uuid;
 if p_action<>'get' then
  perform 1 from public.inlist_v2_members t where t.org_id=p_org and t.id=mid for update;
 end if;
 select * into m from public.inlist_v2_members t where t.org_id=p_org and t.id=mid and t.role<>'owner' and t.staff_trashed_at is null and (own or (t.id<>a.id and inlist_v2_private.can_manage(a,t,'employees')));
 if not found then raise exception 'Employee outside your scope';end if;
 select * into v from inlist_v2_private.staff_lifecycle t where t.org_id=p_org and t.member_id=mid;
 existing=found;
 select l.joining_date into joined from inlist_v2_private.leave_staff l where l.org_id=p_org and l.member_id=mid;
 raw_join=coalesce(nullif(m.personal_details->>'joining_date',''),nullif(m.personal_details->>'join_date',''));
 if joined is null and raw_join~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
  begin joined=raw_join::date; exception when others then joined=null;end;
  if joined<date '1900-01-01' or joined>today_ist then joined=null;end if;
 end if;
 version=md5(coalesce(to_jsonb(v)::text,'new')||'|'||coalesce(joined::text,'')||'|'||coalesce(m.staff_trashed_at::text,'')||'|'||m.enabled::text||'|'||m.suspended::text);
 if p_action='get' then
  return jsonb_build_object('member',jsonb_build_object('id',m.id,'employee_code',m.employee_code,'name',m.name,'department',m.department,'designation',m.designation,'role',m.role,'enabled',m.enabled,'suspended',m.suspended,'reports',(select count(*) from public.inlist_v2_members t where t.org_id=p_org and t.manager_id=m.id and t.enabled and not t.suspended and t.staff_trashed_at is null and (own or (t.id<>a.id and inlist_v2_private.can_manage(a,t,'employees'))))),
   'joining_date',joined,'canonical_joining',exists(select from inlist_v2_private.leave_staff s where s.org_id=p_org and s.member_id=mid and s.joining_date is not null),
   'can_join',can_join,'can_pay',can_pay,'version',version,
   'onboarding',coalesce(v.onboarding,'{}'),'onboarding_note',coalesce(v.onboarding_note,''),'exit_date',v.exit_date,'exit_reason',coalesce(v.exit_reason,''),'exit_checklist',coalesce(v.exit_checklist,'{}'),
   'settlement',case when can_pay then coalesce(v.settlement,'{}') else jsonb_build_object('state',coalesce(v.settlement->>'state','not_started')) end,
   'salary_setup',case when can_pay then inlist_v2_private.appointment_salary(p_org,mid) is not null end,
   'appointment_state',case when own or ('documents'=any(o.features) and inlist_v2_private.can_manage(a,m,'documents')) then coalesce((select l.state from inlist_v2_private.appointment_letters l where l.org_id=p_org and l.member_id=mid and l.deleted_at is null order by l.created_at desc,l.id desc limit 1),'not_created') end,
   'documents',case when own or ('documents'=any(o.features) and inlist_v2_private.can_manage(a,m,'documents')) then (select jsonb_build_object('approved',count(*) filter(where data->>'review_status'='approved'),'pending',count(*) filter(where coalesce(data->>'review_status','pending')='pending')) from public.inlist_v2_records t where t.org_id=p_org and t.member_id=mid and t.kind='document') end);
 end if;
 if p_data->>'version' is distinct from version then raise exception 'Employee lifecycle changed; reopen to review';end if;
 why=trim(coalesce(p_data->>'reason',''));
 if length(why) not between 3 and 500 then raise exception 'Enter change reason (3–500 characters)';end if;
 if p_action='join' then
  if not can_join then raise exception 'Joining date requires Owner or Master Developer permission';end if;
  if joined is not null then raise exception 'Joining date already exists; use Leave Center to review or correct it';end if;
  if p_data->'confirmed' is distinct from 'true'::jsonb then raise exception 'Confirm actual joining date';end if;
  joined=(p_data->>'joining_date')::date;
  if joined is null or joined<date '1900-01-01' or joined>today_ist then raise exception 'Enter actual joining date up to today';end if;
  perform inlist_v2_private.leave_lock(mid);
  insert into inlist_v2_private.leave_staff(org_id,member_id,joining_date,checked_at) values(p_org,mid,joined,null)
    on conflict(member_id) do update set joining_date=excluded.joining_date,checked_at=null
    where inlist_v2_private.leave_staff.org_id=p_org and inlist_v2_private.leave_staff.joining_date is null;
  if not found then raise exception 'Joining date already exists; reopen';end if;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'lifecycle_joining_date',mid,jsonb_build_object('joining_date',joined,'reason',why));
  return jsonb_build_object('ok',true,'joining_date',joined);
 end if;
 insert into inlist_v2_private.staff_lifecycle(org_id,member_id) values(p_org,mid) on conflict(member_id) do nothing;
 if p_action='onboard' then
  payload=inlist_v2_private.lifecycle_checklist(p_data->'checklist',on_keys);n=trim(coalesce(p_data->>'note',''));
  if length(n)>1000 then raise exception 'Note is too long';end if;
  update inlist_v2_private.staff_lifecycle set onboarding=payload,onboarding_note=n,updated_at=clock_timestamp() where org_id=p_org and member_id=mid;
 elsif p_action='exit' then
  exitdt=nullif(p_data->>'exit_date','')::date;n=trim(coalesce(p_data->>'exit_reason',''));
  if exitdt is null or exitdt<date '1900-01-01' or (joined is not null and exitdt<joined) or exitdt>today_ist+366 or length(n) not between 3 and 500 then raise exception 'Enter valid exit date and reason';end if;
  payload=inlist_v2_private.lifecycle_checklist(p_data->'checklist',ex_keys);
  update inlist_v2_private.staff_lifecycle set exit_date=exitdt,exit_reason=n,exit_checklist=payload,updated_at=clock_timestamp() where org_id=p_org and member_id=mid;
 elsif p_action='settlement' then
  if not can_pay then raise exception 'Payroll management permission required';end if;
  if v.exit_date is null then raise exception 'Record exit date first';end if;
  settlement_state=p_data->>'state';reference=trim(coalesce(p_data->>'reference',''));
  if settlement_state is null or settlement_state not in ('estimate','reviewed','recorded_externally') or length(reference)>500 then raise exception 'Invalid settlement state';end if;
  if p_data->'confirmed' is distinct from 'true'::jsonb then raise exception 'Confirm manual record only';end if;
  if settlement_state='recorded_externally' and (v.exit_date>today_ist or length(reference)<3) then raise exception 'Actual exit date and external settlement reference required';end if;
  gross=round(coalesce((p_data->>'earnings')::numeric,0),2);other=round(coalesce((p_data->>'other_due')::numeric,0),2);ded=round(coalesce((p_data->>'deductions')::numeric,0),2);
  if gross<0 or other<0 or ded<0 or greatest(gross,other,ded)>100000000 or ded>gross+other then raise exception 'Enter valid non-negative manual settlement amounts';end if;
  net=gross+other-ded;
  payload=jsonb_build_object('state',settlement_state,'earnings',gross,'other_due',other,'deductions',ded,'net_estimate',net,'reference',reference,'recorded_at',now());
  update inlist_v2_private.staff_lifecycle set settlement=payload,updated_at=clock_timestamp() where org_id=p_org and member_id=mid;
 end if;
 -- Audit records intentionally omit private financial amounts and free-text checklist contents.
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'lifecycle_'||p_action,mid,jsonb_build_object('reason',why,'state',settlement_state,'exit_date',exitdt));
 return jsonb_build_object('ok',true);
end $$;
revoke all on function public.inlist_v2_staff_lifecycle(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_staff_lifecycle(uuid,text,jsonb) to authenticated;
