-- Run in a disposable database fixture, not against live attendance.
do $qa$
declare oa uuid:=gen_random_uuid();ob uuid:=gen_random_uuid();ma uuid:=gen_random_uuid();mb uuid:=gen_random_uuid();ba uuid:=gen_random_uuid();
 dev uuid:=gen_random_uuid();reg uuid:=gen_random_uuid();staff uuid:=gen_random_uuid();machine uuid:=gen_random_uuid();manual_id uuid;res jsonb;v text;denied boolean;
 actual_in timestamptz:='2026-12-01 20:00:26+05:30';actual_out timestamptz:='2026-12-02 08:02:17+05:30';
begin
 insert into auth.users(id,email,email_confirmed_at) values(dev,'qa-master@example.invalid',now()),(reg,'qa-region@example.invalid',now()),(staff,'qa-staff@example.invalid',now());
 insert into public.inlist_v2_developers(email,enabled) values('qa-master@example.invalid',true);
 insert into public.inlist_v2_organizations(id,code,name,active) values(oa,'QA-A','QA Company A',true),(ob,'QA-B','QA Company B',true);
 insert into public.inlist_v2_branches(id,org_id,code,name) values(ba,oa,'MAIN','QA Branch');
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,auth_id,branch_id) values
 (ma,oa,'qa-staff@example.invalid','QA001','QA Employee','employee',staff,ba),(mb,ob,'qa-other@example.invalid','QA002','Other Employee','employee',null,null);
 insert into inlist_v2_private.regional_developers(email,name,created_by,enabled,permissions,company_ids)
 values('qa-region@example.invalid','QA Regional',dev,true,array['attendance'],array[oa]);
 insert into public.inlist_v2_punches(id,org_id,member_id,branch_id,punch_at,direction,source) values(machine,oa,ma,ba,actual_in,'in','biometric');
 perform set_config('request.jwt.claim.sub',dev::text,true);
 select md5(to_jsonb(p)::text) into v from public.inlist_v2_punches p where id=machine;
 perform public.inlist_v2_developer_attendance(oa,'edit',jsonb_build_object('member_id',ma,'punch_id',machine,'version',v,'edit_mode','direction_only','direction','out','reason','Verified machine direction'));
 if not exists(select from public.inlist_v2_punches p where p.id=machine and p.punch_at=actual_in and p.source='biometric' and p.direction='out') then raise exception 'Biometric correction did not preserve source or seconds';end if;
 if not exists(select from inlist_v2_private.developer_punch_corrections c where c.punch_id=machine and c.before_record->>'direction'='in' and c.after_record->>'direction'='out') then raise exception 'Audit was not retained';end if;
 res=public.inlist_v2_developer_attendance(oa,'list',jsonb_build_object('member_id',ma,'from','2026-12-01','to','2026-12-01'));
 if res#>>'{rows,0,original_record,direction}'<>'in' or (res#>>'{rows,0,original_record,punch_at}')::timestamptz<>actual_in then raise exception 'Original punch not shown';end if;
 select md5(to_jsonb(p)::text) into v from public.inlist_v2_punches p where id=machine;
 perform public.inlist_v2_developer_attendance(oa,'edit',jsonb_build_object('member_id',ma,'punch_id',machine,'version',v,'edit_mode','direction_only','direction','in','reason','QA restore direction'));
 res=public.inlist_v2_control(oa,'punch_add',jsonb_build_object('member_id',ma,'punch_at',actual_out,'direction','out','reason','Verified missing night OUT'));manual_id=(res->>'id')::uuid;
 if not exists(select from public.inlist_v2_punches p where p.id=manual_id and p.source='manual' and p.direction='out' and p.punch_at=actual_out and inlist_v2_private.payroll_manual_verified(p)) then raise exception 'Missing verified manual correction not recognized by payroll';end if;
 denied=false;begin perform public.inlist_v2_control(oa,'punch_add',jsonb_build_object('member_id',ma,'punch_at',actual_out,'direction','out','reason','Duplicate retry'));exception when others then denied=true;end;if not denied then raise exception 'Duplicate accepted';end if;
 denied=false;begin perform public.inlist_v2_control(oa,'punch_add',jsonb_build_object('member_id',ma,'punch_at',actual_in,'direction','out','reason','Same timestamp'));exception when others then denied=true;end;if not denied then raise exception 'Conflicting exact timestamp accepted';end if;
 denied=false;begin perform public.inlist_v2_control(oa,'punch_add',jsonb_build_object('member_id',ma,'punch_at',now()+interval '1 day','direction','in','reason','Future'));exception when others then denied=true;end;if not denied then raise exception 'Future timestamp accepted';end if;
 denied=false;begin perform public.inlist_v2_control(oa,'punch_add',jsonb_build_object('member_id',mb,'punch_at',actual_out,'direction','out','reason','Foreign employee'));exception when others then denied=true;end;if not denied then raise exception 'Foreign employee accepted';end if;
 perform set_config('request.jwt.claim.sub',staff::text,true);
 denied=false;begin perform public.inlist_v2_control(oa,'punch_add',jsonb_build_object('member_id',ma,'punch_at',actual_out+interval '1 hour','direction','out','reason','Unauthorized'));exception when others then denied=true;end;if not denied then raise exception 'Staff self-correction bypass';end if;
 perform set_config('request.jwt.claim.sub',reg::text,true);
 denied=false;begin perform public.inlist_v2_control(ob,'punch_add',jsonb_build_object('member_id',mb,'punch_at',actual_out,'direction','out','reason','Outside assignment'));exception when others then denied=true;end;if not denied then raise exception 'Regional cross-company correction accepted';end if;
 res=public.inlist_v2_control(oa,'punch_add',jsonb_build_object('member_id',ma,'punch_at',actual_out+interval '3 hours','direction','in','reason','Authorized regional correction'));
 if not (res->>'ok')::boolean then raise exception 'Assigned regional correction denied';end if;
 if (select count(*) from public.inlist_v2_punches where org_id=oa and member_id=ma)<>3 then raise exception 'Unexpected number of attendance records';end if;
end $qa$;
