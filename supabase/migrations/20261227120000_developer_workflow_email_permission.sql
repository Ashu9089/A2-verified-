-- Independent per-company workflow email permission. Existing and future
-- organizations start OFF. In-app notifications and Supabase Auth email
-- verification/recovery are separate and continue to function.
alter table public.inlist_v2_organizations
 add column if not exists developer_workflow_email_enabled boolean not null default false;
comment on column public.inlist_v2_organizations.developer_workflow_email_enabled is
 'Master or expressly delegated regional developer controls workflow mail only; not Auth email or in-app notices.';

create or replace function inlist_v2_private.regional_permissions()
returns text[] language sql immutable set search_path='' as $$
 select array['company_profile','company_status','branches','staff','staff_access','recovery','attendance','roster','approvals','reports','documents','chat','company_settings','support','audit','biometric_monitor','backups','payroll','appointment','workflow_email']
$$;
revoke all on function inlist_v2_private.regional_permissions() from public,anon,authenticated;

create or replace function public.inlist_v2_workflow_email(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare o public.inlist_v2_organizations%rowtype; en boolean; why text; stopped integer:=0;
begin
 if not inlist_v2_private.regional_can(p_org,'workflow_email') then raise exception 'Developer workflow email permission required';end if;
 if p_action is null or p_action not in ('get','set') then raise exception 'Unknown workflow email action';end if;
 if p_action='get' then
  select * into o from public.inlist_v2_organizations where id=p_org;
  if not found then raise exception 'Company not found';end if;
  return jsonb_build_object('enabled',o.developer_workflow_email_enabled,'company',o.name,'code',o.code);
 end if;
 if jsonb_typeof(p_data->'enabled') is distinct from 'boolean' then raise exception 'Select on or off';end if;
 en=(p_data->>'enabled')::boolean;why=trim(coalesce(p_data->>'reason',''));
 if length(why) not between 3 and 1000 then raise exception 'Audit reason required';end if;
 select * into o from public.inlist_v2_organizations where id=p_org for update;
 if not found then raise exception 'Company not found';end if;
 update public.inlist_v2_organizations set developer_workflow_email_enabled=en where id=p_org;
 if not en then
  -- Cancel unsent queued work. Already submitted SMTP messages cannot be recalled.
  update public.inlist_v2_email_outbox q set status='failed',error='Not sent: developer workflow email disabled',lease_id=null
  from public.inlist_v2_notifications n where n.id=q.notification_id and n.org_id=p_org and q.status='pending';
  get diagnostics stopped=row_count;
 end if;
 insert into public.inlist_v2_audit(org_id,actor,action,details)
 values(p_org,auth.uid(),'developer:workflow_email_permission',jsonb_build_object('previous',o.developer_workflow_email_enabled,'enabled',en,'reason',why,'cancelled_pending',stopped));
 return jsonb_build_object('enabled',en,'cancelled_pending',stopped);
end $$;
revoke all on function public.inlist_v2_workflow_email(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_workflow_email(uuid,text,jsonb) to authenticated;

-- Every existing business notification still writes the in-app notification.
-- Only the email queue insertion depends on the developer permission.
create or replace function inlist_v2_private.notify(p_org uuid,p_member uuid,p_title text,p_body text)
returns void language plpgsql security definer set search_path='' as $$
declare n uuid;e text;allow_mail boolean;
begin
 if p_member is null then return;end if;
 select email into e from public.inlist_v2_members where id=p_member and org_id=p_org and enabled;
 if e is null then return;end if;
 insert into public.inlist_v2_notifications(org_id,member_id,title,body) values(p_org,p_member,p_title,p_body) returning id into n;
 -- Serialize enqueue with the permission switch. No backlog is created while off.
 select o.developer_workflow_email_enabled and o.active and o.archived_at is null and o.suspended_at is null
 into allow_mail from public.inlist_v2_organizations o where o.id=p_org for share;
 if coalesce(allow_mail,false) and exists(select from public.inlist_v2_members m where m.org_id=p_org and m.id=p_member and m.enabled and not m.suspended and m.email=e) then
  insert into public.inlist_v2_email_outbox(notification_id,recipient,subject,body)
  values(n,e,'IN-LIST: '||p_title,'You have a new IN-LIST update. Sign in to your organization to review it.');
 end if;
end $$;
revoke all on function inlist_v2_private.notify(uuid,uuid,text,text) from public,anon,authenticated;

-- The worker is independently gated, including previously queued emails.
create or replace function public.inlist_v2_mail_claim(p_limit integer default 20)
returns setof public.inlist_v2_email_outbox language plpgsql security definer set search_path='' as $$
begin
 update public.inlist_v2_email_outbox set status='failed',error='Interrupted delivery: verify mailbox before retry',lease_id=null where status='sending' and coalesce(last_attempt_at,created_at)<now()-interval '5 minutes';
 update public.inlist_v2_email_outbox q set status='failed',error='Not sent: developer workflow email disabled',lease_id=null
 from public.inlist_v2_notifications n join public.inlist_v2_organizations o on o.id=n.org_id
 where n.id=q.notification_id and not o.developer_workflow_email_enabled and q.status='pending';
 update public.inlist_v2_email_outbox q set status='failed',error='Recipient no longer active',lease_id=null
 where q.status='pending' and not exists(select from public.inlist_v2_notifications n join public.inlist_v2_members m on m.org_id=n.org_id and m.id=n.member_id join public.inlist_v2_organizations o on o.id=n.org_id where n.id=q.notification_id and m.enabled and not m.suspended and m.email=q.recipient and o.active and o.archived_at is null and o.suspended_at is null);
 return query with selected as (
   select q.id from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id
   join public.inlist_v2_organizations o on o.id=n.org_id
   where q.status='pending' and q.attempts<5 and q.next_attempt_at<=now() and o.developer_workflow_email_enabled and o.active
     and o.archived_at is null and o.suspended_at is null
   order by q.created_at for update of q skip locked limit least(greatest(p_limit,1),10)
 )
 update public.inlist_v2_email_outbox o set status='sending',attempts=attempts+1,last_attempt_at=now(),lease_id=gen_random_uuid() from selected where o.id=selected.id returning o.*;
end $$;
revoke all on function public.inlist_v2_mail_claim(integer) from public,anon,authenticated;
grant execute on function public.inlist_v2_mail_claim(integer) to service_role;

-- Service-only, check again immediately before SMTP transmission.
create or replace function public.inlist_v2_mail_allowed(p_id uuid,p_lease uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select from public.inlist_v2_email_outbox q
 join public.inlist_v2_notifications n on n.id=q.notification_id
 join public.inlist_v2_organizations o on o.id=n.org_id
 join public.inlist_v2_members m on m.org_id=n.org_id and m.id=n.member_id
 where q.id=p_id and q.lease_id=p_lease and q.status='sending'
   and o.developer_workflow_email_enabled and o.active and o.archived_at is null and o.suspended_at is null
   and m.enabled and not m.suspended and m.email=q.recipient)
$$;
revoke all on function public.inlist_v2_mail_allowed(uuid,uuid) from public,anon,authenticated;
grant execute on function public.inlist_v2_mail_allowed(uuid,uuid) to service_role;

create or replace function public.inlist_v2_mail_finish(p_id uuid,p_lease uuid,p_status text,p_error text default null)
returns boolean language plpgsql security definer set search_path='' as $$
begin
 if p_status not in ('sent','failed','pending') then raise exception 'Invalid mail status';end if;
 update public.inlist_v2_email_outbox q set
 status=case when p_status='pending' and (q.attempts>=5 or not public.inlist_v2_mail_allowed(p_id,p_lease)) then 'failed' else p_status end,
 error=case when p_status='pending' and not public.inlist_v2_mail_allowed(p_id,p_lease) then 'Not sent: delivery permission revoked or recipient inactive' else left(p_error,150) end,
 sent_at=case when p_status='sent' then now() else null end,lease_id=null,next_attempt_at=now()+make_interval(mins=>least(60,2^q.attempts)::int)
 where q.id=p_id and q.lease_id=p_lease and q.status='sending';
 return found;
end $$;
revoke all on function public.inlist_v2_mail_finish(uuid,uuid,text,text) from public,anon,authenticated;
grant execute on function public.inlist_v2_mail_finish(uuid,uuid,text,text) to service_role;

-- Never send pending backlog from before the new permission was granted.
update public.inlist_v2_email_outbox q set status='failed',error='Not sent: developer workflow email disabled',lease_id=null
from public.inlist_v2_notifications n join public.inlist_v2_organizations o on o.id=n.org_id
where n.id=q.notification_id and not o.developer_workflow_email_enabled and q.status='pending';
