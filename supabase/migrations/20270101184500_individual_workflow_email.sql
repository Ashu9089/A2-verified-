-- V106: preserve the existing company default while allowing explicit
-- per-recipient workflow email overrides. Auth/OTP and in-app notices are unchanged.
alter table public.inlist_v2_members add column developer_workflow_email_override boolean;
comment on column public.inlist_v2_members.developer_workflow_email_override is
 'NULL inherits the company workflow email default; true/false explicitly allow/deny this recipient. Developer-only.';

create or replace function inlist_v2_private.guard_workflow_email_override()
returns trigger language plpgsql set search_path='' as $$
begin
 if tg_op='INSERT' then
  if new.developer_workflow_email_override is null then return new;end if;
 elsif new.developer_workflow_email_override is not distinct from old.developer_workflow_email_override
       and (new.org_id=old.org_id or new.developer_workflow_email_override is null) then
  return new;
 elsif new.org_id is distinct from old.org_id and not coalesce(inlist_v2_private.regional_can(old.org_id,'workflow_email'),false) then
  raise exception 'Developer workflow email permission required' using errcode='42501';
 end if;
 if not coalesce(inlist_v2_private.regional_can(new.org_id,'workflow_email'),false) then
  raise exception 'Developer workflow email permission required' using errcode='42501';
 end if;
 return new;
end $$;
revoke all on function inlist_v2_private.guard_workflow_email_override() from public,anon,authenticated;
create trigger inlist_v2_workflow_email_override_guard
 before insert or update on public.inlist_v2_members
 for each row execute function inlist_v2_private.guard_workflow_email_override();

create or replace function inlist_v2_private.workflow_email_effective(p_org uuid,p_member uuid)
returns boolean language sql stable set search_path='' as $$
 select coalesce((select coalesce(m.developer_workflow_email_override,o.developer_workflow_email_enabled)
   from public.inlist_v2_organizations o join public.inlist_v2_members m on m.org_id=o.id
   where o.id=p_org and m.id=p_member and m.staff_trashed_at is null),false)
$$;
revoke all on function inlist_v2_private.workflow_email_effective(uuid,uuid) from public,anon,authenticated;

create or replace function public.inlist_v2_workflow_email(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare o public.inlist_v2_organizations%rowtype; m public.inlist_v2_members%rowtype;
 en boolean; why text; stopped integer:=0; cleared integer:=0;
 mid uuid; mode text; before_mode text; search_q text; after_code text; page jsonb; next_code text;
begin
 if not coalesce(inlist_v2_private.regional_can(p_org,'workflow_email'),false) then
  raise exception 'Developer workflow email permission required' using errcode='42501';end if;
 if p_action is null or p_action not in ('get','set','staff_list','staff_set') then
  raise exception 'Unknown workflow email action';end if;
 if p_action in ('get','staff_list') then
  select * into o from public.inlist_v2_organizations where id=p_org;
  if not found then raise exception 'Company not found';end if;
  if p_action='get' then
   return jsonb_build_object('enabled',o.developer_workflow_email_enabled,'company',o.name,'code',o.code,
     'overrides',(select count(*) from public.inlist_v2_members x where x.org_id=p_org and x.staff_trashed_at is null and x.developer_workflow_email_override is not null));
  end if;
  search_q=lower(left(trim(coalesce(p_data->>'q','')),100));
  after_code=left(coalesce(p_data->>'after',''),60);
  with found_rows as (
   select x.* from public.inlist_v2_members x where x.org_id=p_org and x.staff_trashed_at is null
    and (after_code='' or x.employee_code>after_code)
    and (search_q='' or strpos(lower(x.employee_code),search_q)>0 or strpos(lower(x.name),search_q)>0)
   order by x.employee_code limit 51
  ), rows_page as (select * from found_rows order by employee_code limit 50)
  select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'employee_code',x.employee_code,'name',x.name,'role',x.role,
    'active',x.enabled and not x.suspended,
    'joined',x.auth_id is not null,
    'mode',case x.developer_workflow_email_override when true then 'allow' when false then 'deny' else 'inherit' end,
    'allowed',coalesce(x.developer_workflow_email_override,o.developer_workflow_email_enabled)) order by x.employee_code),'[]'::jsonb),
    case when (select count(*) from found_rows)>50 then max(x.employee_code) else null end
  into page,next_code from rows_page x;
  return jsonb_build_object('company',o.name,'enabled',o.developer_workflow_email_enabled,'rows',page,'next',next_code);
 end if;

 why=trim(coalesce(p_data->>'reason',''));
 if length(why) not between 3 and 1000 then raise exception 'Audit reason required';end if;
 -- Serialize any change with enqueue (and with other permission edits).
 select * into o from public.inlist_v2_organizations where id=p_org for update;
 if not found then raise exception 'Company not found';end if;
 if p_action='set' then
  if jsonb_typeof(p_data->'enabled') is distinct from 'boolean' then raise exception 'Select on or off';end if;
  en=(p_data->>'enabled')::boolean;
  update public.inlist_v2_organizations set developer_workflow_email_enabled=en where id=p_org;
  -- All Staff means everyone, including future members. Clear any exemptions.
  update public.inlist_v2_members set developer_workflow_email_override=null
   where org_id=p_org and developer_workflow_email_override is not null;
  get diagnostics cleared=row_count;
 else
  mid=nullif(p_data->>'member_id','')::uuid;
  mode=p_data->>'mode';
  if mode is null or mode not in ('inherit','allow','deny') or coalesce(p_data->>'expected','') not in ('inherit','allow','deny') then
   raise exception 'Select a valid individual permission';end if;
  select * into m from public.inlist_v2_members where org_id=p_org and id=mid and staff_trashed_at is null for update;
  if not found then raise exception 'Company staff account not found';end if;
  before_mode=case m.developer_workflow_email_override when true then 'allow' when false then 'deny' else 'inherit' end;
  if before_mode is distinct from p_data->>'expected' then raise exception 'Permission changed; reopen and review';end if;
  en=o.developer_workflow_email_enabled;
  update public.inlist_v2_members set developer_workflow_email_override=case mode when 'allow' then true when 'deny' then false else null end
    where id=mid and org_id=p_org;
 end if;
 -- Do not enqueue previous notices on enable. Cancel unsent pending work only
 -- for recipients whose effective permission is now OFF; in-flight leases
 -- must pass the independent check immediately before SMTP.
 update public.inlist_v2_email_outbox q set status='failed',error='Not sent: developer workflow email disabled',lease_id=null
 from public.inlist_v2_notifications n where n.id=q.notification_id and n.org_id=p_org and q.status='pending'
  and (p_action='set' or n.member_id=mid)
  and not inlist_v2_private.workflow_email_effective(n.org_id,n.member_id);
 get diagnostics stopped=row_count;
 if p_action='set' then
  insert into public.inlist_v2_audit(org_id,actor,action,details)
   values(p_org,auth.uid(),'developer:workflow_email_permission',jsonb_build_object('previous',o.developer_workflow_email_enabled,'enabled',en,'reason',why,'cleared_overrides',cleared,'cancelled_pending',stopped));
 else
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details)
   values(p_org,auth.uid(),'developer:workflow_email_individual',mid,jsonb_build_object('previous',before_mode,'mode',mode,'reason',why,'cancelled_pending',stopped));
 end if;
 return jsonb_build_object('enabled',en,'mode',mode,'cancelled_pending',stopped,'cleared_overrides',cleared);
end $$;
revoke all on function public.inlist_v2_workflow_email(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_workflow_email(uuid,text,jsonb) to authenticated;

-- Existing verified-recipient and budget safeguards remain unchanged.
create or replace function inlist_v2_private.notify(p_org uuid,p_member uuid,p_title text,p_body text)
returns void language plpgsql security definer set search_path='' as $$
declare n uuid;e text;allow_mail boolean;
begin
 if p_member is null then return;end if;
 select email into e from public.inlist_v2_members where id=p_member and org_id=p_org and enabled;
 if e is null then return;end if;
 insert into public.inlist_v2_notifications(org_id,member_id,title,body) values(p_org,p_member,p_title,p_body) returning id into n;
 -- Serialize enqueue with the permission switch. No backlog is created while off.
 select o.active and o.archived_at is null and o.suspended_at is null
 into allow_mail from public.inlist_v2_organizations o where o.id=p_org for share;
 if coalesce(allow_mail,false) and inlist_v2_private.workflow_email_effective(p_org,p_member) and inlist_v2_private.workflow_mail_member_verified(p_org,p_member,e) then
  insert into public.inlist_v2_email_outbox(notification_id,recipient,subject,body)
  values(n,e,'IN-LIST: '||p_title,'You have a new IN-LIST update. Sign in to your organization to review it.');
 end if;
end $$;
revoke all on function inlist_v2_private.notify(uuid,uuid,text,text) from public,anon,authenticated;

create or replace function inlist_v2_private.notify_workflow(p_org uuid,p_member uuid,p_subject_member uuid,p_request uuid,p_audience text,p_title text,p_body text,p_inapp text default null)
returns void language plpgsql security definer set search_path='' as $$
declare n uuid;e text;recipient_name text;company_name text;allow_mail boolean;
begin
 if p_member is null then return;end if;
 select m.email,m.name into e,recipient_name from public.inlist_v2_members m where m.id=p_member and m.org_id=p_org and m.enabled and not m.suspended;
 if not found or e is null then return;end if;
 insert into public.inlist_v2_notifications(org_id,member_id,title,body) values(p_org,p_member,p_title,coalesce(p_inapp,p_body)) returning id into n;
 insert into inlist_v2_private.workflow_mail_scope(notification_id,subject_member_id,request_id,audience) values(n,p_subject_member,p_request,p_audience);
 select o.name,o.active and o.archived_at is null and o.suspended_at is null
 into company_name,allow_mail from public.inlist_v2_organizations o where o.id=p_org for share;
 if coalesce(allow_mail,false) and inlist_v2_private.workflow_email_effective(p_org,p_member) and inlist_v2_private.workflow_mail_member_verified(p_org,p_member,e)
    and inlist_v2_private.workflow_mail_scope_allowed(n) then
  insert into public.inlist_v2_email_outbox(notification_id,recipient,subject,body)
  values(n,e,'IN-LIST: '||p_title,concat('Dear ',recipient_name,',',E'\n\n','Organization: ',company_name,E'\n',p_body,E'\n\n','Please sign in to IN-LIST to view the full update.'));
 end if;
end $$;

revoke all on function inlist_v2_private.notify_workflow(uuid,uuid,uuid,uuid,text,text,text,text) from public,anon,authenticated;

create or replace function public.inlist_v2_mail_allowed(p_id uuid,p_lease uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select from public.inlist_v2_email_outbox q
 join public.inlist_v2_notifications n on n.id=q.notification_id
 join public.inlist_v2_organizations o on o.id=n.org_id
 join public.inlist_v2_members m on m.org_id=n.org_id and m.id=n.member_id
 where q.id=p_id and q.lease_id=p_lease and q.status='sending'
   and inlist_v2_private.workflow_email_effective(n.org_id,n.member_id) and o.active and o.archived_at is null and o.suspended_at is null
   and m.enabled and not m.suspended and m.email=q.recipient
   and inlist_v2_private.workflow_mail_member_verified(n.org_id,n.member_id,q.recipient)
   and inlist_v2_private.workflow_mail_scope_allowed(n.id))
$$;
create or replace function public.inlist_v2_mail_claim(p_limit integer default 20)
returns setof public.inlist_v2_email_outbox language plpgsql security definer set search_path='' as $$
declare remaining int;
begin
 perform pg_advisory_xact_lock(hashtextextended('inlist-v2-workflow-mail-budget',0));
 update public.inlist_v2_email_outbox set status='failed',error='Interrupted delivery: verify mailbox before retry',lease_id=null where status='sending' and coalesce(last_attempt_at,created_at)<now()-interval '5 minutes';
 update public.inlist_v2_email_outbox q set status='failed',error='Not sent: developer workflow email disabled',lease_id=null
 from public.inlist_v2_notifications n join public.inlist_v2_organizations o on o.id=n.org_id
 where n.id=q.notification_id and not inlist_v2_private.workflow_email_effective(n.org_id,n.member_id) and q.status='pending';
 update public.inlist_v2_email_outbox q set status='failed',error='Recipient no longer active',lease_id=null
 where q.status='pending' and not exists(select from public.inlist_v2_notifications n join public.inlist_v2_members m on m.org_id=n.org_id and m.id=n.member_id join public.inlist_v2_organizations o on o.id=n.org_id where n.id=q.notification_id and m.enabled and not m.suspended and m.email=q.recipient and o.active and o.archived_at is null and o.suspended_at is null);
 update public.inlist_v2_email_outbox q set status='failed',error='Not sent: recipient email is not verified',lease_id=null
 where q.status='pending' and not exists(select from public.inlist_v2_notifications n where n.id=q.notification_id and inlist_v2_private.workflow_mail_member_verified(n.org_id,n.member_id,q.recipient));
 update public.inlist_v2_email_outbox q set status='failed',error='Not sent: workflow access no longer authorized',lease_id=null
 where q.status='pending' and not inlist_v2_private.workflow_mail_scope_allowed(q.notification_id);
 select greatest(0,200-count(*)::int) into remaining from inlist_v2_private.workflow_mail_attempts where claimed_at>=now()-interval '24 hours';
 if remaining=0 then return;end if;
 return query with selected as (
   select q.id from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id
   join public.inlist_v2_organizations o on o.id=n.org_id
   where q.status='pending' and q.attempts<5 and q.next_attempt_at<=now() and inlist_v2_private.workflow_email_effective(n.org_id,n.member_id) and o.active
     and o.archived_at is null and o.suspended_at is null
     and inlist_v2_private.workflow_mail_member_verified(n.org_id,n.member_id,q.recipient)
     and inlist_v2_private.workflow_mail_scope_allowed(n.id)
   order by q.created_at for update of q skip locked limit least(greatest(p_limit,1),10,remaining)
 ), leased as (
 update public.inlist_v2_email_outbox o set status='sending',attempts=attempts+1,last_attempt_at=now(),lease_id=gen_random_uuid() from selected where o.id=selected.id returning o.*
 ), charged as (
 insert into inlist_v2_private.workflow_mail_attempts(lease_id,job_id) select l.lease_id,l.id from leased l returning lease_id
 )
 select l.* from leased l join charged c on c.lease_id=l.lease_id;
end $$;
revoke all on function public.inlist_v2_mail_claim(integer),public.inlist_v2_mail_allowed(uuid,uuid) from public,anon,authenticated;
grant execute on function public.inlist_v2_mail_claim(integer),public.inlist_v2_mail_allowed(uuid,uuid) to service_role;
