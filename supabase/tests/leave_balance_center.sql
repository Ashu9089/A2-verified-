-- Fixture-only transaction. Roll back all policy, roster, punch, leave and outbox records.
do $qa$
declare uid uuid;em text;ouid uuid;oem text;orgid uuid:=gen_random_uuid();oid uuid:=gen_random_uuid();mid uuid:=gen_random_uuid();m2 uuid:=gen_random_uuid();
 op uuid:=gen_random_uuid();td date:=(now() at time zone 'Asia/Kolkata')::date;mo date:=date_trunc('month',td)::date;d date; cfg jsonb;res jsonb;payload jsonb;rid uuid;denied boolean;cnt int;co_day date;
begin
 select u.id,lower(u.email) into uid,em from auth.users u join public.inlist_v2_developers x on lower(x.email)=lower(u.email) where x.enabled and u.email_confirmed_at is not null limit 1;
 select u.id,lower(u.email) into ouid,oem from auth.users u where u.email_confirmed_at is not null and u.email is not null and u.id<>uid limit 1;
 if uid is null or ouid is null then raise exception 'Two verified test principals required';end if;
 perform set_config('request.jwt.claim.sub',uid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,features,active,max_staff,developer_workflow_email_enabled,calendar_features,employee_calendar_features,handover_required)
 values(orgid,'QL-'||left(orgid::text,8),'Synthetic Leave QA','hospital',array['leave','notifications','roster','attendance','approvals','payroll'],true,10,false,array['roster'],array['roster'],false);
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,auth_id,manager_id) values
 (oid,orgid,oem,'OWNER','QA Owner','owner',ouid,null),(mid,orgid,em,'QA001','QA Staff','employee',uid,oid),(m2,orgid,'qa2@example.invalid','QA002','QA Staff 2','employee',null,oid);
 -- Default no policy, no changes to legacy behavior.
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 res=public.inlist_v2_leave_center(orgid,'policy','{}');if (res#>>'{policy,enabled}')::boolean is distinct from false then raise exception 'Default must be OFF %',res;end if;
 cfg=jsonb_build_object('enabled',true,'unpaid_when_empty',true,'co_automatic',true,'co_min_minutes',360,'co_lapse_days',2,'co_grace_months',1,'reason','QA policy',
 'rules',jsonb_build_array(jsonb_build_object('type','CL','months',3,'days',2,'cadence','monthly','carry',true),jsonb_build_object('type','PL','months',12,'days',6,'cadence','yearly','carry',true)));
 perform public.inlist_v2_leave_center(orgid,'policy_save',cfg);
 perform public.inlist_v2_leave_center(orgid,'joining',jsonb_build_object('member_id',mid,'joining_date',td-400,'reason','QA date'));
 perform public.inlist_v2_leave_center(orgid,'joining',jsonb_build_object('member_id',m2,'joining_date',td-35,'reason','QA date'));
 res=public.inlist_v2_leave_center(orgid,'balance',jsonb_build_object('member_id',mid));
 if not exists(select from jsonb_array_elements(res->'balances') x where x->>'type'='CL' and (x->>'available')::int=2) or not exists(select from jsonb_array_elements(res->'balances') x where x->>'type'='PL' and (x->>'available')::int=6) then raise exception 'Tenure credit wrong %',res;end if;
 res=public.inlist_v2_leave_center(orgid,'balance',jsonb_build_object('member_id',m2));
 if exists(select from jsonb_array_elements(res->'balances') x where (x->>'available')::int>0) then raise exception 'Ineligible new joiner credited';end if;
 insert into public.inlist_v2_requests(org_id,member_id,kind,status,start_date,end_date,reason,details,manager_id)
 values(orgid,m2,'leave','pending',td+2,td+2,'QA LOP available',jsonb_build_object('leave_type','Unpaid Leave'),oid);
 perform public.inlist_v2_leave_center(orgid,'grant',jsonb_build_object('member_id',mid,'type','Other','days',2,'reason','QA other leave','operation_id',op));
 perform public.inlist_v2_leave_center(orgid,'grant',jsonb_build_object('member_id',mid,'type','Other','days',2,'reason','QA other leave','operation_id',op));
 if (select sum(amount) from inlist_v2_private.leave_lots where member_id=mid and leave_type='Other')<>2 then raise exception 'Retry duplicated manual grant';end if;
 perform public.inlist_v2_leave_center(orgid,'grant',jsonb_build_object('member_id',mid,'type','CO Leave','days',4,'reason','QA opening CO'));
 -- Biometric fixture: a real complete pair on a rostered weekly off and a published company holiday.
 co_day=td;
 insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off,shift_blocks)
 values(orgid,mid,co_day,co_day::timestamp at time zone 'Asia/Kolkata',(co_day::timestamp+interval '1 minute') at time zone 'Asia/Kolkata','Weekly Off',true,true,'[]');
 insert into public.inlist_v2_punches(org_id,member_id,punch_at,direction,source,external_id) values
 (orgid,mid,(co_day+time '08:00') at time zone 'Asia/Kolkata','in','biometric','qa-co-in-'||orgid),
 (orgid,mid,(co_day+time '16:00') at time zone 'Asia/Kolkata','out','biometric','qa-co-out-'||orgid);
 perform inlist_v2_private.leave_reconcile(orgid,mid,td);
 perform inlist_v2_private.leave_reconcile(orgid,mid,td);
 if (select count(*) from inlist_v2_private.leave_lots where org_id=orgid and member_id=mid and source='biometric')<>1 then raise exception 'CO weekly off duplicate or missing';end if;
 -- A second staff holiday with only a single missing punch must not earn CO.
 insert into public.inlist_v2_records(org_id,member_id,kind,title,data) values(orgid,oid,'holiday','QA Holiday',jsonb_build_object('date',td));
 insert into public.inlist_v2_punches(org_id,member_id,punch_at,direction,source,external_id) values(orgid,m2,(td+time '08:30') at time zone 'Asia/Kolkata','in','biometric','qa-missing-'||orgid);
 perform inlist_v2_private.leave_reconcile(orgid,m2,td);
 if exists(select from inlist_v2_private.leave_lots where member_id=m2 and source='biometric') then raise exception 'Missing punch earned CO';end if;
 insert into public.inlist_v2_punches(org_id,member_id,punch_at,direction,source,external_id) values(orgid,m2,(td+time '16:30') at time zone 'Asia/Kolkata','out','biometric','qa-holiday-out-'||orgid);
 perform inlist_v2_private.leave_reconcile(orgid,m2,td);
 if (select count(*) from inlist_v2_private.leave_lots where member_id=m2 and source='biometric')<>1 then raise exception 'Holiday CO missing';end if;
 -- Real application path, reservation and unpaid gate.
 perform set_config('request.jwt.claim.sub',uid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated')::text,true);
 payload=jsonb_build_object('kind','leave','start_date',td+1,'end_date',td+2,'reason','QA application','leave_type','CL');
 res=public.inlist_v2_action('request_create',orgid,payload);rid=(res->>'id')::uuid;
 if (select count(*) from inlist_v2_private.leave_use where request_id=rid and released_at is null)<>2 then raise exception 'Leave reservation missing';end if;
 denied=false;begin perform public.inlist_v2_action('request_create',orgid,payload||jsonb_build_object('start_date',td+3,'end_date',td+3));exception when others then denied=true;end;if not denied then raise exception 'Overdraw allowed';end if;
 denied=false;begin perform public.inlist_v2_action('request_create',orgid,payload||jsonb_build_object('start_date',td+3,'end_date',td+3,'leave_type','Unpaid Leave'));exception when others then denied=true;end;if not denied then raise exception 'Unpaid gate bypassed';end if;
 denied=false;begin perform public.inlist_v2_leave_center(orgid,'grant',jsonb_build_object('member_id',mid,'type','PL','days',3,'reason','Unauthorized'));exception when others then denied=true;end;if not denied then raise exception 'Staff could grant themselves credit';end if;
 denied=false;begin perform public.inlist_v2_leave_center(orgid,'balance',jsonb_build_object('member_id',m2));exception when others then denied=true;end;if not denied then raise exception 'Staff could read another balance';end if;
 perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','cancelled'));
 if exists(select from inlist_v2_private.leave_use where request_id=rid and released_at is null) then raise exception 'Cancellation failed to release';end if;
 res=public.inlist_v2_action('request_create',orgid,payload||jsonb_build_object('start_date',td+3,'end_date',td+3,'leave_type','Other'));rid=(res->>'id')::uuid;
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','approved'));
 if not exists(select from public.inlist_v2_requests where id=rid and status='approved' and (details->>'balance_managed')::boolean) then raise exception 'Managed approval missing';end if;
 -- Other and CO approved absences are paid in the actual payroll classification.
 insert into public.inlist_v2_requests(org_id,member_id,kind,status,start_date,end_date,reason,details,manager_id)
 values(orgid,mid,'leave','approved',td-3,td-3,'QA Other paid',jsonb_build_object('leave_type','Other'),oid),
 (orgid,mid,'leave','approved',td-2,td-2,'QA CO paid',jsonb_build_object('leave_type','CO Leave'),oid);
 perform public.inlist_v2_payroll_center(orgid,'salary_save',jsonb_build_object('member_id',mid,'salary','{"basic":20000,"pay_basis":"calendar"}'::jsonb));
 res=inlist_v2_private.payroll_range(orgid,mid,td-3,td-2);
 if (res->>'paid_leave_days')::int<>2 or (res->>'co_days')::int<>1 or (res->>'lop_days')::int<>0 then raise exception 'Paid Other/CO payroll classification failed %',res;end if;
 -- Explicit owner delegation is restricted to direct reports, not own entitlement or policy.
 update public.inlist_v2_members set manager_id=mid where id=m2;
 perform public.inlist_v2_leave_center(orgid,'delegate',jsonb_build_object('member_id',mid,'enabled',true,'reason','QA manager grant'));
 perform set_config('request.jwt.claim.sub',uid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated')::text,true);
 res=public.inlist_v2_leave_center(orgid,'staff','{}');if jsonb_array_length(res->'rows')<>1 or res#>>'{rows,0,id}'<>m2::text then raise exception 'Reporting manager list scope failed';end if;
 perform public.inlist_v2_leave_center(orgid,'grant',jsonb_build_object('member_id',m2,'type','CL','days',1,'reason','QA manager direct grant'));
 denied=false;begin perform public.inlist_v2_leave_center(orgid,'grant',jsonb_build_object('member_id',mid,'type','CL','days',1,'reason','QA manager self'));exception when others then denied=true;end;if not denied then raise exception 'Delegated manager self grant';end if;
 denied=false;begin perform public.inlist_v2_leave_center(orgid,'policy_save',cfg);exception when others then denied=true;end;if not denied then raise exception 'Delegated manager edited company policy';end if;
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 perform public.inlist_v2_leave_center(orgid,'delegate',jsonb_build_object('member_id',mid,'enabled',false,'reason','QA manager revoke'));
 perform set_config('request.jwt.claim.sub',uid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated')::text,true);
 denied=false;begin perform public.inlist_v2_leave_center(orgid,'grant',jsonb_build_object('member_id',m2,'type','CL','days',1,'reason','QA revoked manager'));exception when others then denied=true;end;if not denied then raise exception 'Revoked manager could grant';end if;
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 -- Expiry example: four manual CO opening credits, two lapsed after next full month without CO use.
 -- Advance synthetic calculation only; don't change clock or production policy.
 perform inlist_v2_private.leave_reconcile(orgid,mid,(mo+interval '2 months')::date);
 if (select coalesce(sum(amount),0) from inlist_v2_private.leave_lapse where org_id=orgid and member_id=mid)<>2 then raise exception 'Expected two CO lapse';end if;
 perform inlist_v2_private.leave_reconcile(orgid,mid,(mo+interval '2 months')::date);
 if (select coalesce(sum(amount),0) from inlist_v2_private.leave_lapse where org_id=orgid and member_id=mid)<>2 then raise exception 'Duplicate lapse';end if;
 -- Owner lock cannot be overridden by Owner.
 perform set_config('request.jwt.claim.sub',uid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated')::text,true);
 perform public.inlist_v2_leave_center(orgid,'policy_save',cfg||jsonb_build_object('developer',true,'owner_edit',false));
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 denied=false;begin perform public.inlist_v2_leave_center(orgid,'policy_save',cfg);exception when others then denied=true;end;if not denied then raise exception 'Developer owner lock bypassed';end if;
 if has_function_privilege('anon','public.inlist_v2_leave_center(uuid,text,jsonb)','execute') then raise exception 'Anonymous RPC access';end if;
end $qa$;
select 'PASS: tenure CL/PL, manual grant, weekly-off and holiday CO, duplicate prevention, missing punch exclusion, reservation, unpaid gate, cancellation, paid approval, CO expiry, paid payroll, manager delegation and owner lock' result;
