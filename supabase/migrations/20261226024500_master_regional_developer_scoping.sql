-- Master Developer remains the existing verified developer whitelist. Regional accounts are separate.
alter table public.inlist_v2_organizations add column if not exists developer_state text not null default '';
alter table public.inlist_v2_organizations add column if not exists developer_city text not null default '';

create table if not exists inlist_v2_private.regional_developers (
 email text primary key check(email=lower(trim(email)) and length(email)<=254),
 name text not null check(length(name) between 1 and 100),
 enabled boolean not null default true,
 city_scopes text[] not null default '{}',
 company_ids uuid[] not null default '{}',
 permissions text[] not null default '{}',
 created_by uuid not null,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
alter table inlist_v2_private.regional_developers enable row level security;
revoke all on inlist_v2_private.regional_developers from public,anon,authenticated;
create table if not exists inlist_v2_private.regional_developer_audit (
 id bigint generated always as identity primary key,actor uuid not null,
 action text not null, target_email text,org_id uuid,details jsonb not null default '{}',
 reason text not null,created_at timestamptz not null default now()
);
alter table inlist_v2_private.regional_developer_audit enable row level security;
revoke all on inlist_v2_private.regional_developer_audit from public,anon,authenticated;

create or replace function inlist_v2_private.regional_permissions()
returns text[] language sql immutable set search_path='' as $$
 select array['company_profile','company_status','branches','staff','staff_access','recovery','attendance','roster','approvals','reports','documents','chat','company_settings','support','audit','biometric_monitor','backups']
$$;
revoke all on function inlist_v2_private.regional_permissions() from public,anon,authenticated;

create or replace function inlist_v2_private.is_regional_developer()
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select from inlist_v2_private.regional_developers r where r.email=inlist_v2_private.verified_email() and r.enabled)
$$;
revoke all on function inlist_v2_private.is_regional_developer() from public,anon,authenticated;

create or replace function inlist_v2_private.regional_can(p_org uuid,p_permission text)
returns boolean language sql stable security definer set search_path='' as $$
 select case when p_org is null or p_permission is null then false
 when inlist_v2_private.is_verified_developer() then true
 else exists(select from inlist_v2_private.regional_developers r join public.inlist_v2_organizations o on o.id=p_org
 where r.email=inlist_v2_private.verified_email() and r.enabled
 and (o.id=any(r.company_ids) or (o.developer_state<>'' and o.developer_city<>'' and (lower(trim(o.developer_state))||'|'||lower(trim(o.developer_city)))=any(r.city_scopes)))
 and (p_permission='scope' or p_permission=any(r.permissions)
   or p_permission='staff_selector' and r.permissions && array['staff','staff_access','recovery','attendance','roster','approvals','reports','documents','support','audit'])) end
$$;
revoke all on function inlist_v2_private.regional_can(uuid,text) from public,anon,authenticated;

create or replace function inlist_v2_private.guard_company_developer_location()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if (new.developer_state is distinct from old.developer_state or new.developer_city is distinct from old.developer_city) and not inlist_v2_private.is_verified_developer() then raise exception 'Only a Master Developer may assign company location';end if;
 return new;
end $$;
revoke all on function inlist_v2_private.guard_company_developer_location() from public,anon,authenticated;
create trigger inlist_v2_company_developer_location before update on public.inlist_v2_organizations for each row execute function inlist_v2_private.guard_company_developer_location();

create or replace function public.inlist_v2_regional_admin(p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare em text;nm text;why text;perm text[];cities text[];ids uuid[];oid uuid;st text;ct text;oldj jsonb;newj jsonb;en boolean;oldrecord inlist_v2_private.regional_developers%rowtype;
begin
 if not inlist_v2_private.is_verified_developer() then raise exception 'Master Developer required';end if;
 if p_action='list' then return jsonb_build_object(
 'developers',coalesce((select jsonb_agg(to_jsonb(x)-'created_by' order by x.email) from inlist_v2_private.regional_developers x),'[]'::jsonb),
 'companies',coalesce((select jsonb_agg(jsonb_build_object('id',o.id,'code',o.code,'name',o.name,'state',o.developer_state,'city',o.developer_city,'active',o.active) order by o.name,o.code) from public.inlist_v2_organizations o),'[]'::jsonb),
 'permission_keys',inlist_v2_private.regional_permissions());
 elsif p_action='audit' then
  em=lower(trim(coalesce(p_data->>'email','')));
  return jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at desc,x.id desc) from(select id,action,target_email,org_id,reason,created_at,details from inlist_v2_private.regional_developer_audit where em='' or target_email=em order by created_at desc,id desc limit 100)x),'[]'::jsonb));
 end if;
 why=trim(coalesce(p_data->>'reason',''));if length(why) not between 3 and 1000 then raise exception 'Audit reason required';end if;
 if p_action='city_set' then
  oid=(p_data->>'org_id')::uuid;st=trim(coalesce(p_data->>'state',''));ct=trim(coalesce(p_data->>'city',''));
  if length(st)>100 or length(ct)>100 or (st='')<>(ct='') or st like '%|%' or ct like '%|%' then raise exception 'Enter both state and city, or clear both';end if;
  select jsonb_build_object('state',o.developer_state,'city',o.developer_city) into oldj from public.inlist_v2_organizations o where o.id=oid for update;
  if not found then raise exception 'Company not found';end if;
  update public.inlist_v2_organizations set developer_state=st,developer_city=ct where id=oid;
  insert into inlist_v2_private.regional_developer_audit(actor,action,org_id,details,reason) values(auth.uid(),'company_city_set',oid,jsonb_build_object('before',oldj,'after',jsonb_build_object('state',st,'city',ct)),why);
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(oid,auth.uid(),'master:company_city_set',oid,jsonb_build_object('reason',why,'state',st,'city',ct));return '{"ok":true}';
 end if;
 em=lower(trim(coalesce(p_data->>'email','')));nm=trim(coalesce(p_data->>'name',''));
 if length(em)>254 or em !~ '^[^@ ]+@[^@ ]+\.[^@ ]+$' or length(nm) not between 1 and 100 then raise exception 'Valid developer name and email required';end if;
 if exists(select from public.inlist_v2_developers x where x.email=em) then raise exception 'Master account cannot be made regional';end if;
 if p_action<>'save' or jsonb_typeof(p_data->'permissions') is distinct from 'array' or jsonb_typeof(p_data->'city_scopes') is distinct from 'array' or jsonb_typeof(p_data->'company_ids') is distinct from 'array' or jsonb_typeof(p_data->'enabled') is distinct from 'boolean' then raise exception 'Invalid regional developer settings';end if;
 if exists(select from jsonb_array_elements_text(p_data->'permissions') x where not x=any(inlist_v2_private.regional_permissions())) then raise exception 'Invalid delegated permission';end if;
 perm=array(select distinct x from jsonb_array_elements_text(p_data->'permissions') x order by x);
 if exists(select from jsonb_array_elements_text(p_data->'city_scopes') q where length(q)>201 or q !~ '^[^|]+\|[^|]+$' or trim(split_part(q,'|',1))='' or trim(split_part(q,'|',2))='') then raise exception 'City scope must be State | City';end if;
 cities=array(select distinct lower(trim(split_part(q,'|',1)))||'|'||lower(trim(split_part(q,'|',2))) from jsonb_array_elements_text(p_data->'city_scopes') q order by 1);
 ids=array(select distinct x::uuid from jsonb_array_elements_text(p_data->'company_ids') x order by x::uuid);
 if exists(select from unnest(ids) x where not exists(select from public.inlist_v2_organizations o where o.id=x)) then raise exception 'Unknown company assignment';end if;
 en=(p_data->>'enabled')::boolean;
 select * into oldrecord from inlist_v2_private.regional_developers where email=em for update;oldj=case when found then to_jsonb(oldrecord)-'created_by' else null end;
 insert into inlist_v2_private.regional_developers(email,name,enabled,city_scopes,company_ids,permissions,created_by) values(em,nm,en,cities,ids,perm,auth.uid())
 on conflict(email) do update set name=excluded.name,enabled=excluded.enabled,city_scopes=excluded.city_scopes,company_ids=excluded.company_ids,permissions=excluded.permissions,updated_at=now() returning to_jsonb(regional_developers)-'created_by' into newj;
 insert into inlist_v2_private.regional_developer_audit(actor,action,target_email,details,reason) values(auth.uid(),'regional_developer_save',em,jsonb_build_object('before',oldj,'after',newj),why);
 return '{"ok":true}';
end $$;
revoke all on function public.inlist_v2_regional_admin(text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_regional_admin(text,jsonb) to authenticated;
;

CREATE OR REPLACE FUNCTION public.inlist_v2_context()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e text;result jsonb;
begin
 e=inlist_v2_private.verified_email();if e is null then raise exception 'Verify your email first';end if;
 select jsonb_build_object('email',e,'developer',(inlist_v2_private.is_verified_developer() or inlist_v2_private.is_regional_developer()),'developer_master',inlist_v2_private.is_verified_developer(),'developer_regional',inlist_v2_private.is_regional_developer(),'can_create_org',inlist_v2_private.can_register_organization(),
 'memberships',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'org_id',m.org_id,'name',m.name,'role',m.role,'code',o.code,'organization',o.name) order by o.name,o.code) from public.inlist_v2_members m join public.inlist_v2_organizations o on o.id=m.org_id where m.auth_id=auth.uid() and m.email=e and m.enabled and not m.suspended and o.active and o.archived_at is null and o.suspended_at is null),'[]'::jsonb),
 'invitations',coalesce((select jsonb_agg(jsonb_build_object('org_id',m.org_id,'organization',o.name,'code',o.code,'role',m.role) order by o.name,o.code) from public.inlist_v2_members m join public.inlist_v2_organizations o on o.id=m.org_id where m.auth_id is null and m.email=e and m.enabled and not m.suspended and o.active and o.archived_at is null and o.suspended_at is null),'[]'::jsonb)) into result;
 return result;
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
 if not inlist_v2_private.is_verified_developer() then
  if not inlist_v2_private.is_regional_developer() then raise exception 'Developer access required';end if;
  return jsonb_build_object('regional',true,'regional_permissions',coalesce((select to_jsonb(r.permissions) from inlist_v2_private.regional_developers r where r.email=e and r.enabled),'[]'::jsonb),
   'regional_name',(select r.name from inlist_v2_private.regional_developers r where r.email=e and r.enabled),
   'regional_cities',coalesce((select to_jsonb(r.city_scopes) from inlist_v2_private.regional_developers r where r.email=e and r.enabled),'[]'::jsonb),
   'organizations',coalesce((select jsonb_agg(jsonb_build_object('id',qorg.id,'code',qorg.code,'name',qorg.name,'org_type',qorg.org_type,'developer_state',qorg.developer_state,'developer_city',qorg.developer_city,'active',qorg.active,'archived_at',qorg.archived_at,'suspended_at',qorg.suspended_at,'plan',qorg.plan,'features',qorg.features,'branch_count',(select count(*) from public.inlist_v2_branches b where b.org_id=qorg.id),'staff_count',(select count(*) from public.inlist_v2_members m where m.org_id=qorg.id and m.enabled)) order by qorg.name,qorg.code) from public.inlist_v2_organizations qorg where inlist_v2_private.regional_can(qorg.id,'scope')),'[]'::jsonb),
   'email_summary','{}'::jsonb);
 end if;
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

CREATE OR REPLACE FUNCTION public.inlist_v2_console(p_org uuid, p_action text, p_data jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e text; o public.inlist_v2_organizations%rowtype; m public.inlist_v2_members%rowtype; cfg jsonb; reason text; st text; bid uuid; dev boolean;
begin
 e=inlist_v2_private.verified_email();
 if e is null then raise exception 'Verified email required';end if;
 select inlist_v2_private.is_verified_developer() or inlist_v2_private.regional_can(p_org,case p_action
 when 'overview' then 'scope' when 'member_detail' then 'staff_selector' when 'owner_email' then 'company_settings' when 'roles' then 'company_settings' when 'reports_access' then 'company_settings' when 'state' then 'company_status' when 'member_support' then 'support' when 'backups' then 'backups' when 'backup_create' then 'backups' end) or (p_action='backup_restore' and inlist_v2_private.regional_can(p_org,'backups') and inlist_v2_private.regional_can(p_org,'company_settings')) into dev;
 select * into o from public.inlist_v2_organizations z where z.id=p_org;
 if not found then raise exception 'Company not found';end if;
 if p_action='owner_email' then
  if not dev and not exists(select from public.inlist_v2_members a where a.org_id=p_org and a.auth_id=auth.uid() and a.email=e and a.role='owner' and a.enabled and not a.suspended and o.active) then raise exception 'Owner required';end if;
  update public.inlist_v2_organizations set owner_request_email=(p_data->>'enabled')::boolean where id=p_org;
  insert into public.inlist_v2_audit(org_id,actor,action,details) values(p_org,auth.uid(),'owner_request_email',jsonb_build_object('enabled',(p_data->>'enabled')::boolean));
  return '{"ok":true}';
 end if;
 if not dev then raise exception 'Developer required';end if;
 if p_action='overview' then
  return jsonb_build_object('company',inlist_v2_private.config_snapshot(o)||jsonb_build_object('id',o.id,'name',o.name,'code',o.code,'org_type',o.org_type,'active',o.active,'archived_at',o.archived_at,'suspended_at',o.suspended_at,'created_at',o.created_at),
   'counts',(select jsonb_build_object('staff',count(*) filter(where a.role<>'owner'),'active',count(*) filter(where a.role<>'owner' and a.enabled),'inactive',count(*) filter(where a.role<>'owner' and not a.enabled and not a.suspended),'suspended',count(*) filter(where a.role<>'owner' and a.suspended),'owners',count(*) filter(where a.role='owner')) from public.inlist_v2_members a where a.org_id=p_org),
   'branches',coalesce((select jsonb_agg(jsonb_build_object('id',b.id,'code',b.code,'name',b.name) order by b.code) from public.inlist_v2_branches b where b.org_id=p_org),'[]'::jsonb),
   'request_counts',(select jsonb_build_object('leave',count(*) filter(where r.kind='leave'),'overtime',count(*) filter(where r.kind='overtime'),'swap',count(*) filter(where r.kind='swap'),'correction',count(*) filter(where r.kind='correction'),'pending',count(*) filter(where r.status in ('pending','manager_approved'))) from public.inlist_v2_requests r where r.org_id=p_org),
   'operations',jsonb_build_object('punches_today',(select count(*) from public.inlist_v2_punches p where p.org_id=p_org and p.punch_at>=date_trunc('day',now() at time zone 'Asia/Kolkata') at time zone 'Asia/Kolkata'),'roster_today',(select count(*) from public.inlist_v2_rosters s where s.org_id=p_org and s.work_date=(now() at time zone 'Asia/Kolkata')::date),'devices',(select count(*) from inlist_v2_private.biometric_links l where l.org_id=p_org and l.enabled),'threads',(select count(*) from public.inlist_v2_threads t where t.org_id=p_org),'backups',(select count(*) from inlist_v2_private.company_config_backups k where k.org_id=p_org)),
   'audit',coalesce((select jsonb_agg(to_jsonb(z) order by z.created_at desc) from (select a.action,a.created_at,a.details->>'reason' as reason from public.inlist_v2_audit a where a.org_id=p_org and inlist_v2_private.regional_can(p_org,'audit') order by a.created_at desc limit 20) z),'[]'::jsonb));

 elsif p_action='member_detail' then
  select * into m from public.inlist_v2_members x where x.org_id=p_org and x.id=(p_data->>'member_id')::uuid;
  if not found then raise exception 'Employee not found';end if;
  return jsonb_build_object('member',case when inlist_v2_private.regional_can(p_org,'staff') or inlist_v2_private.regional_can(p_org,'support') then to_jsonb(m)-'auth_id'-'personal_details' else jsonb_build_object('id',m.id,'name',m.name,'employee_code',m.employee_code,'role',m.role,'support_hidden',m.support_hidden) end,'counts',jsonb_build_object('punches',(select count(*) from public.inlist_v2_punches x where x.org_id=p_org and x.member_id=m.id),'roster',(select count(*) from public.inlist_v2_rosters x where x.org_id=p_org and x.member_id=m.id),'requests',(select count(*) from public.inlist_v2_requests x where x.org_id=p_org and x.member_id=m.id)));
 elsif p_action='backups' then return jsonb_build_object('rows',coalesce((select jsonb_agg(jsonb_build_object('id',k.id,'label',k.label,'created_at',k.created_at) order by k.created_at desc) from (select * from inlist_v2_private.company_config_backups where org_id=p_org order by created_at desc limit 100) k),'[]'::jsonb));
 end if;
 reason=trim(coalesce(p_data->>'reason',''));if length(reason) not between 3 and 1000 then raise exception 'Audit reason required';end if;
 select * into o from public.inlist_v2_organizations z where z.id=p_org for update;
 if p_action='state' then
  st=p_data->>'status';if st is null or st not in ('active','inactive','suspended','archived') then raise exception 'Invalid status';end if;
  update public.inlist_v2_organizations set active=st='active',archived_at=case when st='archived' then now() else null end,suspended_at=case when st='suspended' then now() else null end where id=p_org;

 elsif p_action='roles' then
  cfg=p_data->'permissions';
  if jsonb_typeof(cfg) is distinct from 'object' or not (cfg ?& array['admin','hr','incharge']) or exists(select from jsonb_each(cfg) x where x.key not in ('admin','hr','incharge') or jsonb_typeof(x.value)<>'array') then raise exception 'Invalid permissions';end if;
  if exists(select from jsonb_each(cfg) x cross join lateral jsonb_array_elements_text(x.value) p where p not in ('employees','attendance','roster','leave','approvals','overtime','documents','policies','holidays','payroll','reports','chat','geo','qr','biometric','notifications')) then raise exception 'Invalid permission';end if;
  update public.inlist_v2_organizations set role_permissions=cfg where id=p_org;
 elsif p_action='reports_access' then
  st=p_data->>'mode';if st is null or st not in ('feature','plan','blocked') then raise exception 'Invalid export access';end if;
  update public.inlist_v2_organizations set report_export_mode=st,features=case when coalesce((p_data->>'enabled')::boolean,false) then array(select distinct x from unnest(features||array['reports']) x) else array_remove(features,'reports') end where id=p_org;
 elsif p_action='member_support' then
  update public.inlist_v2_members set support_hidden=not(p_data->>'enabled')::boolean where org_id=p_org and id=(p_data->>'member_id')::uuid;
  if not found then raise exception 'Employee not found';end if;
 elsif p_action='backup_create' then
  insert into inlist_v2_private.company_config_backups(org_id,label,settings,created_by) values(p_org,left(reason,100),inlist_v2_private.config_snapshot(o),auth.uid()) returning id into bid;
 elsif p_action='backup_restore' then
  select k.settings into cfg from inlist_v2_private.company_config_backups k where k.org_id=p_org and k.id=(p_data->>'id')::uuid;
  if cfg is null then raise exception 'Backup not found in this company';end if;
  -- Always retain a pre-restore snapshot, without changing account status or any workforce history.
  insert into inlist_v2_private.company_config_backups(org_id,label,settings,created_by) values(p_org,'Automatic pre-restore',inlist_v2_private.config_snapshot(o),auth.uid()) returning id into bid;
  update public.inlist_v2_organizations set plan=cfg->>'plan',expires_on=(cfg->>'expires_on')::date,max_staff=(cfg->>'max_staff')::int,max_branches=(cfg->>'max_branches')::int,edit_days=(cfg->>'edit_days')::int,owner_edit_window=(cfg->>'owner_edit_window')::boolean,
   features=array(select jsonb_array_elements_text(cfg->'features')),role_permissions=cfg->'role_permissions',calendar_features=array(select jsonb_array_elements_text(cfg->'calendar_features')),employee_calendar_features=array(select jsonb_array_elements_text(cfg->'employee_calendar_features')),
   report_export_mode=cfg->>'report_export_mode',support_enabled=(cfg->>'support_enabled')::boolean,owner_request_email=(cfg->>'owner_request_email')::boolean,ot_min=(cfg->>'ot_min')::int,ot_max_dates=(cfg->>'ot_max_dates')::int,ot_reporting=(cfg->>'ot_reporting')::boolean,handover_required=(cfg->>'handover_required')::boolean,approval_pdf_enabled=(cfg->>'approval_pdf_enabled')::boolean,owner_pdf_control=(cfg->>'owner_pdf_control')::boolean where id=p_org;
 else raise exception 'Unknown console operation';end if;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'console:'||p_action,bid,jsonb_build_object('reason',reason,'status',st,'backup_id',p_data->>'id'));
 return jsonb_build_object('ok',true,'backup_id',bid);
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
 select inlist_v2_private.is_verified_developer() or inlist_v2_private.regional_can(p_org,case p_action
 when 'overview' then 'scope' when 'staff' then 'staff' when 'member_permissions' then 'staff_access' when 'support_toggle' then 'support' when 'punch_add' then 'attendance' when 'roster_set' then 'roster' when 'requests' then 'approvals' when 'request_override' then 'approvals' when 'chat_threads' then 'chat' when 'chat_messages' then 'chat' when 'chat_restore' then 'chat' end) into dev;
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
 select inlist_v2_private.is_verified_developer() or inlist_v2_private.regional_can(p_org,case when p_action in ('review_list','review_decide','branding_read','branding_save','pdf_toggle','approved_pdf') then 'documents' end) into dev;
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
 select inlist_v2_private.is_verified_developer() or inlist_v2_private.regional_can(p_org,'reports') into dev;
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

CREATE OR REPLACE FUNCTION public.inlist_v2_developer_manage(p_org uuid, p_action text, p_data jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare o public.inlist_v2_organizations%rowtype; m public.inlist_v2_members%rowtype; b public.inlist_v2_branches%rowtype;
 newlocks text[]; kind text; why text; ks text[]; target uuid; oldj jsonb; newj jsonb; nm text; typ text; ids uuid; branchid uuid; managerid uuid; st text; em text; roles text; q text; limit_rows int; old_role text; version text;
begin
 if not (inlist_v2_private.is_verified_developer() or inlist_v2_private.regional_can(p_org,case p_action when 'company_get' then 'scope' when 'member_get' then 'staff_selector' when 'branch_get' then 'branches' when 'audit' then 'audit' when 'reset_prepare' then 'recovery' when 'company_save' then 'company_profile' when 'branch_save' then 'branches' when 'member_save' then 'staff' end)) then raise exception 'Developer access denied for this company or feature';end if;
 select * into o from public.inlist_v2_organizations where id=p_org;
 if not found then raise exception 'Company not found'; end if;
 if p_action='company_get' then
  return jsonb_build_object('company',to_jsonb(o),'version',md5(to_jsonb(o)::text),'lockable',inlist_v2_private.developer_lock_fields('company'),
   'owners',coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'name',x.name,'email',case when inlist_v2_private.regional_can(p_org,'staff') or inlist_v2_private.regional_can(p_org,'company_profile') then x.email else null end,'phone',case when inlist_v2_private.regional_can(p_org,'staff') or inlist_v2_private.regional_can(p_org,'company_profile') then x.phone else null end,'enabled',x.enabled,'suspended',x.suspended) order by x.name) from public.inlist_v2_members x where x.org_id=p_org and x.role='owner'),'[]'),
   'branches',coalesce((select jsonb_agg(to_jsonb(x) order by x.code) from public.inlist_v2_branches x where x.org_id=p_org),'[]'),
   'counts',(select jsonb_build_object('total',count(*),'active',count(*) filter(where x.enabled and not x.suspended),'inactive',count(*) filter(where not x.enabled and not x.suspended),'suspended',count(*) filter(where x.suspended),'invited',count(*) filter(where x.auth_id is null),'joined',count(*) filter(where x.auth_id is not null)) from public.inlist_v2_members x where x.org_id=p_org));
 elsif p_action='member_get' then
  select * into m from public.inlist_v2_members where org_id=p_org and id=(p_data->>'member_id')::uuid;
  if not found then raise exception 'Employee not found'; end if;
  return jsonb_build_object('member',(case when inlist_v2_private.regional_can(p_org,'staff') then to_jsonb(m)-'auth_id' when inlist_v2_private.regional_can(p_org,'recovery') then jsonb_build_object('id',m.id,'name',m.name,'employee_code',m.employee_code,'role',m.role,'email',m.email,'enabled',m.enabled,'suspended',m.suspended,'branch_id',m.branch_id) else jsonb_build_object('id',m.id,'name',m.name,'employee_code',m.employee_code,'role',m.role,'enabled',m.enabled,'suspended',m.suspended,'branch_id',m.branch_id) end)||jsonb_build_object('joined',m.auth_id is not null),'version',md5(to_jsonb(m)::text),'lockable',inlist_v2_private.developer_lock_fields('member'),
   'branches',coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'code',x.code,'name',x.name) order by x.code) from public.inlist_v2_branches x where x.org_id=p_org),'[]'),
   'managers',coalesce((select jsonb_agg(to_jsonb(x)) from (select id,name,employee_code,role from public.inlist_v2_members where org_id=p_org and id<>m.id and (enabled and not suspended and role<>'employee' or id=m.manager_id) order by name limit 1000)x),'[]'),
   'counts',jsonb_build_object('punches',(select count(*) from public.inlist_v2_punches x where x.org_id=p_org and x.member_id=m.id),'roster',(select count(*) from public.inlist_v2_rosters x where x.org_id=p_org and x.member_id=m.id),'requests',(select count(*) from public.inlist_v2_requests x where x.org_id=p_org and x.member_id=m.id),'documents',(select count(*) from public.inlist_v2_records x where x.org_id=p_org and x.member_id=m.id and x.kind in ('document','appointment'))));
 elsif p_action='branch_get' then
  select * into b from public.inlist_v2_branches where org_id=p_org and id=(p_data->>'branch_id')::uuid;
  if not found then raise exception 'Branch not found'; end if;
  return jsonb_build_object('branch',to_jsonb(b),'version',md5(to_jsonb(b)::text),'lockable',inlist_v2_private.developer_lock_fields('branch'));
 elsif p_action='audit' then
  return jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at desc,x.id desc) from (select a.id,a.action,a.created_at,a.item_id,a.details->>'reason' reason,a.details->'changed_fields' changed_fields,a.details->'locked_fields' locked_fields from public.inlist_v2_audit a where a.org_id=p_org and (not p_data?'member_id' or a.item_id=(p_data->>'member_id')::uuid) order by a.created_at desc,a.id desc limit 100)x),'[]'));
 end if;
 why=trim(coalesce(p_data->>'reason',''));
 if length(why) not between 3 and 1000 then raise exception 'Audit reason required (3–1000 characters)'; end if;
 if p_action='reset_prepare' then
  select * into m from public.inlist_v2_members where org_id=p_org and id=(p_data->>'member_id')::uuid for update;
  if not found or m.auth_id is null then raise exception 'Account must join and verify email first'; end if;
  select lower(u.email) into em from auth.users u where u.id=m.auth_id and u.email_confirmed_at is not null and lower(u.email)=lower(m.email);
  if em is null then raise exception 'Verified login email not available'; end if;
  if exists(select 1 from public.inlist_v2_audit a where a.org_id=p_org and a.item_id=m.id and a.action='developer:recovery_requested' and a.created_at>now()-interval '60 seconds') then raise exception 'Wait 60 seconds before requesting another recovery email'; end if;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'developer:recovery_requested',m.id,jsonb_build_object('reason',why));
  return jsonb_build_object('email',em);
 end if;
 kind=case p_action when 'company_save' then 'company' when 'member_save' then 'member' when 'branch_save' then 'branch' else null end;
 if kind is null then raise exception 'Unknown developer operation'; end if;
 if jsonb_typeof(p_data->'locks') is distinct from 'array' or exists(select from jsonb_array_elements(p_data->'locks') z where jsonb_typeof(z)<>'string') then raise exception 'Invalid field locks'; end if;
 select array(select distinct z from jsonb_array_elements_text(p_data->'locks') z order by z) into newlocks;
 if exists(select 1 from unnest(newlocks) z where not z=any(inlist_v2_private.developer_lock_fields(kind))) then raise exception 'Invalid field lock'; end if;
 if kind='company' then
  select * into o from public.inlist_v2_organizations where id=p_org for update;
  oldj=to_jsonb(o); target=o.id;
  if p_data->>'version' is distinct from md5(oldj::text) then raise exception 'Company changed; reopen details'; end if;
  nm=trim(coalesce(p_data->>'name','')); typ=trim(coalesce(p_data->>'org_type',''));
  if length(nm) not between 2 and 150 or length(typ) not between 1 and 60 then raise exception 'Valid company name and organization type required'; end if;
  update public.inlist_v2_organizations x set name=nm,org_type=typ,developer_locked_fields=newlocks where id=o.id returning to_jsonb(x) into newj;
 elsif kind='branch' then
  select * into b from public.inlist_v2_branches where org_id=p_org and id=(p_data->>'branch_id')::uuid for update;
  if not found then raise exception 'Branch not found'; end if;
  oldj=to_jsonb(b); target=b.id;
  if p_data->>'version' is distinct from md5(oldj::text) then raise exception 'Branch changed; reopen details'; end if;
  nm=trim(coalesce(p_data->>'name','')); typ=upper(trim(coalesce(p_data->>'code','')));
  if length(nm) not between 1 and 100 or length(typ) not between 1 and 60 then raise exception 'Valid branch name and code required'; end if;
  if (nullif(p_data->>'lat','') is null) <> (nullif(p_data->>'lng','') is null) then raise exception 'Enter both coordinates or leave both empty'; end if;
  update public.inlist_v2_branches x set name=nm,code=typ,lat=nullif(p_data->>'lat','')::double precision,lng=nullif(p_data->>'lng','')::double precision,radius_m=(p_data->>'radius_m')::integer,developer_locked_fields=newlocks where id=b.id and org_id=p_org returning to_jsonb(x) into newj;
 else
  -- Organization lock serializes staff enable/role/manager changes and capacity checks.
  select * into o from public.inlist_v2_organizations where id=p_org for update;
  select * into m from public.inlist_v2_members where org_id=p_org and id=(p_data->>'member_id')::uuid for update;
  if not found then raise exception 'Employee not found'; end if;
  oldj=to_jsonb(m); target=m.id;
  if p_data->>'version' is distinct from md5(oldj::text) then raise exception 'Employee changed; reopen details'; end if;
  nm=trim(coalesce(p_data->>'name','')); typ=upper(trim(coalesce(p_data->>'employee_code',''))); em=lower(trim(coalesce(p_data->>'email','')));
  st=p_data->>'status'; roles=p_data->>'role'; branchid=nullif(p_data->>'branch_id','')::uuid; managerid=nullif(p_data->>'manager_id','')::uuid;
  if length(nm) not between 1 and 100 or length(typ) not between 1 and 60 or em !~ '^[^@ ]+@[^@ ]+\.[^@ ]+$' or length(em)>254 then raise exception 'Valid employee name, code, and email required'; end if;
  if st is null or st not in ('active','inactive','suspended') or roles is null or roles not in ('owner','admin','hr','incharge','employee') then raise exception 'Invalid status or role'; end if;
  if (roles='owner')<>(m.role='owner') then raise exception 'Owner identity cannot be assigned or removed here'; end if;
  if m.auth_id is not null and em is distinct from lower(m.email) then raise exception 'Verified account email cannot be replaced; use authenticated account email change'; end if;
  if st='active' and not m.enabled and (select count(*) from public.inlist_v2_members where org_id=p_org and enabled)>=o.max_staff then raise exception 'Company staff limit reached'; end if;
  if branchid is not null and not exists(select from public.inlist_v2_branches where org_id=p_org and id=branchid) then raise exception 'Branch must belong to this company'; end if;
  if managerid=m.id then raise exception 'Reporting manager cannot be the same staff member'; end if;
  if managerid is not null and managerid is distinct from m.manager_id and not exists(select from public.inlist_v2_members where org_id=p_org and id=managerid and enabled and not suspended and role<>'employee') then raise exception 'Choose an active manager in this company'; end if;
  if managerid is not null and managerid is distinct from m.manager_id and exists(with recursive chain(id) as (select managerid union select x.manager_id from public.inlist_v2_members x join chain c on c.id=x.id where x.org_id=p_org and x.manager_id is not null) select from chain where id=m.id) then raise exception 'Circular reporting hierarchy is not allowed'; end if;
  if roles='employee' and m.role<>'employee' and exists(select from public.inlist_v2_members where org_id=p_org and manager_id=m.id and enabled) then raise exception 'Reassign direct reports before changing manager to employee'; end if;
  update public.inlist_v2_members x set name=nm,employee_code=typ,email=em,phone=left(coalesce(p_data->>'phone',''),30),department=left(coalesce(p_data->>'department',''),100),designation=left(coalesce(p_data->>'designation',''),100),role=roles,branch_id=branchid,manager_id=managerid,enabled=st='active',suspended=st='suspended',
   personal_details=x.personal_details||jsonb_build_object('address',left(coalesce(p_data->>'address',''),500),'emergency_contact',left(coalesce(p_data->>'emergency_contact',''),100)),developer_locked_fields=newlocks where id=m.id and org_id=p_org returning to_jsonb(x) into newj;
 end if;
 -- Keep sensitive contact values out of the public audit feed; field names and reasons suffice.
 select array(select j.key from jsonb_each(oldj) j where j.key not in ('developer_locked_fields','auth_id') and j.value is distinct from newj->j.key order by j.key) into ks;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'developer:'||p_action,target,jsonb_build_object('reason',why,'changed_fields',ks,'locked_fields',newlocks));
 return jsonb_build_object('ok',true,'changed_fields',ks,'locked_fields',newlocks);
end $function$
;

CREATE OR REPLACE FUNCTION public.inlist_v2_developer_permissions(p_org uuid, p_action text, p_data jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m public.inlist_v2_members%rowtype;o public.inlist_v2_organizations%rowtype;allowed text[]:=array['attendance','roster','leave','overtime','approvals','chat','documents','profile','payroll','policies','holidays','directory','notifications','reports','geo','qr','biometric','employees'];delegated text[]:=array['employees','attendance','roster','leave','approvals','overtime','documents','policies','holidays','payroll','reports','chat','geo','qr','biometric','notifications'];blocks text[];mgmt text[];lt text[];why text;
begin
 if not inlist_v2_private.regional_can(p_org,'staff_access') then raise exception 'Developer staff access permission required';end if;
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
end $function$
;

CREATE OR REPLACE FUNCTION public.inlist_v2_developer_attendance(p_org uuid, p_action text, p_data jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m public.inlist_v2_members%rowtype; p public.inlist_v2_punches%rowtype; d date; d2 date; ts timestamptz; te timestamptz; why text; dr text; beforej jsonb; afterj jsonb; corr uuid; target uuid;
begin
 if not (inlist_v2_private.regional_can(p_org,'attendance') or p_action='list' and inlist_v2_private.regional_can(p_org,'roster')) then raise exception 'Developer attendance or roster permission required';end if;
 select * into m from public.inlist_v2_members where org_id=p_org and id=(p_data->>'member_id')::uuid;
 if not found then raise exception 'Employee not found in this company'; end if;
 if p_action='list' then
  d=(p_data->>'from')::date; d2=(p_data->>'to')::date;
  if d is null or d2 is null or d2<d or d2-d>30 then raise exception 'Enter a range of up to 31 days';end if;
  ts=d::timestamp at time zone 'Asia/Kolkata';te=(d2+1)::timestamp at time zone 'Asia/Kolkata';
  return jsonb_build_object('rows',case when inlist_v2_private.regional_can(p_org,'attendance') then coalesce((select jsonb_agg(to_jsonb(x)||jsonb_build_object('version',md5(to_jsonb(x)::text)) order by x.punch_at desc,x.id) from (select * from public.inlist_v2_punches where org_id=p_org and member_id=m.id and punch_at>=ts and punch_at<te order by punch_at desc,id limit 1000)x),'[]') else '[]'::jsonb end,
   'roster',case when inlist_v2_private.regional_can(p_org,'roster') then coalesce((select jsonb_agg(to_jsonb(x) order by x.work_date) from public.inlist_v2_rosters x where x.org_id=p_org and x.member_id=m.id and x.work_date between d and d2),'[]') else '[]'::jsonb end);
 elsif p_action='edit' then
  why=trim(coalesce(p_data->>'reason',''));if length(why) not between 3 and 1000 then raise exception 'Audit reason required';end if;
  select * into p from public.inlist_v2_punches where org_id=p_org and member_id=m.id and id=(p_data->>'punch_id')::uuid for update;
  if not found then raise exception 'Punch not found';end if; beforej=to_jsonb(p);
  if md5(beforej::text) is distinct from p_data->>'version' then raise exception 'Punch changed; load list again';end if;
  ts=(p_data->>'punch_at')::timestamptz;dr=p_data->>'direction';
  if ts is null or ts>now() or ts<timestamp '2000-01-01' at time zone 'Asia/Kolkata' or dr is null or dr not in ('in','out') then raise exception 'Invalid punch time or direction';end if;
  if exists(select from public.inlist_v2_punches x where x.org_id=p_org and x.member_id=m.id and x.id<>p.id and x.punch_at=ts and x.direction=dr) then raise exception 'Duplicate punch';end if;
  update public.inlist_v2_punches x set punch_at=ts,direction=dr where id=p.id and org_id=p_org and member_id=m.id returning to_jsonb(x) into afterj;
  insert into inlist_v2_private.developer_punch_corrections(org_id,member_id,punch_id,actor,before_record,after_record,reason) values(p_org,m.id,p.id,auth.uid(),beforej,afterj,why) returning id into corr;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'developer:punch_edit',m.id,jsonb_build_object('reason',why,'correction_id',corr,'punch_id',p.id));
  return jsonb_build_object('ok',true);
 else raise exception 'Unknown attendance action';end if;
end $function$
;

CREATE OR REPLACE FUNCTION public.inlist_v2_developer_platform(p_org uuid, p_action text, p_data jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare o public.inlist_v2_organizations%rowtype;why text;code text;nm text;typ text;em text;role_name text;member_code text;v_manager_id uuid;v_branch_id uuid;target uuid;org_id uuid;staff_limit int;branch_limit int;q text;st text;f text;v text;oldj jsonb;newj jsonb;feature_enabled boolean;flags text[];lat double precision;lng double precision;radius int;
begin
 if not (inlist_v2_private.is_verified_developer() or inlist_v2_private.regional_can(p_org,case p_action when 'health' then 'biometric_monitor' when 'staff_find' then 'staff_selector' when 'branch_create' then 'branches' when 'staff_invite' then 'staff' when 'feature' then 'company_settings' when 'policy' then 'company_settings' end)) then raise exception 'Developer platform permission denied';end if;
 why=trim(coalesce(p_data->>'reason',''));
 if p_action='company_create' then
  if length(why) not between 3 and 1000 then raise exception 'Audit reason required';end if;
  nm=trim(coalesce(p_data->>'name',''));typ=trim(coalesce(p_data->>'org_type','Other'));em=lower(trim(coalesce(p_data->>'owner_email','')));
  staff_limit=coalesce((p_data->>'max_staff')::int,25);branch_limit=coalesce((p_data->>'max_branches')::int,1);
  if length(nm) not between 2 and 150 or length(typ) not between 1 and 60 or length(trim(coalesce(p_data->>'owner_name',''))) not between 1 and 100 or em !~ '^[^@ ]+@[^@ ]+\.[^@ ]+$' or length(em)>254 then raise exception 'Valid company and owner invitation details required';end if;
  if staff_limit not between 1 and 2000000 or branch_limit not between 1 and 1000 then raise exception 'Invalid company limits';end if;
  insert into public.inlist_v2_organizations(code,name,org_type,max_staff,max_branches) values('IN-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,10)),nm,typ,staff_limit,branch_limit) returning id,public.inlist_v2_organizations.code into org_id,code;
  insert into public.inlist_v2_branches(org_id,code,name) values(org_id,'MAIN','Main Branch') returning id into v_branch_id;
  insert into public.inlist_v2_members(org_id,email,employee_code,name,role,branch_id) values(org_id,em,'OWNER',trim(p_data->>'owner_name'),'owner',v_branch_id) returning id into target;
  update public.inlist_v2_organizations set developer_branch_creation_locked=coalesce((p_data->>'branch_lock')::boolean,false) where id=org_id;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(org_id,auth.uid(),'developer:company_create',org_id,jsonb_build_object('reason',why,'owner_invitation',target,'branch_id',v_branch_id));
  return jsonb_build_object('ok',true,'id',org_id,'code',code);
 end if;
 select * into o from public.inlist_v2_organizations where id=p_org;
 if not found then raise exception 'Company not found';end if;
 if p_action='health' then
  return jsonb_build_object('company',to_jsonb(o),'branches', (select jsonb_build_object('total',count(*),'geo_missing',count(*) filter(where b.lat is null or b.lng is null)) from public.inlist_v2_branches b where b.org_id=p_org),
   'staff',(select jsonb_build_object('total',count(*),'active',count(*) filter(where enabled and not suspended),'inactive',count(*) filter(where not enabled and not suspended),'suspended',count(*) filter(where suspended),'invited',count(*) filter(where auth_id is null),'no_branch',count(*) filter(where enabled and branch_id is null),'no_manager',count(*) filter(where enabled and role<>'owner' and manager_id is null),'locked',count(*) filter(where cardinality(developer_locked_fields)>0),'individual_permissions',count(*) filter(where cardinality(developer_blocked_features)>0 or developer_management_permissions is not null)) from public.inlist_v2_members m where m.org_id=p_org),
   'biometric',jsonb_build_object('devices',(select count(*) from inlist_v2_private.biometric_links l where l.org_id=p_org and l.enabled),'last_sync',(select max(l.last_sync) from inlist_v2_private.biometric_links l where l.org_id=p_org and l.enabled),'inbox',(select count(*) from inlist_v2_private.biometric_inbox i join inlist_v2_private.biometric_links l on l.id=i.link_id where l.org_id=p_org and l.enabled),'unmatched',(select count(*) from inlist_v2_private.biometric_inbox i join inlist_v2_private.biometric_links l on l.id=i.link_id where l.org_id=p_org and l.enabled and i.mapped_at is null)),
   'requests',(select jsonb_build_object('pending',count(*) filter(where status in ('pending','manager_approved')),'leave',count(*) filter(where kind='leave' and status in ('pending','manager_approved')),'ot',count(*) filter(where kind='overtime' and status in ('pending','manager_approved')),'correction',count(*) filter(where kind='correction' and status in ('pending','manager_approved')),'swap',count(*) filter(where kind='swap' and status in ('pending','manager_approved'))) from public.inlist_v2_requests r where r.org_id=p_org));
 elsif p_action='staff_find' then
  q=left(trim(coalesce(p_data->>'q','')),100);st=coalesce(p_data->>'status','all');
  if st not in ('all','active','inactive','suspended','invited','owners','no_manager','no_branch','locked') then raise exception 'Invalid staff filter';end if;
  return jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(x) order by x.employee_code) from (select m.id,m.name,m.employee_code,m.role,m.department,m.designation,m.enabled,m.suspended,m.auth_id is not null joined,m.branch_id,m.manager_id from public.inlist_v2_members m where m.org_id=p_org and (q='' or m.employee_code ilike q||'%' or m.name ilike '%'||q||'%') and (st='all' or st='active' and m.enabled and not m.suspended or st='inactive' and not m.enabled and not m.suspended or st='suspended' and m.suspended or st='invited' and m.auth_id is null or st='owners' and m.role='owner' or st='no_manager' and m.enabled and m.role<>'owner' and m.manager_id is null or st='no_branch' and m.enabled and m.branch_id is null or st='locked' and cardinality(m.developer_locked_fields)>0) and m.employee_code>coalesce(p_data->>'after','') order by m.employee_code limit 50)x),'[]'));
 end if;
 if length(why) not between 3 and 1000 then raise exception 'Audit reason required';end if;
 select * into o from public.inlist_v2_organizations where id=p_org for update;oldj=to_jsonb(o);target=o.id;
 if p_action='branch_gate' then
  if jsonb_typeof(p_data->'locked') is distinct from 'boolean' then raise exception 'Choose locked or unlocked';end if;
  update public.inlist_v2_organizations set developer_branch_creation_locked=(p_data->>'locked')::boolean where id=p_org;
 elsif p_action='branch_create' then
  if (select count(*) from public.inlist_v2_branches b where b.org_id=p_org)>=o.max_branches then raise exception 'Branch limit reached; increase company limit first';end if;
  code=upper(trim(coalesce(p_data->>'code','')));nm=trim(coalesce(p_data->>'name',''));lat=nullif(p_data->>'lat','')::double precision;lng=nullif(p_data->>'lng','')::double precision;radius=coalesce((p_data->>'radius_m')::int,100);
  if length(code) not between 1 and 60 or length(nm) not between 1 and 100 or (lat is null)<>(lng is null) or lat not between -90 and 90 or lng not between -180 and 180 or radius not between 10 and 10000 then raise exception 'Invalid branch details';end if;
  insert into public.inlist_v2_branches(org_id,code,name,lat,lng,radius_m) values(p_org,code,nm,lat,lng,radius) returning id into target;
 elsif p_action='staff_invite' then
  if (select count(*) from public.inlist_v2_members m where m.org_id=p_org and m.enabled)>=o.max_staff then raise exception 'Staff limit reached';end if;
  nm=trim(coalesce(p_data->>'name',''));em=lower(trim(coalesce(p_data->>'email','')));member_code=upper(trim(coalesce(p_data->>'employee_code','')));role_name=p_data->>'role';v_branch_id=(p_data->>'branch_id')::uuid;v_manager_id=nullif(p_data->>'manager_id','')::uuid;
  if length(nm) not between 1 and 100 or length(member_code) not between 1 and 60 or length(em)>254 or em !~ '^[^@ ]+@[^@ ]+\.[^@ ]+$' or role_name is null or role_name not in ('admin','hr','incharge','employee') then raise exception 'Valid employee details required';end if;
  if not exists(select from public.inlist_v2_branches b where b.org_id=p_org and b.id=v_branch_id) then raise exception 'Branch must belong to company';end if;
  if v_manager_id is not null and not exists(select from public.inlist_v2_members m where m.org_id=p_org and m.id=v_manager_id and m.enabled and not m.suspended and m.role<>'employee') then raise exception 'Choose an active reporting manager';end if;
  insert into public.inlist_v2_members(org_id,email,employee_code,name,role,branch_id,manager_id,department,designation,phone) values(p_org,em,member_code,nm,role_name,v_branch_id,v_manager_id,left(coalesce(p_data->>'department',''),100),left(coalesce(p_data->>'designation',''),100),left(coalesce(p_data->>'phone',''),30)) returning id into target;
 elsif p_action='feature' then
  f=p_data->>'feature';if f is null or f not in ('attendance','roster','leave','overtime','approvals','chat','documents','profile','payroll','policies','holidays','directory','notifications','reports','geo','qr','biometric') or jsonb_typeof(p_data->'enabled') is distinct from 'boolean' then raise exception 'Invalid feature';end if;
  feature_enabled=(p_data->>'enabled')::boolean;flags=case when feature_enabled then array(select distinct x from unnest(o.features||array[f]) x) else array_remove(o.features,f) end;
  update public.inlist_v2_organizations set features=flags,calendar_features=array(select x from unnest(o.calendar_features) x where x=any(flags)),employee_calendar_features=array(select x from unnest(o.employee_calendar_features) x where x=any(flags)) where id=p_org;
 elsif p_action='policy' then
  f=p_data->>'key';v=p_data->>'value';
  if f='plan' then if v not in ('free','paid') or v is null then raise exception 'Invalid plan';end if;update public.inlist_v2_organizations set plan=v where id=p_org;
  elsif f='expires_on' then update public.inlist_v2_organizations set expires_on=nullif(v,'')::date where id=p_org;
  elsif f='max_staff' then update public.inlist_v2_organizations set max_staff=v::int where id=p_org;
  elsif f='max_branches' then update public.inlist_v2_organizations set max_branches=v::int where id=p_org;
  elsif f='edit_days' then update public.inlist_v2_organizations set edit_days=v::int where id=p_org;
  elsif f='owner_edit_window' then update public.inlist_v2_organizations set owner_edit_window=v::boolean where id=p_org;
  elsif f='ot_min' then update public.inlist_v2_organizations set ot_min=v::int where id=p_org;
  elsif f='ot_max_dates' then update public.inlist_v2_organizations set ot_max_dates=v::int where id=p_org;
  elsif f='ot_reporting' then update public.inlist_v2_organizations set ot_reporting=v::boolean where id=p_org;
  elsif f='handover_required' then update public.inlist_v2_organizations set handover_required=v::boolean where id=p_org;
  elsif f='owner_request_email' then update public.inlist_v2_organizations set owner_request_email=v::boolean where id=p_org;
  elsif f='support_enabled' then update public.inlist_v2_organizations set support_enabled=v::boolean where id=p_org;
  elsif f='half_day' then
   if (p_data->>'min')::int not between 0 and 99 or (p_data->>'full')::int not between 1 and 100 or (p_data->>'min')::int>=(p_data->>'full')::int or (p_data->>'from')::date not between date '2000-01-01' and date '2100-01-01' then raise exception 'Invalid half-day thresholds';end if;
   update public.inlist_v2_organizations set half_day_enabled=(p_data->>'enabled')::boolean,half_day_min_pct=(p_data->>'min')::int,full_day_min_pct=(p_data->>'full')::int,half_day_from=(p_data->>'from')::date where id=p_org;
  else raise exception 'Unknown company policy';end if;
 else raise exception 'Unknown developer platform operation';end if;
 select to_jsonb(x) into newj from public.inlist_v2_organizations x where id=p_org;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'developer:'||p_action,target,jsonb_build_object('reason',why,'key',f,'changed_fields',coalesce((select jsonb_agg(j.key order by j.key) from jsonb_each(oldj) j where j.value is distinct from newj->j.key),'[]'::jsonb),'branch_creation_locked',newj->'developer_branch_creation_locked'));
 return jsonb_build_object('ok',true,'id',target);
end $function$
;

CREATE OR REPLACE FUNCTION inlist_v2_private.guard_branch_creation()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare locked boolean;
begin
 select developer_branch_creation_locked into locked from public.inlist_v2_organizations where id=new.org_id for update;
 if locked and not inlist_v2_private.regional_can(new.org_id,'branches') then raise exception 'New branch creation is locked by the developer';end if;
 return new;
end $function$
;

CREATE OR REPLACE FUNCTION inlist_v2_private.guard_developer_permission_changes()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if (new.developer_blocked_features is distinct from old.developer_blocked_features or new.developer_management_permissions is distinct from old.developer_management_permissions) and not inlist_v2_private.regional_can(old.org_id,'staff_access') then raise exception 'Only a verified developer can change individual permissions'; end if;
 return new;
end $function$
;

