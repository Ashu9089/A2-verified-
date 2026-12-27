-- Run inside BEGIN/ROLLBACK. No messages reach SMTP.
do $test$
declare uid uuid;email1 text;owneruid uuid;email2 text;orgid uuid:=gen_random_uuid();bid uuid:=gen_random_uuid();ownerid uuid:=gen_random_uuid();mid uuid:=gen_random_uuid();unverified uuid:=gen_random_uuid();rid uuid;notice uuid;job uuid;lease uuid;d date:=(now() at time zone 'Asia/Kolkata')::date+1;res jsonb;body text;denied boolean;before_count int;
begin
 select u.id,lower(u.email) into uid,email1 from auth.users u join public.inlist_v2_developers x on lower(x.email)=lower(u.email) where x.enabled and u.email_confirmed_at is not null limit 1;
 select u.id,lower(u.email) into owneruid,email2 from auth.users u where u.email_confirmed_at is not null and u.email is not null and u.id<>uid limit 1;
 if owneruid is null or uid is null then raise exception 'Two verified test principals required';end if;
 perform set_config('request.jwt.claim.sub',uid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,features,active,max_staff,developer_workflow_email_enabled,calendar_features,employee_calendar_features,handover_required)
 values(orgid,'QA-'||left(orgid::text,8),'Synthetic Hospital','hospital',array['notifications','roster','leave','overtime','approvals'],true,10,false,array['roster'],array['roster'],false);
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,auth_id,manager_id) values
 (ownerid,orgid,email2,'OWNER','QA Owner','owner',owneruid,null),
 (mid,orgid,email1,'SYN001','QA Staff','employee',uid,ownerid),
 (unverified,orgid,'invite@example.invalid','SYN002','Unverified staff','employee',null,null);
 update public.inlist_v2_members set leave_types=array['Unpaid Leave','OL'] where id=mid;
 perform set_config('request.jwt.claim.sub',owneruid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',owneruid,'role','authenticated')::text,true);
 perform public.inlist_v2_action('roster_save',orgid,jsonb_build_object('member_id',mid,'date',d,'shift_blocks',jsonb_build_array(jsonb_build_object('name','Night Shift','type','night','place','QA Ward','start_at',(d::timestamp+interval '20 hours') at time zone 'Asia/Kolkata','end_at',((d+1)::timestamp+interval '8 hours') at time zone 'Asia/Kolkata')),'published',true));
 if not exists(select from public.inlist_v2_notifications where org_id=orgid and member_id=mid and title='Roster updated') then raise exception 'OFF removed in-app roster';end if;
 if exists(select from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id where n.org_id=orgid) then raise exception 'OFF enqueued email';end if;
 update public.inlist_v2_organizations set developer_workflow_email_enabled=true where id=orgid;
 perform public.inlist_v2_action('roster_save',orgid,jsonb_build_object('member_id',mid,'date',d,'shift_blocks',jsonb_build_array(jsonb_build_object('name','Night Shift','type','night','place','QA Ward','start_at',(d::timestamp+interval '20 hours') at time zone 'Asia/Kolkata','end_at',((d+1)::timestamp+interval '8 hours') at time zone 'Asia/Kolkata')),'published',true));
 select q.body,n.id into body,notice from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id where n.org_id=orgid and n.member_id=mid and n.title='Roster updated';
 if body not like '%Dear QA Staff,%' or body not like '%QA Owner (Owner)%' or body not like '%Night Shift:%' or body not like '%08:00 PM IST%' or body not like '%08:00 AM IST%' or body not like '%QA Ward%' or body not like '%'||to_char(d+1,'DD-MM-YYYY')||'%' then raise exception 'Roster email details missing';end if;
 denied=false;begin perform public.inlist_v2_notification_link(notice);exception when others then denied=true;end;
 if not denied then raise exception 'Cross-member notification link exposed';end if;
 perform set_config('request.jwt.claim.sub',uid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated')::text,true);
 res=public.inlist_v2_notification_link(notice);
 if res->>'org_id'<>orgid::text or res->'notification'->>'id'<>notice::text then raise exception 'Verified recipient link inaccessible';end if;
 res=public.inlist_v2_action('request_create',orgid,jsonb_build_object('kind','leave','start_date',d,'end_date',d,'leave_type','OL','reason','VERY PRIVATE TEST REASON'));
 select id into rid from public.inlist_v2_requests where org_id=orgid and member_id=mid and kind='leave';
 if rid is null then raise exception 'Request not created';end if;
 if not exists(select from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id where n.org_id=orgid and n.member_id=mid and n.title='Leave applied' and q.body like '%Leave type: OL%') then raise exception 'Employee application confirmation missing';end if;
 if not exists(select from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id where n.org_id=orgid and n.member_id=ownerid and n.title='Leave request pending' and q.body like '%QA Staff (SYN001)%') then raise exception 'Manager/owner notice missing';end if;
 if exists(select from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id where n.org_id=orgid and q.body like '%VERY PRIVATE TEST REASON%') then raise exception 'Private reason leaked to email';end if;
 perform set_config('request.jwt.claim.sub',owneruid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',owneruid,'role','authenticated')::text,true);
 perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','approved'));
 if not exists(select from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id where n.org_id=orgid and n.member_id=mid and n.title='Leave — Approved' and q.body like '%Reviewed by: QA Owner (Owner)%') then raise exception 'Approval notice missing';end if;
 -- V37 adds explicit dual opt-in and same-branch swap validation.
 insert into public.inlist_v2_branches(id,org_id,code,name) values(bid,orgid,'MAIN','Synthetic branch');
 update public.inlist_v2_members set branch_id=bid,designation='QA Nurse' where org_id=orgid;
 insert into inlist_v2_private.swap_policy(org_id,developer_enabled,owner_enabled) values(orgid,true,true);
 -- Verify real decision call sites for overtime and shift change using synthetic source records.
 insert into public.inlist_v2_requests(org_id,member_id,kind,status,start_date,end_date,reason,details,manager_id)
 values(orgid,mid,'overtime','pending',d,d,'Synthetic overtime',jsonb_build_object('minutes',120,'days',jsonb_build_array(jsonb_build_object('date',d,'minutes',120,'shift_start',(d::timestamp+interval '20 hours') at time zone 'Asia/Kolkata','shift_end',((d+1)::timestamp+interval '8 hours') at time zone 'Asia/Kolkata'))),ownerid) returning id into rid;
 perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','approved'));
 if not exists(select from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id where n.org_id=orgid and n.member_id=mid and n.title='Overtime — Approved' and q.body like '%Total overtime: 120 minutes%') then raise exception 'OT approval details missing';end if;
 insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off)
 values(orgid,unverified,d+1,((d+1)::timestamp+interval '10 hours') at time zone 'Asia/Kolkata',((d+1)::timestamp+interval '19 hours') at time zone 'Asia/Kolkata','General Shift',true,false),
 (orgid,mid,d+1,((d+1)::timestamp+interval '20 hours') at time zone 'Asia/Kolkata',((d+2)::timestamp+interval '8 hours') at time zone 'Asia/Kolkata','Night Shift',true,false);
 insert into public.inlist_v2_requests(org_id,member_id,kind,status,start_date,end_date,reason,details,manager_id)
 values(orgid,mid,'swap','pending',d+1,d+1,'Synthetic shift change',jsonb_build_object('partner_id',unverified,'partner_accepted',true),ownerid) returning id into rid;
 perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','approved'));
 if not exists(select from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id where n.org_id=orgid and n.member_id=mid and n.title='Shift change — Approved' and q.body like '%New duty:%General Shift:%10:00 AM IST%07:00 PM IST%') then raise exception 'Shift change new duty missing';end if;
 perform inlist_v2_private.notify_workflow(orgid,unverified,unverified,null,'self','Synthetic','Synthetic');
 if exists(select from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id where n.org_id=orgid and n.member_id=unverified) then raise exception 'Unverified recipient leak';end if;
 -- Revoke manager scope and verify outbox lease is denied.
 select q.id into job from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id where n.org_id=orgid and n.member_id=ownerid limit 1;
 lease=gen_random_uuid();update public.inlist_v2_email_outbox set status='sending',lease_id=lease,last_attempt_at=now() where id=job;
 if not public.inlist_v2_mail_allowed(job,lease) then raise exception 'Expected manager lease not allowed';end if;
 update public.inlist_v2_members set role='employee' where id=ownerid;
 if public.inlist_v2_mail_allowed(job,lease) then raise exception 'Revoked approval scope still allowed';end if;
 update public.inlist_v2_members set role='owner' where id=ownerid;
 update public.inlist_v2_email_outbox q set created_at='2000-01-01' from public.inlist_v2_notifications n where q.notification_id=n.id and n.org_id=orgid and q.status='pending';
 select count(*)::int into before_count from inlist_v2_private.workflow_mail_attempts where claimed_at>=now()-interval '24 hours';
 insert into inlist_v2_private.workflow_mail_attempts(lease_id,job_id) select gen_random_uuid(),gen_random_uuid() from generate_series(1,greatest(0,200-before_count));
 if exists(select from public.inlist_v2_mail_claim(1)) then raise exception 'Workflow budget overrun';end if;
 if has_function_privilege('anon','public.inlist_v2_notification_link(uuid)','execute') or has_function_privilege('authenticated','inlist_v2_private.notify_workflow(uuid,uuid,uuid,uuid,text,text,text,text)','execute') then raise exception 'Notification privilege regression';end if;
end $test$;
select 'PASS: roster dates and overnight IST, role label, leave application and approval, private reasons excluded, scoped link, developer and verification gates, budget' as result;
