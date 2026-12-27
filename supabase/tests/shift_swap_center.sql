-- Synthetic rollback test. No live requests, roster changes or mail delivery.
do $qa$
declare uid uuid;em text;ouid uuid;oem text;p_uid uuid;p_em text;orgid uuid:=gen_random_uuid();bid uuid:=gen_random_uuid();otherbid uuid:=gen_random_uuid();
 oid uuid:=gen_random_uuid();mid uuid:=gen_random_uuid();pid uuid:=gen_random_uuid();third uuid:=gen_random_uuid();outside uuid:=gen_random_uuid();
 td date:=(now() at time zone 'Asia/Kolkata')::date;d date:=td+1;r jsonb;pair jsonb;payload jsonb;rid uuid;denied boolean;
begin
 select u.id,lower(u.email) into uid,em from auth.users u join public.inlist_v2_developers x on lower(x.email)=lower(u.email) where x.enabled and u.email_confirmed_at is not null limit 1;
 select u.id,lower(u.email) into ouid,oem from auth.users u where u.email_confirmed_at is not null and u.email is not null and not exists(select from public.inlist_v2_developers x where lower(x.email)=lower(u.email)) and not exists(select from inlist_v2_private.regional_developers x where lower(x.email)=lower(u.email)) limit 1;
 select u.id,lower(u.email) into p_uid,p_em from auth.users u where u.email_confirmed_at is not null and u.email is not null and u.id not in (uid,ouid) limit 1;
 if uid is null or ouid is null or p_uid is null then raise exception 'Three verified test principals required';end if;
 perform set_config('request.jwt.claim.sub',uid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,features,active,max_staff,developer_workflow_email_enabled,calendar_features,employee_calendar_features)
 values(orgid,'QS-'||left(orgid::text,8),'Synthetic Swap QA','hospital',array['roster','notifications','approvals'],true,10,false,array['roster'],array['roster']);
 insert into public.inlist_v2_branches(id,org_id,code,name) values(bid,orgid,'MAIN','QA Main'),(otherbid,orgid,'OTHER','QA Other');
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,auth_id,branch_id,manager_id) values
 (oid,orgid,oem,'OWNER','QA Owner','owner',ouid,bid,null),(mid,orgid,em,'QA001','QA Morning','employee',uid,bid,oid),
 (pid,orgid,p_em,'QA002','QA Evening','employee',p_uid,bid,oid),(third,orgid,'third@example.invalid','QA003','QA Night','employee',null,bid,oid),(outside,orgid,'outside@example.invalid','QA004','Other branch','employee',null,otherbid,oid);
 update public.inlist_v2_members set designation='QA Nurse' where org_id=orgid and role<>'owner';
 insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off,shift_blocks)
 select orgid,member_id,x::date,(x::date+st) at time zone 'Asia/Kolkata',((x::date+case when en<st then 1 else 0 end)+en) at time zone 'Asia/Kolkata',
 shift,true,false,jsonb_build_array(jsonb_build_object('type',lower(shift),'name',shift,'place',place,'start_at',(x::date+st) at time zone 'Asia/Kolkata','end_at',((x::date+case when en<st then 1 else 0 end)+en) at time zone 'Asia/Kolkata'))
 from generate_series(td::timestamp,(td+5)::timestamp,interval '1 day')x cross join (values(mid,time '08:00',time '14:00','Morning','QA M'),(pid,time '14:00',time '20:00','Evening','QA E'),(third,time '20:00',time '08:00','Night','QA N'),(outside,time '14:00',time '20:00','Evening','QA O')) v(member_id,st,en,shift,place);
 r=public.inlist_v2_shift_swap(orgid,'status',jsonb_build_object('date',d));if (r->>'developer_enabled')::boolean or (r->>'owner_enabled')::boolean then raise exception 'Default must be OFF';end if;
 denied=false;begin perform public.inlist_v2_shift_swap(orgid,'preview',jsonb_build_object('date',d,'partner_id',pid));exception when others then denied=true;end;if not denied then raise exception 'Default gate bypass';end if;
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 denied=false;begin perform public.inlist_v2_shift_swap(orgid,'policy_save',jsonb_build_object('enabled',true,'monthly_limit',2,'advance_days',3,'reason','QA owner'));exception when others then denied=true;end;if not denied then raise exception 'Owner bypassed Developer';end if;
 perform set_config('request.jwt.claim.sub',uid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated')::text,true);
 perform public.inlist_v2_shift_swap(orgid,'policy_save',jsonb_build_object('developer',true,'enabled',true,'monthly_limit',3,'advance_days',4,'reason','QA developer'));
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 denied=false;begin perform public.inlist_v2_shift_swap(orgid,'policy_save',jsonb_build_object('enabled',true,'monthly_limit',4,'advance_days',3,'reason','QA excess'));exception when others then denied=true;end;if not denied then raise exception 'Owner could exceed cap';end if;
 perform public.inlist_v2_shift_swap(orgid,'policy_save',jsonb_build_object('enabled',true,'monthly_limit',2,'advance_days',3,'reason','QA owner'));
 perform set_config('request.jwt.claim.sub',uid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated')::text,true);
 r=public.inlist_v2_shift_swap(orgid,'search',jsonb_build_object('date',d,'q','QA002'));
 if jsonb_array_length(r->'rows')<>1 or r#>>'{rows,0,id}'<>pid::text then raise exception 'Search mismatch %',r;end if;
 r=public.inlist_v2_shift_swap(orgid,'search',jsonb_build_object('date',d,'q','Other branch'));
 if jsonb_array_length(r->'rows')<>0 then raise exception 'Cross branch search leaked';end if;
 denied=false;begin perform public.inlist_v2_shift_swap(orgid,'preview',jsonb_build_object('date',td+4,'partner_id',pid));exception when others then denied=true;end;if not denied then raise exception 'Advance gate bypass';end if;
 -- Same day earlier than either start: 08:00 duty must not accept requests after it starts.
 update public.inlist_v2_rosters set start_at=now()-interval '2 hours',end_at=now()+interval '1 hour' where org_id=orgid and member_id=mid and work_date=td;
 denied=false;begin perform public.inlist_v2_shift_swap(orgid,'preview',jsonb_build_object('date',td,'partner_id',pid));exception when others then denied=true;end;if not denied then raise exception 'Started shift permitted';end if;
 pair=public.inlist_v2_shift_swap(orgid,'preview',jsonb_build_object('date',d,'partner_id',pid));
 if pair#>>'{own,shift_name}'<>'Morning' or pair#>>'{partner,shift_name}'<>'Evening' or (pair->>'cutoff')::timestamptz<>(d+time '08:00') at time zone 'Asia/Kolkata' then raise exception 'Wrong preview/cutoff';end if;
 payload=jsonb_build_object('kind','swap','start_date',d,'end_date',d,'partner_id',pid,'reason','QA swap','own_version',pair#>>'{own,version}','partner_version',pair#>>'{partner,version}');
 denied=false;begin perform public.inlist_v2_action('request_create',orgid,payload-'own_version');exception when others then denied=true;end;if not denied then raise exception 'Preview bypass';end if;
 r=public.inlist_v2_action('request_create',orgid,payload);rid=(r->>'id')::uuid;
 r=public.inlist_v2_shift_swap(orgid,'status',jsonb_build_object('date',d));if (r->>'used')::int<>1 then raise exception 'Requester reservation missing';end if;
 perform set_config('request.jwt.claim.sub',p_uid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',p_uid,'role','authenticated')::text,true);
 r=public.inlist_v2_shift_swap(orgid,'status',jsonb_build_object('date',d));if (r->>'used')::int<>1 then raise exception 'Partner reservation missing';end if;
 denied=false;begin perform public.inlist_v2_shift_swap(orgid,'preview',jsonb_build_object('date',d,'partner_id',third));exception when others then denied=true;end;if not denied then raise exception 'Partner could double swap same day';end if;
 perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','partner_accept'));
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','approved'));
 if not exists(select from public.inlist_v2_rosters where org_id=orgid and member_id=mid and work_date=d and shift_name='Evening' and shift_blocks#>>'{0,place}'='QA E') or not exists(select from public.inlist_v2_rosters where org_id=orgid and member_id=pid and work_date=d and shift_name='Morning' and shift_blocks#>>'{0,place}'='QA M') then raise exception 'Both full schedules not exchanged';end if;
 -- Another date: change a roster after preview; submitting the stale version must fail.
 perform set_config('request.jwt.claim.sub',uid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated')::text,true);
 pair=public.inlist_v2_shift_swap(orgid,'preview',jsonb_build_object('date',d+1,'partner_id',pid));
 update public.inlist_v2_rosters set shift_name='Changed Evening' where org_id=orgid and member_id=pid and work_date=d+1;
 denied=false;begin perform public.inlist_v2_action('request_create',orgid,payload||jsonb_build_object('start_date',d+1,'end_date',d+1,'own_version',pair#>>'{own,version}','partner_version',pair#>>'{partner,version}'));exception when others then denied=true;end;if not denied then raise exception 'Stale preview bypass';end if;
 pair=public.inlist_v2_shift_swap(orgid,'preview',jsonb_build_object('date',d+1,'partner_id',pid));
 r=public.inlist_v2_action('request_create',orgid,payload||jsonb_build_object('start_date',d+1,'end_date',d+1,'own_version',pair#>>'{own,version}','partner_version',pair#>>'{partner,version}'));rid=(r->>'id')::uuid;
 if date_trunc('month',d)=date_trunc('month',d+2) then denied=false;begin perform public.inlist_v2_shift_swap(orgid,'preview',jsonb_build_object('date',d+2,'partner_id',third));exception when others then denied=true;end;if not denied then raise exception 'Calendar month limit bypass';end if;end if;
 -- Revoking a gate after submission must block final approval (but not cancellation).
 perform public.inlist_v2_shift_swap(orgid,'policy_save',jsonb_build_object('developer',true,'enabled',false,'monthly_limit',3,'advance_days',4,'reason','QA pause'));
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 denied=false;begin perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','approved'));exception when others then denied=true;end;if not denied then raise exception 'Approval after disabled gate';end if;
 perform set_config('request.jwt.claim.sub',uid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated')::text,true);
 perform public.inlist_v2_shift_swap(orgid,'policy_save',jsonb_build_object('developer',true,'enabled',true,'monthly_limit',3,'advance_days',4,'reason','QA reopen'));
 -- Emulate corrected duty data after request, before final approval.
 update public.inlist_v2_rosters set shift_name='Corrected after request' where org_id=orgid and member_id=pid and work_date=d+1;
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 denied=false;begin perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','approved'));exception when others then denied=true;end;if not denied then raise exception 'Final approval after stale roster';end if;
 perform set_config('request.jwt.claim.sub',uid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated')::text,true);
 perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','cancelled'));
 r=public.inlist_v2_shift_swap(orgid,'status',jsonb_build_object('date',d));if (r->>'used')::int<>1 then raise exception 'Cancelled reservation not released';end if;
 -- Developer individual lock and zero limit.
 perform public.inlist_v2_shift_swap(orgid,'staff_save',jsonb_build_object('developer',true,'member_id',mid,'monthly_limit',0,'locked',true,'reason','QA lock'));
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 denied=false;begin perform public.inlist_v2_shift_swap(orgid,'staff_save',jsonb_build_object('member_id',mid,'monthly_limit',3,'reason','QA bypass'));exception when others then denied=true;end;if not denied then raise exception 'Developer staff lock bypassed';end if;
 if has_function_privilege('anon','public.inlist_v2_shift_swap(uuid,text,jsonb)','execute') then raise exception 'Anonymous swap RPC exposed';end if;
end $qa$;
select 'PASS: dual permission, search/branch isolation, advance and cutoff, preview versions, partner acceptance, both rosters swapped, both monthly reservations, cancel and developer lock' result;
