-- Fixture-only transaction. Roll back schema/test rows and audit entries together.
do $qa$
declare dev uuid;demail text;ownuid uuid;oemail text;hruid uuid;hemail text;empuid uuid;eemail text;
 o uuid:=gen_random_uuid();o2 uuid:=gen_random_uuid();b1 uuid:=gen_random_uuid();b2 uuid:=gen_random_uuid();ownerid uuid:=gen_random_uuid();hrid uuid:=gen_random_uuid();src uuid:=gen_random_uuid();dst uuid:=gen_random_uuid();
 m1 uuid:=gen_random_uuid();m2 uuid:=gen_random_uuid();m3 uuid:=gen_random_uuid();m4 uuid:=gen_random_uuid();m5 uuid:=gen_random_uuid();foreignid uuid:=gen_random_uuid();
 r jsonb;preview jsonb;deny boolean;td date:=(now() at time zone 'Asia/Kolkata')::date;v text;salary_id uuid;
begin
 select u.id,lower(u.email) into dev,demail from auth.users u join public.inlist_v2_developers d on lower(d.email)=lower(u.email) where d.enabled and u.email_confirmed_at is not null and u.email='qa-lifecycle-master@example.invalid' limit 1;
 select u.id,lower(u.email) into ownuid,oemail from auth.users u where u.email_confirmed_at is not null and u.email='qa-lifecycle-owner@example.invalid';
 select u.id,lower(u.email) into hruid,hemail from auth.users u where u.email_confirmed_at is not null and u.email='qa-lifecycle-hr@example.invalid';
 select u.id,lower(u.email) into empuid,eemail from auth.users u where u.email_confirmed_at is not null and u.email='qa-lifecycle-staff@example.invalid';
 if dev is null or ownuid is null or hruid is null or empuid is null then raise exception 'Synthetic fixture principals required: run only in isolated local harness';end if;
 perform set_config('request.jwt.claim.sub',dev::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',dev,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,active,max_staff,features,role_permissions) values
 (o,'QAL-'||left(o::text,8),'Synthetic Lifecycle QA','hospital',true,25,array['payroll','documents','leave'],'{"hr":["employees"],"admin":[],"incharge":[]}'::jsonb),
 (o2,'QAL-'||left(o2::text,8),'Other Synthetic QA','hospital',true,25,array[]::text[],'{}'::jsonb);
 insert into public.inlist_v2_branches(id,org_id,code,name) values(b1,o,'MAIN','QA Main'),(b2,o,'SECOND','QA Other');
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,branch_id,enabled,auth_id,manager_id) values
 (ownerid,o,oemail,'OWNER','QA owner','owner',b1,true,ownuid,null),
 (hrid,o,hemail,'HR','QA HR','hr',b1,true,hruid,ownerid),
 (src,o,'lifecycle-qa-src@example.invalid','M1','Old Manager','incharge',b1,true,null,ownerid),
 (dst,o,'lifecycle-qa-dest@example.invalid','M2','New Manager','incharge',b1,true,null,src),
 (m1,o,eemail,'001','QA employee','employee',b1,true,empuid,src),
 (m2,o,'lifecycle-qa-2@example.invalid','002','QA locked','employee',b1,true,null,src),
 (m3,o,'lifecycle-qa-3@example.invalid','003','QA branch two','employee',b2,true,null,src),
 (m4,o,'lifecycle-qa-4@example.invalid','004','QA inactive','employee',b1,false,null,src),
 (m5,o,'lifecycle-qa-5@example.invalid','005','QA manager chain','employee',b1,true,null,dst),
 (foreignid,o2,'lifecycle-qa-outside@example.invalid','OUT','QA foreign','employee',null,true,null,null);
 update public.inlist_v2_members set developer_locked_fields=array['manager_id'] where id=m2;
 insert into public.inlist_v2_records(org_id,member_id,kind,title,data) values(o,m1,'salary','QA salary','{"gross":18000}'::jsonb) returning id into salary_id;

 perform set_config('request.jwt.claim.sub',ownuid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ownuid,'role','authenticated')::text,true);
 r=public.inlist_v2_staff_lifecycle(o,'list','{}');if jsonb_array_length(r->'rows')<>8 then raise exception 'Owner directory scope wrong: %',r;end if;
 r=public.inlist_v2_staff_lifecycle(o,'get',jsonb_build_object('member_id',m1));if r->>'salary_setup'<>'true' or r->>'appointment_state'<>'not_created' or r->>'joining_date' is not null then raise exception 'Readiness source wrong: %',r;end if;
 v=r->>'version';
 perform public.inlist_v2_staff_lifecycle(o,'join',jsonb_build_object('member_id',m1,'version',v,'joining_date',td-50,'confirmed',true,'reason','QA verified joining'));
 if (select joining_date from inlist_v2_private.leave_staff where org_id=o and member_id=m1)<>td-50 then raise exception 'Joining date not canonical';end if;
 r=public.inlist_v2_staff_lifecycle(o,'get',jsonb_build_object('member_id',m1));
 deny=false;begin perform public.inlist_v2_staff_lifecycle(o,'join',jsonb_build_object('member_id',m1,'version',r->>'version','joining_date',td-40,'confirmed',true,'reason','QA overwrite'));exception when others then deny=true;end;if not deny then raise exception 'Existing joining date overwritten';end if;
 perform public.inlist_v2_staff_lifecycle(o,'onboard',jsonb_build_object('member_id',m1,'version',r->>'version','checklist','{"identity":true,"biometric":true}'::jsonb,'note','QA checked','reason','QA onboarding'));
 r=public.inlist_v2_staff_lifecycle(o,'get',jsonb_build_object('member_id',m1));if r#>>'{onboarding,identity}'<>'true' then raise exception 'Checklist not saved';end if;
 perform public.inlist_v2_staff_lifecycle(o,'exit',jsonb_build_object('member_id',m1,'version',r->>'version','exit_date',td,'exit_reason','QA exit','checklist','{"handover":true}'::jsonb,'reason','QA exit tracking'));
 r=public.inlist_v2_staff_lifecycle(o,'get',jsonb_build_object('member_id',m1));
 perform public.inlist_v2_staff_lifecycle(o,'settlement',jsonb_build_object('member_id',m1,'version',r->>'version','state','estimate','earnings',10000,'other_due',2000,'deductions',500,'confirmed',true,'reason','QA manual estimate'));
 r=public.inlist_v2_staff_lifecycle(o,'get',jsonb_build_object('member_id',m1));if r#>>'{settlement,net_estimate}'<>'11500.00' then raise exception 'Manual estimate mismatch %',r;end if;
 if not exists(select from public.inlist_v2_members where id=m1 and enabled and not suspended) or not exists(select from public.inlist_v2_records where id=salary_id and data->>'gross'='18000') or exists(select from public.inlist_v2_records where org_id=o and kind='payslip') then raise exception 'Lifecycle mutated account/payroll';end if;
 deny=false;begin perform public.inlist_v2_staff_lifecycle(o,'settlement',jsonb_build_object('member_id',m1,'version',r->>'version','state','recorded_externally','earnings',100,'reference','','confirmed',true,'reason','QA missing ref'));exception when others then deny=true;end;if not deny then raise exception 'External record accepted without reference';end if;
 preview=public.inlist_v2_staff_lifecycle(o,'manager_preview',jsonb_build_object('from_id',src,'to_id',dst));
 if (preview->>'count')::int<>1 or (preview->>'blocked')::int<>4 or preview#>>'{rows,0,id}'<>m1::text then raise exception 'Manager preview did not exclude cycles, branch, locked and inactive: %',preview;end if;
 deny=false;begin perform public.inlist_v2_staff_lifecycle(o,'manager_apply',jsonb_build_object('from_id',src,'to_id',dst,'version',preview->>'version','reason','QA no confirm'));exception when others then deny=true;end;if not deny then raise exception 'Apply without confirmation';end if;
 deny=false;begin perform public.inlist_v2_staff_lifecycle(o,'manager_apply',jsonb_build_object('from_id',src,'to_id',dst,'version','stale','confirmed',true,'reason','QA stale'));exception when others then deny=true;end;if not deny then raise exception 'Stale apply accepted';end if;
 r=public.inlist_v2_staff_lifecycle(o,'manager_apply',jsonb_build_object('from_id',src,'to_id',dst,'version',preview->>'version','confirmed',true,'reason','QA verified handover'));
 if r->>'count'<>'1' or (select manager_id from public.inlist_v2_members where id=m1)<>dst or (select manager_id from public.inlist_v2_members where id=m2)<>src then raise exception 'Expected reporting-only changes';end if;
 deny=false;begin perform public.inlist_v2_staff_lifecycle(o2,'get',jsonb_build_object('member_id',foreignid));exception when others then deny=true;end;if not deny then raise exception 'Cross-company data leaked';end if;

 perform set_config('request.jwt.claim.sub',hruid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',hruid,'role','authenticated')::text,true);
 r=public.inlist_v2_staff_lifecycle(o,'get',jsonb_build_object('member_id',m1));if r->>'salary_setup' is not null or r->>'can_pay'<>'false' or (r->'settlement')?'net_estimate' then raise exception 'HR unauthorized salary/settlement visibility';end if;
 deny=false;begin perform public.inlist_v2_staff_lifecycle(o,'get',jsonb_build_object('member_id',m3));exception when others then deny=true;end;if not deny then raise exception 'HR cross branch allowed';end if;
 deny=false;begin perform public.inlist_v2_staff_lifecycle(o,'get',jsonb_build_object('member_id',hrid));exception when others then deny=true;end;if not deny then raise exception 'HR self access allowed';end if;
 deny=false;begin perform public.inlist_v2_staff_lifecycle(o,'settlement',jsonb_build_object('member_id',m1,'version',r->>'version','state','estimate','earnings',100,'confirmed',true,'reason','QA denied'));exception when others then deny=true;end;if not deny then raise exception 'HR with no payroll access saved settlement';end if;
 perform set_config('request.jwt.claim.sub',empuid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',empuid,'role','authenticated')::text,true);
 deny=false;begin perform public.inlist_v2_staff_lifecycle(o,'list','{}');exception when others then deny=true;end;if not deny then raise exception 'Employee lifecycle list exposed';end if;
 perform set_config('request.jwt.claim.sub',dev::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',dev,'role','authenticated')::text,true);
 r=public.inlist_v2_staff_lifecycle(o,'get',jsonb_build_object('developer',true,'member_id',m1));if r->>'can_pay'<>'true' then raise exception 'Master company context failed';end if;
 if has_function_privilege('anon','public.inlist_v2_staff_lifecycle(uuid,text,jsonb)','execute') or has_table_privilege('authenticated','inlist_v2_private.staff_lifecycle','select') then raise exception 'Unauthorized direct access';end if;
end $qa$;
select 'PASS: lifecycle scope, canonical joining date, checklist, exit, manual settlement, safe manager handover, preserved records, permissions' result;
