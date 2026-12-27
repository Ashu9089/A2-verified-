-- Run this synthetic suite in BEGIN/ROLLBACK. Never send a real email.
do $test$
declare a uuid;em text;ordinary uuid;ordinary_email text;o uuid:=gen_random_uuid();o2 uuid:=gen_random_uuid();m uuid:=gen_random_uuid();m2 uuid:=gen_random_uuid();j jsonb;q integer;job uuid;lease uuid; denied boolean;
begin
 select u.id,u.email into a,em from auth.users u join public.inlist_v2_developers d on lower(d.email)=lower(u.email) where d.enabled and u.email_confirmed_at is not null limit 1;
 if a is null then raise exception 'No verified developer test context';end if;
 select u.id,u.email into ordinary,ordinary_email from auth.users u where u.email_confirmed_at is not null and u.email is not null and not exists(select from public.inlist_v2_developers d where d.email=lower(u.email)) and not exists(select from inlist_v2_private.regional_developers r where r.email=lower(u.email)) limit 1;
 if ordinary is null then raise exception 'No verified ordinary test context';end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,features,active,max_staff) values
 (o,'QA-'||left(o::text,8),'QA workflow mail gate','hospital',array['notifications','roster','leave','overtime'],true,10),
 (o2,'QA-'||left(o2::text,8),'QA workflow mail gate','hospital',array['notifications'],true,10);
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role) values
 (m,o,'workflow-mail-qa@example.invalid','001','Synthetic staff','employee'),
 (m2,o2,'workflow-mail-qa2@example.invalid','001','Synthetic staff 2','employee');
 insert into public.inlist_v2_members(org_id,email,employee_code,name,role,auth_id) values
 (o,ordinary_email,'OWNER','Synthetic owner','owner',ordinary);
 j=public.inlist_v2_workflow_email(o,'get','{}');
 if (j->>'enabled')::boolean then raise exception 'New company must default OFF';end if;
 perform inlist_v2_private.notify(o,m,'Roster updated','Synthetic');
 perform inlist_v2_private.notify(o,m,'Leave approved','Synthetic');
 perform inlist_v2_private.notify(o,m,'Overtime approved','Synthetic');
 if (select count(*) from public.inlist_v2_notifications where org_id=o and member_id=m)<>3 then raise exception 'In-app notices must remain';end if;
 if exists(select from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id where n.org_id=o) then raise exception 'OFF enqueued email';end if;
 -- Owner cannot grant email access, even after enabling the old owner-copy preference.
 perform set_config('request.jwt.claim.sub',ordinary::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',ordinary,'role','authenticated')::text,true);
 denied=false;
 begin perform public.inlist_v2_workflow_email(o,'set','{"enabled":true,"reason":"QA unauthorized"}');exception when others then denied=true;end;
 if not denied then raise exception 'Owner changed developer gate';end if;
 perform public.inlist_v2_console(o,'owner_email','{"enabled":true}');
 if (select developer_workflow_email_enabled from public.inlist_v2_organizations where id=o) then raise exception 'Owner copy bypassed developer gate';end if;
 -- Ordinary company-settings regional grant must not implicitly grant email.
 insert into inlist_v2_private.regional_developers(email,name,enabled,company_ids,permissions,created_by)
 values(lower(ordinary_email),'Synthetic regional',true,array[o],array['company_settings'],a);
 denied=false;begin perform public.inlist_v2_workflow_email(o,'set','{"enabled":true,"reason":"QA unauthorized"}');exception when others then denied=true;end;
 if not denied then raise exception 'Implicit regional escalation';end if;
 update inlist_v2_private.regional_developers set permissions=array['company_settings','workflow_email'] where email=lower(ordinary_email);
 denied=false;begin perform public.inlist_v2_workflow_email(o2,'set','{"enabled":true,"reason":"QA unauthorized"}');exception when others then denied=true;end;
 if not denied then raise exception 'Cross-tenant regional escalation';end if;
 perform public.inlist_v2_workflow_email(o,'set','{"enabled":true,"reason":"QA scoped permission"}');
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated')::text,true);
 perform inlist_v2_private.notify(o,m,'Roster updated','Synthetic');
 perform inlist_v2_private.notify(o,m,'Leave approved','Synthetic');
 perform inlist_v2_private.notify(o2,m2,'Overtime approved','Synthetic');
 if (select count(*) from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id where n.org_id=o)<>2 then raise exception 'ON did not queue exactly new emails';end if;
 if exists(select from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id where n.org_id=o2) then raise exception 'Other company unexpectedly enabled';end if;
 -- Test one synthetic leased email. All writes are rolled back, not dispatched;
 -- mark its time earliest to select the synthetic event without exposing real recipients.
 update public.inlist_v2_email_outbox q set created_at='2000-01-01'::timestamptz from public.inlist_v2_notifications n where n.id=q.notification_id and n.org_id=o;
 select p.id,p.lease_id into job,lease from public.inlist_v2_mail_claim(1) p join public.inlist_v2_notifications n on n.id=p.notification_id and n.org_id=o;
 if job is null or not public.inlist_v2_mail_allowed(job,lease) then raise exception 'Authorized service lease failed';end if;
 j=public.inlist_v2_workflow_email(o,'set','{"enabled":false,"reason":"QA disable"}');
 if (j->>'cancelled_pending')::int<>1 then raise exception 'Queued mail not cancelled';end if;
 if public.inlist_v2_mail_allowed(job,lease) then raise exception 'Leased item allowed despite revocation';end if;
 if not public.inlist_v2_mail_finish(job,lease,'pending','QA retry') then raise exception 'Lease finish failed';end if;
 if exists(select from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id where n.org_id=o and q.status in ('pending','sending')) then raise exception 'Suppressed email retry still pending';end if;
 perform public.inlist_v2_workflow_email(o,'set','{"enabled":true,"reason":"QA re-enable"}');
 if exists(select from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id where n.org_id=o and q.status='pending') then raise exception 'Enable resurrected backlog';end if;
 perform inlist_v2_private.notify(o,m,'Appointment issued','Synthetic');
 if (select count(*) from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id where n.org_id=o and q.status='pending')<>1 then raise exception 'New mail did not queue';end if;
 if (select count(*) from public.inlist_v2_notifications where org_id=o and member_id=m)<>6 then raise exception 'Lost in-app notices';end if;
 if has_function_privilege('anon','public.inlist_v2_workflow_email(uuid,text,jsonb)','execute') or has_function_privilege('authenticated','public.inlist_v2_mail_allowed(uuid,uuid)','execute') or not has_function_privilege('service_role','public.inlist_v2_mail_allowed(uuid,uuid)','execute') or has_column_privilege('authenticated','public.inlist_v2_organizations','developer_workflow_email_enabled','update') then raise exception 'Privilege regression';end if;
end $test$;
select 'PASS: default OFF, in-app notices, owner denial, regional scope, allow queue, revoke pending and leased mail, no backlog, private service check' as result;
