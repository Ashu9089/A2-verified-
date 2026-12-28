-- Confidential in-app feedback. Identity is readable only through the projections below.
-- Do not include this table in company backups or other company exports.
create table if not exists inlist_v2_private.employee_feedback (
 id uuid primary key default gen_random_uuid(),
 org_id uuid not null references public.inlist_v2_organizations(id) on delete cascade,
 member_id uuid not null references public.inlist_v2_members(id),
 anonymous boolean not null default true,
 category text not null check(category in ('complaint','suggestion','appreciation','other')),
 subject text not null check(length(subject) between 3 and 120),
 description text not null check(length(description) between 5 and 4000),
 status text not null default 'pending' check(status in ('pending','in_progress','resolved')),
 owner_response text check(owner_response is null or length(owner_response) between 1 and 4000),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
alter table inlist_v2_private.employee_feedback enable row level security;
revoke all on inlist_v2_private.employee_feedback from public,anon,authenticated;
create index if not exists inlist_employee_feedback_org_idx on inlist_v2_private.employee_feedback(org_id,created_at desc,id desc);
create index if not exists inlist_employee_feedback_member_idx on inlist_v2_private.employee_feedback(org_id,member_id,created_at desc,id desc);
create or replace function public.inlist_v2_employee_feedback(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype;o public.inlist_v2_organizations%rowtype;
 f inlist_v2_private.employee_feedback%rowtype;own boolean;fid uuid;cat text;sb text;body text;
 anon_mode boolean;stat text;page_no integer;result jsonb;counts jsonb;response text;
begin
 if auth.uid() is null or inlist_v2_private.verified_email() is null then raise exception 'Verified sign in required';end if;
 select * into o from public.inlist_v2_organizations where id=p_org and active and archived_at is null and suspended_at is null;
 if not found then raise exception 'Company unavailable';end if;
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=inlist_v2_private.verified_email() and enabled and not suspended and staff_trashed_at is null;
 if not found then raise exception 'Company access denied';end if;
 if p_action in ('create','respond') then perform pg_advisory_xact_lock(hashtextextended(p_org::text||':hr_extension_permissions',0));end if;
 if not coalesce(inlist_v2_private.hr_extension_enabled(p_org,'employee_feedback'),false) then raise exception 'Employee feedback is disabled';end if;
 own=a.role='owner';
 if p_action='list' then
  stat=coalesce(p_data->>'status','all');if stat not in ('all','pending','in_progress','resolved') then raise exception 'Invalid status filter';end if;
  page_no=coalesce(nullif(p_data->>'page','')::integer,1);if page_no not between 1 and 1000 then raise exception 'Invalid page';end if;
  -- No raw member identifiers, exact timestamps, or name/code of anonymous authors leave the RPC.
  select coalesce(jsonb_agg(to_jsonb(x) order by x.created_day desc,x.id desc),'[]') into result from (
   select z.id,z.category,z.subject,z.anonymous,z.status,(z.created_at at time zone 'Asia/Kolkata')::date created_day,
     (z.updated_at at time zone 'Asia/Kolkata')::date updated_day,
     case when z.anonymous then null else m.name end author_name,
     case when z.anonymous then null else m.employee_code end author_code
   from inlist_v2_private.employee_feedback z
   left join public.inlist_v2_members m on m.id=z.member_id and m.org_id=z.org_id AND NOT z.anonymous
   where z.org_id=p_org and (own or z.member_id=a.id) and (stat='all' or z.status=stat)
   order by (z.created_at at time zone 'Asia/Kolkata')::date desc,z.id desc limit 50 offset ((page_no-1)*50)
  ) x;
  select jsonb_build_object('pending',count(*) filter(where status='pending'),'in_progress',count(*) filter(where status='in_progress'),'resolved',count(*) filter(where status='resolved')) into counts
   from inlist_v2_private.employee_feedback where org_id=p_org and (own or member_id=a.id);
  return jsonb_build_object('rows',result,'counts',counts,'owner',own,'company',o.name);
 end if;
 if p_action='create' then
  if own then raise exception 'Employee feedback is for staff; owner can review';end if;
  cat=coalesce(p_data->>'category','');sb=trim(coalesce(p_data->>'subject',''));body=trim(coalesce(p_data->>'description',''));
  if cat not in ('complaint','suggestion','appreciation','other') or length(sb) not between 3 and 120 or length(body) not between 5 and 4000 then raise exception 'Enter valid category, subject and message';end if;
  if jsonb_typeof(p_data->'anonymous') is distinct from 'boolean' or p_data->'confirmed' is distinct from 'true'::jsonb then raise exception 'Confirm privacy choice first';end if;
  anon_mode=(p_data->>'anonymous')::boolean;
  perform pg_advisory_xact_lock(hashtextextended(p_org::text||':'||a.id::text||':feedback',0));
  if (select count(*) from inlist_v2_private.employee_feedback where org_id=p_org and member_id=a.id and created_at>=now()-interval '24 hours')>=10 then raise exception 'Maximum 10 new feedback reports per day';end if;
  insert into inlist_v2_private.employee_feedback(org_id,member_id,anonymous,category,subject,description)
  values(p_org,a.id,anon_mode,cat,sb,body) returning id into fid;
  return jsonb_build_object('ok',true,'id',fid);
 end if;
 if p_action not in ('get','respond') or p_action is null then raise exception 'Unknown feedback action';end if;
 fid=nullif(p_data->>'id','')::uuid;
 if p_action='get' then
  select * into f from inlist_v2_private.employee_feedback where org_id=p_org and id=fid and (own or member_id=a.id);
  if not found then raise exception 'Feedback unavailable';end if;
  select jsonb_build_object('id',z.id,'category',z.category,'subject',z.subject,'description',z.description,'anonymous',z.anonymous,'status',z.status,
    'owner_response',z.owner_response,'created_day',(z.created_at at time zone 'Asia/Kolkata')::date,'updated_day',(z.updated_at at time zone 'Asia/Kolkata')::date,
    'author_name',case when z.anonymous then null else m.name end,'author_code',case when z.anonymous then null else m.employee_code end)
    into result from inlist_v2_private.employee_feedback z left join public.inlist_v2_members m on m.id=z.member_id and m.org_id=z.org_id and not z.anonymous
    where z.org_id=p_org and z.id=fid;
  return jsonb_build_object('feedback',result,'owner',own);
 end if;
 if not own then raise exception 'Company owner required';end if;
 stat=coalesce(p_data->>'status','');response=trim(coalesce(p_data->>'response',''));
 if stat not in ('pending','in_progress','resolved') or length(response) not between 1 and 4000 then raise exception 'Select valid status and enter a response';end if;
 update inlist_v2_private.employee_feedback set status=stat,owner_response=response,updated_at=now() where org_id=p_org and id=fid;
 if not found then raise exception 'Feedback unavailable';end if;
 return jsonb_build_object('ok',true,'status',stat);
end $$;
revoke all on function public.inlist_v2_employee_feedback(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_employee_feedback(uuid,text,jsonb) to authenticated;
