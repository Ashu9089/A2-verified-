-- Opt-in public vacancy page. Only explicitly published job fields leave the database.
-- Applicant records and CVs remain private; public applicants never get Auth accounts.
create table inlist_v2_private.careers_publications(
 org_id uuid not null, vacancy_id uuid primary key, token text unique,
 published boolean not null default false, description text not null default '' check(length(description)<=3000),
 qualification text not null default '' check(length(qualification)<=500),
 last_date date, updated_at timestamptz not null default clock_timestamp(),
 foreign key(org_id,vacancy_id) references inlist_v2_private.recruitment_vacancies(org_id,id) on delete cascade,
 check((published and token is not null and token ~ '^[a-f0-9]{16}$' and last_date is not null) or (not published and token is null))
);
create table inlist_v2_private.careers_applications(
 candidate_id uuid primary key references inlist_v2_private.recruitment_candidates(id) on delete cascade,
 org_id uuid not null,vacancy_id uuid not null,email text not null,phone text not null,
 qualification text not null check(length(qualification)<=500),
 cv_b64 text check(cv_b64 is null or length(cv_b64)<=699052),
 consent_at timestamptz not null default now(),
 foreign key(org_id,vacancy_id) references inlist_v2_private.recruitment_vacancies(org_id,id) on delete cascade,
 unique(vacancy_id,email)
);
alter table inlist_v2_private.careers_publications enable row level security;
alter table inlist_v2_private.careers_applications enable row level security;
revoke all on inlist_v2_private.careers_publications,inlist_v2_private.careers_applications from public,anon,authenticated;
create index careers_apply_count_idx on inlist_v2_private.careers_applications(consent_at);
create index careers_apply_company_idx on inlist_v2_private.careers_applications(org_id,consent_at);
create index careers_apply_vacancy_idx on inlist_v2_private.careers_applications(vacancy_id,consent_at);
-- Close/hold or switch company recruitment OFF revokes the old link.
create function inlist_v2_private.revoke_closed_careers() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.state<>'open' then update inlist_v2_private.careers_publications set published=false,token=null,updated_at=clock_timestamp() where vacancy_id=new.id and published;end if;
 return new;
end $$;
create trigger revoke_closed_careers after update of state on inlist_v2_private.recruitment_vacancies for each row execute function inlist_v2_private.revoke_closed_careers();
create function inlist_v2_private.revoke_disabled_careers() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if not new.recruitment then update inlist_v2_private.careers_publications set published=false,token=null,updated_at=clock_timestamp() where org_id=new.org_id and published;end if;
 return new;
end $$;
create trigger revoke_disabled_careers after update of recruitment on inlist_v2_private.hr_extension_permissions for each row execute function inlist_v2_private.revoke_disabled_careers();
create function inlist_v2_private.redact_careers_application() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.name='Redacted candidate' and new.contact='' and new.notes='' then delete from inlist_v2_private.careers_applications where candidate_id=new.id;end if;
 return new;
end $$;
create trigger redact_careers_application after update of name,contact,notes on inlist_v2_private.recruitment_candidates for each row execute function inlist_v2_private.redact_careers_application();
revoke all on function inlist_v2_private.revoke_closed_careers(),inlist_v2_private.revoke_disabled_careers(),inlist_v2_private.redact_careers_application() from public,anon,authenticated;
create function public.inlist_v2_careers_admin(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype;v inlist_v2_private.recruitment_vacancies%rowtype;
 p inlist_v2_private.careers_publications%rowtype;d inlist_v2_private.careers_applications%rowtype;
 master boolean;vid uuid;cid uuid;descr text;qual text;deadline date;why text;td date:=(now() at time zone 'Asia/Kolkata')::date;
begin
 if auth.uid() is null or inlist_v2_private.verified_email() is null then raise exception 'Verified sign in required';end if;
 master=coalesce(inlist_v2_private.is_verified_developer(),false) and coalesce((p_data->>'developer')::boolean,false);
 if not master then
  perform inlist_v2_private.assert_workspace_available(p_org);
  select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=inlist_v2_private.verified_email() and role='owner' and enabled and not suspended and staff_trashed_at is null;
  if not found or not inlist_v2_private.management_allowed(a,'employees') then raise exception 'Owner employee management required';end if;
 end if;
 if p_action in ('publish','unpublish','remove_cv') then
  perform pg_advisory_xact_lock(hashtextextended(p_org::text||':hr_extension_permissions',0));
  perform pg_advisory_xact_lock(hashtextextended('recruitment:'||p_org::text,0));
 end if;
 if not inlist_v2_private.hr_extension_enabled(p_org,'recruitment') then raise exception 'Recruitment disabled by Developer';end if;
 vid=nullif(p_data->>'vacancy_id','')::uuid;
 select * into v from inlist_v2_private.recruitment_vacancies where id=vid and org_id=p_org;
 if not found then raise exception 'Vacancy unavailable';end if;
 if p_action in ('application','cv','remove_cv') then
  cid=nullif(p_data->>'candidate_id','')::uuid;
  if not exists(select from inlist_v2_private.recruitment_candidates c where c.id=cid and c.vacancy_id=vid and c.org_id=p_org) then raise exception 'Candidate unavailable';end if;
  select * into d from inlist_v2_private.careers_applications where candidate_id=cid and vacancy_id=vid and org_id=p_org;
  if p_action='application' then return case when found then jsonb_build_object('source','public careers','email',d.email,'phone',d.phone,'qualification',d.qualification,'consent_at',d.consent_at,'has_cv',d.cv_b64 is not null) else jsonb_build_object('source','manual') end;end if;
  if not found then raise exception 'Application unavailable';end if;
  if p_action='cv' then return jsonb_build_object('cv_b64',d.cv_b64);end if;
  why=trim(coalesce(p_data->>'reason',''));if p_data->'confirmed' is distinct from 'true'::jsonb or length(why) not between 3 and 500 then raise exception 'Confirm CV removal and provide reason';end if;
  update inlist_v2_private.careers_applications set cv_b64=null where candidate_id=cid and org_id=p_org;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'careers:remove_cv',cid,jsonb_build_object('reason',why));
  return jsonb_build_object('ok',true);
 end if;
 select * into p from inlist_v2_private.careers_publications where org_id=p_org and vacancy_id=vid;
 if p_action='get' then
  return jsonb_build_object('title',v.title,'vacancy_state',v.state,'published',coalesce(p.published,false),'token',p.token,'description',coalesce(p.description,''),'qualification',coalesce(p.qualification,''),'last_date',p.last_date,'version',p.updated_at::text,'expired',p.last_date<td);
 end if;
 if p_action not in ('publish','unpublish') or p_action is null then raise exception 'Unknown careers action';end if;
 if p_data->'confirmed' is distinct from 'true'::jsonb or p_data->>'version' is distinct from p.updated_at::text then raise exception 'Confirm the current vacancy publication; reopen if changed';end if;
 why=trim(coalesce(p_data->>'reason',''));if length(why) not between 3 and 500 then raise exception 'Audit reason required';end if;
 if p_action='unpublish' then
  update inlist_v2_private.careers_publications set published=false,token=null,updated_at=clock_timestamp() where org_id=p_org and vacancy_id=vid;
 else
  if v.state<>'open' or (select count(*) from inlist_v2_private.recruitment_candidates c where c.vacancy_id=vid and c.org_id=p_org and c.stage='joined')>=v.openings then raise exception 'Open vacancy with remaining positions required';end if;
  descr=trim(coalesce(p_data->>'description',''));qual=trim(coalesce(p_data->>'qualification',''));deadline=nullif(p_data->>'last_date','')::date;
  if length(descr) not between 3 and 3000 or length(qual)>500 or deadline is null or deadline<td or deadline>td+180 then raise exception 'Enter public description and deadline within 180 days';end if;
  insert into inlist_v2_private.careers_publications(org_id,vacancy_id,published,token,description,qualification,last_date)
  values(p_org,vid,true,case when p.published and p.last_date>=td then p.token else substr(replace(gen_random_uuid()::text,'-',''),1,16) end,descr,qual,deadline)
  on conflict(vacancy_id) do update set published=true,token=excluded.token,description=excluded.description,qualification=excluded.qualification,last_date=excluded.last_date,updated_at=clock_timestamp();
 end if;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'careers:'||p_action,vid,jsonb_build_object('reason',why));
 return jsonb_build_object('ok',true);
end $$;
revoke all on function public.inlist_v2_careers_admin(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_careers_admin(uuid,text,jsonb) to authenticated;
-- This narrow anonymous RPC returns only deliberately public job fields, or a generic submission receipt.
create function public.inlist_v2_careers_public(p_token text,p_action text,p_data jsonb default '{}'::jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare p inlist_v2_private.careers_publications%rowtype;v inlist_v2_private.recruitment_vacancies%rowtype;
 o public.inlist_v2_organizations%rowtype;nm text;em text;ph text;qual text;cv text;raw bytea;cid uuid;
 td date:=(now() at time zone 'Asia/Kolkata')::date;since timestamptz:=td::timestamp at time zone 'Asia/Kolkata';
begin
 if p_token is null or p_token !~ '^[a-f0-9]{16}$' or p_action not in ('get','apply') or p_action is null then raise exception 'Vacancy unavailable';end if;
 select * into p from inlist_v2_private.careers_publications where token=p_token and published and last_date>=td;
 if not found then raise exception 'Vacancy unavailable';end if;
 if p_action='apply' then
  perform pg_advisory_xact_lock(hashtextextended(p.org_id::text||':hr_extension_permissions',0));
  perform pg_advisory_xact_lock(hashtextextended('recruitment:'||p.org_id::text,0));
  select * into p from inlist_v2_private.careers_publications where token=p_token and published and last_date>=td;
  if not found then raise exception 'Vacancy unavailable';end if;
 end if;
 if not inlist_v2_private.hr_extension_enabled(p.org_id,'recruitment') then raise exception 'Vacancy unavailable';end if;
 select * into v from inlist_v2_private.recruitment_vacancies where org_id=p.org_id and id=p.vacancy_id and state='open';
 if not found or (select count(*) from inlist_v2_private.recruitment_candidates c where c.vacancy_id=p.vacancy_id and c.org_id=p.org_id and c.stage='joined')>=v.openings then raise exception 'Vacancy unavailable';end if;
 select * into o from public.inlist_v2_organizations where id=p.org_id and active and archived_at is null and suspended_at is null;
 if not found then raise exception 'Vacancy unavailable';end if;
 if p_action='get' then
  return jsonb_build_object('company',o.name,'title',v.title,'department',v.department,'branch',(select name from public.inlist_v2_branches where id=v.branch_id and org_id=p.org_id),'openings',v.openings,'description',p.description,'qualification',p.qualification,'last_date',p.last_date);
 end if;
 if p_data->'consent' is distinct from 'true'::jsonb or length(coalesce(p_data->>'website',''))>0 then raise exception 'Application not accepted';end if;
 nm=trim(coalesce(p_data->>'name',''));em=lower(trim(coalesce(p_data->>'email','')));ph=trim(coalesce(p_data->>'phone',''));qual=trim(coalesce(p_data->>'qualification',''));cv=nullif(p_data->>'cv_b64','');
 if length(nm) not between 2 and 100 or length(em) not between 5 and 100 or em !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' or ph !~ '^[+]?[0-9 ()-]{7,20}$' or length(regexp_replace(ph,'[^0-9]','','g')) not between 7 and 15 or length(qual)>500 then raise exception 'Enter valid name, email, phone and qualification';end if;
 -- Same generic receipt for repeat submissions; never reveal whether an email is registered.
 if exists(select 1 from inlist_v2_private.careers_applications where vacancy_id=p.vacancy_id and email=em) then return jsonb_build_object('accepted',true);end if;
 if cv is not null then
  if length(cv)>699052 or length(cv)%4<>0 or cv !~ '^[A-Za-z0-9+/]+={0,2}$' then raise exception 'Upload PDF up to 512 KB';end if;
  raw=decode(cv,'base64');
  if octet_length(raw) not between 10 and 524288 or substring(raw from 1 for 5)<>convert_to('%PDF-','UTF8') then raise exception 'Upload valid PDF up to 512 KB';end if;
 end if;
 -- Bounded anonymous ingestion protects free database storage. No email/phone verification is implied.
 perform pg_advisory_xact_lock(hashtextextended('inlist-careers-intake-global',0));
 if (select count(*) from inlist_v2_private.careers_applications where consent_at>=since)>=200
  or (select count(*) from inlist_v2_private.careers_applications where org_id=p.org_id and consent_at>=since)>=80
  or (select count(*) from inlist_v2_private.careers_applications where vacancy_id=p.vacancy_id and consent_at>=now()-interval '1 hour')>=20
  or (cv is not null and (select coalesce(sum(length(cv_b64)),0) from inlist_v2_private.careers_applications where consent_at>=since)+length(cv)>13981040)
 then raise exception 'Application intake is busy; please try again later';end if;
 insert into inlist_v2_private.recruitment_candidates(org_id,vacancy_id,name,contact,stage,notes)
 values(p.org_id,p.vacancy_id,nm,em,'applied','Public Careers application (contact not verified)') returning id into cid;
 insert into inlist_v2_private.careers_applications(candidate_id,org_id,vacancy_id,email,phone,qualification,cv_b64)
 values(cid,p.org_id,p.vacancy_id,em,ph,qual,cv);
 return jsonb_build_object('accepted',true);
end $$;
revoke all on function public.inlist_v2_careers_public(text,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_careers_public(text,text,jsonb) to anon,authenticated;
