-- Validate the same company/role permissions as member_save. Preview is read-only
-- and returns error codes only (never other staff's names, emails or IDs).
create index if not exists inlist_v2_import_norm_code_idx on public.inlist_v2_members(org_id,upper(trim(employee_code)));
create index if not exists inlist_v2_import_norm_email_idx on public.inlist_v2_members(org_id,lower(trim(email)));
create or replace function public.inlist_v2_employee_import(p_org uuid,p_mode text,p_rows jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype; o public.inlist_v2_organizations%rowtype;
 r record; nm text; em text; ec text; rl text; bc text; dept text; des text; bid uuid;
 errs text[]; state text; report jsonb='[]'; ready jsonb='[]'; used int; same_pair boolean; same_name boolean; code_used boolean; email_used boolean;
begin
 if p_mode not in ('preview','commit') or p_mode is null then raise exception 'Unknown employee import action';end if;
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=inlist_v2_private.verified_email() and enabled and not suspended;
 if not found or a.role not in ('owner','admin','hr') or not inlist_v2_private.management_allowed(a,'employees') then raise exception 'Staff management denied';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 if p_mode='commit' then select * into o from public.inlist_v2_organizations where id=p_org for update;
 else select * into o from public.inlist_v2_organizations where id=p_org;end if;
 if not found or not o.active or o.archived_at is not null or o.suspended_at is not null then raise exception 'Organization disabled';end if;
 if jsonb_typeof(p_rows) is distinct from 'array' or jsonb_array_length(p_rows) not between 1 and 100 or octet_length(p_rows::text)>500000 then raise exception 'Import 1–100 employee rows under 500 KB';end if;
 if exists(select from jsonb_array_elements(p_rows) j(x) where jsonb_typeof(x) is distinct from 'object') then raise exception 'Invalid row format';end if;
 select count(*) into used from public.inlist_v2_members where org_id=p_org and enabled;
 for r in select value as v,ordinality::int as pos from jsonb_array_elements(p_rows) with ordinality loop
  nm=trim(coalesce(r.v->>'name','')); em=lower(trim(coalesce(r.v->>'email','')));
  ec=upper(trim(coalesce(r.v->>'employee_code','')));rl=lower(trim(coalesce(r.v->>'role','')));
  bc=upper(trim(coalesce(r.v->>'branch_code','')));dept=trim(coalesce(r.v->>'department',''));des=trim(coalesce(r.v->>'designation',''));errs=array[]::text[];state='ready';
  if length(nm) not between 1 and 100 then errs=array_append(errs,'invalid_name');end if;
  if length(em) not between 3 and 254 or em !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then errs=array_append(errs,'invalid_email');end if;
  if length(ec) not between 1 and 60 then errs=array_append(errs,'invalid_code');end if;
  if rl not in ('employee','incharge','hr','admin') or (a.role<>'owner' and rl not in ('employee','incharge')) then errs=array_append(errs,'invalid_role');end if;
  if length(dept)>100 then errs=array_append(errs,'department_too_long');end if;
  if length(des)>100 then errs=array_append(errs,'designation_too_long');end if;
  select id into bid from public.inlist_v2_branches where org_id=p_org and code=bc and (a.role='owner' or id=a.branch_id);
  if bid is null then errs=array_append(errs,'branch_invalid_or_denied');end if;
  if ec<>'' and (select count(*) from jsonb_array_elements(p_rows) q(x) where upper(trim(coalesce(x->>'employee_code','')))=ec)>1 then errs=array_append(errs,'csv_duplicate_code');end if;
  if em<>'' and (select count(*) from jsonb_array_elements(p_rows) q(x) where lower(trim(coalesce(x->>'email','')))=em)>1 then errs=array_append(errs,'csv_duplicate_email');end if;
  select exists(select 1 from public.inlist_v2_members where org_id=p_org and upper(trim(employee_code))=ec),
   exists(select 1 from public.inlist_v2_members where org_id=p_org and lower(trim(email))=em),
   exists(select 1 from public.inlist_v2_members where org_id=p_org and upper(trim(employee_code))=ec and lower(trim(email))=em and (a.role='owner' or branch_id=a.branch_id)),
   exists(select 1 from public.inlist_v2_members where org_id=p_org and upper(trim(employee_code))=ec and lower(trim(email))=em and lower(trim(name))=lower(nm) and (a.role='owner' or branch_id=a.branch_id))
   into code_used,email_used,same_pair,same_name;
  if same_pair and same_name and cardinality(errs)=0 then
   state='existing';errs=array_append(errs,'already_exists');
  elsif same_pair then
   errs=array_append(errs,case when same_name then 'already_exists' else 'existing_pair_check_name' end);
  else
   if code_used then errs=array_append(errs,'existing_code_conflict');end if;
   if email_used then errs=array_append(errs,'existing_email_conflict');end if;
  end if;
  if state<>'existing' and cardinality(errs)>0 then state='error';end if;
  if state='ready' then ready=ready||jsonb_build_array(jsonb_build_object('name',nm,'email',em,'employee_code',ec,'role',rl,'branch_id',bid,'department',dept,'designation',des));end if;
  report=report||jsonb_build_array(jsonb_build_object('index',r.pos,'status',state,'issues',to_jsonb(errs)));
 end loop;
 if p_mode='preview' then return jsonb_build_object('rows',report,'ready',jsonb_array_length(ready),'remaining',greatest(o.max_staff-used,0));end if;
 if jsonb_array_length(ready)<>jsonb_array_length(p_rows) then return jsonb_build_object('imported',0,'rows',report,'ready',jsonb_array_length(ready),'remaining',greatest(o.max_staff-used,0),'needs_review',true);end if;
 if jsonb_array_length(ready)>greatest(o.max_staff-used,0) then return jsonb_build_object('imported',0,'rows',report,'ready',jsonb_array_length(ready),'remaining',greatest(o.max_staff-used,0),'needs_review',true);end if;
 -- Existing authoritative all-or-nothing insert path. No upsert, overwrite or invitation email.
 begin
  return public.inlist_v2_action('member_bulk',p_org,jsonb_build_object('rows',ready));
 exception when unique_violation then
  return jsonb_build_object('imported',0,'needs_review',true,'reason','Directory changed. Recheck rows; nothing was imported.');
 end;
end $$;
revoke all on function public.inlist_v2_employee_import(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_employee_import(uuid,text,jsonb) to authenticated;
