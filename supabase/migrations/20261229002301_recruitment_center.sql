-- Private recruitment records, no automatic staff creation, emails or payroll.
create table if not exists inlist_v2_private.recruitment_vacancies(
 id uuid primary key default gen_random_uuid(), org_id uuid not null references public.inlist_v2_organizations(id) on delete cascade,
 branch_id uuid references public.inlist_v2_branches(id), title text not null, department text not null default '',
 openings int not null check(openings between 1 and 1000), state text not null check(state in('open','closed','on_hold')),
 updated_at timestamptz not null default clock_timestamp(), created_at timestamptz not null default now(),
 unique(org_id,id)
);
create table if not exists inlist_v2_private.recruitment_candidates(
 id uuid primary key default gen_random_uuid(), org_id uuid not null, vacancy_id uuid not null,
 name text not null, contact text not null default '', stage text not null check(stage in('applied','shortlisted','interview','selected','rejected','withdrawn','joined')),
 interview_at timestamptz, planned_joining date, actual_joining date, notes text not null default '',
 updated_at timestamptz not null default clock_timestamp(), created_at timestamptz not null default now(),
 foreign key(org_id,vacancy_id) references inlist_v2_private.recruitment_vacancies(org_id,id) on delete cascade
);
alter table inlist_v2_private.recruitment_vacancies enable row level security;
alter table inlist_v2_private.recruitment_candidates enable row level security;
revoke all on inlist_v2_private.recruitment_vacancies,inlist_v2_private.recruitment_candidates from public,anon,authenticated;
create index if not exists recruit_vacancy_org_idx on inlist_v2_private.recruitment_vacancies(org_id,id);
create index if not exists recruit_candidate_scope_idx on inlist_v2_private.recruitment_candidates(org_id,vacancy_id,id);
create or replace function public.inlist_v2_recruitment(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype; v inlist_v2_private.recruitment_vacancies%rowtype;c inlist_v2_private.recruitment_candidates%rowtype;
 master boolean; vid uuid;cid uuid;bid uuid;cursor_id uuid;q text;nm text;dept text;st text;contact_text text;note_text text;slots int;int_at timestamptz;plan_date date;join_date date;
 result jsonb;reason_text text;td date:=(now() at time zone 'Asia/Kolkata')::date;
begin
 if auth.uid() is null or inlist_v2_private.verified_email() is null then raise exception 'Verified sign-in required'; end if;
 master=coalesce(inlist_v2_private.is_verified_developer(),false) and coalesce((p_data->>'developer')::boolean,false);
 if not exists(select from public.inlist_v2_organizations t where t.id=p_org and t.active and t.archived_at is null and t.suspended_at is null) then raise exception 'Company unavailable';end if;
 if not master then
  perform inlist_v2_private.assert_workspace_available(p_org);
  select * into a from public.inlist_v2_members t where t.org_id=p_org and t.auth_id=auth.uid() and t.email=inlist_v2_private.verified_email() and t.enabled and not t.suspended and t.staff_trashed_at is null and t.role='owner';
  if not found or not inlist_v2_private.management_allowed(a,'employees') then raise exception 'Owner employee management access required';end if;
 end if;
 if p_action in ('save_vacancy','save_candidate','redact_candidate') then perform pg_advisory_xact_lock(hashtextextended(p_org::text||':hr_extension_permissions',0));end if;
 if not coalesce(inlist_v2_private.hr_extension_enabled(p_org,'recruitment'),false) then raise exception 'Recruitment Centre disabled by Developer';end if;
 q=left(trim(coalesce(p_data->>'q','')),100);st=coalesce(p_data->>'state','all');
 cursor_id=coalesce(nullif(p_data->>'after','')::uuid,'00000000-0000-0000-0000-000000000000');
 vid=nullif(p_data->>'vacancy_id','')::uuid;cid=nullif(p_data->>'candidate_id','')::uuid;
 if p_action='vacancies' then
  select coalesce(jsonb_agg(to_jsonb(x) order by x.id),'[]') into result from (
   select t.id,t.title,t.department,t.openings,t.state,t.updated_at,b.name branch,
    (select count(*) from inlist_v2_private.recruitment_candidates r where r.org_id=p_org and r.vacancy_id=t.id) candidates,
    (select count(*) from inlist_v2_private.recruitment_candidates r where r.org_id=p_org and r.vacancy_id=t.id and r.stage='joined') joined
   from inlist_v2_private.recruitment_vacancies t left join public.inlist_v2_branches b on b.id=t.branch_id and b.org_id=p_org
   where t.org_id=p_org and t.id>cursor_id and (st='all' or t.state=st) and (q='' or t.title ilike '%'||q||'%' or t.department ilike '%'||q||'%') order by t.id limit 50)x;
  return jsonb_build_object('rows',result,'branches',(select coalesce(jsonb_agg(jsonb_build_object('id',b.id,'name',b.name) order by b.name),'[]') from public.inlist_v2_branches b where b.org_id=p_org));
 end if;
 if p_action in ('save_vacancy','save_candidate','redact_candidate') then
  reason_text=trim(coalesce(p_data->>'reason',''));
  if length(reason_text) not between 3 and 500 then raise exception 'Change reason required';end if;
  perform pg_advisory_xact_lock(hashtextextended('recruitment:'||p_org::text,0));
 end if;
 if vid is not null then
  select * into v from inlist_v2_private.recruitment_vacancies t where t.org_id=p_org and t.id=vid;
  if not found then raise exception 'Vacancy outside company';end if;
 end if;
 if p_action='save_vacancy' then
  nm=trim(coalesce(p_data->>'title',''));dept=trim(coalesce(p_data->>'department',''));slots=(p_data->>'openings')::int;bid=nullif(p_data->>'branch_id','')::uuid;
  if length(nm) not between 2 and 100 or length(dept)>100 or slots is null or slots not between 1 and 1000 or st not in('open','closed','on_hold') then raise exception 'Enter valid vacancy details';end if;
  if bid is not null and not exists(select from public.inlist_v2_branches t where t.org_id=p_org and t.id=bid) then raise exception 'Branch outside company';end if;
  if vid is null then
   insert into inlist_v2_private.recruitment_vacancies(org_id,branch_id,title,department,openings,state) values(p_org,bid,nm,dept,slots,st) returning id into vid;
  else
   if p_data->>'version' is distinct from v.updated_at::text then raise exception 'Vacancy changed; reopen';end if;
   if slots<(select count(*) from inlist_v2_private.recruitment_candidates r where r.org_id=p_org and r.vacancy_id=vid and r.stage='joined') then raise exception 'Openings cannot be fewer than recorded joins';end if;
   update inlist_v2_private.recruitment_vacancies set branch_id=bid,title=nm,department=dept,openings=slots,state=st,updated_at=clock_timestamp() where org_id=p_org and id=vid;
  end if;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'recruitment_vacancy_save',vid,jsonb_build_object('state',st,'reason',reason_text));
  return jsonb_build_object('id',vid);
 end if;
 if vid is null then raise exception 'Choose vacancy';end if;
 if p_action='vacancy' then return jsonb_build_object('vacancy',to_jsonb(v),'version',v.updated_at::text,'branches',(select coalesce(jsonb_agg(jsonb_build_object('id',b.id,'name',b.name) order by b.name),'[]') from public.inlist_v2_branches b where b.org_id=p_org));end if;
 if p_action='candidates' then
  select coalesce(jsonb_agg(to_jsonb(x) order by x.id),'[]') into result from (
   select t.id,t.name,t.stage,t.interview_at,t.planned_joining,t.actual_joining
   from inlist_v2_private.recruitment_candidates t where t.org_id=p_org and t.vacancy_id=vid and t.id>cursor_id and (q='' or t.name ilike '%'||q||'%') and (st='all' or t.stage=st) order by t.id limit 50)x;
  return jsonb_build_object('rows',result);
 end if;
 if cid is not null then
  select * into c from inlist_v2_private.recruitment_candidates t where t.org_id=p_org and t.vacancy_id=vid and t.id=cid;
  if not found then raise exception 'Candidate outside vacancy';end if;
 end if;
 if p_action='candidate' and cid is not null then return jsonb_build_object('candidate',to_jsonb(c),'version',c.updated_at::text);end if;
 if p_action='redact_candidate' then
  if cid is null or p_data->'confirmed' is distinct from 'true'::jsonb or p_data->>'version' is distinct from c.updated_at::text then raise exception 'Review and confirm current candidate';end if;
  update inlist_v2_private.recruitment_candidates set name='Redacted candidate',contact='',notes='',updated_at=clock_timestamp() where id=cid and org_id=p_org;
 elsif p_action='save_candidate' then
  nm=trim(coalesce(p_data->>'name',''));contact_text=trim(coalesce(p_data->>'contact',''));note_text=trim(coalesce(p_data->>'notes',''));
  int_at=nullif(p_data->>'interview_at','')::timestamptz;plan_date=nullif(p_data->>'planned_joining','')::date;join_date=nullif(p_data->>'actual_joining','')::date;
  if length(nm) not between 2 and 100 or length(contact_text)>100 or length(note_text)>1000 or st not in('applied','shortlisted','interview','selected','rejected','withdrawn','joined') then raise exception 'Invalid candidate details';end if;
  if (st='interview' and int_at is null) or (st='joined' and (join_date is null or join_date>td)) or (st<>'joined' and join_date is not null) then raise exception 'Enter valid date for selected stage';end if;
  if st='joined' and (select count(*) from inlist_v2_private.recruitment_candidates t where t.org_id=p_org and t.vacancy_id=vid and t.stage='joined' and t.id is distinct from cid)>=v.openings then raise exception 'No remaining openings';end if;
  if cid is null then
   if v.state<>'open' then raise exception 'Only an open vacancy accepts new candidates';end if;
   insert into inlist_v2_private.recruitment_candidates(org_id,vacancy_id,name,contact,stage,interview_at,planned_joining,actual_joining,notes) values(p_org,vid,nm,contact_text,st,int_at,plan_date,join_date,note_text) returning id into cid;
  else
   if p_data->>'version' is distinct from c.updated_at::text then raise exception 'Candidate changed; reopen';end if;
   update inlist_v2_private.recruitment_candidates set name=nm,contact=contact_text,stage=st,interview_at=int_at,planned_joining=plan_date,actual_joining=join_date,notes=note_text,updated_at=clock_timestamp() where id=cid and org_id=p_org;
  end if;
 else raise exception 'Unknown recruitment action';end if;
 -- Never put candidate identity, contact, or interview notes into audit.
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'recruitment_'||p_action,cid,jsonb_build_object('vacancy_id',vid,'state',st,'reason',reason_text));
 return jsonb_build_object('id',cid);
end $$;
revoke all on function public.inlist_v2_recruitment(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_recruitment(uuid,text,jsonb) to authenticated;
