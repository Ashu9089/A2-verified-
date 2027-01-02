-- V109 date-range matrix registers. Read-only reports; dedicated Master Developer grants.
alter table public.inlist_v2_members add column if not exists developer_matrix_reports text[] not null default '{}';
create or replace function inlist_v2_private.guard_matrix_reports() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if ((tg_op='INSERT' and cardinality(new.developer_matrix_reports)>0) or (tg_op='UPDATE' and new.developer_matrix_reports is distinct from old.developer_matrix_reports)) and not inlist_v2_private.is_verified_developer() then raise exception 'Master Developer required for register access';end if;
 return new;
end $$;
revoke all on function inlist_v2_private.guard_matrix_reports() from public,anon,authenticated;
drop trigger if exists guard_matrix_reports on public.inlist_v2_members;
create trigger guard_matrix_reports before insert or update of developer_matrix_reports on public.inlist_v2_members for each row execute function inlist_v2_private.guard_matrix_reports();

create or replace function public.inlist_v2_register_report(p_org uuid,p_action text,p_data jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype; target public.inlist_v2_members%rowtype; o public.inlist_v2_organizations%rowtype; e text; master boolean; dev boolean; k text; d1 date; d2 date; q text; dep text; br uuid; mid uuid; aft uuid; n int:=25; outrows jsonb; holidays jsonb; flags text[]; before_flags text[]; why text;
begin
 if auth.uid() is null then raise exception 'Verified login required';end if;
 e=inlist_v2_private.verified_email();if e is null then raise exception 'Verified login required';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 select * into o from public.inlist_v2_organizations x where x.id=p_org;
 if not found then raise exception 'Company unavailable';end if;
 master=inlist_v2_private.is_verified_developer();
 dev=master or inlist_v2_private.regional_can(p_org,'reports');
 q=left(trim(coalesce(p_data->>'q','')),100);
 if p_action in ('permissions','save') then
  if not master then raise exception 'Master Developer required';end if;
  if p_action='permissions' then
   select coalesce(jsonb_agg(to_jsonb(x) order by x.employee_code,x.id),'[]'::jsonb) into outrows from (
    select id,employee_code,name,role,developer_matrix_reports from public.inlist_v2_members where org_id=p_org and enabled and not suspended and staff_trashed_at is null and role in ('owner','admin','hr','incharge') and (q='' or employee_code ilike '%'||q||'%' or name ilike '%'||q||'%') order by employee_code,id limit 100
   ) x;
   return jsonb_build_object('rows',outrows);
  end if;
  mid=(p_data->>'member_id')::uuid;why=trim(coalesce(p_data->>'reason',''));
  if length(why) not between 3 and 1000 or jsonb_typeof(p_data->'flags') is distinct from 'array' then raise exception 'Audit reason and flags required';end if;
  select coalesce(array_agg(distinct value order by value),'{}') into flags from jsonb_array_elements_text(p_data->'flags');
  if not flags <@ array['attendance','roster']::text[] then raise exception 'Invalid register permission';end if;
  select * into target from public.inlist_v2_members where org_id=p_org and id=mid and enabled and not suspended and staff_trashed_at is null and role in ('owner','admin','hr','incharge') for update;
  if not found then raise exception 'Select authorized management account';end if;
  before_flags=target.developer_matrix_reports;
  if to_jsonb(before_flags) is distinct from p_data->'expected' then raise exception 'Permissions changed; reload';end if;
  update public.inlist_v2_members set developer_matrix_reports=flags where org_id=p_org and id=mid;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'developer:register_permission',mid,jsonb_build_object('before',before_flags,'after',flags,'reason',why));
  return jsonb_build_object('ok',true);
 end if;
 if p_action<>'read' then raise exception 'Unknown action';end if;
 k=p_data->>'kind';if k not in ('attendance','roster') or k is null then raise exception 'Unknown register';end if;
 if not dev then
  select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=e and enabled and not suspended and staff_trashed_at is null;
  if not found or not o.active or o.archived_at is not null or o.suspended_at is not null or a.role not in ('owner','admin','hr','incharge') or not ('reports'=any(o.features)) or not(k=any(o.features)) or o.report_export_mode='blocked' or o.report_export_mode='plan' and (o.plan<>'paid' or o.expires_on<(now() at time zone 'Asia/Kolkata')::date)
    or not inlist_v2_private.management_allowed(a,'reports') or not inlist_v2_private.member_feature_allowed(a,k) or not(k=any(a.developer_matrix_reports)) then raise exception 'Register download permission required';end if;
 end if;
 d1=(p_data->>'from')::date;d2=(p_data->>'to')::date;
 if d1 is null or d2 is null or d2<d1 or d2-d1>365 or d1<date '2000-01-01' or d2>date '2100-12-31' then raise exception 'Choose a date range up to 366 days';end if;
 -- Keep each read bounded by staff and range, with an explicit cursor for larger companies.
 n=least(25,greatest(2,750/(d2-d1+1)));
 dep=left(coalesce(p_data->>'department',''),100);br=nullif(p_data->>'branch_id','')::uuid;mid=nullif(p_data->>'member_id','')::uuid;aft=nullif(p_data->>'after','')::uuid;
 select coalesce(jsonb_agg(to_jsonb(z) order by z.id),'[]'::jsonb) into outrows from (
  select m.id,m.name,m.employee_code,m.department,m.designation,
   coalesce((select jsonb_agg(jsonb_build_object('work_date',r.work_date,'shift_name',r.shift_name,'is_weekly_off',r.is_weekly_off,'published',r.published,'start_at',r.start_at,'end_at',r.end_at,'shift_blocks',r.shift_blocks) order by r.work_date) from public.inlist_v2_rosters r where r.org_id=p_org and r.member_id=m.id and r.work_date between d1 and d2),'[]'::jsonb) rosters,
   case when k='attendance' then coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'work_date',p.work_date,'punch_at',p.punch_at,'direction',p.direction,'source',p.source,'inferred',p.inferred,'scan_count',p.scan_count,'needs_review',p.needs_review) order by p.punch_at,p.id) from inlist_v2_private.effective_punches(p_org,m.id,d1,d2,false) p),'[]'::jsonb) else '[]'::jsonb end punches,
   coalesce((select jsonb_agg(jsonb_build_object('start_date',r.start_date,'end_date',r.end_date,'leave_type',r.details->>'leave_type')) from public.inlist_v2_requests r where r.org_id=p_org and r.member_id=m.id and r.kind='leave' and r.status='approved' and r.start_date<=d2 and r.end_date>=d1),'[]'::jsonb) leaves
  from public.inlist_v2_members m
  where m.org_id=p_org and m.staff_trashed_at is null and m.role<>'owner' and (dev or a.role='owner' or inlist_v2_private.can_manage(a,m,k))
   and (mid is null or m.id=mid) and (aft is null or m.id>aft) and (q='' or m.employee_code ilike '%'||q||'%' or m.name ilike '%'||q||'%') and (dep='' or m.department=dep) and (br is null or m.branch_id=br)
   and (m.enabled and not m.suspended or exists(select from public.inlist_v2_rosters r where r.org_id=p_org and r.member_id=m.id and r.work_date between d1 and d2) or exists(select from public.inlist_v2_punches p where p.org_id=p_org and p.member_id=m.id and p.punch_at>=d1::timestamp at time zone 'Asia/Kolkata' and p.punch_at<(d2+2)::timestamp at time zone 'Asia/Kolkata'))
  order by m.id limit n
 ) z;
 select coalesce(jsonb_agg(jsonb_build_object('date',r.data->>'date','title',r.title)),'[]'::jsonb) into holidays from public.inlist_v2_records r where r.org_id=p_org and r.kind='holiday' and r.data->>'date' between d1::text and d2::text;
 return jsonb_build_object('rows',outrows,'next',case when jsonb_array_length(outrows)=n then outrows->-1->>'id' end,'company',o.name,'code',o.code,'holidays',holidays);
end $$;
revoke all on function public.inlist_v2_register_report(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_register_report(uuid,text,jsonb) to authenticated;
