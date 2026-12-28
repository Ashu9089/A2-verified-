-- Execute only within BEGIN / ROLLBACK; synthetic notifications.
do $qa$
declare duid uuid; ouid uuid; oem text; orgid uuid:=gen_random_uuid(); org2 uuid:=gen_random_uuid();
 ownerid uuid:=gen_random_uuid(); staffid uuid:=gen_random_uuid(); otherid uuid:=gen_random_uuid();
 n1 uuid:=gen_random_uuid();n2 uuid:=gen_random_uuid();n3 uuid:=gen_random_uuid();n4 uuid:=gen_random_uuid();job uuid:=gen_random_uuid();job2 uuid:=gen_random_uuid();
 r jsonb;denied boolean;
begin
 select u.id into duid from auth.users u join public.inlist_v2_developers d on lower(d.email)=lower(u.email) where d.enabled and u.email_confirmed_at is not null limit 1;
 select u.id,lower(u.email) into ouid,oem from auth.users u where u.email_confirmed_at is not null and u.email is not null and not exists(select from public.inlist_v2_developers d where lower(d.email)=lower(u.email)) limit 1;
 if duid is null or ouid is null then raise exception 'Test principals unavailable';end if;
 perform set_config('request.jwt.claim.sub',duid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',duid,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,features,active,max_staff,developer_workflow_email_enabled)
 values(orgid,'QA-'||left(orgid::text,8),'Synthetic notifications QA','hospital',array['notifications'],true,10,false),(org2,'QA-'||left(org2::text,8),'Synthetic other QA','hospital',array['notifications'],true,10,false);
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,auth_id)
 values(ownerid,orgid,oem,'QA-OWNER','QA Owner','owner',ouid),(staffid,orgid,'qa-notify-staff@example.invalid','QA-001','QA Staff','employee',null),(otherid,org2,'qa-notify-other@example.invalid','QA-OTHER','QA Other','owner',null);
 insert into public.inlist_v2_notifications(id,org_id,member_id,title,body,read_at) values
 (n1,orgid,ownerid,'QA owner','QA content',null),(n2,orgid,staffid,'QA staff','QA content',now()),(n3,org2,otherid,'QA other','QA content',null),(n4,orgid,staffid,'QA retained','QA content',null);
 insert into public.inlist_v2_email_outbox(id,notification_id,recipient,subject,body,status) values
 (job,n1,'qa-notify-owner@example.invalid','QA subject','QA body','pending'),(job2,n2,'qa-notify-staff@example.invalid','QA subject','QA body','sent');
 r=public.inlist_v2_developer_notification(orgid,'list','{}');if jsonb_array_length(r->'rows')<>3 then raise exception 'Company listing incorrect';end if;
 r=public.inlist_v2_developer_notification(orgid,'list',jsonb_build_object('q','qa-owner'));if jsonb_array_length(r->'rows')<>1 then raise exception 'Owner search failed';end if;
 r=public.inlist_v2_developer_notification(orgid,'list',jsonb_build_object('member_id',staffid));if jsonb_array_length(r->'rows')<>2 then raise exception 'Staff scope failed';end if;
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 denied=false;begin perform public.inlist_v2_developer_notification(orgid,'list','{}');exception when others then denied=true;end;if not denied then raise exception 'Non-master list allowed';end if;
 denied=false;begin perform public.inlist_v2_developer_notification(orgid,'delete',jsonb_build_object('ids',jsonb_build_array(n1),'reason','QA reason','confirmed',true));exception when others then denied=true;end;if not denied then raise exception 'Non-master mutation allowed';end if;
 perform set_config('request.jwt.claim.sub',duid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',duid,'role','authenticated')::text,true);
 denied=false;begin perform public.inlist_v2_developer_notification(orgid,'delete',jsonb_build_object('ids',jsonb_build_array(n1,n3),'reason','QA reason','confirmed',true));exception when others then denied=true;end;if not denied then raise exception 'Cross company mutation allowed';end if;
 denied=false;begin perform public.inlist_v2_developer_notification(orgid,'delete',jsonb_build_object('ids',jsonb_build_array(n1),'member_id',staffid,'reason','QA reason','confirmed',true));exception when others then denied=true;end;if not denied then raise exception 'Cross staff mutation allowed';end if;
 denied=false;begin perform public.inlist_v2_developer_notification(orgid,'delete',jsonb_build_object('ids',jsonb_build_array(n1),'reason','QA reason','confirmed',false));exception when others then denied=true;end;if not denied then raise exception 'Unconfirmed mutation allowed';end if;
 update public.inlist_v2_email_outbox set status='sending',lease_id=gen_random_uuid() where id=job;
 denied=false;begin perform public.inlist_v2_developer_notification(orgid,'delete',jsonb_build_object('ids',jsonb_build_array(n1),'reason','QA reason','confirmed',true));exception when others then denied=true;end;if not denied then raise exception 'Active delivery interrupted';end if;
 update public.inlist_v2_email_outbox set status='pending',lease_id=null where id=job;
 r=public.inlist_v2_developer_notification(orgid,'delete',jsonb_build_object('ids',jsonb_build_array(n1,n2),'reason','QA reason','confirmed',true));if (r->>'deleted')::int<>2 then raise exception 'Deletion count incorrect';end if;
 if exists(select from public.inlist_v2_notifications where id in(n1,n2)) or (select count(*) from public.inlist_v2_notifications where id in(n3,n4))<>2 then raise exception 'Deletion scope incorrect';end if;
 if not exists(select from public.inlist_v2_email_outbox where id=job and notification_id is null and body='' and status='failed') or not exists(select from public.inlist_v2_email_outbox where id=job2 and notification_id is null and body='' and status='sent') then raise exception 'Outbox handling failed';end if;
 if (select count(*) from public.inlist_v2_audit where org_id=orgid and action='developer:notification_delete' and item_id in(n1,n2))<>2 then raise exception 'Audit missing';end if;
 if (select count(*) from public.inlist_v2_members where org_id=orgid)<>2 then raise exception 'Member records modified';end if;
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 denied=false;begin perform public.inlist_v2_notification_link(n1);exception when others then denied=true;end;if not denied then raise exception 'Old link still accessible';end if;
 if has_function_privilege('anon','public.inlist_v2_developer_notification(uuid,text,jsonb)','execute') then raise exception 'Anonymous execution allowed';end if;
end $qa$;
select 'PASS: scoped permanent deletion, owner denied, outbox cancelled and redacted, sent statistics preserved, old link unavailable' as result;
