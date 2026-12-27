-- Rollback fixture: Developer-only rolling limit and optional fixed date range.
do $qa$
declare uid uuid;em text;ouid uuid;oem text;orgid uuid:=gen_random_uuid();bid uuid:=gen_random_uuid();ownerid uuid:=gen_random_uuid();mid uuid:=gen_random_uuid();pid uuid:=gen_random_uuid();
 td date:=(now() at time zone 'Asia/Kolkata')::date;r jsonb;denied boolean;
begin
 select u.id,lower(u.email) into uid,em from auth.users u join public.inlist_v2_developers d on lower(d.email)=lower(u.email) where d.enabled and u.email_confirmed_at is not null limit 1;
 select u.id,lower(u.email) into ouid,oem from auth.users u where u.email_confirmed_at is not null and u.email is not null and not exists(select from public.inlist_v2_developers d where lower(d.email)=lower(u.email)) and not exists(select from inlist_v2_private.regional_developers x where lower(x.email)=lower(u.email)) limit 1;
 if uid is null or ouid is null then raise exception 'Test principals unavailable';end if;
 perform set_config('request.jwt.claim.sub',uid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,features,active,max_staff,developer_workflow_email_enabled,calendar_features)
 values(orgid,'QD-'||left(orgid::text,8),'Synthetic date-window QA','hospital',array['roster','approvals','notifications'],true,10,false,array['roster']);
 insert into public.inlist_v2_branches(id,org_id,code,name) values(bid,orgid,'MAIN','QA Branch');
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,auth_id,branch_id,manager_id,designation)
 values(ownerid,orgid,oem,'OWNER','QA Owner','owner',ouid,bid,null,'Owner'),(mid,orgid,em,'QA001','QA Morning','employee',uid,bid,ownerid,'Staff Nurse'),
 (pid,orgid,'date-window-qa@example.invalid','QA002','QA Evening','employee',null,bid,ownerid,'Staff Nurse');
 insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off)
 select orgid,m.member_id,x::date,(x::date+m.st) at time zone 'Asia/Kolkata',(x::date+m.en) at time zone 'Asia/Kolkata',m.shift,true,false
 from generate_series((td+1)::timestamp,(td+5)::timestamp,interval '1 day')x cross join(values(mid,time '08:00',time '14:00','Morning'),(pid,time '14:00',time '20:00','Evening'))m(member_id,st,en,shift);
 perform public.inlist_v2_shift_swap(orgid,'policy_save',jsonb_build_object('developer',true,'enabled',true,'monthly_limit',5,'advance_days',3,'date_from',td+2,'date_through',td+3,'reason','QA Developer date window'));
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 -- Owner's old/crafted date values have no effect; other policy controls still work.
 r=public.inlist_v2_shift_swap(orgid,'policy_save',jsonb_build_object('enabled',true,'monthly_limit',2,'advance_days',365,'date_from',td,'date_through',td+365,'approval_mode','manager_owner','reason','QA Owner attempted date change'));
 if (r->>'advance_days')::int<>3 or (r->>'date_from')::date<>td+2 or (r->>'date_through')::date<>td+3 or (r->>'owner_monthly_limit')::int<>2 then raise exception 'Owner changed the date window or could not save permitted fields';end if;
 r=public.inlist_v2_shift_swap(orgid,'policy_save',jsonb_build_object('enabled',true,'monthly_limit',3,'approval_mode','manager_owner','reason','QA Owner new form no date fields'));
 if (r->>'advance_days')::int<>3 or (r->>'owner_monthly_limit')::int<>3 then raise exception 'Owner normal settings save failed';end if;
 perform set_config('request.jwt.claim.sub',uid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',uid,'role','authenticated')::text,true);
 denied=false;begin perform public.inlist_v2_shift_swap(orgid,'preview',jsonb_build_object('date',td+1,'partner_id',pid));exception when others then denied=true;end;if not denied then raise exception 'Fixed start date bypass';end if;
 r=public.inlist_v2_shift_swap(orgid,'preview',jsonb_build_object('date',td+2,'partner_id',pid));if r#>>'{own,shift_name}'<>'Morning' then raise exception 'Allowed window rejected';end if;
 denied=false;begin perform public.inlist_v2_shift_swap(orgid,'preview',jsonb_build_object('date',td+4,'partner_id',pid));exception when others then denied=true;end;if not denied then raise exception 'Fixed end/rolling range bypass';end if;
 denied=false;begin perform public.inlist_v2_shift_swap(orgid,'policy_save',jsonb_build_object('developer',true,'enabled',true,'monthly_limit',5,'advance_days',3,'date_from',td+4,'date_through',td+1,'reason','QA reversed window'));exception when others then denied=true;end;if not denied then raise exception 'Reversed range permitted';end if;
 r=public.inlist_v2_shift_swap(orgid,'policy_save',jsonb_build_object('developer',true,'enabled',true,'monthly_limit',5,'advance_days',0,'date_from','','date_through','','reason','QA same-day only'));
 if (r->>'advance_days')::int<>0 or r->>'date_from' is not null or r->>'date_through' is not null then raise exception 'Developer could not set same-day or clear fixed dates';end if;
end $qa$;
select 'PASS: Developer-only rolling date window, optional From/Through, Owner date injection blocked, Owner other controls and both boundary checks' result;
