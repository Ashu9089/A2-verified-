-- Synthetic records only; execute within BEGIN/ROLLBACK.
do $test$
declare uid uuid;email1 text;owneruid uuid;email2 text;orgid uuid:=gen_random_uuid();ownerid uuid:=gen_random_uuid();mid uuid:=gen_random_uuid();mid2 uuid:=gen_random_uuid();outside uuid:=gen_random_uuid();inactive uuid:=gen_random_uuid();d date:=(now() at time zone 'Asia/Kolkata')::date+1;res jsonb;payload jsonb;denied boolean;n int;
begin
 select u.id,lower(u.email) into uid,email1 from auth.users u join public.inlist_v2_developers x on lower(x.email)=lower(u.email) where x.enabled and u.email_confirmed_at is not null limit 1;
 select u.id,lower(u.email) into owneruid,email2 from auth.users u where u.email_confirmed_at is not null and u.email is not null and u.id<>uid limit 1;
 if owneruid is null or uid is null then raise exception 'Two verified test principals required';end if;
 perform set_config('request.jwt.claim.sub',uid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,features,active,max_staff,developer_workflow_email_enabled,calendar_features,employee_calendar_features)
 values(orgid,'QB-'||left(orgid::text,8),'Synthetic Batch Hospital','hospital',array['notifications','roster'],true,10,false,array['roster'],array['roster']);
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,auth_id,manager_id,enabled) values
 (ownerid,orgid,email2,'OWNER','QA Owner','owner',owneruid,null,true),(mid,orgid,email1,'QA001','QA Staff','employee',uid,ownerid,true),
 (mid2,orgid,'test2@example.invalid','QA002','QA Staff 2','employee',null,ownerid,true),(inactive,orgid,'inactive@example.invalid','QA003','QA Inactive','employee',null,ownerid,false);
 perform set_config('request.jwt.claim.sub',owneruid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',owneruid,'role','authenticated')::text,true);
 res=public.inlist_v2_roster_batch(orgid,'targets','{}');if jsonb_array_length(res->'rows')<>2 then raise exception 'Target scope failed %',res;end if;
 payload=jsonb_build_object('member_ids',jsonb_build_array(mid,mid2),'from',d,'through',d+30,'type','general','start','10:00','end','19:00','place','QA Ward','confirmed',true,'published',true,'replace_existing',false);
 res=public.inlist_v2_roster_batch(orgid,'save',payload);
 if (res->>'saved')::int<>62 or (res->>'notified')::int<>2 then raise exception 'Expected 62 days and 2 notices %',res;end if;
 if (select count(*) from public.inlist_v2_notifications where org_id=orgid)<>2 then raise exception 'Notice count wrong';end if;
 if exists(select from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id where n.org_id=orgid) then raise exception 'OFF queued email';end if;
 res=public.inlist_v2_roster_batch(orgid,'save',payload);if (res->>'skipped')::int<>62 or (res->>'notified')::int<>0 then raise exception 'Repeat generated notifications';end if;
 update public.inlist_v2_organizations set developer_workflow_email_enabled=true where id=orgid;
 res=public.inlist_v2_roster_batch(orgid,'save',payload||jsonb_build_object('type','night','start','20:00','end','08:00','replace_existing',true));
 if (res->>'saved')::int<>62 or (res->>'notified')::int<>2 then raise exception 'Replace failed %',res;end if;
 if (select count(*) from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id where n.org_id=orgid)<>1 then raise exception 'Expected exactly one email for verified employee';end if;
 if not exists(select from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id where n.org_id=orgid and q.body like '%(31 updated duty dates)%' and q.body like '%08:00 PM IST%08:00 AM IST%') then raise exception 'Range summary or overnight time missing';end if;
 res=public.inlist_v2_roster_batch(orgid,'save',payload||jsonb_build_object('type','night','start','20:00','end','08:00','replace_existing',true));if (res->>'saved')::int<>0 then raise exception 'Identical retry generated update';end if;
 denied=false;begin perform public.inlist_v2_roster_batch(orgid,'save',payload||jsonb_build_object('member_ids',jsonb_build_array(mid,outside),'replace_existing',true));exception when others then denied=true;end;if not denied then raise exception 'Outside member allowed';end if;
 denied=false;begin perform public.inlist_v2_roster_batch(orgid,'save',payload||jsonb_build_object('member_ids',jsonb_build_array(inactive)));exception when others then denied=true;end;if not denied then raise exception 'Inactive member allowed';end if;
 if has_function_privilege('anon','public.inlist_v2_roster_batch(uuid,text,jsonb)','execute') then raise exception 'Anonymous RPC allowed';end if;
 -- Single departed date still sends its own notice.
 perform public.inlist_v2_action('roster_save',orgid,jsonb_build_object('member_id',mid,'date',d,'shift_blocks',jsonb_build_array(jsonb_build_object('name','General Shift','type','general','place','QA Ward','start_at',(d+time '10:00') at time zone 'Asia/Kolkata','end_at',(d+time '19:00') at time zone 'Asia/Kolkata')),'published',true));
 if (select count(*) from public.inlist_v2_email_outbox q join public.inlist_v2_notifications n on n.id=q.notification_id where n.org_id=orgid)<>2 then raise exception 'Single date notice missing';end if;
 res=public.inlist_v2_roster_batch(orgid,'save',payload||jsonb_build_object('member_ids',jsonb_build_array(mid),'replace_existing',true,'published',false,'from',d+31,'through',d+31));
 if (res->>'saved')::int<>1 or (res->>'notified')::int<>0 then raise exception 'Draft generated notice';end if;
 denied=false;begin perform public.inlist_v2_roster_batch(orgid,'save',payload||jsonb_build_object('developer',true,'reason','Fake developer'));exception when others then denied=true;end;if not denied then raise exception 'Owner escalated to developer';end if;
 perform set_config('request.jwt.claim.sub',uid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated')::text,true);
 denied=false;begin perform public.inlist_v2_roster_batch(orgid,'targets','{}');exception when others then denied=true;end;if not denied then raise exception 'Employee roster management allowed';end if;
 res=public.inlist_v2_roster_batch(orgid,'save',payload||jsonb_build_object('developer',true,'reason','Synthetic QA','member_ids',jsonb_build_array(mid),'replace_existing',true,'from',d,'through',d+1,'type','off'));
 if (res->>'saved')::int<>2 or (res->>'notified')::int<>1 then raise exception 'Developer batch failed %',res;end if;
end $test$;
select 'PASS: 62 dates, two notices, one verified email, range summary, overnight, OFF, retry, unauthorized, inactive, single-day & developer' as result;
