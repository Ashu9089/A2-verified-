-- IN-LIST face verification PILOT ONLY. This schema never writes attendance or payroll.
-- Do not apply to production until the separate verifier, consent UX and pilot are approved.
begin;
create table inlist_v2_private.face_pilot_company(
 org_id uuid primary key references public.inlist_v2_organizations(id) on delete cascade,
 all_staff boolean not null default false, owner_enrollment boolean not null default false,
 service_ready boolean not null default false, pilot_until timestamptz,
 check (not service_ready or pilot_until is not null)
);
create table inlist_v2_private.face_pilot_override(
 org_id uuid not null references public.inlist_v2_organizations(id) on delete cascade,
 member_id uuid not null references public.inlist_v2_members(id) on delete cascade,
 enabled boolean not null, primary key(org_id,member_id)
);
create table inlist_v2_private.face_pilot_delegates(
 org_id uuid not null references public.inlist_v2_organizations(id) on delete cascade,
 member_id uuid not null references public.inlist_v2_members(id) on delete cascade,
 primary key(org_id,member_id)
);
create table inlist_v2_private.face_pilot_consent(
 org_id uuid not null references public.inlist_v2_organizations(id) on delete cascade,
 member_id uuid not null references public.inlist_v2_members(id) on delete cascade,
 accepted_at timestamptz not null default now(), primary key(org_id,member_id)
);
create table inlist_v2_private.face_pilot_template(
 org_id uuid not null references public.inlist_v2_organizations(id) on delete cascade,
 member_id uuid not null references public.inlist_v2_members(id) on delete cascade,
 ciphertext text not null check(length(ciphertext) between 100 and 4000),
 model_version text not null, enrolled_by uuid not null references public.inlist_v2_members(id) on delete cascade,
 enrolled_at timestamptz not null default now(), primary key(org_id,member_id)
);
create table inlist_v2_private.face_pilot_attempt(
 id uuid primary key default gen_random_uuid(), org_id uuid not null references public.inlist_v2_organizations(id) on delete cascade,
 actor uuid not null references public.inlist_v2_members(id) on delete cascade,
 target uuid not null references public.inlist_v2_members(id) on delete cascade,
 auth_user uuid not null, operation text not null check(operation in('enroll','verify')),
 challenge text not null check(challenge in('left-right','right-left')),
 status text not null default 'issued' check(status in('issued','claimed','passed','rejected')),
 issued_at timestamptz not null default clock_timestamp(), expires_at timestamptz not null,
 finished_at timestamptz
);
create index face_pilot_attempt_actor_time on inlist_v2_private.face_pilot_attempt(actor,issued_at desc);
do $$declare t text;begin foreach t in array array['face_pilot_company','face_pilot_override','face_pilot_delegates','face_pilot_consent','face_pilot_template','face_pilot_attempt'] loop
 execute format('alter table inlist_v2_private.%I enable row level security',t);
 execute format('revoke all on inlist_v2_private.%I from public,anon,authenticated,service_role',t);
end loop;end$$;

create function inlist_v2_private.face_pilot_active(a public.inlist_v2_members) returns boolean language sql stable set search_path='' as $$
 select coalesce(a.enabled and not a.suspended and a.staff_trashed_at is null and
 not ('attendance'=any(a.developer_blocked_features)) and exists(
 select 1 from public.inlist_v2_organizations o where o.id=a.org_id and o.active and o.archived_at is null and o.suspended_at is null and 'attendance'=any(o.features)),false)
$$;
create function inlist_v2_private.face_pilot_allowed(a public.inlist_v2_members) returns boolean language sql stable set search_path='' as $$
 select coalesce(inlist_v2_private.face_pilot_active(a) and a.role<>'owner' and coalesce(
 (select x.enabled from inlist_v2_private.face_pilot_override x where x.org_id=a.org_id and x.member_id=a.id),
 (select o.all_staff from inlist_v2_private.face_pilot_company o where o.org_id=a.org_id),false),false)
$$;
create function inlist_v2_private.face_pilot_enroller(a public.inlist_v2_members) returns boolean language sql stable set search_path='' as $$
 select coalesce(inlist_v2_private.face_pilot_active(a) and
 exists(select 1 from inlist_v2_private.face_pilot_company p where p.org_id=a.org_id and p.owner_enrollment) and
 (a.role='owner' or (a.role in('admin','hr','incharge') and exists(
 select 1 from inlist_v2_private.face_pilot_delegates d where d.org_id=a.org_id and d.member_id=a.id))),false)
$$;
create function inlist_v2_private.face_pilot_scope(a public.inlist_v2_members,b public.inlist_v2_members) returns boolean language sql stable set search_path='' as $$
 select coalesce(a.org_id=b.org_id and a.id<>b.id and inlist_v2_private.face_pilot_enroller(a)
 and inlist_v2_private.face_pilot_allowed(b) and (a.role='owner' or
 (b.role not in('owner','admin','hr') and ((a.role in('admin','hr') and a.branch_id is not null and a.branch_id=b.branch_id) or (a.role='incharge' and b.manager_id=a.id)))),false)
$$;
create function inlist_v2_private.face_pilot_status(a public.inlist_v2_members) returns jsonb language sql stable set search_path='' as $$
 select jsonb_build_object('allowed',inlist_v2_private.face_pilot_allowed(a),'enroller',inlist_v2_private.face_pilot_enroller(a),
 'owner_delegation',a.role='owner' and inlist_v2_private.face_pilot_enroller(a),
 'ready',coalesce((select p.service_ready and p.pilot_until>now() from inlist_v2_private.face_pilot_company p where p.org_id=a.org_id),false),
 'consented',exists(select 1 from inlist_v2_private.face_pilot_consent c where c.org_id=a.org_id and c.member_id=a.id),
 'enrolled',exists(select 1 from inlist_v2_private.face_pilot_template t where t.org_id=a.org_id and t.member_id=a.id))
$$;
revoke all on function inlist_v2_private.face_pilot_active(public.inlist_v2_members),inlist_v2_private.face_pilot_allowed(public.inlist_v2_members),
 inlist_v2_private.face_pilot_enroller(public.inlist_v2_members),inlist_v2_private.face_pilot_scope(public.inlist_v2_members,public.inlist_v2_members),
 inlist_v2_private.face_pilot_status(public.inlist_v2_members) from public,anon,authenticated,service_role;

create function public.inlist_v2_face_pilot(p_org uuid,p_action text,p_data jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype;b public.inlist_v2_members%rowtype;branch public.inlist_v2_branches%rowtype;
 master boolean;mid uuid;mode text;reason text;q text;after_code text;op text;lat double precision;lng double precision;acc double precision;dist double precision;attempt uuid;challenge text;
begin
 if auth.uid() is null or inlist_v2_private.verified_email() is null then raise exception 'Verified sign in required';end if;
 master=coalesce(inlist_v2_private.is_verified_developer(),false);
 if p_action='delete_template' then
  mid=(p_data->>'member_id')::uuid;reason=trim(coalesce(p_data->>'reason',''));
  if length(reason) not between 3 and 500 then raise exception 'Audit reason required';end if;
  if not master and not exists(select from public.inlist_v2_members m where m.org_id=p_org and m.auth_id=auth.uid() and m.email=inlist_v2_private.verified_email() and m.role='owner' and inlist_v2_private.face_pilot_active(m)) then raise exception 'Owner or Master Developer required';end if;
  if not exists(select from public.inlist_v2_members where org_id=p_org and id=mid) then raise exception 'Employee unavailable';end if;
  perform pg_advisory_xact_lock(hashtextextended('face-template:'||mid::text,0));
  delete from inlist_v2_private.face_pilot_consent where org_id=p_org and member_id=mid;
  delete from inlist_v2_private.face_pilot_template where org_id=p_org and member_id=mid;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'face_pilot_template_removed',mid,jsonb_build_object('reason',reason));
  return jsonb_build_object('ok',true);
 end if;
 if p_action in('master_status','master_list','master_all','master_staff','master_owner') then
  if not master then raise exception 'Master Developer required';end if;
  if not exists(select 1 from public.inlist_v2_organizations where id=p_org and archived_at is null) then raise exception 'Company unavailable';end if;
  if p_action='master_status' then return coalesce((select to_jsonb(x)-'org_id'||jsonb_build_object('service_ready',x.service_ready and x.pilot_until>clock_timestamp()) from inlist_v2_private.face_pilot_company x where org_id=p_org),jsonb_build_object('all_staff',false,'owner_enrollment',false,'service_ready',false));end if;
  if p_action='master_list' then
   q=lower(left(trim(coalesce(p_data->>'q','')),100));after_code=coalesce(p_data->>'after','');
   return (select jsonb_build_object('rows',coalesce(jsonb_agg(to_jsonb(r) order by r.employee_code),'[]'::jsonb),'next',case when count(*)=50 then max(r.employee_code) end) from
   (select m.id,m.employee_code,m.name,m.department,m.role,m.enabled,inlist_v2_private.face_pilot_allowed(m) allowed,x.enabled override,exists(select from inlist_v2_private.face_pilot_template t where t.org_id=p_org and t.member_id=m.id) enrolled
    from public.inlist_v2_members m left join inlist_v2_private.face_pilot_override x on x.org_id=m.org_id and x.member_id=m.id
    where m.org_id=p_org and m.role<>'owner' and m.staff_trashed_at is null and m.employee_code>after_code and (q='' or strpos(lower(m.employee_code||' '||m.name),q)>0)
    order by m.employee_code limit 50) r);
  end if;
  reason=trim(coalesce(p_data->>'reason',''));if length(reason) not between 3 and 500 then raise exception 'Audit reason required';end if;
  perform 1 from public.inlist_v2_organizations where id=p_org for update;
  insert into inlist_v2_private.face_pilot_company(org_id) values(p_org) on conflict do nothing;
  if p_action='master_all' or p_action='master_owner' then
   if jsonb_typeof(p_data->'enabled') is distinct from 'boolean' then raise exception 'Choose ON or OFF';end if;
   if p_action='master_all' then
    update inlist_v2_private.face_pilot_company set all_staff=(p_data->>'enabled')::boolean where org_id=p_org;
    delete from inlist_v2_private.face_pilot_override where org_id=p_org;
   else
    update inlist_v2_private.face_pilot_company set owner_enrollment=(p_data->>'enabled')::boolean where org_id=p_org;
    if not (p_data->>'enabled')::boolean then delete from inlist_v2_private.face_pilot_delegates where org_id=p_org;end if;
   end if;
   insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'face_pilot_policy',p_org,jsonb_build_object('action',p_action,'enabled',p_data->'enabled','reason',reason));
  else
   mid=(p_data->>'member_id')::uuid;mode=p_data->>'mode';
   if mode is null or mode not in('allow','deny','inherit') then raise exception 'Choose Allow, Deny or Inherit';end if;
   if not exists(select 1 from public.inlist_v2_members where id=mid and org_id=p_org and role<>'owner' and staff_trashed_at is null) then raise exception 'Staff unavailable';end if;
   if mode='inherit' then delete from inlist_v2_private.face_pilot_override where org_id=p_org and member_id=mid;
   else insert into inlist_v2_private.face_pilot_override(org_id,member_id,enabled) values(p_org,mid,mode='allow') on conflict(org_id,member_id) do update set enabled=excluded.enabled;end if;
   insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'face_pilot_permission',mid,jsonb_build_object('mode',mode,'reason',reason));
  end if;
  return jsonb_build_object('ok',true);
 end if;
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=inlist_v2_private.verified_email();
 if not found or not inlist_v2_private.face_pilot_active(a) then raise exception 'Company access denied';end if;
 if p_action not in('revoke','status') then perform inlist_v2_private.assert_workspace_available(p_org);end if;
 if p_action='status' then return inlist_v2_private.face_pilot_status(a);end if;
 if p_action='revoke' then
  perform pg_advisory_xact_lock(hashtextextended('face-template:'||a.id::text,0));
  delete from inlist_v2_private.face_pilot_consent where org_id=p_org and member_id=a.id;
  delete from inlist_v2_private.face_pilot_template where org_id=p_org and member_id=a.id;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'face_pilot_consent_revoked',a.id,'{}');
  return jsonb_build_object('ok',true);
 end if;
 if p_action='consent' then
  if not inlist_v2_private.face_pilot_allowed(a) or (p_data->'accepted') is distinct from 'true'::jsonb or p_data->>'notice_version' is distinct from 'pilot-1' then raise exception 'Explicit staff consent required';end if;
  insert into inlist_v2_private.face_pilot_consent(org_id,member_id) values(p_org,a.id) on conflict do nothing;
  return jsonb_build_object('ok',true);
 end if;
 if p_action='enrollment_list' then
  if not inlist_v2_private.face_pilot_enroller(a) then raise exception 'Enrollment permission required';end if;
  q=lower(left(trim(coalesce(p_data->>'q','')),100));after_code=coalesce(p_data->>'after','');
  return (select jsonb_build_object('rows',coalesce(jsonb_agg(to_jsonb(r) order by r.employee_code),'[]'::jsonb),'next',case when count(*)=50 then max(r.employee_code) end) from
   (select m.id,m.employee_code,m.name,m.role,m.department,
    inlist_v2_private.face_pilot_scope(a,m) may_enroll,
    exists(select 1 from inlist_v2_private.face_pilot_consent c where c.org_id=p_org and c.member_id=m.id) consented,
    exists(select 1 from inlist_v2_private.face_pilot_template t where t.org_id=p_org and t.member_id=m.id) enrolled,
    (a.role='owner' and m.role in('admin','hr','incharge')) may_delegate,
    exists(select 1 from inlist_v2_private.face_pilot_delegates d where d.org_id=p_org and d.member_id=m.id) delegated
    from public.inlist_v2_members m where m.org_id=p_org and m.id<>a.id and m.employee_code>after_code and
    (inlist_v2_private.face_pilot_scope(a,m) or (a.role='owner' and (inlist_v2_private.face_pilot_active(m) and m.role in('admin','hr','incharge') or exists(select from inlist_v2_private.face_pilot_template t where t.org_id=p_org and t.member_id=m.id)))) and (q='' or strpos(lower(m.employee_code||' '||m.name),q)>0)
    order by m.employee_code limit 50)r);
 end if;
 if p_action='delegate' then
  perform 1 from public.inlist_v2_organizations where id=p_org for update;
  if a.role<>'owner' or not inlist_v2_private.face_pilot_enroller(a) then raise exception 'Owner permission required';end if;
  mid=(p_data->>'member_id')::uuid;
  if jsonb_typeof(p_data->'enabled') is distinct from 'boolean' or not exists(select 1 from public.inlist_v2_members m where id=mid and org_id=p_org and role in('admin','hr','incharge') and inlist_v2_private.face_pilot_active(m)) then raise exception 'Choose an active delegated manager';end if;
  if (p_data->>'enabled')::boolean then insert into inlist_v2_private.face_pilot_delegates values(p_org,mid) on conflict do nothing;
  else delete from inlist_v2_private.face_pilot_delegates where org_id=p_org and member_id=mid;end if;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'face_pilot_delegate',mid,jsonb_build_object('enabled',p_data->'enabled'));
  return jsonb_build_object('ok',true);
 end if;
 if p_action<>'begin' or p_action is null then raise exception 'Unknown action';end if;
 if not exists(select from inlist_v2_private.face_pilot_company p where p.org_id=p_org and p.service_ready and p.pilot_until>clock_timestamp()) then raise exception 'Pilot verifier is not ready';end if;
 op=p_data->>'operation';if op is null or op not in('enroll','verify') then raise exception 'Invalid operation';end if;
 mid=case when op='verify' then a.id else (p_data->>'member_id')::uuid end;
 select * into b from public.inlist_v2_members where id=mid and org_id=p_org;
 if not found or not inlist_v2_private.face_pilot_allowed(b) or (op='enroll' and not inlist_v2_private.face_pilot_scope(a,b)) then raise exception 'Face pilot permission denied';end if;
 if not exists(select 1 from inlist_v2_private.face_pilot_consent where org_id=p_org and member_id=b.id) then raise exception 'The staff member must consent first';end if;
 if op='verify' then
  if not exists(select 1 from inlist_v2_private.face_pilot_template where org_id=p_org and member_id=b.id) then raise exception 'Supervised enrollment required';end if;
  select * into branch from public.inlist_v2_branches where org_id=p_org and id=b.branch_id;
  if not found or branch.lat is null or branch.lng is null or branch.radius_m is null or (p_data->'location_consent') is distinct from 'true'::jsonb then raise exception 'Branch and location permission required';end if;
  lat=(p_data->>'lat')::double precision;lng=(p_data->>'lng')::double precision;acc=(p_data->>'accuracy')::double precision;
  if lat is null or lng is null or acc is null or lat not between -90 and 90 or lng not between -180 and 180 or acc not between 0 and 100 then raise exception 'Precise location unavailable';end if;
  dist=6371000*2*asin(sqrt(least(1.0,power(sin(radians(lat-branch.lat)/2),2)+cos(radians(branch.lat))*cos(radians(lat))*power(sin(radians(lng-branch.lng)/2),2))));
  if dist>branch.radius_m then raise exception 'Outside authorized branch radius';end if;
 elsif exists(select 1 from inlist_v2_private.face_pilot_template where org_id=p_org and member_id=b.id) then raise exception 'Existing enrollment: staff must revoke before supervised re-enrollment';
 end if;
 perform pg_advisory_xact_lock(hashtextextended(a.id::text,0));
 if (select count(*) from inlist_v2_private.face_pilot_attempt x where x.actor=a.id and x.issued_at>now()-interval '5 minutes')>=4 then raise exception 'Too many scans, wait five minutes';end if;
 challenge=case when random()<.5 then 'left-right' else 'right-left' end;
 insert into inlist_v2_private.face_pilot_attempt(org_id,actor,target,auth_user,operation,challenge,expires_at) values(p_org,a.id,b.id,auth.uid(),op,challenge,clock_timestamp()+interval '90 seconds') returning id into attempt;
 return jsonb_build_object('attempt_id',attempt,'challenge',challenge,'pilot_only',true);
end$$;
revoke all on function public.inlist_v2_face_pilot(uuid,text,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.inlist_v2_face_pilot(uuid,text,jsonb) to authenticated;

-- This narrow endpoint is called only by the user's private model server using a
-- server-side role key, after it validates the person's actual Supabase access JWT.
create function public.inlist_v2_face_pilot_service(p_action text,p_attempt uuid,p_user uuid,p_data jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare x inlist_v2_private.face_pilot_attempt%rowtype;a public.inlist_v2_members%rowtype;b public.inlist_v2_members%rowtype;cipher text;passed boolean;
begin
 select * into x from inlist_v2_private.face_pilot_attempt where id=p_attempt and auth_user=p_user;
 if not found then raise exception 'Scan session expired';end if;
 perform 1 from public.inlist_v2_organizations where id=x.org_id for share;
 select * into x from inlist_v2_private.face_pilot_attempt where id=p_attempt and auth_user=p_user for update;
 if not found or x.expires_at<clock_timestamp() then raise exception 'Scan session expired';end if;
 select * into a from public.inlist_v2_members where id=x.actor and org_id=x.org_id and auth_id=p_user for share;
 select * into b from public.inlist_v2_members where id=x.target and org_id=x.org_id for share;
 perform pg_advisory_xact_lock(hashtextextended('face-template:'||x.target::text,0));
 if inlist_v2_private.current_maintenance(x.org_id) is not null or not inlist_v2_private.face_pilot_active(a) or not inlist_v2_private.face_pilot_allowed(b) or
 (x.operation='verify' and a.id<>b.id) or (x.operation='enroll' and not inlist_v2_private.face_pilot_scope(a,b))
 or not exists(select from inlist_v2_private.face_pilot_consent where org_id=x.org_id and member_id=b.id)
 or not exists(select from inlist_v2_private.face_pilot_company where org_id=x.org_id and service_ready and pilot_until>clock_timestamp()) then raise exception 'Scan permission revoked';end if;
 if p_action='claim' then
  if x.status<>'issued' then raise exception 'Scan session already used';end if;
  if x.operation='verify' then select ciphertext into cipher from inlist_v2_private.face_pilot_template where org_id=x.org_id and member_id=b.id;if not found then raise exception 'Enrollment unavailable';end if;end if;
  update inlist_v2_private.face_pilot_attempt set status='claimed' where id=x.id;
  return jsonb_build_object('org_id',x.org_id,'member_id',x.target,'operation',x.operation,'challenge',x.challenge,'ciphertext',cipher);
 end if;
 if p_action is distinct from 'finish' or x.status<>'claimed' then raise exception 'Scan session already used';end if;
 passed=coalesce((p_data->'passed')='true'::jsonb,false);
 if passed and x.operation='enroll' then
  if p_data->>'model_version' is distinct from 'yunet-2023mar/sface-2021dec/anti-spoof-mn3' then raise exception 'Unrecognized model';end if;
  cipher=p_data->>'ciphertext';
  if cipher is null or length(cipher) not between 100 and 4000 then raise exception 'Encrypted template required';end if;
  insert into inlist_v2_private.face_pilot_template(org_id,member_id,ciphertext,model_version,enrolled_by) values(x.org_id,b.id,cipher,p_data->>'model_version',a.id);
 end if;
 update inlist_v2_private.face_pilot_attempt set status=case when passed then 'passed' else 'rejected' end,finished_at=clock_timestamp() where id=x.id;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(x.org_id,p_user,'face_pilot_result',b.id,jsonb_build_object('operation',x.operation,'passed',passed,'pilot_only',true));
 return jsonb_build_object('ok',passed,'pilot_only',true,'attendance_recorded',false);
end$$;
revoke all on function public.inlist_v2_face_pilot_service(text,uuid,uuid,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.inlist_v2_face_pilot_service(text,uuid,uuid,jsonb) to service_role;
create function public.inlist_v2_face_pilot_purge_expired() returns jsonb
language plpgsql security definer set search_path='' as $$
declare p record;n integer:=0;t integer:=0;
begin
 for p in select org_id from inlist_v2_private.face_pilot_company where pilot_until<=clock_timestamp() and service_ready for update loop
  update inlist_v2_private.face_pilot_company set service_ready=false where org_id=p.org_id;
  delete from inlist_v2_private.face_pilot_template where org_id=p.org_id;get diagnostics t=row_count;n=n+t;
  delete from inlist_v2_private.face_pilot_consent where org_id=p.org_id;
  delete from inlist_v2_private.face_pilot_attempt where org_id=p.org_id;
 end loop;
 return jsonb_build_object('deleted_templates',n);
end$$;
revoke all on function public.inlist_v2_face_pilot_purge_expired() from public,anon,authenticated,service_role;
grant execute on function public.inlist_v2_face_pilot_purge_expired() to service_role;
-- Relay secrets can alternatively be provisioned in Supabase Vault by an
-- authorized operator. Only the Edge relay service role can retrieve them.
create function public.inlist_v2_face_pilot_relay_config() returns jsonb
language sql stable security definer set search_path='' as $$
 select jsonb_build_object('url',(select decrypted_secret from vault.decrypted_secrets where name='inlist_face_pilot_url' limit 1),
 'secret',(select decrypted_secret from vault.decrypted_secrets where name='inlist_face_pilot_relay_secret' limit 1))
$$;
revoke all on function public.inlist_v2_face_pilot_relay_config() from public,anon,authenticated,service_role;
grant execute on function public.inlist_v2_face_pilot_relay_config() to service_role;
-- No RPC enables service_ready. An operator enables a single approved pilot company
-- only after configuring the actual verifier and obtaining consenting pilot participants.
-- Add only the current member's boolean status to snapshots. No image or
-- encrypted template is ever returned to the browser.
do $patch$
declare src text;modified text;
begin
 src=pg_get_functiondef('public.inlist_v2_snapshot(uuid)'::regprocedure);
 modified=replace(src,$old$'punch_permissions',inlist_v2_private.current_punch_permissions(p_org),$old$,$new$'punch_permissions',inlist_v2_private.current_punch_permissions(p_org),'face_pilot',inlist_v2_private.face_pilot_status(a),$new$);
 if modified=src then raise exception 'Expected snapshot guard not found';end if;execute modified;
end $patch$;
commit;
