-- Synthetic organization/notification fixture; only inside BEGIN/ROLLBACK.
-- Reuse an existing verified auth identity without printing it or sending mail.
do $test$
declare a uuid; em text; o uuid:=gen_random_uuid(); m uuid:=gen_random_uuid(); unverified uuid:=gen_random_uuid(); mismatch uuid:=gen_random_uuid(); n uuid; job uuid; lease uuid; stale_job uuid; stale_lease uuid:=gen_random_uuid();
begin
 select u.id,u.email into a,em from auth.users u join public.inlist_v2_developers d on lower(d.email)=lower(u.email) where d.enabled and u.email_confirmed_at is not null limit 1;
 if a is null then raise exception 'No verified test auth identity';end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,features,active,max_staff,developer_workflow_email_enabled)
 values(o,'QA-'||left(o::text,8),'QA verified mail gate','hospital',array['notifications','roster'],true,10,true);
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,auth_id) values
 (m,o,em,'001','Synthetic linked verified staff','employee',a),
 (unverified,o,'invite-only@example.invalid','002','Synthetic invited staff','employee',null),
 (mismatch,o,'mismatch@example.invalid','003','Synthetic mismatched staff','employee',null);
 perform inlist_v2_private.notify(o,m,'Roster updated','Synthetic');
 perform inlist_v2_private.notify(o,unverified,'Roster updated','Synthetic');
 perform inlist_v2_private.notify(o,mismatch,'Leave approved','Synthetic');
 if (select count(*) from public.inlist_v2_notifications where org_id=o)<>3 then raise exception 'In-app notices lost';end if;
 if (select count(*) from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id where n.org_id=o)<>1 then raise exception 'Unverified staff was enqueued or verified staff was blocked';end if;
 select id into n from public.inlist_v2_notifications where org_id=o and member_id=unverified limit 1;
 insert into public.inlist_v2_email_outbox(notification_id,recipient,subject,body,created_at) values(n,'invite-only@example.invalid','Synthetic old queued invite','Synthetic','2000-01-01') returning id into stale_job;
 -- An already leased old unverified item must be denied before SMTP.
 insert into public.inlist_v2_email_outbox(notification_id,recipient,subject,body,status,lease_id,last_attempt_at)
 select id,'mismatch@example.invalid','Synthetic old leased invite','Synthetic','sending',stale_lease,now() from public.inlist_v2_notifications where org_id=o and member_id=mismatch
 returning id into job;
 if public.inlist_v2_mail_allowed(job,stale_lease) then raise exception 'Unverified existing lease allowed';end if;
 if not public.inlist_v2_mail_finish(job,stale_lease,'pending','Synthetic retry') then raise exception 'Lease finish did not match';end if;
 if (select status from public.inlist_v2_email_outbox where id=job)<>'failed' then raise exception 'Unverified lease retried';end if;
 update public.inlist_v2_email_outbox q set created_at='2000-01-02'::timestamptz from public.inlist_v2_notifications n2 where n2.id=q.notification_id and n2.org_id=o and n2.member_id=m;
 select p.id,p.lease_id into job,lease from public.inlist_v2_mail_claim(1) p join public.inlist_v2_notifications n2 on n2.id=p.notification_id and n2.org_id=o;
 if (select status from public.inlist_v2_email_outbox where id=stale_job)<>'failed' then raise exception 'Stale unverified backlog not suppressed';end if;
 if job is null or not public.inlist_v2_mail_allowed(job,lease) then raise exception 'Verified staff mail denied';end if;
 -- Revoking a member link or changing its email must invalidate an in-flight lease.
 update public.inlist_v2_members set email='changed@example.invalid' where id=m and org_id=o;
 if public.inlist_v2_mail_allowed(job,lease) then raise exception 'Stale verified address still allowed';end if;
 perform inlist_v2_private.notify(o,m,'Leave approved','Synthetic');
 if (select count(*) from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n2 on n2.id=q.notification_id where n2.org_id=o)<>3 then raise exception 'Mismatched address was enqueued';end if;
 if (select count(*) from public.inlist_v2_notifications where org_id=o)<>4 then raise exception 'Mismatched recipient lost in-app notice';end if;
 if has_function_privilege('anon','inlist_v2_private.workflow_mail_member_verified(uuid,uuid,text)','execute') or has_function_privilege('authenticated','inlist_v2_private.workflow_mail_member_verified(uuid,uuid,text)','execute') or has_function_privilege('authenticated','public.inlist_v2_mail_allowed(uuid,uuid)','execute') then raise exception 'Private verification helper exposed';end if;
end $test$;
select 'PASS: verified staff only, in-app alerts retained, old queue and lease blocked, mismatched email denied' as result;
