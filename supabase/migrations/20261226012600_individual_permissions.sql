alter table public.inlist_v2_members add column if not exists developer_blocked_features text[] not null default '{}';
alter table public.inlist_v2_members add column if not exists developer_management_permissions text[];
create or replace function inlist_v2_private.member_feature_allowed(p_actor public.inlist_v2_members,p_feature text)
returns boolean language sql stable set search_path='' as $$ select coalesce(not(p_feature=any(p_actor.developer_blocked_features)),true) $$;
revoke all on function inlist_v2_private.member_feature_allowed(public.inlist_v2_members,text) from public,anon,authenticated;
create or replace function inlist_v2_private.management_allowed(p_actor public.inlist_v2_members,p_feature text)
returns boolean language sql stable security definer set search_path='' as $$
 select coalesce(p_actor.enabled and not p_actor.suspended and inlist_v2_private.member_feature_allowed(p_actor,p_feature) and
 (p_actor.role='owner' or p_actor.role in ('admin','hr','incharge') and
 case when p_actor.developer_management_permissions is not null then p_feature=any(p_actor.developer_management_permissions)
 else (select (role_permissions->p_actor.role)?p_feature from public.inlist_v2_organizations where id=p_actor.org_id) end),false)
$$;
revoke all on function inlist_v2_private.management_allowed(public.inlist_v2_members,text) from public,anon,authenticated;
create or replace function inlist_v2_private.can_manage(p_actor public.inlist_v2_members,p_target public.inlist_v2_members,p_feature text)
returns boolean language sql stable security definer set search_path='' as $$
 select coalesce(p_actor.org_id=p_target.org_id and inlist_v2_private.management_allowed(p_actor,p_feature) and (
 p_actor.role='owner' or (p_actor.role in ('admin','hr','incharge') and (p_target.role not in ('owner','admin','hr') or p_target.id=p_actor.id)
 and ((p_actor.role in ('admin','hr') and p_actor.branch_id is not null and p_target.branch_id=p_actor.branch_id) or (p_actor.role='incharge' and p_target.manager_id=p_actor.id)))),false)
$$;

create or replace function inlist_v2_private.guard_developer_permission_changes() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if (new.developer_blocked_features is distinct from old.developer_blocked_features or new.developer_management_permissions is distinct from old.developer_management_permissions) and not inlist_v2_private.is_verified_developer() then raise exception 'Only a verified developer can change individual permissions'; end if;
 return new;
end $$;
revoke all on function inlist_v2_private.guard_developer_permission_changes() from public,anon,authenticated;
create trigger inlist_v2_individual_permissions before update on public.inlist_v2_members for each row execute function inlist_v2_private.guard_developer_permission_changes();

create or replace function public.inlist_v2_developer_permissions(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare m public.inlist_v2_members%rowtype;o public.inlist_v2_organizations%rowtype;allowed text[]:=array['attendance','roster','leave','overtime','approvals','chat','documents','profile','payroll','policies','holidays','directory','notifications','reports','geo','qr','biometric','employees'];delegated text[]:=array['employees','attendance','roster','leave','approvals','overtime','documents','policies','holidays','payroll','reports','chat','geo','qr','biometric','notifications'];blocks text[];mgmt text[];lt text[];why text;
begin
 if not inlist_v2_private.is_verified_developer() then raise exception 'Verified developer required';end if;
 select * into o from public.inlist_v2_organizations where id=p_org;if not found then raise exception 'Company not found';end if;
 select * into m from public.inlist_v2_members where org_id=p_org and id=(p_data->>'member_id')::uuid;if not found then raise exception 'Staff not found';end if;
 if p_action='get' then return jsonb_build_object('role',m.role,'name',m.name,'blocked',m.developer_blocked_features,'override',m.developer_management_permissions,'role_default',coalesce(o.role_permissions->m.role,'[]'::jsonb),'available',o.features,'lockable',allowed,'delegated',delegated,'version',md5(to_jsonb(m)::text),'payslip_access',m.payslip_access,'appointment_access',m.appointment_access,'leave_types',m.leave_types);end if;
 if p_action<>'save' then raise exception 'Unknown permission action';end if;
 select * into m from public.inlist_v2_members where id=m.id and org_id=p_org for update;
 if p_data->>'version' is distinct from md5(to_jsonb(m)::text) then raise exception 'Staff changed; reopen permissions';end if;
 why=trim(coalesce(p_data->>'reason',''));if length(why) not between 3 and 1000 then raise exception 'Audit reason required';end if;
 if jsonb_typeof(p_data->'blocked') is distinct from 'array' or jsonb_typeof(p_data->'leave_types') is distinct from 'array' or exists(select from jsonb_array_elements(p_data->'blocked') x where jsonb_typeof(x)<>'string') or exists(select from jsonb_array_elements_text(p_data->'blocked') x where not x=any(allowed)) then raise exception 'Invalid individual permissions';end if;
 blocks=array(select distinct x from jsonb_array_elements_text(p_data->'blocked') x order by x);
 if p_data->'override' <> 'null'::jsonb and p_data ? 'override' then
  if m.role not in ('admin','hr','incharge') or jsonb_typeof(p_data->'override') is distinct from 'array' or exists(select from jsonb_array_elements_text(p_data->'override') x where not x=any(delegated)) then raise exception 'Invalid delegated permission override';end if;
  mgmt=array(select distinct x from jsonb_array_elements_text(p_data->'override') x order by x);
 end if;
 if exists(select from jsonb_array_elements_text(p_data->'leave_types') x where x not in ('Unpaid Leave','CL','PL','OL','CO Leave','Sick Leave','Other')) then raise exception 'Invalid leave entitlement';end if;
 lt=array(select distinct x from (select value x from jsonb_array_elements_text(p_data->'leave_types') union select 'Unpaid Leave')q order by x);
 update public.inlist_v2_members set developer_blocked_features=blocks,developer_management_permissions=mgmt,payslip_access=coalesce((p_data->>'payslip_access')::boolean,false),appointment_access=coalesce((p_data->>'appointment_access')::boolean,false),leave_types=lt where id=m.id and org_id=p_org;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'developer:individual_permissions',m.id,jsonb_build_object('reason',why,'changed_fields',jsonb_build_array('module_access','management_permissions','payslip_access','appointment_access','leave_types'),'blocked_features',blocks,'delegated_permissions',mgmt));
 return '{"ok":true}';
end $$;
revoke all on function public.inlist_v2_developer_permissions(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_developer_permissions(uuid,text,jsonb) to authenticated;
;

CREATE OR REPLACE FUNCTION public.inlist_v2_action(p_action text, p_org uuid DEFAULT NULL::uuid, p_data jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 e text; a public.inlist_v2_members%rowtype; m public.inlist_v2_members%rowtype; o public.inlist_v2_organizations%rowtype; b public.inlist_v2_branches%rowtype; r public.inlist_v2_requests%rowtype; t public.inlist_v2_threads%rowtype; q public.inlist_v2_qr_tokens%rowtype;
 v_id uuid; mid uuid; d date; d2 date; f text; k text; st text; detail jsonb; calc jsonb; days jsonb; dates jsonb; n int; x record; lat double precision; lng double precision; dist double precision; ts timestamptz; te timestamptz; swap_a public.inlist_v2_rosters%rowtype; swap_b public.inlist_v2_rosters%rowtype; dir text; resp jsonb; salary public.inlist_v2_records%rowtype; scheduled int; worked int; paidleave int; absent int; partial int; late int; grace int; threshold int; penalty numeric; day_rate numeric; gross numeric; fixed_deduction numeric; attendance_deduction numeric; file_id uuid; roles text[]; allowed text[];
begin
 e=inlist_v2_private.verified_email(); if e is null then raise exception 'Verified email required'; end if;
 if p_action='register_org' then
 if length(trim(coalesce(p_data->>'name','')))<2 or length(trim(coalesce(p_data->>'person','')))<2 then raise exception 'Organization and owner name required'; end if;
 insert into public.inlist_v2_organizations(code,name,org_type) values('IN-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,10)),left(trim(p_data->>'name'),150),left(coalesce(p_data->>'type','Other'),60)) returning id into v_id;
 insert into public.inlist_v2_branches(org_id,code,name) values(v_id,'MAIN','Main Branch') returning id into mid;
 insert into public.inlist_v2_members(org_id,auth_id,email,employee_code,name,role,branch_id) values(v_id,auth.uid(),e,'OWNER',left(trim(p_data->>'person'),100),'owner',mid);
 return jsonb_build_object('id',v_id);
 elsif p_action='join' then
 update public.inlist_v2_members set auth_id=auth.uid() where org_id=p_org and email=e and auth_id is null and enabled returning id into v_id;
 if v_id is null then raise exception 'No matching invitation for verified email'; end if; return jsonb_build_object('id',v_id);
 elsif p_action='developer_update' then
 if not exists(select from public.inlist_v2_developers where email=e and enabled) then raise exception 'Developer required'; end if;
 select * into o from public.inlist_v2_organizations where id=p_org for update; if not found then raise exception 'Unknown organization'; end if;
 update public.inlist_v2_organizations set plan=coalesce(p_data->>'plan',plan),active=coalesce((p_data->>'active')::boolean,active),expires_on=case when p_data?'expires_on' then nullif(p_data->>'expires_on','')::date else expires_on end,
 max_staff=coalesce((p_data->>'max_staff')::int,max_staff),max_branches=coalesce((p_data->>'max_branches')::int,max_branches),edit_days=coalesce((p_data->>'edit_days')::int,edit_days),
 owner_edit_window=coalesce((p_data->>'owner_edit_window')::boolean,owner_edit_window),features=case when p_data?'features' then array(select jsonb_array_elements_text(p_data->'features')) else features end where id=p_org;
 if p_data?'calendar_features' then
  if jsonb_typeof(p_data->'calendar_features')<>'array' or exists(select from jsonb_array_elements_text(p_data->'calendar_features') as cf(val) where cf.val not in ('attendance','roster')) then raise exception 'Invalid calendar features'; end if;
  update public.inlist_v2_organizations z set calendar_features=array(select distinct cf.val from jsonb_array_elements_text(p_data->'calendar_features') as cf(val) where cf.val=any(z.features)) where z.id=p_org;
 end if;
 update public.inlist_v2_organizations z set employee_calendar_features=array(select cf.val from unnest(z.employee_calendar_features) as cf(val) where cf.val=any(z.calendar_features) and cf.val=any(z.features)), calendar_features=array(select cf.val from unnest(z.calendar_features) as cf(val) where cf.val=any(z.features)) where z.id=p_org;
 insert into public.inlist_v2_audit(org_id,actor,action) values(p_org,auth.uid(),p_action); return '{"ok":true}';
 end if;
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=e and enabled;
 if not found then raise exception 'Access denied'; end if;
 select * into o from public.inlist_v2_organizations where id=p_org;
 if not o.active then raise exception 'Organization disabled'; end if;
 mid=coalesce(nullif(p_data->>'member_id','')::uuid,a.id);
 select * into m from public.inlist_v2_members where org_id=p_org and id=mid;
 if not found then raise exception 'Unknown staff member'; end if;
 f=case p_action when 'location_share' then 'geo' when 'punch' then 'attendance' when 'manual_punch' then 'attendance' when 'roster_save' then 'roster' when 'member_save' then 'employees' when 'member_bulk' then 'employees' when 'payroll_preview' then 'payroll' when 'payroll_month' then 'payroll' when 'payslip_access' then 'payroll' when 'ot_preview' then 'overtime' when 'request_create' then case p_data->>'kind' when 'swap' then 'roster' when 'correction' then 'attendance' else p_data->>'kind' end when 'thread_request' then 'chat' when 'thread_decide' then 'chat' when 'message_send' then 'chat' when 'message_delete' then 'chat' when 'messages' then 'chat' when 'qr_create' then 'qr' when 'record_save' then case p_data->>'kind' when 'policy' then 'policies' when 'holiday' then 'holidays' when 'document' then 'documents' when 'appointment' then 'documents' when 'payslip' then 'payroll' when 'salary' then 'payroll' when 'biometric' then 'biometric' else 'notifications' end when 'biometric_import' then 'biometric' else null end;
 if p_action='profile_save' then f='profile';elsif p_action='payroll_range' then f='payroll';elsif p_action in ('notification_list','notification_read','read_notifications') then f='notifications';end if;
 if f is not null and not inlist_v2_private.member_feature_allowed(a,f) then raise exception 'Module % disabled for your account by developer',f;end if;
 if f is not null and f not in ('employees') and not f=any(o.features) then raise exception 'Feature % is not enabled for this organization',f; end if;
 if p_action='calendar_read' then
 f=p_data->>'view';
 if f is null or f not in ('attendance','roster') or not f=any(o.features) or not f=any(o.calendar_features) then raise exception 'Calendar feature not enabled by developer'; end if;
 if not inlist_v2_private.member_feature_allowed(a,f) then raise exception 'Calendar disabled for your account';end if;
 if a.role='employee' and not f=any(o.employee_calendar_features) then raise exception 'Owner has not granted employee calendar access'; end if;
 if mid<>a.id and not inlist_v2_private.can_manage(a,m,f) then raise exception 'Calendar staff access denied'; end if;
 if coalesce(p_data->>'month','') !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' then raise exception 'Invalid calendar month'; end if;
 d=(p_data->>'month'||'-01')::date; d2=(d+interval '1 month'-interval '1 day')::date;
 if d<date '2000-01-01' or d>date '2100-01-01' then raise exception 'Calendar month out of range'; end if;
 return jsonb_build_object('member_id',mid,'month',p_data->>'month','half_day_enabled',o.half_day_enabled,'half_day_min_pct',o.half_day_min_pct,'full_day_min_pct',o.full_day_min_pct,'half_day_from',o.half_day_from,
 'rosters',coalesce((select jsonb_agg(case when f='roster' then to_jsonb(z) else jsonb_build_object('id',z.id,'work_date',z.work_date,'start_at',z.start_at,'end_at',z.end_at,'is_weekly_off',z.is_weekly_off,'published',z.published,'shift_blocks',z.shift_blocks) end order by z.work_date) from public.inlist_v2_rosters z where z.org_id=p_org and z.member_id=mid and z.work_date between d-1 and d2+1 and (z.published or (f='roster' and inlist_v2_private.can_manage(a,m,'roster')))),'[]'),
 'punches',case when f='attendance' then coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'punch_at',p.punch_at,'direction',p.direction,'source',p.source,'branch_id',p.branch_id) order by p.punch_at,p.id) from public.inlist_v2_punches p where p.org_id=p_org and p.member_id=mid and p.punch_at>=((d-1)::timestamp at time zone 'Asia/Kolkata') and p.punch_at<((d2+3)::timestamp at time zone 'Asia/Kolkata')),'[]') else '[]'::jsonb end,
 'leaves',coalesce((select jsonb_agg(jsonb_build_object('start_date',rr.start_date,'end_date',rr.end_date,'leave_type',coalesce(rr.details->>'leave_type','Leave'))) from public.inlist_v2_requests rr where rr.org_id=p_org and rr.member_id=mid and rr.kind='leave' and rr.status='approved' and not coalesce((rr.details->>'earned_comp_off')::boolean,false) and rr.start_date<=d2 and rr.end_date>=d),'[]'),
 'holidays',coalesce((select jsonb_agg(jsonb_build_object('title',rr.title,'date',rr.data->>'date')) from public.inlist_v2_records rr where rr.org_id=p_org and rr.kind='holiday' and rr.data->>'date' between d::text and d2::text),'[]'));
 elsif p_action='profile_save' then
 
 if a.role='owner' then
  update public.inlist_v2_members set name=left(coalesce(nullif(trim(p_data->>'name'),''),name),100),phone=left(coalesce(p_data->>'phone',phone),30) where id=a.id;
 else
  if length(trim(coalesce(p_data->>'name','')))<1 then raise exception 'Name required'; end if;
  if exists(select from public.inlist_v2_records z where z.org_id=p_org and z.member_id=a.id and z.kind='profile_change' and z.data->>'review_status'='pending') then raise exception 'A profile update is already pending'; end if;
  insert into public.inlist_v2_records(org_id,member_id,kind,title,data) values(p_org,a.id,'profile_change','Profile change',jsonb_build_object('name',left(p_data->>'name',100),'phone',left(p_data->>'phone',30),'address',left(coalesce(p_data->>'address',''),500),'emergency_contact',left(coalesce(p_data->>'emergency_contact',''),100),'review_status','pending')) returning id into v_id;
  for x in select z.id from public.inlist_v2_members z where z.org_id=p_org and z.enabled and (z.role='owner' or z.role in ('hr','admin') and inlist_v2_private.can_manage(z,a,'documents')) loop
   perform inlist_v2_private.notify(p_org,x.id,'Profile update pending','A staff profile update requires review');
  end loop;
 end if;
 
 elsif p_action='member_save' then
 if a.role<>'owner' and (a.role not in ('admin','hr') or not inlist_v2_private.management_allowed(a,'employees')) then raise exception 'Staff management denied'; end if;
 k=coalesce(p_data->>'role','employee'); if k not in ('admin','hr','incharge','employee') or (a.role<>'owner' and k not in ('incharge','employee')) then raise exception 'Role assignment denied'; end if;
 if nullif(p_data->>'id','') is null then
 perform 1 from public.inlist_v2_organizations where id=p_org for update;
 if (select count(*) from public.inlist_v2_members where org_id=p_org and enabled)>=o.max_staff then raise exception 'Staff limit reached'; end if;
 if a.role<>'owner' and (p_data->>'branch_id')::uuid is distinct from a.branch_id then raise exception 'Branch scope denied'; end if;
 if coalesce(p_data->>'email','') !~ '^[^@ ]+@[^@ ]+\.[^@ ]+$' or length(trim(coalesce(p_data->>'name','')))=0 or length(trim(coalesce(p_data->>'employee_code','')))=0 then raise exception 'Valid email, name and ID required'; end if;
 insert into public.inlist_v2_members(org_id,email,employee_code,name,role,branch_id,department,designation,manager_id) values(p_org,lower(trim(p_data->>'email')),left(upper(trim(p_data->>'employee_code')),60),left(trim(p_data->>'name'),100),k,nullif(p_data->>'branch_id','')::uuid,left(coalesce(p_data->>'department',''),100),left(coalesce(p_data->>'designation',''),100),nullif(p_data->>'manager_id','')::uuid) returning id into v_id;
 else
 select * into m from public.inlist_v2_members where org_id=p_org and id=(p_data->>'id')::uuid;
 if not found or m.role='owner' or not inlist_v2_private.can_manage(a,m,'employees') or (a.role<>'owner' and (p_data->>'branch_id')::uuid is distinct from a.branch_id) then raise exception 'Cannot edit staff member'; end if;
 if m.id=a.id then raise exception 'Cannot change own role'; end if;
 if not m.enabled and coalesce((p_data->>'enabled')::boolean,true) then
 perform 1 from public.inlist_v2_organizations where id=p_org for update;
 if (select count(*) from public.inlist_v2_members where org_id=p_org and enabled)>=o.max_staff then raise exception 'Staff limit reached'; end if;
 end if;
 update public.inlist_v2_members set name=left(trim(p_data->>'name'),100),employee_code=left(upper(trim(p_data->>'employee_code')),60),role=k,branch_id=nullif(p_data->>'branch_id','')::uuid,department=left(coalesce(p_data->>'department',''),100),designation=left(coalesce(p_data->>'designation',''),100),manager_id=nullif(p_data->>'manager_id','')::uuid,enabled=coalesce((p_data->>'enabled')::boolean,enabled) where id=m.id;
 end if;
 elsif p_action='member_bulk' then
 if jsonb_typeof(p_data->'rows') is distinct from 'array' or jsonb_array_length(p_data->'rows') not between 1 and 100 then raise exception 'Import 1–100 members'; end if;
 n=0;
 for x in select value from jsonb_array_elements(p_data->'rows') loop
 perform public.inlist_v2_action('member_save',p_org,x.value-'id' - 'auth_id');
 n=n+1;
 end loop;
 return jsonb_build_object('imported',n);
 elsif p_action='payslip_access' then
 if a.role<>'owner' or m.role='owner' then raise exception 'Owner must set employee payslip access'; end if;
 update public.inlist_v2_members set payslip_access=coalesce((p_data->>'enabled')::boolean,false) where id=mid and org_id=p_org;
 v_id=mid;
 elsif p_action='payroll_preview' then
 if a.role not in ('owner','hr','admin') or not inlist_v2_private.can_manage(a,m,'payroll') then raise exception 'Payroll access denied'; end if;
 return inlist_v2_private.payroll_month(p_org,mid,p_data->>'month');
 elsif p_action='payroll_range' then
 if a.role<>'owner' or a.suspended or not 'payroll'=any(o.features) then raise exception 'Owner payroll access required'; end if;
 d=nullif(p_data->>'from','')::date; d2=nullif(p_data->>'to','')::date;
 if d is null or d2 is null or d2<d or d2-d>365 or d2>(now() at time zone 'Asia/Kolkata')::date then raise exception 'Select a valid payroll date range (up to 366 days, no future dates)'; end if;
 days='[]'::jsonb;
 for x in select mm.id,mm.employee_code,mm.name,mm.department,mm.payslip_access from public.inlist_v2_members mm
 where mm.org_id=p_org and mm.enabled and not mm.suspended and mm.role<>'owner' and (coalesce(p_data->>'department','')='' or mm.department=p_data->>'department')
 and (nullif(p_data->>'after_code','') is null or (mm.employee_code,mm.id)>(p_data->>'after_code',(p_data->>'after_id')::uuid))
 order by mm.employee_code,mm.id limit 25 loop
  begin calc=inlist_v2_private.payroll_range(p_org,x.id,d,d2);
  exception when others then calc=jsonb_build_object('error',case when sqlerrm='Set salary first' then sqlerrm else 'Calculation needs review' end); end;
  days=days||jsonb_build_array(to_jsonb(x)||calc);
 end loop;
 return jsonb_build_object('rows',days);
 elsif p_action='payroll_month' then
 if a.role<>'owner' then raise exception 'Owner required'; end if;
 days='[]'::jsonb;
 for x in select mm.id,mm.employee_code,mm.name,mm.department,mm.payslip_access from public.inlist_v2_members mm where mm.org_id=p_org and mm.enabled and mm.role<>'owner' and (coalesce(p_data->>'department','')='' or mm.department=p_data->>'department') order by mm.employee_code,mm.id limit 100 offset greatest(0,coalesce((p_data->>'offset')::int,0)) loop
  begin
   calc=inlist_v2_private.payroll_month(p_org,x.id,p_data->>'month');
  exception when others then calc=jsonb_build_object('error',case when sqlerrm in ('Set salary first','No published working roster; set roster or calendar-day salary basis','Invalid month','Future payroll month') then sqlerrm else 'Calculation needs review' end);
  end;
  days=days||jsonb_build_array(to_jsonb(x)||(calc-'daily'));
 end loop;
 return jsonb_build_object('rows',days);
 elsif p_action='branch_save' then
 if a.role<>'owner' then raise exception 'Owner required'; end if;
 if nullif(p_data->>'id','') is null then
 perform 1 from public.inlist_v2_organizations where id=p_org for update;
 if (select count(*) from public.inlist_v2_branches where org_id=p_org)>=o.max_branches then raise exception 'Branch limit reached'; end if;
 insert into public.inlist_v2_branches(org_id,code,name,lat,lng,radius_m) values(p_org,upper(trim(p_data->>'code')),trim(p_data->>'name'),nullif(p_data->>'lat','')::double precision,nullif(p_data->>'lng','')::double precision,coalesce((p_data->>'radius_m')::int,100));
 else update public.inlist_v2_branches set code=upper(trim(p_data->>'code')),name=trim(p_data->>'name'),lat=nullif(p_data->>'lat','')::double precision,lng=nullif(p_data->>'lng','')::double precision,radius_m=(p_data->>'radius_m')::int where id=(p_data->>'id')::uuid and org_id=p_org; end if;
 elsif p_action='owner_settings' then
 if a.role<>'owner' then raise exception 'Owner required'; end if;
 if p_data ?| array['half_day_enabled','half_day_min_pct','full_day_min_pct','half_day_from'] then
  if not 'attendance'=any(o.features) then raise exception 'Attendance feature required'; end if;
  if coalesce((p_data->>'half_day_min_pct')::int,o.half_day_min_pct) not between 0 and 99
    or coalesce((p_data->>'full_day_min_pct')::int,o.full_day_min_pct) not between 1 and 100
    or coalesce((p_data->>'half_day_min_pct')::int,o.half_day_min_pct)>=coalesce((p_data->>'full_day_min_pct')::int,o.full_day_min_pct)
    or coalesce((p_data->>'half_day_from')::date,o.half_day_from) < date '2000-01-01'
    or coalesce((p_data->>'half_day_from')::date,o.half_day_from) > date '2100-01-01' then raise exception 'Invalid work-hours policy: half-day threshold must be below full-day threshold'; end if;
  update public.inlist_v2_organizations set half_day_enabled=coalesce((p_data->>'half_day_enabled')::boolean,half_day_enabled),
   half_day_min_pct=coalesce((p_data->>'half_day_min_pct')::int,half_day_min_pct), full_day_min_pct=coalesce((p_data->>'full_day_min_pct')::int,full_day_min_pct),half_day_from=coalesce((p_data->>'half_day_from')::date,half_day_from) where id=p_org;
 end if;
 update public.inlist_v2_organizations set ot_min=coalesce((p_data->>'ot_min')::int,ot_min),ot_max_dates=coalesce((p_data->>'ot_max_dates')::int,ot_max_dates),ot_reporting=coalesce((p_data->>'ot_reporting')::boolean,ot_reporting),handover_required=coalesce((p_data->>'handover_required')::boolean,handover_required),edit_days=case when owner_edit_window then coalesce((p_data->>'edit_days')::int,edit_days) else edit_days end,
 role_permissions=coalesce(p_data->'role_permissions',role_permissions) where id=p_org;
 if p_data?'employee_calendar_features' then
  if jsonb_typeof(p_data->'employee_calendar_features')<>'array' or exists(select from jsonb_array_elements_text(p_data->'employee_calendar_features') as cf(val) where cf.val not in ('attendance','roster') or not cf.val=any(o.calendar_features) or not cf.val=any(o.features)) then raise exception 'Developer permission is required for these employee calendars'; end if;
  update public.inlist_v2_organizations set employee_calendar_features=array(select distinct cf.val from jsonb_array_elements_text(p_data->'employee_calendar_features') as cf(val)) where id=p_org;
 end if;
 elsif p_action='location_share' then
 if (p_data->>'consent')::boolean is distinct from true then raise exception 'Explicit location consent required'; end if;
 select direction into st from public.inlist_v2_punches where org_id=p_org and member_id=a.id order by punch_at desc limit 1;
 if st is distinct from 'in' then raise exception 'Location sharing is allowed only after punch IN'; end if;
 lat=(p_data->>'lat')::double precision; lng=(p_data->>'lng')::double precision; dist=(p_data->>'accuracy')::double precision;
 if lat is null or lng is null or dist is null or dist>1000 then raise exception 'Accurate location required'; end if;
 insert into public.inlist_v2_live_locations(org_id,member_id,lat,lng,accuracy_m,expires_at) values(p_org,a.id,lat,lng,dist,now()+interval '3 minutes') on conflict(org_id,member_id) do update set lat=excluded.lat,lng=excluded.lng,accuracy_m=excluded.accuracy_m,updated_at=now(),expires_at=excluded.expires_at;
 return '{"ok":true}';
 elsif p_action='location_stop' then
 delete from public.inlist_v2_live_locations where org_id=p_org and member_id=a.id; return '{"ok":true}';
 elsif p_action='qr_create' then
 select * into b from public.inlist_v2_branches where org_id=p_org and id=(p_data->>'branch_id')::uuid;
 if not found or not (a.role='owner' or a.role='admin' and a.branch_id=b.id and inlist_v2_private.management_allowed(a,'qr')) then raise exception 'QR management denied'; end if;
 insert into public.inlist_v2_qr_tokens(org_id,branch_id,direction,expires_at) values(p_org,b.id,p_data->>'direction',now()+interval '5 minutes') returning id into v_id;
 elsif p_action in ('punch','manual_punch') then
 dir=p_data->>'direction'; if dir not in ('in','out') then raise exception 'Invalid punch direction'; end if;
 if p_action='manual_punch' then
 if not inlist_v2_private.can_manage(a,m,'attendance') then raise exception 'Attendance edit denied'; end if;
 ts=(p_data->>'punch_at')::timestamptz;
 if ts>now() or ts<now()-make_interval(days=>o.edit_days) or length(trim(coalesce(p_data->>'reason','')))<3 then raise exception 'Edit outside allowed window or reason missing'; end if;
 k='manual';
 else
 m=a; mid=a.id; ts=clock_timestamp(); select * into b from public.inlist_v2_branches where org_id=p_org and id=a.branch_id;
 if not found then raise exception 'No assigned branch'; end if;
 if p_data?'token' and nullif(p_data->>'token','') is not null then
 if not 'qr'=any(o.features) then raise exception 'QR disabled'; end if;
 select * into q from public.inlist_v2_qr_tokens where token=(p_data->>'token')::uuid and org_id=p_org and branch_id=b.id and expires_at>now() and direction=dir;
 if not found then raise exception 'Invalid or expired QR'; end if;
 insert into public.inlist_v2_qr_uses(token_id,member_id) values(q.id,a.id); k='qr';
 else
 if b.lat is null or b.lng is null then raise exception 'Branch location not configured'; end if;
 if (p_data->>'consent')::boolean is distinct from true then raise exception 'Location permission required'; end if;
 lat=(p_data->>'lat')::double precision; lng=(p_data->>'lng')::double precision;
 if lat is null or lng is null or lat not between -90 and 90 or lng not between -180 and 180 or (p_data->>'accuracy')::double precision is null or (p_data->>'accuracy')::double precision>100 then raise exception 'Precise location unavailable'; end if;
 dist=6371000*2*asin(sqrt(least(1.0,power(sin(radians(lat-b.lat)/2),2)+cos(radians(b.lat))*cos(radians(lat))*power(sin(radians(lng-b.lng)/2),2))));
 if dist>b.radius_m then raise exception 'Outside authorized branch radius'; end if; k='geo';
 end if;
 perform pg_advisory_xact_lock(hashtextextended(a.id::text,0));
 select direction into st from public.inlist_v2_punches where org_id=p_org and member_id=a.id order by punch_at desc limit 1;
 if st=dir or (st is null and dir='out') then raise exception 'Punch sequence invalid'; end if;
 end if;
 insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source,lat,lng) values(p_org,mid,m.branch_id,ts,dir,k,lat,lng) returning id into v_id;
 if dir='out' then delete from public.inlist_v2_live_locations where org_id=p_org and member_id=mid; end if;
 elsif p_action='roster_save' then
 if not inlist_v2_private.can_manage(a,m,'roster') then raise exception 'Roster management denied'; end if;
 d=(p_data->>'date')::date;
 if d is null then raise exception 'Roster date required'; end if;
 if d<((now() at time zone 'Asia/Kolkata')::date-o.edit_days) then raise exception 'Roster edit window ended'; end if;
 if p_data?'shift_blocks' or coalesce((p_data->>'is_weekly_off')::boolean,false) then
  if not 'roster'=any(o.calendar_features) then raise exception 'Developer must enable advanced roster'; end if;
  if coalesce((p_data->>'is_weekly_off')::boolean,false) then
   ts=(d::timestamp at time zone 'Asia/Kolkata'); te=ts+interval '1 minute'; k='Weekly Off'; detail='[]'::jsonb;
  else
   if jsonb_typeof(p_data->'shift_blocks') is distinct from 'array' or jsonb_array_length(p_data->'shift_blocks') not between 1 and 2 then raise exception 'Choose one or two shift blocks'; end if;
   detail='[]'::jsonb; k=''; ts=null; te=null;
   for x in select value from jsonb_array_elements(p_data->'shift_blocks') loop
    if coalesce(x.value->>'type','') not in ('morning','evening','night','general','other') or length(trim(coalesce(x.value->>'place','')))<1 or length(x.value->>'place')>150 or length(trim(coalesce(x.value->>'name','')))<1 or length(x.value->>'name')>100 then raise exception 'Shift type, name and duty place are required'; end if;
    if (x.value->>'start_at') is null or (x.value->>'end_at') is null or (x.value->>'end_at')::timestamptz<=(x.value->>'start_at')::timestamptz then raise exception 'Shift end must follow start'; end if;
    if ts is null then
     ts=(x.value->>'start_at')::timestamptz;
     if (ts at time zone 'Asia/Kolkata')::date<>d then raise exception 'First shift must start on roster date'; end if;
    elsif (x.value->>'start_at')::timestamptz<te then
     raise exception 'Double shifts cannot overlap';
    end if;
    te=(x.value->>'end_at')::timestamptz;
    if te-ts>interval '24 hours' then raise exception 'Duty schedule must fit in 24 hours'; end if;
    k=k||case when k='' then '' else ' + ' end||left(trim(x.value->>'name'),100);
    detail=detail||jsonb_build_array(jsonb_build_object('type',x.value->>'type','name',left(trim(x.value->>'name'),100),'place',left(trim(x.value->>'place'),150),'start_at',(x.value->>'start_at')::timestamptz,'end_at',(x.value->>'end_at')::timestamptz));
   end loop;
  end if;
 else
  ts=(p_data->>'start_at')::timestamptz; te=(p_data->>'end_at')::timestamptz;
  k=left(p_data->>'shift_name',100); detail=null;
  if ts is null or te is null or (ts at time zone 'Asia/Kolkata')::date<>d then raise exception 'Invalid legacy roster date/time'; end if;
 end if;
 insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off,shift_blocks)
 values(p_org,mid,d,ts,te,left(k,100),coalesce((p_data->>'published')::boolean,true),coalesce((p_data->>'is_weekly_off')::boolean,false),detail)
 on conflict(org_id,member_id,work_date) do update set start_at=excluded.start_at,end_at=excluded.end_at,shift_name=excluded.shift_name,published=excluded.published,is_weekly_off=excluded.is_weekly_off,shift_blocks=excluded.shift_blocks returning id into v_id;
 if coalesce((p_data->>'published')::boolean,true) then perform inlist_v2_private.notify(p_org,mid,'Roster updated','Your roster for '||d||' is updated'); end if;
 elsif p_action in ('ot_preview','request_create') then
 k=case when p_action='ot_preview' then 'overtime' else p_data->>'kind' end;
 if k not in ('leave','overtime','swap','correction') then raise exception 'Invalid request'; end if;
 detail='{}'; perform pg_advisory_xact_lock(hashtextextended(a.id::text||':requests',0)); d=nullif(p_data->>'start_date','')::date; d2=coalesce(nullif(p_data->>'end_date','')::date,d);
 if k='correction' then
  if d is null or d2 is distinct from d then raise exception 'Select one date for a missed punch request'; end if;
  ts=nullif(p_data->>'punch_at','')::timestamptz; dir=p_data->>'direction';
  if ts is null or (ts at time zone 'Asia/Kolkata')::date<>d or ts>now() or ts<now()-make_interval(days=>o.edit_days) or coalesce(dir,'') not in ('in','out') then raise exception 'Choose an actual punch time within the permitted correction window'; end if;
 end if;
 if k='overtime' then
 dates=p_data->'dates'; if jsonb_typeof(dates)<>'array' or jsonb_array_length(dates)<1 or jsonb_array_length(dates)>o.ot_max_dates then raise exception 'Invalid number of overtime dates'; end if;
 days='[]'; n=0;
 for x in select distinct value::date as date from jsonb_array_elements_text(dates) loop
 calc=inlist_v2_private.ot_calc(p_org,a.id,x.date); days=days||jsonb_build_array(calc); n=n+coalesce((calc->>'minutes')::int,0);
 if p_action='request_create' and (calc?'error' or coalesce((calc->>'minutes')::int,0)=0) then raise exception 'Invalid overtime on %',x.date; end if;
 end loop;
 if p_action='ot_preview' then return jsonb_build_object('days',days,'minutes',n); end if;
 select min(value::date),max(value::date) into d,d2 from jsonb_array_elements_text(dates);
 if exists(select 1 from public.inlist_v2_requests old cross join lateral jsonb_array_elements(old.details->'days') AS prev where old.org_id=p_org and old.member_id=a.id and old.kind='overtime' and old.status not in ('rejected','cancelled') and prev->>'date' in (select value from jsonb_array_elements_text(dates))) then raise exception 'Overtime already requested for a selected date'; end if;
 detail=jsonb_build_object('days',days,'minutes',n);
 elsif k='swap' then
 if (p_data->>'partner_id')::uuid=a.id or not exists(select from public.inlist_v2_members where id=(p_data->>'partner_id')::uuid and org_id=p_org and enabled) then raise exception 'Select valid swap partner'; end if;
 if d is null or d2<>d then raise exception 'Choose a single roster date for swapping'; end if;
 if not exists(select from public.inlist_v2_members z where z.org_id=p_org and z.id=(p_data->>'partner_id')::uuid and z.branch_id=a.branch_id) then raise exception 'Swap partner must be in the same branch'; end if;
 if (select count(*) from public.inlist_v2_rosters z where z.org_id=p_org and z.work_date=d and z.member_id in(a.id,(p_data->>'partner_id')::uuid) and z.published and not z.is_weekly_off)<>2 then raise exception 'Both staff need a published roster on that date'; end if;
 detail=jsonb_build_object('partner_id',p_data->>'partner_id','partner_accepted',false);
 elsif k='leave' then
 if o.handover_required and nullif(p_data->>'partner_id','') is null then raise exception 'Choose a handover colleague'; end if;
 if nullif(p_data->>'partner_id','') is not null and not exists(select from public.inlist_v2_members z where z.id=(p_data->>'partner_id')::uuid and z.id<>a.id and z.org_id=p_org and z.enabled) then raise exception 'Invalid handover colleague'; end if;
 detail=jsonb_build_object('leave_type',left(coalesce(p_data->>'leave_type','Other'),50),'handover',left(coalesce(p_data->>'handover',''),500),'partner_id',nullif(p_data->>'partner_id',''),'partner_accepted',false,'handover_required',o.handover_required);
 else detail=jsonb_build_object('punch_direction',p_data->>'direction','requested_at',p_data->>'punch_at'); end if;
 if d is null or d2 is null or d2<d or d2-d>366 or length(trim(coalesce(p_data->>'reason','')))<3 then raise exception 'Valid dates and reason required'; end if;
 mid=a.manager_id;
 if k='overtime' and not o.ot_reporting then mid=null; end if;
 if mid is not null and not exists(select from public.inlist_v2_members z where z.id=mid and z.org_id=p_org and z.enabled and inlist_v2_private.can_manage(z,a,'approvals')) then mid=null; end if;
 if k in ('correction','leave','swap') and exists(
  select 1 from public.inlist_v2_requests prev
  where prev.org_id=p_org and prev.member_id=a.id and prev.kind=k
   and prev.status not in ('rejected','cancelled')
   and prev.start_date<=d2 and coalesce(prev.end_date,prev.start_date)>=d
 ) then raise exception 'A % request already exists for a selected date. Check your request history.',case when k='correction' then 'missed punch' when k='swap' then 'shift swap' else 'leave' end; end if;
 insert into public.inlist_v2_requests(org_id,member_id,kind,start_date,end_date,reason,details,manager_id) values(p_org,a.id,k,d,d2,left(trim(p_data->>'reason'),1500),detail,mid) returning id into v_id;
 if k in ('swap','leave') and detail->>'partner_id' is not null then perform inlist_v2_private.notify(p_org,(detail->>'partner_id')::uuid,case when k='swap' then 'Shift swap request' else 'Handover request' end,'A colleague requested your acceptance'); end if;
 if mid is not null then perform inlist_v2_private.notify(p_org,mid, (case k when 'correction' then 'Miss Punch' when 'overtime' then 'OT' when 'swap' then 'Shift Change' when 'co' then 'CO' when 'leave' then 'Leave' else initcap(k) end)||' request pending', concat_ws(' | ', 'Employee: '||a.name, 'Code: '||a.employee_code, 'Department: '||a.department, 'Date: '||d::text||case when d2 is not null and d2<>d then ' to '||d2::text else '' end, 'Reason: '||left(trim(p_data->>'reason'),1500), 'Status: Pending') ); else for x in select id from public.inlist_v2_members where org_id=p_org and role='owner' and enabled loop perform inlist_v2_private.notify(p_org,x.id, (case k when 'correction' then 'Miss Punch' when 'overtime' then 'OT' when 'swap' then 'Shift Change' when 'co' then 'CO' when 'leave' then 'Leave' else initcap(k) end)||' request pending', concat_ws(' | ', 'Employee: '||a.name, 'Code: '||a.employee_code, 'Department: '||a.department, 'Date: '||d::text||case when d2 is not null and d2<>d then ' to '||d2::text else '' end, 'Reason: '||left(trim(p_data->>'reason'),1500), 'Status: Pending') ); end loop; end if;
 elsif p_action='request_decide' then
 select * into r from public.inlist_v2_requests where org_id=p_org and id=(p_data->>'id')::uuid for update;
 if not found or r.status not in ('pending','manager_approved') then raise exception 'Request is not pending'; end if;
 select * into m from public.inlist_v2_members where id=r.member_id; st=p_data->>'decision';
 if not inlist_v2_private.member_feature_allowed(a,case r.kind when 'swap' then 'roster' when 'correction' then 'attendance' else r.kind end) then raise exception 'Request module disabled for your account';end if;
 if st='cancelled' and r.member_id=a.id then null;
 elsif st='partner_accept' and r.kind in ('swap','leave') and r.details->>'partner_id'=a.id::text then update public.inlist_v2_requests set details=jsonb_set(details,'{partner_accepted}','true'),updated_at=now() where id=r.id; return '{"ok":true}';
 elsif a.id=r.member_id or not inlist_v2_private.can_manage(a,m,'approvals') then raise exception 'Approval denied';
 elsif st='approved' then
 if (r.kind='swap' or r.kind='leave' and coalesce((r.details->>'handover_required')::boolean,false)) and not coalesce((r.details->>'partner_accepted')::boolean,false) and a.role not in ('owner','admin') then raise exception 'Partner must accept before approval'; end if;
 if r.manager_id is not null and r.status='pending' and a.id=r.manager_id and a.role<>'owner' then st='manager_approved';
 elsif a.role not in ('owner','admin','hr') or r.manager_id is not null and r.status='pending' and a.role<>'owner' then raise exception 'Manager approval required'; end if;
 elsif st<>'rejected' then raise exception 'Invalid decision'; end if;
 if st='approved' and r.kind='swap' then
 if r.start_date < (now() at time zone 'Asia/Kolkata')::date then raise exception 'Cannot swap a past roster'; end if;
 perform 1 from public.inlist_v2_rosters z where z.org_id=p_org and z.work_date=r.start_date and z.member_id in(r.member_id,(r.details->>'partner_id')::uuid) order by z.id for update;
 select * into swap_a from public.inlist_v2_rosters where org_id=p_org and member_id=r.member_id and work_date=r.start_date and published and not is_weekly_off;
 select * into swap_b from public.inlist_v2_rosters where org_id=p_org and member_id=(r.details->>'partner_id')::uuid and work_date=r.start_date and published and not is_weekly_off;
 if swap_a.id is null or swap_b.id is null then raise exception 'Published roster missing'; end if;
 select * into m from public.inlist_v2_members where id=swap_b.member_id;
 if not inlist_v2_private.can_manage(a,m,'roster') then raise exception 'Swap partner outside roster scope'; end if;
 update public.inlist_v2_rosters set start_at=swap_b.start_at,end_at=swap_b.end_at,shift_name=swap_b.shift_name,shift_blocks=swap_b.shift_blocks where id=swap_a.id;
 update public.inlist_v2_rosters set start_at=swap_a.start_at,end_at=swap_a.end_at,shift_name=swap_a.shift_name,shift_blocks=swap_a.shift_blocks where id=swap_b.id;
 perform inlist_v2_private.notify(p_org,swap_b.member_id,'Shift swap approved','Your published roster has changed');
 end if;
 if st='approved' and r.kind='correction' then
 ts=(r.details->>'requested_at')::timestamptz; dir=r.details->>'punch_direction';
 if ts is null or ts>now() or ts<now()-make_interval(days=>o.edit_days) or dir not in ('in','out') then raise exception 'Correction outside allowed window or invalid'; end if;
 insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source,external_id) values(p_org,m.id,m.branch_id,ts,dir,'manual','correction:'||r.id::text) on conflict(org_id,external_id) do nothing;
 end if;
 update public.inlist_v2_requests set status=st,updated_at=now(),decision_by=a.id where id=r.id;
 perform inlist_v2_private.notify(p_org,r.member_id,'Request '||replace(st,'_',' '),'Your '||r.kind||' request is '||replace(st,'_',' '));
 if st='manager_approved' then for x in select id from public.inlist_v2_members where org_id=p_org and role='owner' and enabled loop perform inlist_v2_private.notify(p_org,x.id,'Final approval pending','A manager reviewed a staff request'); end loop; end if;
 elsif p_action='record_save' then
 k=p_data->>'kind'; detail=coalesce(p_data->'data','{}');
 if k in ('policy','holiday','announcement','biometric') then
 if a.role<>'owner' and (k='biometric' or not inlist_v2_private.management_allowed(a,f) or a.role not in ('admin','hr')) then raise exception 'Management access required'; end if;
 mid=null;
 elsif k='document' then if mid<>a.id and not inlist_v2_private.can_manage(a,m,'documents') then raise exception 'Document access denied'; end if;
 elsif k in ('appointment','payslip','salary') then if a.role not in ('owner','hr','admin') or not inlist_v2_private.can_manage(a,m,f) then raise exception 'Restricted record'; end if;
 else raise exception 'Invalid record type'; end if;
 if k in ('payslip','salary') then
 if coalesce((detail->>'gross')::numeric,-1)<0 or coalesce((detail->>'deduction')::numeric,-1)<0 or (detail->>'deduction')::numeric>(detail->>'gross')::numeric then raise exception 'Invalid salary amounts'; end if;
 if k='salary' then
 if coalesce(nullif(detail->>'late_per_minute','')::numeric,0) not between 0 and 10000 then raise exception 'Invalid late minute rate'; end if;
 if coalesce(detail->>'pay_basis','rostered') not in ('rostered','calendar') then raise exception 'Invalid salary basis'; end if;
 if coalesce((detail->>'late_grace')::int,0) not between 0 and 480 or coalesce((detail->>'late_threshold')::int,0) not between 0 and 100 or coalesce((detail->>'late_penalty_days')::numeric,0) not between 0 and 30 then raise exception 'Invalid late deduction rules'; end if;
 end if;
 if k='payslip' then
 if coalesce(detail->>'month','') !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' or ((detail->>'month'||'-01')::date+interval '1 month')::date>(now() at time zone 'Asia/Kolkata')::date then raise exception 'Only completed months may be published'; end if;
 if detail->>'review_confirmed' is distinct from 'true' or length(trim(coalesce(detail->>'body','')))<3 then raise exception 'Review payroll and confirm notes before publishing'; end if;
 if coalesce((detail->>'calculated')::boolean,false) then
  calc=inlist_v2_private.payroll_month(p_org,mid,detail->>'month');
  if (calc->>'estimate')::boolean then raise exception 'Only completed months may be published'; end if;
  if (calc->>'gross')::numeric<>(detail->>'gross')::numeric or (calc->>'suggested_deduction')::numeric<>(detail->>'deduction')::numeric then raise exception 'Payroll changed; calculate again before publishing'; end if;
  if (calc->>'review_required')::int>0 then raise exception 'Resolve missing punches, unknown leave and unavailable late rules before publishing calculated payroll'; end if;
  detail=detail||jsonb_build_object('calculation',calc-'daily');
 end if;
 detail=detail||jsonb_build_object('net',round((detail->>'gross')::numeric-(detail->>'deduction')::numeric,2));
 end if;
 end if;
 if p_data?'file' then
 if mid is null then raise exception 'Member required for file'; end if;
 if p_data->'file'->>'mime' not in ('application/pdf','image/jpeg','image/png','image/webp') then raise exception 'Unsupported file type'; end if;
 insert into public.inlist_v2_files(org_id,member_id,filename,mime,content_b64) values(p_org,mid,left(p_data->'file'->>'name',150),p_data->'file'->>'mime',p_data->'file'->>'content') returning id into file_id;
 detail=detail||jsonb_build_object('file_id',file_id,'filename',p_data->'file'->>'name');
 end if;
 
 if k='document' then
   if a.id=mid and a.role<>'owner' then
     if nullif(p_data->>'id','') is not null then raise exception 'Upload a new document instead of modifying reviewed records'; end if;
     detail=detail||jsonb_build_object('review_status','pending');
     for x in select z.id from public.inlist_v2_members z where z.org_id=p_org and z.enabled and (z.role='owner' or z.role in ('hr','admin') and inlist_v2_private.can_manage(z,a,'documents')) loop
      perform inlist_v2_private.notify(p_org,x.id,'New staff document','A new staff document requires review');
     end loop;
   elsif nullif(p_data->>'id','') is not null then raise exception 'Use document review to change status';
   else detail=detail||jsonb_build_object('review_status','approved'); end if;
 end if;
 if k in ('salary','payslip') and nullif(p_data->>'id','') is null then
 
 select rr.id into v_id from public.inlist_v2_records rr where rr.org_id=p_org and rr.member_id=mid and rr.kind=k and (k='salary' or rr.data->>'month'=detail->>'month') order by updated_at desc,id desc limit 1;
 if v_id is not null then p_data=p_data||jsonb_build_object('id',v_id); end if;
 end if;
 if nullif(p_data->>'id','') is not null then
 update public.inlist_v2_records set title=left(p_data->>'title',150),data=detail,updated_at=now() where id=(p_data->>'id')::uuid and org_id=p_org and kind=k and member_id is not distinct from mid;
 else insert into public.inlist_v2_records(org_id,member_id,kind,title,data) values(p_org,mid,k,left(p_data->>'title',150),detail) returning id into v_id; end if;
 if k='appointment' or (k='payslip' and m.payslip_access) then perform inlist_v2_private.notify(p_org,mid,'New '||k,'A new document is available'); end if;
 elsif p_action='file_get' then
 select ff.id,ff.filename,ff.mime,ff.content_b64,ff.member_id into x from public.inlist_v2_files ff where ff.org_id=p_org and ff.id=(p_data->>'id')::uuid;
 if not found then raise exception 'File not found'; end if;
 if exists(select from public.inlist_v2_records z where z.org_id=p_org and z.data->>'file_id'=x.id::text and not inlist_v2_private.member_feature_allowed(a,case when z.kind='payslip' then 'payroll' else 'documents' end)) then raise exception 'File module disabled for your account';end if;
 select * into m from public.inlist_v2_members where id=x.member_id;
 if m.id=a.id and a.role='employee' and not a.appointment_access and exists(select from public.inlist_v2_records z where z.org_id=p_org and z.data->>'file_id'=x.id::text and z.kind='appointment') then raise exception 'Appointment access denied'; end if; if m.id=a.id and exists(select from public.inlist_v2_records z where z.org_id=p_org and z.data->>'file_id'=x.id::text and z.kind='payslip') and not (a.payslip_access and 'payroll'=any(o.features)) then raise exception 'Payslip access denied'; end if;
 if m.id<>a.id and not (exists(select from public.inlist_v2_records z where z.org_id=p_org and z.data->>'file_id'=x.id::text and inlist_v2_private.can_manage(a,m,case when z.kind='payslip' then 'payroll' else 'documents' end))) then raise exception 'File access denied'; end if;
 return to_jsonb(x);
 elsif p_action='thread_request' then
 if mid=a.id or not m.enabled then raise exception 'Invalid recipient'; end if;
 insert into public.inlist_v2_threads(org_id,sender_id,recipient_id) values(p_org,a.id,mid) returning id into v_id;
 perform inlist_v2_private.notify(p_org,mid,'Chat request','A colleague wants to connect');
 elsif p_action in ('thread_decide','messages','message_send','message_delete') then
 select * into t from public.inlist_v2_threads where org_id=p_org and id=(p_data->>'thread_id')::uuid and a.id in(sender_id,recipient_id);
 if not found then raise exception 'Conversation access denied'; end if;
 if p_action='messages' then return jsonb_build_object('messages',coalesce((select jsonb_agg(to_jsonb(y) order by y.created_at) from (select id,sender_id,case when deleted_at is null then body else 'Message deleted' end as body,case when deleted_at is null then image_b64 end as image_b64,created_at,deleted_at from public.inlist_v2_messages where thread_id=t.id order by created_at desc limit 100) y),'[]'));
 elsif p_action='thread_decide' then
 st=p_data->>'status';
 if st='blocked' then update public.inlist_v2_threads set status='blocked',previous_status=case when t.status='blocked' then t.previous_status else t.status end,blocked_by=a.id,updated_at=now() where id=t.id;
 elsif t.status='blocked' and t.blocked_by=a.id and st='accepted' then update public.inlist_v2_threads set status=coalesce(t.previous_status,'requested'),blocked_by=null,previous_status=null,updated_at=now() where id=t.id; elsif t.status='requested' and a.id=t.recipient_id and st in ('accepted','rejected') then update public.inlist_v2_threads set status=st,updated_at=now() where id=t.id;
 else raise exception 'Invalid chat action'; end if;
 elsif p_action='message_send' then
 if t.status<>'accepted' then raise exception 'Chat not accepted'; end if;
 if length(trim(coalesce(p_data->>'body','')))=0 and nullif(p_data->>'image','') is null then raise exception 'Message required'; end if;
 insert into public.inlist_v2_messages(thread_id,sender_id,body,image_b64) values(t.id,a.id,left(coalesce(p_data->>'body',''),4000),nullif(p_data->>'image','')) returning id into v_id;
 update public.inlist_v2_threads set updated_at=now() where id=t.id;
 elsif p_action='message_delete' then update public.inlist_v2_messages set deleted_at=now() where thread_id=t.id and id=(p_data->>'id')::uuid and sender_id=a.id and created_at>now()-interval '5 minutes' and deleted_at is null; if not found then raise exception 'Deletion window ended'; end if; end if;
 elsif p_action='notification_list' then
 if a.suspended or not 'notifications'=any(o.features) then raise exception 'Notification access denied'; end if;
 d=null; d2=null;
 if coalesce(p_data->>'month','')<>'' then
  if (p_data->>'month') !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' then raise exception 'Invalid month'; end if;
  d=((p_data->>'month')||'-01')::date; d2=(d+interval '1 month')::date;
 end if;
 select coalesce(jsonb_agg(to_jsonb(j) order by j.created_at desc,j.id desc),'[]') into days from (
  select id,title,body,read_at,created_at from public.inlist_v2_notifications
  where org_id=p_org and member_id=a.id
    and (d is null or (created_at>=d::timestamp at time zone 'Asia/Kolkata' and created_at<d2::timestamp at time zone 'Asia/Kolkata'))
    and (nullif(p_data->>'before_time','') is null or (created_at,id)<((p_data->>'before_time')::timestamptz,(p_data->>'before_id')::uuid))
  order by created_at desc,id desc limit 41
 ) j;
 return jsonb_build_object('rows',days,'unread',(select count(*) from public.inlist_v2_notifications where org_id=p_org and member_id=a.id and read_at is null));
 elsif p_action='notification_read' then
 if a.suspended or not 'notifications'=any(o.features) then raise exception 'Notification access denied'; end if;
 update public.inlist_v2_notifications set read_at=coalesce(read_at,now()) where org_id=p_org and member_id=a.id and id=(p_data->>'id')::uuid returning read_at into ts;
 if not found then raise exception 'Notification not found'; end if;
 return jsonb_build_object('read_at',ts,'unread',(select count(*) from public.inlist_v2_notifications where org_id=p_org and member_id=a.id and read_at is null));
 elsif p_action='read_notifications' then update public.inlist_v2_notifications set read_at=now() where org_id=p_org and member_id=a.id and read_at is null;
 elsif p_action='biometric_import' then
 if a.role<>'owner' then raise exception 'Owner required for mapped import'; end if;
 if jsonb_typeof(p_data->'rows')<>'array' or jsonb_array_length(p_data->'rows')>500 then raise exception 'Max 500 rows per import'; end if;
 n=0;
 for x in select * from jsonb_to_recordset(p_data->'rows') as z(employee_code text,punch_at timestamptz,direction text,external_id text) loop
 select * into m from public.inlist_v2_members where org_id=p_org and employee_code=x.employee_code and enabled;
 if not found or x.external_id is null or x.punch_at>now()+interval '5 minutes' or x.direction not in ('in','out') then raise exception 'Invalid mapped record for employee %',x.employee_code; end if;
 insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source,external_id) values(p_org,m.id,m.branch_id,x.punch_at,x.direction,'biometric',x.external_id) on conflict(org_id,external_id) do nothing;
 if found then n=n+1; end if;
 end loop;
 return jsonb_build_object('imported',n);
 else raise exception 'Unknown action'; end if;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),p_action,v_id,case when p_action='manual_punch' then jsonb_build_object('reason',left(p_data->>'reason',1500),'member_id',mid) when p_action='request_decide' then jsonb_build_object('request_id',r.id,'decision',st) else '{}'::jsonb end);
 return jsonb_build_object('ok',true,'id',v_id);
end $function$
;

CREATE OR REPLACE FUNCTION public.inlist_v2_snapshot(p_org uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.inlist_v2_members%rowtype; o public.inlist_v2_organizations%rowtype; e text; result jsonb;
begin
 e=inlist_v2_private.verified_email(); if e is null then raise exception 'Verify your email first'; end if;
 if p_org is null then
 if not exists(select from public.inlist_v2_developers where email=e and enabled) then raise exception 'Developer access required'; end if;
 return jsonb_build_object('organizations',coalesce((select jsonb_agg(to_jsonb(x)||jsonb_build_object('staff_count',(select count(*) from public.inlist_v2_members m where m.org_id=x.id and m.enabled),'branch_count',(select count(*) from public.inlist_v2_branches b where b.org_id=x.id))) from public.inlist_v2_organizations x),'[]'),
 'email_summary',(select jsonb_build_object('pending',count(*) filter(where status='pending'),'sent',count(*) filter(where status='sent'),'failed',count(*) filter(where status='failed'),'sending',count(*) filter(where status='sending')) from public.inlist_v2_email_outbox));
 end if;
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=e and enabled;
 if not found then raise exception 'Organization access denied'; end if;
 select * into o from public.inlist_v2_organizations where id=p_org;
 if not o.active then raise exception 'Organization disabled'; end if;
 result=jsonb_build_object('me',to_jsonb(a),'org',to_jsonb(o),
 'branches',coalesce((select jsonb_agg(b) from public.inlist_v2_branches b where b.org_id=p_org),'[]'),
 'members',coalesce((select jsonb_agg(case when m.id=a.id or inlist_v2_private.can_manage(a,m,'employees') then to_jsonb(m)-'auth_id'||jsonb_build_object('joined',m.auth_id is not null) else jsonb_build_object('id',m.id,'name',m.name,'employee_code',m.employee_code,'role',m.role,'branch_id',m.branch_id,'department',m.department,'designation',m.designation,'manager_id',m.manager_id,'enabled',m.enabled) end order by m.name) from public.inlist_v2_members m where m.org_id=p_org and m.id in (select mm.id from public.inlist_v2_members mm where mm.org_id=p_org and (mm.enabled or inlist_v2_private.can_manage(a,mm,'employees')) order by (mm.id=a.id) desc,(mm.id=a.manager_id) desc,mm.employee_code limit 1000) and (m.enabled or inlist_v2_private.can_manage(a,m,'employees'))),'[]'),
 'own_punch_state',(select direction from public.inlist_v2_punches p where p.org_id=p_org and p.member_id=a.id order by p.punch_at desc limit 1),
 'punches',coalesce((select jsonb_agg(x order by x.punch_at desc) from (select p.* from public.inlist_v2_punches p join public.inlist_v2_members m on p.member_id=m.id where p.org_id=p_org and p.punch_at>=now()-interval '94 days' and ((m.id=a.id and (a.role<>'employee' or ('attendance'=any(o.features) and 'attendance'=any(o.calendar_features) and 'attendance'=any(o.employee_calendar_features)))) or inlist_v2_private.can_manage(a,m,'attendance')) order by p.punch_at desc limit 5000) x),'[]'),
 'rosters',coalesce((select jsonb_agg(r order by r.work_date desc) from public.inlist_v2_rosters r join public.inlist_v2_members m on m.id=r.member_id where r.org_id=p_org and r.work_date>=current_date-94 and (r.member_id=a.id or r.id in (select zz.id from public.inlist_v2_rosters zz where zz.org_id=p_org and zz.work_date>=current_date-94 order by zz.work_date desc,zz.id limit 5000)) and (r.published and m.id=a.id and (a.role<>'employee' or ('roster'=any(o.features) and 'roster'=any(o.calendar_features) and 'roster'=any(o.employee_calendar_features))) or inlist_v2_private.can_manage(a,m,'roster'))),'[]'),
 'requests',coalesce((select jsonb_agg(r order by r.created_at desc) from public.inlist_v2_requests r join public.inlist_v2_members m on m.id=r.member_id where r.org_id=p_org and (r.member_id=a.id or r.manager_id=a.id or r.id in (select zz.id from public.inlist_v2_requests zz where zz.org_id=p_org order by (zz.status in ('pending','manager_approved')) desc,zz.created_at desc limit 1000)) and (r.member_id=a.id or r.manager_id=a.id and inlist_v2_private.can_manage(a,m,'approvals') or inlist_v2_private.can_manage(a,m,'approvals') or r.kind in ('swap','leave') and r.details->>'partner_id'=a.id::text)),'[]'),
 'records',coalesce((select jsonb_agg(r order by r.created_at desc) from public.inlist_v2_records r left join public.inlist_v2_members m on m.id=r.member_id where r.org_id=p_org and (r.member_id=a.id or r.kind in ('policy','holiday','announcement') or r.id in (select zz.id from public.inlist_v2_records zz where zz.org_id=p_org order by zz.created_at desc,zz.id limit 2000)) and (r.kind in ('policy','holiday','announcement') or r.member_id=a.id and r.kind<>'salary' and (r.kind<>'appointment' or a.role<>'employee' or a.appointment_access) and (r.kind<>'payslip' or (a.payslip_access and 'payroll'=any(o.features))) or r.kind='biometric' and a.role='owner' or (r.member_id is not null and inlist_v2_private.can_manage(a,m,case when r.kind in ('payslip','salary') then 'payroll' else 'documents' end)))),'[]'),
 'threads',coalesce((select jsonb_agg(t order by t.updated_at desc) from public.inlist_v2_threads t where t.org_id=p_org and a.id in(t.sender_id,t.recipient_id)),'[]'),
 'notification_unread',(select count(*) from public.inlist_v2_notifications where org_id=p_org and member_id=a.id and read_at is null),
 'notifications',coalesce((select jsonb_agg(n order by n.created_at desc,n.id desc) from (select * from public.inlist_v2_notifications where org_id=p_org and member_id=a.id order by created_at desc,id desc limit 41) n),'[]'),
 'live_locations',coalesce((select jsonb_agg(l) from public.inlist_v2_live_locations l join public.inlist_v2_members m on m.id=l.member_id where l.org_id=p_org and l.expires_at>now() and (m.id=a.id or inlist_v2_private.can_manage(a,m,'geo')) and 'geo'=any(o.features)),'[]'),
 'qr_tokens',coalesce((select jsonb_agg(q order by q.created_at desc) from public.inlist_v2_qr_tokens q where q.org_id=p_org and q.expires_at>now() and (a.role='owner' or a.role='admin' and a.branch_id=q.branch_id and (o.role_permissions->a.role) ? 'qr')),'[]'));
 if cardinality(a.developer_blocked_features)>0 or a.developer_management_permissions is not null then
 result=jsonb_set(result,'{org,features}',to_jsonb(array(select x from unnest(o.features) x where not x=any(a.developer_blocked_features))));
 if a.role in ('admin','hr','incharge') then
  result=jsonb_set(result,array['org','role_permissions',a.role],to_jsonb(array(select x from unnest(coalesce(a.developer_management_permissions,array(select jsonb_array_elements_text(coalesce(o.role_permissions->a.role,'[]'::jsonb))))) x where not x=any(a.developer_blocked_features))));
 end if;
 if 'attendance'=any(a.developer_blocked_features) then result=jsonb_set(jsonb_set(result,'{punches}','[]'),'{own_punch_state}','null');end if;
 if 'roster'=any(a.developer_blocked_features) then result=jsonb_set(result,'{rosters}','[]');end if;
 if 'geo'=any(a.developer_blocked_features) then result=jsonb_set(result,'{live_locations}','[]');end if;
 if 'qr'=any(a.developer_blocked_features) then result=jsonb_set(result,'{qr_tokens}','[]');end if;
 if 'chat'=any(a.developer_blocked_features) then result=jsonb_set(result,'{threads}','[]');end if;
 if 'notifications'=any(a.developer_blocked_features) then result=jsonb_set(jsonb_set(result,'{notifications}','[]'),'{notification_unread}','0');end if;
 result=jsonb_set(result,'{requests}',coalesce((select jsonb_agg(x) from jsonb_array_elements(result->'requests') x where not (case x->>'kind' when 'correction' then 'attendance' when 'swap' then 'roster' else x->>'kind' end)=any(a.developer_blocked_features)),'[]'));
 result=jsonb_set(result,'{records}',coalesce((select jsonb_agg(x) from jsonb_array_elements(result->'records') x where not (case x->>'kind' when 'salary' then 'payroll' when 'payslip' then 'payroll' when 'document' then 'documents' when 'appointment' then 'documents' when 'profile_change' then 'profile' when 'policy' then 'policies' when 'holiday' then 'holidays' when 'biometric' then 'biometric' else 'notifications' end)=any(a.developer_blocked_features)),'[]'));
 end if;
 return result;
end $function$
;

CREATE OR REPLACE FUNCTION public.inlist_v2_control(p_org uuid, p_action text, p_data jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e text; dev boolean; a public.inlist_v2_members%rowtype; m public.inlist_v2_members%rowtype; o public.inlist_v2_organizations%rowtype; r public.inlist_v2_requests%rowtype; x uuid; result jsonb; q text; reason text; st text; d date; d2 date; ts timestamptz; te timestamptz; n int; rr record; status_filter text;
begin
 e=inlist_v2_private.verified_email(); if e is null then raise exception 'Verified email required'; end if;
 select exists(select from public.inlist_v2_developers where email=e and enabled) into dev;
 select * into o from public.inlist_v2_organizations where id=p_org; if not found then raise exception 'Unknown organization'; end if;
 if not dev then
  select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=e and enabled and not suspended;
  if not found or not o.active or o.archived_at is not null then raise exception 'Organization access denied'; end if;
 if p_action='overview' and not inlist_v2_private.member_feature_allowed(a,'attendance') or p_action in ('staff','member_permissions') and not inlist_v2_private.member_feature_allowed(a,'employees') then raise exception 'Module disabled for your account';end if;
 end if;
 q=left(trim(coalesce(p_data->>'q','')),100); status_filter=coalesce(p_data->>'status','all');
 d=coalesce(nullif(p_data->>'date','')::date,(now() at time zone 'Asia/Kolkata')::date);
 ts=d::timestamp at time zone 'Asia/Kolkata'; te=(d+1)::timestamp at time zone 'Asia/Kolkata';
 if p_action='overview' then
  if not dev and a.role<>'owner' then raise exception 'Owner required'; end if;
  return (select jsonb_build_object('active',count(*) filter(where mm.enabled),'inactive',count(*) filter(where not mm.enabled),
  'checked_in',count(*) filter(where mm.enabled and pp.pi is not null),'checked_out',count(*) filter(where mm.enabled and pp.po is not null),
  'late',count(*) filter(where mm.enabled and sh.id is not null and pp.pi>sh.start_at+make_interval(mins=>coalesce((sal.data->>'late_grace')::int,0))),
  'leave',count(*) filter(where mm.enabled and exists(select from public.inlist_v2_requests z where z.org_id=p_org and z.member_id=mm.id and z.kind='leave' and z.status='approved' and not coalesce((z.details->>'earned_comp_off')::boolean,false) and d between z.start_date and z.end_date))) 
  from public.inlist_v2_members mm left join lateral(select min(p.punch_at) filter(where direction='in') pi,max(p.punch_at) filter(where direction='out') po from public.inlist_v2_punches p where p.org_id=p_org and p.member_id=mm.id and p.punch_at>=ts and p.punch_at<te) pp on true
  left join public.inlist_v2_rosters sh on sh.org_id=p_org and sh.member_id=mm.id and sh.work_date=d and sh.published and not sh.is_weekly_off
  left join lateral(select z.data from public.inlist_v2_records z where z.org_id=p_org and z.member_id=mm.id and z.kind='salary' order by z.updated_at desc limit 1) sal on true where mm.org_id=p_org and mm.role<>'owner');
 elsif p_action='staff' then
  if not dev and a.role<>'owner' then raise exception 'Owner or developer required'; end if;
  return jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(z) order by z.employee_code) from (
   select mm.id,mm.employee_code,mm.name,mm.role,mm.department,mm.designation,mm.phone,mm.email,mm.enabled,mm.suspended,mm.payslip_access,mm.appointment_access,mm.leave_types,mm.branch_id,mm.manager_id,mm.auth_id is not null as joined,
   pp.pi as punch_in,pp.po as punch_out,case when sh.id is not null and pp.pi>sh.start_at+make_interval(mins=>coalesce((sal.data->>'late_grace')::int,0)) then true else false end as late 
   from public.inlist_v2_members mm
   left join lateral(select min(p.punch_at) filter(where direction='in') pi,max(p.punch_at) filter(where direction='out') po from public.inlist_v2_punches p where p.org_id=p_org and p.member_id=mm.id and p.punch_at>=ts and p.punch_at<te) pp on true
   left join public.inlist_v2_rosters sh on sh.org_id=p_org and sh.member_id=mm.id and sh.work_date=d and sh.published and not sh.is_weekly_off
   left join lateral(select z.data from public.inlist_v2_records z where z.org_id=p_org and z.member_id=mm.id and z.kind='salary' order by z.updated_at desc limit 1) sal on true
   where mm.org_id=p_org and (dev or mm.role<>'owner' and (a.role='owner' or inlist_v2_private.can_manage(a,mm,'attendance') or inlist_v2_private.can_manage(a,mm,'roster') or inlist_v2_private.can_manage(a,mm,'employees')))
   and (q='' or mm.employee_code ilike q||'%' or mm.name ilike '%'||q||'%' or (dev or a.role='owner') and mm.phone ilike q||'%')
   and (coalesce(p_data->>'department','')='' or mm.department=p_data->>'department')
   and (status_filter='all' or status_filter='active' and mm.enabled or status_filter='inactive' and not mm.enabled or status_filter='late' and sh.id is not null and pp.pi>sh.start_at+make_interval(mins=>coalesce((sal.data->>'late_grace')::int,0)))
   and mm.employee_code>coalesce(p_data->>'after','')
   order by mm.employee_code limit 50
  ) z),'[]'::jsonb));
 elsif p_action='member_permissions' then
  if not dev and a.role<>'owner' then raise exception 'Owner or developer required'; end if;
  select * into m from public.inlist_v2_members where org_id=p_org and id=(p_data->>'member_id')::uuid for update;
  if not found or (not dev and m.role='owner') then raise exception 'Unknown staff member'; end if;
  if p_data?'leave_types' and (jsonb_typeof(p_data->'leave_types')<>'array' or exists(select from jsonb_array_elements_text(p_data->'leave_types') v where v not in ('Unpaid Leave','CL','PL','OL','CO Leave','Sick Leave','Other'))) then raise exception 'Invalid leave entitlement'; end if;
  update public.inlist_v2_members set leave_types=case when p_data?'leave_types' then array(select distinct v from jsonb_array_elements_text(p_data->'leave_types') v union select 'Unpaid Leave') else leave_types end,
   appointment_access=case when dev or 'documents'=any(o.features) then coalesce((p_data->>'appointment_access')::boolean,appointment_access) else appointment_access end,
   payslip_access=case when dev or 'payroll'=any(o.features) then coalesce((p_data->>'payslip_access')::boolean,payslip_access) else payslip_access end where id=m.id; x=m.id;
 else
  if not dev then raise exception 'Developer required'; end if;
  reason=trim(coalesce(p_data->>'reason',''));
  if length(reason)<3 then raise exception 'Audit reason required'; end if;
  if p_action='company_status' then
   st=p_data->>'status'; if st not in ('active','inactive','archived') then raise exception 'Invalid status'; end if;
   update public.inlist_v2_organizations set active=st='active',archived_at=case when st='archived' then now() else null end where id=p_org; x=p_org;
  elsif p_action='support_toggle' then update public.inlist_v2_organizations set support_enabled=(p_data->>'enabled')::boolean where id=p_org; x=p_org;
  elsif p_action='member_update' then
   select * into m from public.inlist_v2_members where org_id=p_org and id=(p_data->>'member_id')::uuid for update;
   if not found then raise exception 'Unknown member'; end if;
   st=p_data->>'status'; if st not in ('active','inactive','suspended') then raise exception 'Invalid member status'; end if;
   if length(trim(coalesce(p_data->>'name','')))<1 or length(trim(coalesce(p_data->>'employee_code','')))<1 then raise exception 'Name and employee code required'; end if;
   update public.inlist_v2_members set name=left(trim(p_data->>'name'),100),employee_code=left(upper(trim(p_data->>'employee_code')),60),phone=left(coalesce(p_data->>'phone',''),30),department=left(coalesce(p_data->>'department',''),100),designation=left(coalesce(p_data->>'designation',''),100),suspended=st='suspended',enabled=st='active' where id=m.id; x=m.id;
  elsif p_action='punch_add' then
   select * into m from public.inlist_v2_members where org_id=p_org and id=(p_data->>'member_id')::uuid;
   if not found then raise exception 'Unknown member'; end if;
   ts=(p_data->>'punch_at')::timestamptz; st=p_data->>'direction'; if ts is null or ts>now() or st not in ('in','out') then raise exception 'Invalid punch'; end if;
   insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source) values(p_org,m.id,m.branch_id,ts,st,'manual') returning id into x;
   perform inlist_v2_private.notify(p_org,m.id,'Attendance corrected','An authorized developer added an audited attendance correction.');
  elsif p_action='roster_set' then
   select * into m from public.inlist_v2_members where org_id=p_org and id=(p_data->>'member_id')::uuid and role<>'owner';
   if not found then raise exception 'Unknown staff member'; end if;
   ts=(p_data->>'start_at')::timestamptz; te=(p_data->>'end_at')::timestamptz;
   st=p_data->>'type'; if st not in ('morning','evening','night','general','other','off') or ts is null or te<=ts or te-ts>interval '24 hours' or (ts at time zone 'Asia/Kolkata')::date<>d then raise exception 'Invalid roster'; end if;
   if st<>'off' and length(trim(coalesce(p_data->>'place','')))<1 then raise exception 'Duty place required'; end if;
   insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off,shift_blocks) values(p_org,m.id,d,ts,te,case when st='off' then 'Weekly Off' else case when st='general' then 'General Shift' else initcap(st) end end,true,st='off',case when st='off' then '[]'::jsonb else jsonb_build_array(jsonb_build_object('type',st,'name',case when st='general' then 'General Shift' else initcap(st) end,'place',left(p_data->>'place',150),'start_at',ts,'end_at',te)) end)
   on conflict(org_id,member_id,work_date) do update set start_at=excluded.start_at,end_at=excluded.end_at,shift_name=excluded.shift_name,published=true,is_weekly_off=excluded.is_weekly_off,shift_blocks=excluded.shift_blocks returning id into x;
   perform inlist_v2_private.notify(p_org,m.id,'Roster updated','Your roster for '||d||' was updated by a developer');
  elsif p_action='requests' then
   result=jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(z) order by z.created_at desc) from (select req.*,mm.employee_code,mm.name from public.inlist_v2_requests req join public.inlist_v2_members mm on mm.id=req.member_id and mm.org_id=p_org where req.org_id=p_org and (status_filter='all' or req.status=status_filter) and (q='' or mm.employee_code ilike q||'%' or mm.name ilike '%'||q||'%') order by req.created_at desc limit 100) z),'[]'::jsonb));
  elsif p_action='request_override' then
   select * into r from public.inlist_v2_requests where org_id=p_org and id=(p_data->>'id')::uuid for update; if not found then raise exception 'Unknown request'; end if;
   st=p_data->>'status'; if st not in ('approved','rejected','pending') then raise exception 'Invalid status'; end if;
   if r.kind in ('swap','correction') then raise exception 'Edit the underlying roster or punch first; changing this status alone could corrupt attendance'; end if;
   update public.inlist_v2_requests set status=st,updated_at=now(),decision_by=null where id=r.id; x=r.id;
   perform inlist_v2_private.notify(p_org,r.member_id,'Request status changed','Developer reviewed your '||r.kind||' request: '||st);
  elsif p_action='chat_threads' then
   result=jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(z) order by z.updated_at desc) from (select t.id,t.status,t.updated_at,a1.name sender,a2.name recipient from public.inlist_v2_threads t join public.inlist_v2_members a1 on a1.id=t.sender_id join public.inlist_v2_members a2 on a2.id=t.recipient_id where t.org_id=p_org and (q='' or a1.employee_code ilike q||'%' or a2.employee_code ilike q||'%') order by t.updated_at desc limit 100) z),'[]'::jsonb));
  elsif p_action='chat_messages' then
   x=(p_data->>'thread_id')::uuid;
   if not exists(select from public.inlist_v2_threads t where t.org_id=p_org and t.id=x) then raise exception 'Unknown conversation'; end if;
   result=jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(z) order by z.created_at) from (select mm.id,mm.body,mm.created_at,mm.deleted_at,mm.image_b64 is not null as has_image,mb.name sender from public.inlist_v2_messages mm join public.inlist_v2_members mb on mb.id=mm.sender_id where mm.thread_id=x order by mm.created_at desc limit 100) z),'[]'::jsonb));
  elsif p_action='chat_restore' then
   x=(p_data->>'id')::uuid;
   update public.inlist_v2_messages msg set deleted_at=null where msg.id=x and msg.deleted_at is not null and (nullif(msg.body,'') is not null or msg.image_b64 is not null) and exists(select from public.inlist_v2_threads t where t.id=msg.thread_id and t.org_id=p_org);
   if not found then raise exception 'Original content unavailable or message not deleted'; end if;
  else raise exception 'Unknown control action'; end if;
 end if;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'control:'||p_action,x,jsonb_build_object('reason',reason,'status',st));
 return coalesce(result,jsonb_build_object('ok',true,'id',x));
end $function$
;

CREATE OR REPLACE FUNCTION public.inlist_v2_review(p_org uuid, p_action text, p_data jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a public.inlist_v2_members%rowtype; m public.inlist_v2_members%rowtype; o public.inlist_v2_organizations%rowtype; r public.inlist_v2_records%rowtype; req public.inlist_v2_requests%rowtype; b inlist_v2_private.branding%rowtype; e text; dev boolean; x uuid; st text; q text; k text; result jsonb; v jsonb; reason text; logo text; sig text; signs text[];
begin
 e=inlist_v2_private.verified_email(); if e is null then raise exception 'Verified email required'; end if;
 select exists(select from public.inlist_v2_developers where email=e and enabled) into dev;
 select * into o from public.inlist_v2_organizations where id=p_org; if not found then raise exception 'Unknown organization'; end if;
 if not dev then
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=e and enabled and not suspended;
 if not found or not o.active or o.archived_at is not null then raise exception 'Organization access denied'; end if;
 if p_action in ('review_list','review_decide') and not inlist_v2_private.member_feature_allowed(a,'documents') then raise exception 'Document review disabled for your account';end if;
 if p_action='approved_pdf' and not inlist_v2_private.member_feature_allowed(a,case when p_data->>'kind'='appointment' then 'documents' else p_data->>'kind' end) then raise exception 'Document module disabled for your account';end if;
 end if;
 q=left(trim(coalesce(p_data->>'q','')),100); reason=trim(coalesce(p_data->>'reason',''));
 if p_action='review_list' then
  if not dev and a.role not in ('owner','hr','admin') then raise exception 'Review access denied'; end if;
  return jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(z) order by z.created_at desc) from (
   select rr.id,rr.kind,rr.title,rr.data,rr.created_at,mm.name,mm.employee_code from public.inlist_v2_records rr join public.inlist_v2_members mm on mm.id=rr.member_id and mm.org_id=p_org
   where rr.org_id=p_org and rr.kind in ('profile_change','document') and (dev or a.role='owner' or inlist_v2_private.can_manage(a,mm,'documents'))
   and (q='' or mm.employee_code ilike q||'%' or mm.name ilike '%'||q||'%')
   and (coalesce(p_data->>'status','all')='all' or coalesce(rr.data->>'review_status','pending')=p_data->>'status')
   order by rr.created_at desc limit 100) z),'[]'::jsonb));
 elsif p_action='review_decide' then
  select * into r from public.inlist_v2_records where org_id=p_org and id=(p_data->>'id')::uuid and kind in ('profile_change','document') for update; if not found then raise exception 'Record not found'; end if;
  select * into m from public.inlist_v2_members where id=r.member_id and org_id=p_org;
  if not dev and (a.id=m.id or a.role not in ('owner','hr','admin') or not inlist_v2_private.can_manage(a,m,'documents')) then raise exception 'Review access denied'; end if;
  st=p_data->>'status'; if st not in ('approved','rejected','pending') or (not dev and (st='pending' or coalesce(r.data->>'review_status','pending')<>'pending')) then raise exception 'Final review locked; developer required'; end if;
  if length(reason)<3 then raise exception 'Review reason required'; end if;
  -- Applying a profile update is one-way; an older approved request cannot silently revert the profile.
  if r.kind='profile_change' and st='approved' and coalesce(r.data->>'review_status','pending')<>'approved' then
    update public.inlist_v2_members set name=left(trim(coalesce(r.data->>'name',name)),100),phone=left(coalesce(r.data->>'phone',phone),30),
     personal_details=jsonb_build_object('address',left(coalesce(r.data->>'address',''),500),'emergency_contact',left(coalesce(r.data->>'emergency_contact',''),100)) where id=m.id;
  end if;
  update public.inlist_v2_records set data=data||jsonb_build_object('review_status',st,'review_reason',left(reason,500),'reviewed_at',now()),updated_at=now() where id=r.id;
  perform inlist_v2_private.notify(p_org,m.id,'Record review '||st,'Your '||r.kind||' has been reviewed.');x=r.id;
 elsif p_action='branding_read' then
  if not dev then raise exception 'Developer required'; end if;
  select * into b from inlist_v2_private.branding where org_id=p_org;
  return jsonb_build_object('logo',b.logo,'signature_name',b.signature_name,'signature_present',b.signature is not null,'signature_kinds',b.signature_kinds,'approval_pdf_enabled',o.approval_pdf_enabled,'owner_pdf_control',o.owner_pdf_control);
 elsif p_action='branding_save' then
  if not dev or length(reason)<3 then raise exception 'Developer and audit reason required'; end if;
  select * into b from inlist_v2_private.branding where org_id=p_org;
  logo=case when coalesce((p_data->>'remove_logo')::boolean,false) then null else coalesce(p_data->>'logo',b.logo) end;
  sig=case when coalesce((p_data->>'remove_signature')::boolean,false) then null else coalesce(p_data->>'signature',b.signature) end;
  if logo is not null and (length(logo)>400000 or logo !~ '^data:image/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$') then raise exception 'Invalid logo image'; end if;
  if sig is not null and (length(sig)>400000 or sig !~ '^data:image/(png|jpeg|webp);base64,[A-Za-z0-9+/=]+$' or (p_data?'signature' and not coalesce((p_data->>'signature_consent')::boolean,false))) then raise exception 'Signature requires authorized consent and valid image'; end if;
  if jsonb_typeof(p_data->'signature_kinds')<>'array' or exists(select from jsonb_array_elements_text(p_data->'signature_kinds') z where z not in ('leave','overtime','appointment')) then raise exception 'Invalid document types'; end if;
  signs=array(select distinct z from jsonb_array_elements_text(p_data->'signature_kinds') z);
  if sig is not null and (length(trim(coalesce(p_data->>'signature_name','')))<2 or (signs is distinct from b.signature_kinds and not coalesce((p_data->>'signature_consent')::boolean,false))) then raise exception 'Confirm authorization for selected signature uses'; end if;
  insert into inlist_v2_private.branding(org_id,logo,signature,signature_name,signature_kinds) values(p_org,logo,sig,left(p_data->>'signature_name',100),signs)
  on conflict(org_id) do update set logo=excluded.logo,signature=excluded.signature,signature_name=excluded.signature_name,signature_kinds=excluded.signature_kinds,updated_at=now();
  update public.inlist_v2_organizations set approval_pdf_enabled=coalesce((p_data->>'approval_pdf_enabled')::boolean,false),owner_pdf_control=coalesce((p_data->>'owner_pdf_control')::boolean,false) where id=p_org;x=p_org;
 elsif p_action='pdf_toggle' then
  if not dev and (a.role<>'owner' or not o.owner_pdf_control) then raise exception 'Developer permission required'; end if;
  update public.inlist_v2_organizations set approval_pdf_enabled=(p_data->>'enabled')::boolean where id=p_org;x=p_org;
 elsif p_action='approved_pdf' then
  if not o.approval_pdf_enabled then raise exception 'Approved document PDF disabled'; end if;
  k=p_data->>'kind';
  if k in ('leave','overtime') then
   select * into req from public.inlist_v2_requests where id=(p_data->>'id')::uuid and org_id=p_org and kind=k and status='approved'; if not found then raise exception 'Approved request required'; end if;
   select * into m from public.inlist_v2_members where org_id=p_org and id=req.member_id;
   if not dev and (not k=any(o.features) or (m.id<>a.id and not inlist_v2_private.can_manage(a,m,'approvals'))) then raise exception 'Document access denied'; end if;
   v=jsonb_build_object('title',initcap(k)||' approval','from',req.start_date,'to',req.end_date,'approved_at',req.updated_at,'reason',req.reason,'details',req.details);
  elsif k='appointment' then
   select * into r from public.inlist_v2_records where id=(p_data->>'id')::uuid and org_id=p_org and kind='appointment';if not found then raise exception 'Appointment record not found';end if;
   select * into m from public.inlist_v2_members where org_id=p_org and id=r.member_id;
   if not dev and (not 'documents'=any(o.features) or (m.id=a.id and not a.appointment_access) or (m.id<>a.id and not inlist_v2_private.can_manage(a,m,'documents'))) then raise exception 'Appointment access denied'; end if;
   v=jsonb_build_object('title',r.title,'body',r.data->>'body','approved_at',r.updated_at);
  else raise exception 'Unsupported approved PDF type'; end if;
  select * into b from inlist_v2_private.branding where org_id=p_org;
  return v||jsonb_build_object('company',o.name,'code',o.code,'employee',m.name,'employee_code',m.employee_code,'logo',b.logo,'signature',case when k=any(b.signature_kinds) then b.signature end,'signature_name',case when k=any(b.signature_kinds) then b.signature_name end);
 else raise exception 'Unknown review action'; end if;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'review:'||p_action,x,jsonb_build_object('reason',reason,'status',st));
 return jsonb_build_object('ok',true,'id',x);
end $function$
;

CREATE OR REPLACE FUNCTION public.inlist_v2_report(p_org uuid, p_data jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e text; dev boolean; a public.inlist_v2_members%rowtype;o public.inlist_v2_organizations%rowtype;k text; f text; d1 date; d2 date; ts timestamptz; te timestamptz; q text; dep text; branch uuid; mid uuid; aft uuid; st text; rows jsonb; headers jsonb; sz int:=500;
begin
 e=inlist_v2_private.verified_email();if e is null then raise exception 'Verified email required';end if;
 select exists(select from public.inlist_v2_developers x where x.email=e and x.enabled) into dev;
 select * into o from public.inlist_v2_organizations x where x.id=p_org;if not found then raise exception 'Unknown company';end if;
 k=p_data->>'kind';f=case k when 'attendance' then 'attendance' when 'late' then 'attendance' when 'roster' then 'roster' when 'leave' then 'leave' when 'overtime' then 'overtime' when 'swap' then 'roster' when 'correction' then 'attendance' when 'staff' then 'employees' end;
 if f is null then raise exception 'Unknown report type';end if;
 if not dev then
  select * into a from public.inlist_v2_members m where m.org_id=p_org and m.auth_id=auth.uid() and m.email=e and m.enabled and not m.suspended;
  if not found or not o.active or o.archived_at is not null or a.role not in ('owner','admin','hr','incharge') or not ('reports'=any(o.features)) or o.report_export_mode='blocked' or o.report_export_mode='plan' and (o.plan<>'paid' or o.expires_on<(now() at time zone 'Asia/Kolkata')::date) then raise exception 'Report export permission required';end if;
  if f<>'employees' and not(f=any(o.features)) then raise exception 'Report feature not enabled';end if;
  if not inlist_v2_private.management_allowed(a,'reports') or not inlist_v2_private.member_feature_allowed(a,f) then raise exception 'Report permission denied';end if;
 end if;
 d1=coalesce(nullif(p_data->>'from','')::date,(now() at time zone 'Asia/Kolkata')::date);d2=coalesce(nullif(p_data->>'to','')::date,d1);
 if d2<d1 or d2-d1>365 then raise exception 'Select a date range up to 366 days';end if;
 ts=d1::timestamp at time zone 'Asia/Kolkata';te=(d2+1)::timestamp at time zone 'Asia/Kolkata';
 q=left(trim(coalesce(p_data->>'q','')),100);dep=left(coalesce(p_data->>'department',''),100);branch=nullif(p_data->>'branch_id','')::uuid;mid=nullif(p_data->>'member_id','')::uuid;aft=nullif(p_data->>'after','')::uuid;st=coalesce(p_data->>'status','all');
 if k='staff' then headers='["Employee ID","Name","Role","Department","Designation","Branch","Email","Phone","Status","Joined account"]'::jsonb;
  select coalesce(jsonb_agg(to_jsonb(z) order by z.id),'[]'::jsonb) into rows from (
   select m.id,jsonb_build_array(m.employee_code,m.name,m.role,m.department,m.designation,b.code,m.email,m.phone,case when m.suspended then 'Suspended' when m.enabled then 'Active' else 'Inactive' end,case when m.auth_id is null then 'Invited' else 'Joined' end) as cells
   from public.inlist_v2_members m left join public.inlist_v2_branches b on b.org_id=p_org and b.id=m.branch_id where m.org_id=p_org and (dev or m.role<>'owner' and (a.role='owner' or inlist_v2_private.can_manage(a,m,f))) and (mid is null or m.id=mid) and (aft is null or m.id>aft) and (q='' or m.employee_code ilike q||'%' or m.name ilike '%'||q||'%') and (dep='' or m.department=dep) and (branch is null or m.branch_id=branch) and (st='all' or st='active' and m.enabled or st='inactive' and not m.enabled and not m.suspended or st='suspended' and m.suspended) order by m.id limit sz) z;
 elsif k='attendance' then headers='["Employee ID","Name","Department","Branch","Date (IST)","Time (IST)","Direction","Source"]'::jsonb;
  select coalesce(jsonb_agg(to_jsonb(z) order by z.id),'[]'::jsonb) into rows from (
   select p.id,jsonb_build_array(m.employee_code,m.name,m.department,b.code,to_char(p.punch_at at time zone 'Asia/Kolkata','YYYY-MM-DD'),to_char(p.punch_at at time zone 'Asia/Kolkata','HH24:MI:SS'),upper(p.direction),p.source) cells
   from public.inlist_v2_punches p join public.inlist_v2_members m on m.id=p.member_id and m.org_id=p_org left join public.inlist_v2_branches b on b.org_id=p_org and b.id=p.branch_id
   where p.org_id=p_org and p.punch_at>=ts and p.punch_at<te and (dev or m.role<>'owner' and (a.role='owner' or inlist_v2_private.can_manage(a,m,f))) and (mid is null or m.id=mid) and (aft is null or p.id>aft) and (q='' or m.employee_code ilike q||'%' or m.name ilike '%'||q||'%') and (dep='' or m.department=dep) and (branch is null or p.branch_id=branch) order by p.id limit sz) z;
 elsif k='roster' or k='late' then
  if k='roster' then headers='["Employee ID","Name","Department","Date","Shift","Start (IST)","End (IST)","Duty place","Published"]'::jsonb;
  else headers='["Employee ID","Name","Department","Date","Shift start (IST)","First IN (IST)","Grace minutes","Late minutes"]'::jsonb;end if;
  select coalesce(jsonb_agg(to_jsonb(z) order by z.id),'[]'::jsonb) into rows from (
   select r.id,case when k='roster' then jsonb_build_array(m.employee_code,m.name,m.department,r.work_date,r.shift_name,case when not r.is_weekly_off then to_char(r.start_at at time zone 'Asia/Kolkata','YYYY-MM-DD HH24:MI') end,case when not r.is_weekly_off then to_char(r.end_at at time zone 'Asia/Kolkata','YYYY-MM-DD HH24:MI') end,(select string_agg(x->>'place','; ') from jsonb_array_elements(coalesce(r.shift_blocks,'[]'::jsonb)) x),case when r.published then 'Published' else 'Draft' end)
   else jsonb_build_array(m.employee_code,m.name,m.department,r.work_date,to_char(r.start_at at time zone 'Asia/Kolkata','YYYY-MM-DD HH24:MI'),to_char(p.pi at time zone 'Asia/Kolkata','YYYY-MM-DD HH24:MI'),coalesce(g.grace,0),floor(extract(epoch from p.pi-r.start_at)/60)) end cells
   from public.inlist_v2_rosters r join public.inlist_v2_members m on m.id=r.member_id and m.org_id=p_org
   left join lateral(select min(p2.punch_at) pi from public.inlist_v2_punches p2 where k='late' and p2.org_id=p_org and p2.member_id=m.id and p2.direction='in' and p2.punch_at>=r.start_at-interval '4 hours' and p2.punch_at<=r.end_at) p on true
   left join lateral(select coalesce((z.data->>'late_grace')::int,0) grace from public.inlist_v2_records z where k='late' and z.org_id=p_org and z.member_id=m.id and z.kind='salary' order by z.updated_at desc limit 1)g on true
   where r.org_id=p_org and r.work_date between d1 and d2 and (k='roster' or r.published and not r.is_weekly_off and p.pi>r.start_at+make_interval(mins=>coalesce(g.grace,0))) and (dev or m.role<>'owner' and (a.role='owner' or inlist_v2_private.can_manage(a,m,f))) and (mid is null or m.id=mid) and (aft is null or r.id>aft) and (q='' or m.employee_code ilike q||'%' or m.name ilike '%'||q||'%') and (dep='' or m.department=dep) and (branch is null or m.branch_id=branch) order by r.id limit sz) z;
 else
  headers='["Employee ID","Name","Department","Request","From","To","Status","Leave type","OT minutes","Partner ID","Reason","Submitted (IST)","Updated (IST)"]'::jsonb;
  select coalesce(jsonb_agg(to_jsonb(z) order by z.id),'[]'::jsonb) into rows from (
   select r.id,jsonb_build_array(m.employee_code,m.name,m.department,r.kind,r.start_date,r.end_date,r.status,r.details->>'leave_type',r.details->>'minutes',partner.employee_code,r.reason,to_char(r.created_at at time zone 'Asia/Kolkata','YYYY-MM-DD HH24:MI'),to_char(r.updated_at at time zone 'Asia/Kolkata','YYYY-MM-DD HH24:MI')) cells
   from public.inlist_v2_requests r join public.inlist_v2_members m on m.id=r.member_id and m.org_id=p_org left join public.inlist_v2_members partner on partner.org_id=p_org and partner.id::text=r.details->>'partner_id'
   where r.org_id=p_org and r.kind=k and r.start_date<=d2 and r.end_date>=d1 and (st='all' or r.status=st) and (dev or m.role<>'owner' and (a.role='owner' or inlist_v2_private.can_manage(a,m,f))) and (mid is null or m.id=mid) and (aft is null or r.id>aft) and (q='' or m.employee_code ilike q||'%' or m.name ilike '%'||q||'%') and (dep='' or m.department=dep) and (branch is null or m.branch_id=branch) order by r.id limit sz) z;
 end if;
 return jsonb_build_object('headers',headers,'rows',rows,'next',case when jsonb_array_length(rows)=sz then rows->-1->>'id' end,'company',o.name,'code',o.code);
end $function$
;

CREATE OR REPLACE FUNCTION public.inlist_v2_biometric_lookup(p_org uuid, p_code text, p_day date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e text; v_code text; ts timestamptz; te timestamptz;
begin
 e=inlist_v2_private.verified_email();v_code=upper(trim(coalesce(p_code,'')));
 if e is null or not exists(select from public.inlist_v2_members m join public.inlist_v2_organizations o on o.id=m.org_id where m.org_id=p_org and m.auth_id=auth.uid() and m.email=e and m.role='owner' and m.enabled and not m.suspended and o.active and o.archived_at is null and 'attendance'=any(o.features) and inlist_v2_private.member_feature_allowed(m,'attendance') and inlist_v2_private.member_feature_allowed(m,'biometric')) then raise exception 'Owner attendance access required';end if;
 if length(v_code) not between 1 and 60 or p_day is null then raise exception 'Exact employee ID and date required';end if;
 ts=p_day::timestamp at time zone 'Asia/Kolkata'; te=(p_day+1)::timestamp at time zone 'Asia/Kolkata';
 return jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(r) order by r.punched_at desc) from(select i.employee_code,i.punched_at,i.direction,i.mapped_at is not null as mapped,b.code as branch from inlist_v2_private.biometric_inbox i join inlist_v2_private.biometric_links l on l.id=i.link_id join public.inlist_v2_branches b on b.org_id=l.org_id and b.id=l.branch_id where l.org_id=p_org and i.employee_code=v_code and i.punched_at>=ts and i.punched_at<te order by i.punched_at desc limit 200)r),'[]'::jsonb),
 'connected',exists(select from inlist_v2_private.biometric_links l where l.org_id=p_org and l.enabled),
 'registered',exists(select from public.inlist_v2_members m where m.org_id=p_org and m.enabled and upper(trim(m.employee_code))=v_code));
end $function$
;

CREATE OR REPLACE FUNCTION public.inlist_v2_biometric_status(p_org uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not exists(select from public.inlist_v2_members m where m.org_id=p_org and m.auth_id=auth.uid() and m.email=inlist_v2_private.verified_email() and m.enabled and m.role='owner' and inlist_v2_private.member_feature_allowed(m,'biometric')) then raise exception 'Owner required'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('connector_id',l.connector_id,'device_id',l.device_id,'branch_id',l.branch_id,'enabled',l.enabled,'last_sync',l.last_sync,'cursor',l.cursor,'received',(select count(*) from inlist_v2_private.biometric_inbox i where i.link_id=l.id),'mapped',(select count(*) from inlist_v2_private.biometric_inbox i where i.link_id=l.id and i.mapped_at is not null))) from inlist_v2_private.biometric_links l where l.org_id=p_org),'[]'::jsonb);
end $function$
;

