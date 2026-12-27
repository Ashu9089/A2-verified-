-- Workflow notification delivery is only for linked, email-confirmed staff.
-- Auth signup verification and recovery are independent. Do not replay old
-- notification backlog when a staff member later completes verification.
create or replace function inlist_v2_private.workflow_mail_member_verified(p_org uuid,p_member uuid,p_recipient text)
returns boolean language sql stable set search_path='' as $$
 select exists(select from public.inlist_v2_members m join auth.users u on u.id=m.auth_id
   where m.org_id=p_org and m.id=p_member and m.enabled and not m.suspended
     and m.email=p_recipient and u.email_confirmed_at is not null
     and lower(trim(u.email))=lower(trim(m.email)))
$$;
revoke all on function inlist_v2_private.workflow_mail_member_verified(uuid,uuid,text) from public,anon,authenticated;

do $m$
declare olddef text; def text;
begin
 olddef=pg_get_functiondef('inlist_v2_private.notify(uuid,uuid,text,text)'::regprocedure);
 def=replace(olddef,$old$exists(select from public.inlist_v2_members m where m.org_id=p_org and m.id=p_member and m.enabled and not m.suspended and m.email=e)$old$,
 $new$inlist_v2_private.workflow_mail_member_verified(p_org,p_member,e)$new$);
 if def=olddef then raise exception 'Workflow enqueue guard missing';end if;
 execute def;
 olddef=pg_get_functiondef('public.inlist_v2_mail_claim(integer)'::regprocedure);
 def=replace(olddef,$old$ return query with selected as ($old$,
 $new$ -- Verify pending destinations even when they were queued by an older app version.
 update public.inlist_v2_email_outbox q set status='failed',error='Not sent: recipient email is not verified',lease_id=null
 where q.status='pending' and not exists(select from public.inlist_v2_notifications n where n.id=q.notification_id
   and inlist_v2_private.workflow_mail_member_verified(n.org_id,n.member_id,q.recipient));
 return query with selected as ($new$);
 if def=olddef then raise exception 'Workflow claim guard missing';end if;
 olddef=def;
 def=replace(def,$old$and o.archived_at is null and o.suspended_at is null
   order by q.created_at$old$,$new$and o.archived_at is null and o.suspended_at is null
     and inlist_v2_private.workflow_mail_member_verified(n.org_id,n.member_id,q.recipient)
   order by q.created_at$new$);
 if def=olddef then raise exception 'Workflow claim eligibility expression missing';end if;
 execute def;
 olddef=pg_get_functiondef('public.inlist_v2_mail_allowed(uuid,uuid)'::regprocedure);
 def=replace(olddef,$old$and m.enabled and not m.suspended and m.email=q.recipient)$old$,
 $new$and m.enabled and not m.suspended and m.email=q.recipient
   and inlist_v2_private.workflow_mail_member_verified(n.org_id,n.member_id,q.recipient))$new$);
 if def=olddef then raise exception 'Workflow pre-send guard missing';end if;
 execute def;
end $m$;
revoke all on function inlist_v2_private.notify(uuid,uuid,text,text) from public,anon,authenticated;
revoke all on function public.inlist_v2_mail_claim(integer) from public,anon,authenticated;
grant execute on function public.inlist_v2_mail_claim(integer) to service_role;
revoke all on function public.inlist_v2_mail_allowed(uuid,uuid) from public,anon,authenticated;
grant execute on function public.inlist_v2_mail_allowed(uuid,uuid) to service_role;

-- Cancel only unsent unverified destinations. Sent/failed history is retained.
update public.inlist_v2_email_outbox q set status='failed',error='Not sent: recipient email is not verified',lease_id=null
where q.status='pending' and not exists(select from public.inlist_v2_notifications n where n.id=q.notification_id
  and inlist_v2_private.workflow_mail_member_verified(n.org_id,n.member_id,q.recipient));
