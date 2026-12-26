-- Appointment Center is opt-in per company. New letters and signatures never live in the generic document snapshot.
alter table public.inlist_v2_organizations add column if not exists appointment_center_enabled boolean not null default false;
create table if not exists inlist_v2_private.appointment_letters(
 id uuid primary key default gen_random_uuid(), org_id uuid not null, member_id uuid not null,
 reference text not null, state text not null default 'draft' check(state in ('draft','issued','accepted','revoked')),
 version integer not null default 1, payload jsonb not null,
 created_by uuid not null, created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 issued_by uuid, issued_at timestamptz, letter_hash text, accepted_by uuid, accepted_at timestamptz, signature jsonb, receipt_hash text, revoked_at timestamptz,
 unique(org_id,reference)
);
alter table inlist_v2_private.appointment_letters enable row level security;
revoke all on inlist_v2_private.appointment_letters from public,anon,authenticated;
create index if not exists appointment_letter_scope_idx on inlist_v2_private.appointment_letters(org_id,member_id,created_at desc,id desc);
create index if not exists appointment_letter_org_idx on inlist_v2_private.appointment_letters(org_id,created_at desc,id desc);
create table if not exists inlist_v2_private.appointment_audit(
 id bigint generated always as identity primary key,org_id uuid not null,member_id uuid,letter_id uuid,actor uuid not null,
 action text not null,letter_hash text,details jsonb not null default '{}'::jsonb,created_at timestamptz not null default now()
);
alter table inlist_v2_private.appointment_audit enable row level security;
revoke all on inlist_v2_private.appointment_audit from public,anon,authenticated;
create index if not exists appointment_audit_scope_idx on inlist_v2_private.appointment_audit(org_id,letter_id,created_at desc);

-- Hand-drawn stroke coordinates only (not arbitrary image blobs). Reject blank or excessive signatures.
create or replace function inlist_v2_private.validate_appointment_signature(sig jsonb)
returns jsonb language plpgsql immutable set search_path='' as $$
declare st jsonb;pt jsonb;px numeric;py numeric;n int:=0;minx numeric:=1001;maxx numeric:=-1;miny numeric:=401;maxy numeric:=-1;
begin
 if jsonb_typeof(sig) is distinct from 'array' or jsonb_array_length(sig) not between 1 and 40 then raise exception 'Draw your signature in the signature area';end if;
 for st in select value from jsonb_array_elements(sig) loop
  if jsonb_typeof(st) is distinct from 'array' or jsonb_array_length(st) not between 2 and 1500 then raise exception 'Invalid signature stroke';end if;
  for pt in select value from jsonb_array_elements(st) loop
   if jsonb_typeof(pt) is distinct from 'array' or jsonb_array_length(pt)<>2 or jsonb_typeof(pt->0)<>'number' or jsonb_typeof(pt->1)<>'number' then raise exception 'Invalid signature coordinate';end if;
   px=(pt->>0)::numeric;py=(pt->>1)::numeric;
   if px<0 or px>1000 or py<0 or py>400 or px<>trunc(px) or py<>trunc(py) then raise exception 'Invalid signature coordinate';end if;
   minx=least(minx,px);maxx=greatest(maxx,px);miny=least(miny,py);maxy=greatest(maxy,py);n=n+1;
   if n>3000 then raise exception 'Signature is too complex; clear and draw again';end if;
  end loop;
 end loop;
 if n<5 or (maxx-minx<25 and maxy-miny<15) then raise exception 'Draw a complete signature before accepting';end if;
 return sig;
end $$;
revoke all on function inlist_v2_private.validate_appointment_signature(jsonb) from public,anon,authenticated;

create or replace function inlist_v2_private.appointment_salary(p_org uuid,p_member uuid)
returns numeric language sql stable set search_path='' as $$
 select case when (r.data->>'gross')~'^[0-9]{1,9}(\.[0-9]{1,2})?$' then nullif((r.data->>'gross')::numeric,0) end
 from public.inlist_v2_records r where r.org_id=p_org and r.member_id=p_member and r.kind='salary'
 order by r.updated_at desc,r.id desc limit 1
$$;
revoke all on function inlist_v2_private.appointment_salary(uuid,uuid) from public,anon,authenticated;

create or replace function public.inlist_v2_appointment_center(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype;m public.inlist_v2_members%rowtype;o public.inlist_v2_organizations%rowtype;l inlist_v2_private.appointment_letters%rowtype;
 e text;own boolean;view_allowed boolean;target uuid;ref text;d date;eff date;pay numeric;salary numeric;termtext text;v_payload jsonb;
 sig jsonb;h text;rid uuid;ver int;allow boolean;q text;st text;after_at timestamptz;after_id uuid;result jsonb;ts timestamptz;
 branch_name text;manager_name text;old_access boolean;last_at timestamptz;
begin
 perform inlist_v2_private.assert_workspace_available(p_org);
 e=inlist_v2_private.verified_email();if e is null then raise exception 'Verified email required';end if;
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=e and enabled and not suspended;
 if not found then raise exception 'Organization access denied';end if;
 select * into o from public.inlist_v2_organizations where id=p_org and active and archived_at is null and suspended_at is null;
 if not found or not 'appointment'=any(o.features) or not inlist_v2_private.member_feature_allowed(a,'appointment') then raise exception 'Appointment Center module unavailable';end if;
 own=a.role='owner';view_allowed=o.appointment_center_enabled and a.appointment_access;
 if p_action='capabilities' then return jsonb_build_object('owner',own,'enabled',o.appointment_center_enabled,'view',view_allowed,'company',o.name,'company_type',o.org_type);end if;
 if not own and not view_allowed then raise exception 'Appointment letter permission not granted';end if;
 if p_action='settings' then
  if not own then raise exception 'Owner required';end if;
  if jsonb_typeof(p_data->'enabled') is distinct from 'boolean' then raise exception 'Choose enable or disable';end if;
  allow=(p_data->>'enabled')::boolean;
  update public.inlist_v2_organizations set appointment_center_enabled=allow where id=p_org;
  insert into inlist_v2_private.appointment_audit(org_id,actor,action,details) values(p_org,auth.uid(),'settings',jsonb_build_object('enabled',allow));
  return jsonb_build_object('ok',true,'enabled',allow);
 elsif p_action='staff' then
  if not own then raise exception 'Owner required';end if;q=left(trim(coalesce(p_data->>'q','')),100);
  return (select jsonb_build_object('rows',coalesce(jsonb_agg(to_jsonb(x) order by x.employee_code),'[]'::jsonb),'next',case when count(*)=50 then max(x.employee_code) end)
   from (select mm.id,mm.employee_code,mm.name,mm.department,mm.designation,mm.appointment_access,mm.enabled,mm.suspended
    from public.inlist_v2_members mm where mm.org_id=p_org and mm.role<>'owner' and (q='' or mm.employee_code ilike q||'%' or mm.name ilike '%'||q||'%' or mm.department ilike '%'||q||'%')
     and mm.employee_code>coalesce(p_data->>'after','') order by mm.employee_code limit 50)x);
 elsif p_action in ('staff_detail','permission','draft_save') then
  if not own then raise exception 'Owner required';end if;
  target=(p_data->>'member_id')::uuid;
  select * into m from public.inlist_v2_members where org_id=p_org and id=target and role<>'owner';
  if not found then raise exception 'Employee not found in this company';end if;
  if p_action='permission' then
   if jsonb_typeof(p_data->'enabled') is distinct from 'boolean' then raise exception 'Choose employee permission';end if;
   allow=(p_data->>'enabled')::boolean;
   if allow and (not m.enabled or m.suspended) then raise exception 'Employee is inactive';end if;
   select appointment_access into old_access from public.inlist_v2_members where org_id=p_org and id=target for update;
   update public.inlist_v2_members set appointment_access=allow where org_id=p_org and id=target;
   insert into inlist_v2_private.appointment_audit(org_id,member_id,actor,action,details) values(p_org,target,auth.uid(),'permission',jsonb_build_object('enabled',allow));
   if allow and not old_access and o.appointment_center_enabled and exists(select from inlist_v2_private.appointment_letters where org_id=p_org and member_id=target and state in ('issued','accepted')) then perform inlist_v2_private.notify(p_org,target,'Appointment letter available','Open Appointment Letters to view your issued letter and acknowledge receipt.');end if;
   return jsonb_build_object('ok',true);
  end if;
  if not m.enabled or m.suspended then raise exception 'Select an active employee';end if;
  select name into branch_name from public.inlist_v2_branches where org_id=p_org and id=m.branch_id;
  select name into manager_name from public.inlist_v2_members where org_id=p_org and id=m.manager_id;
  salary=inlist_v2_private.appointment_salary(p_org,m.id);
  if p_action='staff_detail' then return jsonb_build_object('id',m.id,'employee_code',m.employee_code,'name',m.name,'department',m.department,'designation',m.designation,'branch',branch_name,'manager',manager_name,
   'address',coalesce(m.personal_details->>'address',''),'parent_name',coalesce(m.personal_details->>'father_name',m.personal_details->>'parent_name',''),
   'gross',salary,'appointment_access',m.appointment_access,'company',o.name,'company_type',o.org_type,'city',o.developer_city,'signatory',a.name);end if;
  if nullif(p_data->>'id','') is not null then
   select * into l from inlist_v2_private.appointment_letters where org_id=p_org and id=(p_data->>'id')::uuid and member_id=m.id for update;
   if not found or l.state<>'draft' or l.version is distinct from (p_data->>'version')::int then raise exception 'Draft changed or already issued; reload';end if;
  end if;
  ref=upper(trim(coalesce(p_data->>'reference','')));
  if ref='' then ref='APP/'||o.code||'/'||to_char(now() at time zone 'Asia/Kolkata','YYYY')||'/'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,10));end if;
  if length(ref)>100 or ref!~'^[A-Z0-9/_ .-]+$' then raise exception 'Reference must use letters, numbers or / - _ .';end if;
  d=(p_data->>'letter_date')::date;eff=(p_data->>'effective_date')::date;
  pay=(p_data->>'monthly_gross')::numeric;termtext=trim(coalesce(p_data->>'terms',''));
  if d is null or eff is null or pay is null or pay<=0 or pay>100000000 or pay<>round(pay,2) or length(termtext) not between 20 and 24000 then raise exception 'Enter valid dates, monthly remuneration and reviewed terms';end if;
  if length(trim(coalesce(p_data->>'position',''))) not between 1 and 150 or length(trim(coalesce(p_data->>'posting',''))) not between 1 and 180 or length(trim(coalesce(p_data->>'signatory_name',''))) not between 1 and 120 or length(trim(coalesce(p_data->>'signatory_role',''))) not between 1 and 120 then raise exception 'Position, posting and authorized signatory are required';end if;
  v_payload=jsonb_build_object('employee_code',m.employee_code,'employee_name',m.name,'company',left(coalesce(nullif(trim(p_data->>'company'),''),o.name),180),'company_code',o.code,'company_type',o.org_type,
   'company_address',left(trim(coalesce(p_data->>'company_address','')),400),'parent_name',left(trim(coalesce(p_data->>'parent_name','')),150),'residential_address',left(trim(coalesce(p_data->>'residential_address','')),600),
   'department',left(coalesce(nullif(trim(p_data->>'department'),''),m.department,''),120),'position',trim(p_data->>'position'),'posting',trim(p_data->>'posting'),'reporting_manager',left(trim(coalesce(p_data->>'reporting_manager','')),150),
   'letter_date',d,'effective_date',eff,'monthly_gross',pay,'salary_source',case when salary=pay then 'payroll' else 'manual' end,'terms',termtext,'acceptance_text','I have read, understood and accepted the terms and conditions of this appointment letter. I acknowledge receipt of this exact issued version and agree to comply with the applicable organization policies and lawful instructions.',
   'signatory_name',trim(p_data->>'signatory_name'),'signatory_role',trim(p_data->>'signatory_role'),'documents_verified_by',left(trim(coalesce(p_data->>'documents_verified_by','')),150),'hr_representative',left(trim(coalesce(p_data->>'hr_representative','')),150));
  if l.id is null then insert into inlist_v2_private.appointment_letters(org_id,member_id,reference,payload,created_by) values(p_org,target,ref,v_payload,auth.uid()) returning * into l;
  else update inlist_v2_private.appointment_letters set reference=ref,payload=v_payload,version=version+1,updated_at=now() where id=l.id returning * into l;end if;
  insert into inlist_v2_private.appointment_audit(org_id,member_id,letter_id,actor,action,details) values(p_org,m.id,l.id,auth.uid(),'draft_save',jsonb_build_object('version',l.version));
  return jsonb_build_object('id',l.id,'version',l.version);
 elsif p_action='list' then
  q=left(trim(coalesce(p_data->>'q','')),100);st=coalesce(p_data->>'status','all');after_at=nullif(p_data->>'after_at','')::timestamptz;after_id=nullif(p_data->>'after_id','')::uuid;
  return (select jsonb_build_object('rows',coalesce(jsonb_agg(x order by x.created_at desc,x.id desc),'[]'::jsonb),'next',case when count(*)=50 then (jsonb_agg(jsonb_build_object('at',x.created_at,'id',x.id) order by x.created_at desc,x.id desc))->-1 end)
   from (select ll.id,ll.member_id,ll.reference,ll.state,ll.version,ll.created_at,ll.issued_at,ll.accepted_at,ll.payload->>'employee_name' name,ll.payload->>'employee_code' employee_code,ll.payload->>'position' position,ll.payload->>'effective_date' effective_date,ll.payload->>'monthly_gross' monthly_gross
    from inlist_v2_private.appointment_letters ll where ll.org_id=p_org and (own or ll.member_id=a.id and ll.state in ('issued','accepted'))
      and (st='all' or ll.state=st) and (q='' or ll.reference ilike '%'||q||'%' or ll.payload->>'employee_name' ilike '%'||q||'%' or ll.payload->>'employee_code' ilike q||'%')
      and (after_at is null or (ll.created_at,ll.id)<(after_at,after_id)) order by ll.created_at desc,ll.id desc limit 50)x);
 end if;
 if p_action not in ('get','pdf','issue','accept','revoke') then raise exception 'Unknown appointment action';end if;
 select * into l from inlist_v2_private.appointment_letters where org_id=p_org and id=(p_data->>'id')::uuid and (own or member_id=a.id and state in ('issued','accepted')) for update;
 if not found then raise exception 'Letter unavailable or access denied';end if;
 if p_action='get' then return to_jsonb(l)-'created_by'-'issued_by'-'accepted_by';end if;
 if p_action='pdf' then
  if not own and l.state<>'accepted' then raise exception 'Read and sign the appointment letter first';end if;
  insert into inlist_v2_private.appointment_audit(org_id,member_id,letter_id,actor,action,letter_hash) values(p_org,l.member_id,l.id,auth.uid(),'pdf_requested',l.letter_hash);
  return to_jsonb(l)-'created_by'-'issued_by'-'accepted_by';
 elsif p_action='issue' then
  if not own or not o.appointment_center_enabled then raise exception 'Enable Appointment Center and sign in as owner';end if;
  if l.state<>'draft' or l.version is distinct from (p_data->>'version')::int or not coalesce((p_data->>'confirmed')::boolean,false) then raise exception 'Review and confirm the current draft first';end if;
  select * into m from public.inlist_v2_members where org_id=p_org and id=l.member_id and enabled and not suspended;
  if not found then raise exception 'Staff account inactive';end if;
  ts=now();h=encode(extensions.digest(convert_to(jsonb_build_object('letter_id',l.id,'reference',l.reference,'version',l.version,'payload',l.payload,'issued_at',ts)::text,'UTF8'),'sha256'),'hex');
  update inlist_v2_private.appointment_letters set state='issued',issued_at=ts,issued_by=auth.uid(),letter_hash=h,updated_at=ts where id=l.id;
  if coalesce((p_data->>'enable_staff')::boolean,false) then update public.inlist_v2_members set appointment_access=true where org_id=p_org and id=l.member_id; m.appointment_access=true;end if;
  insert into inlist_v2_private.appointment_audit(org_id,member_id,letter_id,actor,action,letter_hash,details) values(p_org,l.member_id,l.id,auth.uid(),'issue',h,jsonb_build_object('version',l.version,'staff_access',m.appointment_access));
  if m.appointment_access then perform inlist_v2_private.notify(p_org,l.member_id,'Appointment letter issued','Open Appointment Letters to read and digitally acknowledge receipt.');end if;
  return jsonb_build_object('ok',true);
 elsif p_action='accept' then
  if own or not view_allowed or l.member_id<>a.id or l.state<>'issued' then raise exception 'Only the intended employee can acknowledge this issued letter once';end if;
  if not coalesce((p_data->>'confirmed')::boolean,false) or l.letter_hash is null or l.letter_hash is distinct from p_data->>'letter_hash' then raise exception 'Read and acknowledge the exact issued letter version';end if;
  sig=inlist_v2_private.validate_appointment_signature(p_data->'signature');ts=now();
  h=encode(extensions.digest(convert_to(jsonb_build_object('letter_hash',l.letter_hash,'signer',auth.uid(),'accepted_at',ts,'signature',sig)::text,'UTF8'),'sha256'),'hex');
  update inlist_v2_private.appointment_letters set state='accepted',accepted_by=auth.uid(),accepted_at=ts,signature=sig,receipt_hash=h,updated_at=ts where id=l.id;
  insert into inlist_v2_private.appointment_audit(org_id,member_id,letter_id,actor,action,letter_hash,details) values(p_org,a.id,l.id,auth.uid(),'accept',l.letter_hash,jsonb_build_object('receipt_hash',h,'accepted_at',ts));
  for rid in select id from public.inlist_v2_members where org_id=p_org and role='owner' and enabled and not suspended loop
   perform inlist_v2_private.notify(p_org,rid,'Appointment letter received',a.name||' ('||a.employee_code||') accepted '||l.reference||'. Open Appointment Center for signed receipt.');
  end loop;
  return jsonb_build_object('ok',true,'accepted_at',ts,'receipt_hash',h);
 elsif p_action='revoke' then
  if not own or l.state not in ('draft','issued') or length(trim(coalesce(p_data->>'reason',''))) not between 3 and 500 then raise exception 'Only an unsigned letter may be revoked with a reason';end if;
  update inlist_v2_private.appointment_letters set state='revoked',revoked_at=now(),updated_at=now() where id=l.id;
  insert into inlist_v2_private.appointment_audit(org_id,member_id,letter_id,actor,action,letter_hash,details) values(p_org,l.member_id,l.id,auth.uid(),'revoke',l.letter_hash,jsonb_build_object('reason',trim(p_data->>'reason')));
  return jsonb_build_object('ok',true);
 end if;
end $$;
revoke all on function public.inlist_v2_appointment_center(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_appointment_center(uuid,text,jsonb) to authenticated;

-- The Master Developer grants Appointment independently of general document uploads.
do $m$
declare d text;n text;
begin
 d=pg_get_functiondef('public.inlist_v2_developer_platform(uuid,text,jsonb)'::regprocedure);
 n=replace(d,$old$'directory','notifications','reports','geo','qr','biometric') or jsonb_typeof(p_data->>'enabled')$old$,$new$'directory','notifications','reports','geo','qr','biometric','appointment') or jsonb_typeof(p_data->>'enabled')$new$);
 -- The platform's actual JSON test uses ->, not ->>.
 if n=d then n=replace(d,$old$'directory','notifications','reports','geo','qr','biometric') or jsonb_typeof(p_data->'enabled')$old$,$new$'directory','notifications','reports','geo','qr','biometric','appointment') or jsonb_typeof(p_data->'enabled')$new$);end if;
 if n=d then raise exception 'Could not add appointment feature to developer control';end if;execute n;
 d=pg_get_functiondef('public.inlist_v2_developer_permissions(uuid,text,jsonb)'::regprocedure);
 n=replace(d,$old$'geo','qr','biometric','employees'];delegated$old$,$new$'geo','qr','biometric','appointment','employees'];delegated$new$);
 if n=d then raise exception 'Could not add appointment individual feature lock';end if;execute n;
end $m$;

