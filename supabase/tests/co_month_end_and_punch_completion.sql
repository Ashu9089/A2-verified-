-- Synthetic rollback test: direct month-end lapse and event-driven verified CO.
do $qa$
declare devuid uuid;devem text;ouid uuid;oem text;orgid uuid:=gen_random_uuid();ownerid uuid:=gen_random_uuid();mid uuid:=gen_random_uuid();mid2 uuid:=gen_random_uuid();bid uuid:=gen_random_uuid();
 td date:=(now() at time zone 'Asia/Kolkata')::date;mo date:=date_trunc('month',td)::date;d date:=td-1;res jsonb;p jsonb;remaining int;n int;
begin
 select u.id,lower(u.email) into devuid,devem from auth.users u join public.inlist_v2_developers x on lower(x.email)=lower(u.email) where x.enabled and u.email_confirmed_at is not null limit 1;
 select u.id,lower(u.email) into ouid,oem from auth.users u where u.email_confirmed_at is not null and u.email is not null and u.id<>devuid limit 1;
 if devuid is null or ouid is null then raise exception 'Two verified QA principals required';end if;
 perform set_config('request.jwt.claim.sub',devuid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',devuid,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,features,active,max_staff,developer_workflow_email_enabled,calendar_features,employee_calendar_features)
 values(orgid,'QM-'||left(orgid::text,8),'Synthetic CO month end','hospital',array['leave','roster','attendance','notifications'],true,10,false,array['roster'],array['roster']);
 insert into public.inlist_v2_branches(id,org_id,code,name) values(bid,orgid,'MAIN','Synthetic CO');
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,auth_id,branch_id,manager_id) values
 (ownerid,orgid,oem,'OWNER','QA Owner','owner',ouid,bid,null),(mid,orgid,devem,'QC001','QA Opening CO','employee',devuid,bid,ownerid),
 (mid2,orgid,'qa-co-pair@example.invalid','QC002','QA Duty Pair','employee',null,bid,ownerid);
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 res=public.inlist_v2_leave_center(orgid,'policy','{}');
 if (res#>>'{policy,co_grace_months}')::int<>0 or (res#>>'{policy,co_min_minutes}')::int<>0 then raise exception 'Zero defaults missing';end if;
 p=jsonb_build_object('enabled',true,'co_automatic',true,'co_min_minutes',0,'co_lapse_days',2,'co_grace_months',0,'reason','QA zero settings','rules','[]'::jsonb);
 perform public.inlist_v2_leave_center(orgid,'policy_save',p);
 perform public.inlist_v2_leave_center(orgid,'grant',jsonb_build_object('member_id',mid,'type','CO Leave','days',4,'reason','QA four earned CO'));
 select coalesce(sum(inlist_v2_private.leave_lot_free(l.id)),0)::int into remaining from inlist_v2_private.leave_lots l where l.member_id=mid and l.leave_type='CO Leave';
 if remaining<>4 then raise exception 'Opening balance expected four';end if;
 perform inlist_v2_private.leave_reconcile(orgid,mid,(mo+interval '1 month')::date);
 select coalesce(sum(inlist_v2_private.leave_lot_free(l.id)),0)::int into remaining from inlist_v2_private.leave_lots l where l.member_id=mid and l.leave_type='CO Leave';
 if remaining<>2 or (select amount from inlist_v2_private.leave_lapse where member_id=mid and period=mo)<>2 then raise exception 'Expected four minus two at first next month, got %',remaining;end if;
 perform inlist_v2_private.leave_reconcile(orgid,mid,(mo+interval '1 month')::date);
 if (select sum(inlist_v2_private.leave_lot_free(l.id)) from inlist_v2_private.leave_lots l where l.member_id=mid)<>2 then raise exception 'Duplicate expiry';end if;
 -- Backdate only the synthetic policy to test yesterday's completed duty regardless of clock time.
 update inlist_v2_private.leave_policy set co_on=d where org_id=orgid;
 insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off,shift_blocks)
 values(orgid,mid2,d,d::timestamp at time zone 'Asia/Kolkata',(d::timestamp+interval '1 minute') at time zone 'Asia/Kolkata','Weekly Off',true,true,'[]');
 insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source,external_id)
 values(orgid,mid2,bid,(d+time '08:00') at time zone 'Asia/Kolkata','in','biometric','qa-zero-in-'||orgid);
 if not exists(select from inlist_v2_private.leave_co_dirty where org_id=orgid and member_id=mid2) then raise exception 'Punch queue missing';end if;
 perform inlist_v2_private.leave_tick();
 if exists(select from inlist_v2_private.leave_lots where member_id=mid2 and source='biometric') then raise exception 'Single IN earned CO';end if;
 insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source,external_id)
 values(orgid,mid2,bid,(d+time '08:10') at time zone 'Asia/Kolkata','out','biometric','qa-zero-out-'||orgid);
 if not exists(select from inlist_v2_private.leave_co_dirty where org_id=orgid and member_id=mid2) then raise exception 'OUT did not reprioritize reconciliation';end if;
 perform inlist_v2_private.leave_tick();
 if (select count(*) from inlist_v2_private.leave_lots where member_id=mid2 and source='biometric')<>1 then raise exception 'Verified 10-minute pair did not credit exactly one CO';end if;
 if exists(select from inlist_v2_private.leave_co_dirty where org_id=orgid and member_id=mid2) then raise exception 'Processed event not cleared';end if;
 insert into public.inlist_v2_punches(org_id,member_id,branch_id,punch_at,direction,source,external_id)
 values(orgid,mid2,bid,(d+time '08:11') at time zone 'Asia/Kolkata','out','biometric','qa-zero-duplicate-'||orgid);
 perform inlist_v2_private.leave_tick();
 if (select count(*) from inlist_v2_private.leave_lots where member_id=mid2 and source='biometric')<>1 then raise exception 'Duplicate CO from repeated scan';end if;
end $qa$;
select 'PASS: zero grace 4→2 at first next month, zero minimum, queued completed IN/OUT, missing and duplicate protection' result;
