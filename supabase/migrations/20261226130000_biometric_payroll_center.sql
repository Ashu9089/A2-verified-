-- Dedicated payroll permission and slip viewing vs PDF-download permission.
alter table public.inlist_v2_members add column if not exists payslip_pdf_access boolean not null default false;
update public.inlist_v2_members set payslip_pdf_access=true where payslip_access and not payslip_pdf_access;
create or replace function inlist_v2_private.regional_permissions()
returns text[] language sql immutable set search_path='' as $$
 select array['company_profile','company_status','branches','staff','staff_access','recovery','attendance','roster','approvals','reports','documents','chat','company_settings','support','audit','biometric_monitor','backups','payroll']
$$;
revoke all on function inlist_v2_private.regional_permissions() from public,anon,authenticated;
create table if not exists inlist_v2_private.payroll_audit (
 id bigint generated always as identity primary key, org_id uuid not null, member_id uuid not null, actor uuid not null,
 action text not null, before_data jsonb, after_data jsonb, created_at timestamptz not null default now()
);
alter table inlist_v2_private.payroll_audit enable row level security;
revoke all on inlist_v2_private.payroll_audit from public,anon,authenticated;
create index if not exists inlist_payroll_audit_scope_idx on inlist_v2_private.payroll_audit(org_id,member_id,created_at desc);
create index if not exists inlist_payroll_salary_latest_idx on public.inlist_v2_records(org_id,member_id,updated_at desc,id desc) where kind='salary';
create index if not exists inlist_payroll_slips_idx on public.inlist_v2_records(org_id,created_at desc,id desc) where kind='payslip';
create index if not exists inlist_payroll_unmapped_idx on inlist_v2_private.biometric_inbox(link_id,employee_code,punched_at) where mapped_member is null;
-- Keep the tested roster, overnight, half-day, leave, off/holiday, missing punch and late rules.
-- Only real device punches and approved miss-punch corrections are recognized for payroll.
do $m$
declare olddef text; newdef text;
begin
 olddef=pg_get_functiondef('inlist_v2_private.payroll_month(uuid,uuid,text)'::regprocedure);
 if position('payroll biometric-approved-only' in olddef)=0 then
 newdef=replace(olddef,'and p.punch_at>=d::timestamp at time zone ''Asia/Kolkata''',
 'and (p.source=''biometric'' or (p.source=''manual'' and exists(select from public.inlist_v2_requests rr where rr.org_id=p.org_id and rr.member_id=p.member_id and rr.kind=''correction'' and rr.status=''approved'' and p.external_id=''correction:''||rr.id::text))) /* payroll biometric-approved-only */ and p.punch_at>=d::timestamp at time zone ''Asia/Kolkata''');
 if olddef=newdef then raise exception 'Payroll biometric filter could not be installed';end if;
 execute newdef;
 end if;
 -- Old cached clients must not publish manual-month values or overwrite extended salary fields.
 olddef=pg_get_functiondef('public.inlist_v2_action(text,uuid,jsonb)'::regprocedure);
 if position('Use Payroll Center for salary and payslips' in olddef)=0 then
 newdef=replace(olddef,'k=p_data->>''kind''; detail=coalesce(p_data->''data'',''{}'');',
 'k=p_data->>''kind''; detail=coalesce(p_data->''data'',''{}''); if k in (''salary'',''payslip'') then raise exception ''Use Payroll Center for salary and payslips. Refresh IN-LIST.'';end if;');
 if olddef=newdef then raise exception 'Legacy payroll write guard could not be installed';end if;
 execute newdef;
 end if;
end $m$;

create or replace function inlist_v2_private.payroll_manager(p_org uuid,p_member uuid default null)
returns boolean language plpgsql stable security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype;m public.inlist_v2_members%rowtype;o public.inlist_v2_organizations%rowtype;
begin
 select * into o from public.inlist_v2_organizations where id=p_org;
 if not found then return false;end if;
 if p_member is not null and not exists(select from public.inlist_v2_members where org_id=p_org and id=p_member) then return false;end if;
 if inlist_v2_private.regional_can(p_org,'payroll') then return true; end if;
 if not o.active or o.archived_at is not null or o.suspended_at is not null or not 'payroll'=any(o.features) then return false;end if;
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=inlist_v2_private.verified_email() and enabled and not suspended;
 if not found or a.role not in ('owner','admin','hr') or not inlist_v2_private.member_feature_allowed(a,'payroll') or not inlist_v2_private.management_allowed(a,'payroll') then return false;end if;
 if p_member is null then return true; end if;
 select * into m from public.inlist_v2_members where org_id=p_org and id=p_member;
 return inlist_v2_private.can_manage(a,m,'payroll');
end $$;
revoke all on function inlist_v2_private.payroll_manager(uuid,uuid) from public,anon,authenticated;

create or replace function inlist_v2_private.payroll_salary_config(d jsonb)
returns jsonb language plpgsql immutable set search_path='' as $$
declare gross numeric;ctc numeric;basic numeric;hra numeric;allowance numeric;bonus numeric;fixed numeric;pf numeric;other_ded numeric;basis text;grace int;threshold int;penalty numeric;minute numeric;n numeric;
begin
 gross=coalesce(nullif(d->>'gross','')::numeric,-1);
 basic=coalesce(nullif(d->>'basic','')::numeric,0);hra=coalesce(nullif(d->>'hra','')::numeric,0);allowance=coalesce(nullif(d->>'allowances','')::numeric,0);
 bonus=coalesce(nullif(d->>'bonus','')::numeric,0);ctc=coalesce(nullif(d->>'ctc','')::numeric,gross+bonus);
 fixed=coalesce(nullif(d->>'fixed','')::numeric,nullif(d->>'deduction','')::numeric,0);pf=coalesce(nullif(d->>'pf','')::numeric,0);other_ded=coalesce(nullif(d->>'other_deduction','')::numeric,0);
 foreach n in array array[gross,ctc,basic,hra,allowance,bonus,fixed,pf,other_ded] loop if n<0 or n>100000000 then raise exception 'Invalid salary amount';end if;end loop;
 if gross<=0 then raise exception 'Enter a positive monthly gross salary';end if;
 if ctc<gross+bonus then raise exception 'Monthly CTC must include gross plus recurring bonus';end if;
 if basic+hra+allowance>gross then raise exception 'Basic, HRA and allowances cannot exceed gross';end if;
 if fixed+pf+other_ded>gross then raise exception 'Monthly deductions cannot exceed gross';end if;
 basis=coalesce(d->>'pay_basis','rostered');grace=coalesce(nullif(d->>'late_grace','')::int,0);threshold=coalesce(nullif(d->>'late_threshold','')::int,0);
 penalty=coalesce(nullif(d->>'late_penalty_days','')::numeric,0);minute=coalesce(nullif(d->>'late_per_minute','')::numeric,0);
 if basis not in ('calendar','rostered') or grace not between 0 and 480 or threshold not between 0 and 100 or penalty not between 0 and 30 or minute not between 0 and 10000 then raise exception 'Invalid attendance or late rules';end if;
 return jsonb_build_object('gross',round(gross,2),'ctc',round(ctc,2),'basic',round(basic,2),'hra',round(hra,2),'allowances',round(allowance,2),'other_earnings',round(gross-basic-hra-allowance,2),'bonus',round(bonus,2),'fixed',round(fixed,2),'pf',round(pf,2),'other_deduction',round(other_ded,2),'deduction',round(fixed+pf+other_ded,2),'pay_basis',basis,'late_grace',grace,'late_threshold',threshold,'late_penalty_days',penalty,'late_per_minute',minute);
end $$;
revoke all on function inlist_v2_private.payroll_salary_config(jsonb) from public,anon,authenticated;

create or replace function inlist_v2_private.payroll_write_salary(p_org uuid,p_member uuid,d jsonb,p_action text)
returns uuid language plpgsql security definer set search_path='' as $$
declare r public.inlist_v2_records%rowtype;v_id uuid;v jsonb;
begin
 if not inlist_v2_private.payroll_manager(p_org,p_member) then raise exception 'Payroll employee access denied';end if;
 v=inlist_v2_private.payroll_salary_config(d);
 perform pg_advisory_xact_lock(hashtextextended('payroll:'||p_org::text||':'||p_member::text,0));
 select * into r from public.inlist_v2_records where org_id=p_org and member_id=p_member and kind='salary' order by updated_at desc,id desc limit 1 for update;
 if found then update public.inlist_v2_records set data=v,title='Salary setup',updated_at=now() where id=r.id returning id into v_id;
 else insert into public.inlist_v2_records(org_id,member_id,kind,title,data) values(p_org,p_member,'salary','Salary setup',v) returning id into v_id;end if;
 insert into inlist_v2_private.payroll_audit(org_id,member_id,actor,action,before_data,after_data) values(p_org,p_member,auth.uid(),p_action,r.data,v);
 return v_id;
end $$;
revoke all on function inlist_v2_private.payroll_write_salary(uuid,uuid,jsonb,text) from public,anon,authenticated;

create or replace function inlist_v2_private.payroll_quote(p_org uuid,p_member uuid,d1 date,d2 date,extra_bonus numeric default 0,extra_ded numeric default 0)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare r public.inlist_v2_records%rowtype;m public.inlist_v2_members%rowtype;config jsonb;c jsonb;factor numeric;rec_bonus numeric;earnings numeric;deduction numeric;extra_applied numeric;bio int;corrections int;ignored int;unmapped int;review int;fixed_applied numeric;f1 numeric;f2 numeric;f3 numeric;
begin
 if extra_bonus is null or extra_ded is null or extra_bonus not between 0 and 100000000 or extra_ded not between 0 and 100000000 then raise exception 'Invalid adjustment';end if;
 select * into m from public.inlist_v2_members where org_id=p_org and id=p_member;if not found then raise exception 'Employee not found';end if;
 select * into r from public.inlist_v2_records where org_id=p_org and member_id=p_member and kind='salary' order by updated_at desc,id desc limit 1;
 if not found then raise exception 'Set salary first';end if;
 config=inlist_v2_private.payroll_salary_config(r.data);
 c=inlist_v2_private.payroll_range(p_org,p_member,d1,d2);
 factor=(c->>'gross')::numeric/(config->>'gross')::numeric;
 rec_bonus=round((config->>'bonus')::numeric*factor,2);
 earnings=round((c->>'gross')::numeric+rec_bonus+round(extra_bonus,2),2);
 extra_applied=least(round(extra_ded,2),greatest(0,earnings-(c->>'suggested_deduction')::numeric));
 deduction=round((c->>'suggested_deduction')::numeric+extra_applied,2);
 fixed_applied=(c->>'fixed_deduction')::numeric;
 f1=least(fixed_applied,round((config->>'fixed')::numeric*factor,2));
 f2=least(greatest(0,fixed_applied-f1),round((config->>'pf')::numeric*factor,2));f3=greatest(0,fixed_applied-f1-f2);
 select count(*) filter(where p.source='biometric'),count(*) filter(where p.source='manual' and exists(select from public.inlist_v2_requests x where x.org_id=p.org_id and x.member_id=p.member_id and x.kind='correction' and x.status='approved' and p.external_id='correction:'||x.id::text)),count(*) filter(where p.source<>'biometric' and not (p.source='manual' and exists(select from public.inlist_v2_requests x where x.org_id=p.org_id and x.member_id=p.member_id and x.kind='correction' and x.status='approved' and p.external_id='correction:'||x.id::text))) into bio,corrections,ignored
 from public.inlist_v2_punches p where p.org_id=p_org and p.member_id=p_member and p.punch_at>=d1::timestamp at time zone 'Asia/Kolkata' and p.punch_at<(d2+1)::timestamp at time zone 'Asia/Kolkata';
 select count(*) into unmapped from inlist_v2_private.biometric_inbox i join inlist_v2_private.biometric_links l on l.id=i.link_id and l.org_id=p_org and l.enabled where i.employee_code=m.employee_code and i.mapped_member is null and i.punched_at>=d1::timestamp at time zone 'Asia/Kolkata' and i.punched_at<(d2+1)::timestamp at time zone 'Asia/Kolkata';
 review=(c->>'review_required')::int+case when unmapped>0 then 1 else 0 end+case when bio=0 and corrections=0 and (c->>'absent_days')::int>0 then 1 else 0 end;
 c=c||jsonb_build_object('id',m.id,'employee_code',m.employee_code,'name',m.name,'department',m.department,'salary_config',config,
 'base_gross',(c->>'gross')::numeric,'gross',earnings,'monthly_ctc',(config->>'ctc')::numeric,'period_ctc',round((config->>'ctc')::numeric*factor,2),
 'base_salary_period',round((config->>'basic')::numeric*factor,2),'hra_period',round((config->>'hra')::numeric*factor,2),'allowances_period',round((config->>'allowances')::numeric*factor,2),
 'recurring_bonus',rec_bonus,'extra_bonus',round(extra_bonus,2),'bonus_total',rec_bonus+round(extra_bonus,2),'fixed_component',f1,'pf_component',f2,'other_fixed_component',f3,
 'extra_deduction_requested',round(extra_ded,2),'extra_deduction',extra_applied,'suggested_deduction',deduction,'suggested_net',greatest(0,round(earnings-deduction,2)),
 'biometric_punches',bio,'approved_correction_punches',corrections,'ignored_other_punches',ignored,'unmapped_biometric',unmapped,'review_required',review,
 'attendance_source','biometric_and_approved_corrections','salary_updated_at',r.updated_at);
 return c||jsonb_build_object('version',encode(extensions.digest(c::text,'sha256'),'hex'));
end $$;
revoke all on function inlist_v2_private.payroll_quote(uuid,uuid,date,date,numeric,numeric) from public,anon,authenticated;

create or replace function public.inlist_v2_payroll_center(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype;o public.inlist_v2_organizations%rowtype;m public.inlist_v2_members%rowtype;r public.inlist_v2_records%rowtype;
 manager boolean;publisher boolean;view_self boolean;q text;dept text;status_filter text;after_code text;target uuid;source uuid;entry jsonb;out_rows jsonb:='[]';v jsonb;cfg jsonb;v_record_id uuid;d1 date;d2 date;notes text;old_data jsonb;count_ok int:=0;pdf boolean;view_flag boolean;range_start date;range_end date;
begin
 if inlist_v2_private.verified_email() is null then raise exception 'Verified email required';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 select * into o from public.inlist_v2_organizations where id=p_org;if not found then raise exception 'Organization access denied';end if;
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=inlist_v2_private.verified_email() and enabled and not suspended;
 manager=inlist_v2_private.payroll_manager(p_org,null);
 publisher=inlist_v2_private.regional_can(p_org,'payroll') or (manager and coalesce(a.role='owner',false));
 view_self=coalesce(a.payslip_access and 'payroll'=any(o.features) and inlist_v2_private.member_feature_allowed(a,'payroll') and o.active and o.archived_at is null and o.suspended_at is null,false);
 if p_action='capabilities' then
  if not manager and a.id is null then raise exception 'Organization access denied';end if;
  return jsonb_build_object('manager',manager,'publisher',publisher,'view',view_self,'pdf',view_self and coalesce(a.payslip_pdf_access,false),
   'departments',case when manager then coalesce((select jsonb_agg(x.department order by x.department) from (select distinct m1.department from public.inlist_v2_members m1 where m1.org_id=p_org and coalesce(m1.department,'')<>'' and inlist_v2_private.payroll_manager(p_org,m1.id)) x),'[]') else '[]'::jsonb end);
 end if;
 if p_action in ('slip_get','slip_pdf') then
  select * into r from public.inlist_v2_records where org_id=p_org and kind='payslip' and id=(p_data->>'id')::uuid;
  if not found or not (inlist_v2_private.payroll_manager(p_org,r.member_id) or (view_self and r.member_id=a.id and (p_action<>'slip_pdf' or a.payslip_pdf_access))) then raise exception 'Payslip access denied';end if;
  select * into m from public.inlist_v2_members where org_id=p_org and id=r.member_id;
  return jsonb_build_object('id',r.id,'title',r.title,'data',r.data,'employee',m.name,'employee_code',m.employee_code,'department',m.department,'company',o.name,'pdf_allowed',inlist_v2_private.payroll_manager(p_org,r.member_id) or (view_self and a.payslip_pdf_access and r.member_id=a.id));
 end if;
 if p_action='slips' then
  if not manager and not view_self then raise exception 'Company has not granted payslip access';end if;
  q=left(lower(trim(coalesce(p_data->>'q',''))),100);dept=left(trim(coalesce(p_data->>'department','')),100);
  return jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at desc,x.id desc) from (
  select r1.id,r1.title,r1.member_id,r1.created_at,m1.name,m1.employee_code,m1.department,
    coalesce(r1.data->>'from',r1.data->>'month') as period_from,coalesce(r1.data->>'to',r1.data->>'month') as period_to,r1.data->'gross' gross,r1.data->'deduction' deduction,r1.data->'net' net,
    (inlist_v2_private.payroll_manager(p_org,r1.member_id) or (view_self and a.payslip_pdf_access and r1.member_id=a.id)) pdf_allowed
  from public.inlist_v2_records r1 join public.inlist_v2_members m1 on m1.org_id=r1.org_id and m1.id=r1.member_id where r1.org_id=p_org and r1.kind='payslip'
   and (inlist_v2_private.payroll_manager(p_org,r1.member_id) or (view_self and r1.member_id=a.id))
   and (q='' or position(q in lower(m1.employee_code||' '||m1.name))>0) and (dept='' or m1.department=dept)
   and (nullif(p_data->>'before_time','') is null or (r1.created_at,r1.id)<((p_data->>'before_time')::timestamptz,(p_data->>'before_id')::uuid))
   order by r1.created_at desc,r1.id desc limit 51) x),'[]'::jsonb));
 end if;
 if not manager then raise exception 'Payroll management denied';end if;
 if p_action='staff' then
  q=left(lower(trim(coalesce(p_data->>'q',''))),100);dept=left(trim(coalesce(p_data->>'department','')),100);status_filter=coalesce(p_data->>'status','active');after_code=coalesce(p_data->>'after','');
  return jsonb_build_object('rows',coalesce((select jsonb_agg(to_jsonb(x) order by x.employee_code) from (
   select m1.id,m1.employee_code,m1.name,m1.department,m1.role,m1.enabled,m1.payslip_access,m1.payslip_pdf_access,ss.id salary_id,ss.data salary
   from public.inlist_v2_members m1 left join lateral (select r1.id,r1.data from public.inlist_v2_records r1 where r1.org_id=p_org and r1.member_id=m1.id and r1.kind='salary' order by r1.updated_at desc,r1.id desc limit 1) ss on true
   where m1.org_id=p_org and m1.employee_code>after_code and (q='' or position(q in lower(m1.employee_code||' '||m1.name))>0) and (dept='' or m1.department=dept) and (status_filter='all' or status_filter='active' and m1.enabled and not m1.suspended or status_filter='inactive' and (not m1.enabled or m1.suspended))
    and inlist_v2_private.payroll_manager(p_org,m1.id) order by m1.employee_code limit 51) x),'[]'::jsonb));
 end if;
 if p_action='salary_get' then
  target=(p_data->>'member_id')::uuid;if not inlist_v2_private.payroll_manager(p_org,target) then raise exception 'Payroll employee access denied';end if;
  select * into m from public.inlist_v2_members where org_id=p_org and id=target;
  select * into r from public.inlist_v2_records where org_id=p_org and member_id=target and kind='salary' order by updated_at desc,id desc limit 1;
  return jsonb_build_object('id',target,'name',m.name,'employee_code',m.employee_code,'department',m.department,'salary',r.data,'view',m.payslip_access,'pdf',m.payslip_pdf_access);
 elsif p_action='salary_save' then
  target=(p_data->>'member_id')::uuid;v_record_id=inlist_v2_private.payroll_write_salary(p_org,target,p_data->'salary','salary_save');
  return jsonb_build_object('ok',true,'id',v_record_id);
 elsif p_action='salary_copy' then
  source=(p_data->>'source_member_id')::uuid;if not inlist_v2_private.payroll_manager(p_org,source) then raise exception 'Source salary access denied';end if;
  select data into cfg from public.inlist_v2_records where org_id=p_org and member_id=source and kind='salary' order by updated_at desc,id desc limit 1;if not found then raise exception 'Source has no salary';end if;
  if jsonb_typeof(p_data->'targets')<>'array' or jsonb_array_length(p_data->'targets') not between 1 and 100 or p_data->>'confirm' is distinct from 'true' then raise exception 'Select and confirm up to 100 target employees';end if;
  for target in select distinct value::uuid from jsonb_array_elements_text(p_data->'targets') order by 1 loop
   if target=source then continue;end if;perform inlist_v2_private.payroll_write_salary(p_org,target,cfg,'salary_copy');count_ok=count_ok+1;
  end loop;
  return jsonb_build_object('ok',true,'count',count_ok);
 elsif p_action='access' then
  if not publisher then raise exception 'Owner or payroll Developer required';end if;
  target=(p_data->>'member_id')::uuid;if not inlist_v2_private.payroll_manager(p_org,target) then raise exception 'Payroll employee access denied';end if;
  view_flag=coalesce((p_data->>'view')::boolean,false);pdf=view_flag and coalesce((p_data->>'pdf')::boolean,false);
  select jsonb_build_object('view',payslip_access,'pdf',payslip_pdf_access) into old_data from public.inlist_v2_members where org_id=p_org and public.inlist_v2_members.id=target for update;
  update public.inlist_v2_members set payslip_access=view_flag,payslip_pdf_access=pdf where org_id=p_org and public.inlist_v2_members.id=target;
  insert into inlist_v2_private.payroll_audit(org_id,member_id,actor,action,before_data,after_data) values(p_org,target,auth.uid(),'payslip_permission',old_data,jsonb_build_object('view',view_flag,'pdf',pdf));
  return jsonb_build_object('ok',true);
 elsif p_action in ('calculate','publish') then
  d1=(p_data->>'from')::date;d2=(p_data->>'to')::date;
  if d1 is null or d2 is null or d2<d1 or d2-d1>365 or d2>(now() at time zone 'Asia/Kolkata')::date then raise exception 'Select a valid date range (max 366 days, no future dates)';end if;
  if jsonb_typeof(p_data->'entries')<>'array' or jsonb_array_length(p_data->'entries') not between 1 and 25 then raise exception 'Select 1 to 25 employees per calculation / publication batch';end if;
  if p_action='publish' then
   if not publisher then raise exception 'Owner or payroll Developer required';end if;
   if not o.active or o.archived_at is not null or o.suspended_at is not null then raise exception 'Company is inactive';end if;
   notes=trim(coalesce(p_data->>'notes',''));if p_data->>'confirm' is distinct from 'true' or length(notes) not between 3 and 1000 then raise exception 'Review payroll and provide confirmation notes';end if;
   if d2>=(now() at time zone 'Asia/Kolkata')::date then raise exception 'Publish only completed dates (through yesterday)';end if;
  end if;
  for entry in select value from jsonb_array_elements(p_data->'entries') order by value->>'member_id' loop
   target=(entry->>'member_id')::uuid;
   if not inlist_v2_private.payroll_manager(p_org,target) then raise exception 'Payroll employee access denied';end if;
   select * into m from public.inlist_v2_members where org_id=p_org and public.inlist_v2_members.id=target;
   begin
    if p_action='publish' then perform pg_advisory_xact_lock(hashtextextended('payroll:'||p_org::text||':'||target::text,0));end if;
    v=inlist_v2_private.payroll_quote(p_org,target,d1,d2,coalesce((entry->>'extra_bonus')::numeric,0),coalesce((entry->>'extra_deduction')::numeric,0));
    if p_action='publish' then
     if entry->>'version' is distinct from v->>'version' then raise exception 'Payroll changed; calculate again before publishing';end if;
     if (v->>'estimate')::boolean or (v->>'review_required')::int>0 then raise exception 'Resolve missing or unlinked biometric punches and other attendance review items first';end if;
     old_data=null;v_record_id=null;
     for r in select * from public.inlist_v2_records where org_id=p_org and member_id=target and kind='payslip' for update loop
      if r.data?'from' and r.data?'to' then range_start=(r.data->>'from')::date;range_end=(r.data->>'to')::date;
      elsif coalesce(r.data->>'month','') ~ '^[0-9]{4}-(0[1-9]|1[0-2])$' then range_start=(r.data->>'month'||'-01')::date;range_end=(range_start+interval '1 month - 1 day')::date;else continue;end if;
      if range_start<=d2 and range_end>=d1 then
       if range_start=d1 and range_end=d2 and v_record_id is null and p_data->>'replace_existing'='true' then v_record_id=r.id;old_data=r.data;
       else raise exception 'Overlapping payslip exists; select a non-overlapping date range or explicitly replace the exact range';end if;
      end if;
     end loop;
     cfg=jsonb_build_object('from',d1,'to',d2,'month',to_char(d1,'YYYY-MM'),'gross',(v->>'gross')::numeric,'deduction',(v->>'suggested_deduction')::numeric,'net',(v->>'suggested_net')::numeric,'calculated',true,'review_confirmed',true,'body',notes,'calculation',v);
     if v_record_id is null then insert into public.inlist_v2_records(org_id,member_id,kind,title,data) values(p_org,target,'payslip','Payslip '||d1||' to '||d2,cfg) returning public.inlist_v2_records.id into v_record_id;
     else update public.inlist_v2_records set title='Payslip '||d1||' to '||d2,data=cfg,updated_at=now() where public.inlist_v2_records.id=v_record_id;end if;
     insert into inlist_v2_private.payroll_audit(org_id,member_id,actor,action,before_data,after_data) values(p_org,target,auth.uid(),'payslip_publish',old_data,cfg);
     v=jsonb_build_object('id',target,'employee_code',m.employee_code,'name',m.name,'payslip_id',v_record_id,'published',true);
    end if;
   exception when others then v=jsonb_build_object('id',target,'employee_code',m.employee_code,'name',m.name,'department',m.department,'error',sqlerrm);
   end;
   out_rows=out_rows||jsonb_build_array(v);
  end loop;
  return jsonb_build_object('rows',out_rows,'from',d1,'to',d2);
 end if;
 raise exception 'Invalid payroll action';
end $$;
revoke all on function public.inlist_v2_payroll_center(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_payroll_center(uuid,text,jsonb) to authenticated;
