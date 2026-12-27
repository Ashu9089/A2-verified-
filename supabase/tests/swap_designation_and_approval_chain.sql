-- Synthetic fixtures only; transaction rolls back all requests, policies, notifications and roster writes.
do $qa$
declare duid uuid;dem text;ouid uuid;oem text;pu uuid;pe text;gu uuid;ge text;orgid uuid:=gen_random_uuid();bid uuid:=gen_random_uuid();
 ownid uuid:=gen_random_uuid();m uuid:=gen_random_uuid();p uuid:=gen_random_uuid();mgr uuid:=gen_random_uuid();other uuid:=gen_random_uuid();same uuid:=gen_random_uuid();dual uuid:=gen_random_uuid();
 td date:=(now() at time zone 'Asia/Kolkata')::date;d date:=td+1;rid uuid;r jsonb;pair jsonb;pay jsonb;denied boolean;
begin
 select u.id,lower(u.email) into duid,dem from auth.users u join public.inlist_v2_developers x on lower(x.email)=lower(u.email) where x.enabled and u.email_confirmed_at is not null limit 1;
 select u.id,lower(u.email) into ouid,oem from auth.users u where u.email_confirmed_at is not null and u.email is not null and not exists(select from public.inlist_v2_developers x where lower(x.email)=lower(u.email)) and not exists(select from inlist_v2_private.regional_developers x where lower(x.email)=lower(u.email)) limit 1;
 select u.id,lower(u.email) into pu,pe from auth.users u where u.email_confirmed_at is not null and u.email is not null and u.id not in(duid,ouid) limit 1;
 select u.id,lower(u.email) into gu,ge from auth.users u where u.email_confirmed_at is not null and u.email is not null and u.id not in(duid,ouid,pu) limit 1;
 if duid is null or ouid is null or pu is null or gu is null then raise exception 'Four verified QA principals required';end if;
 perform set_config('request.jwt.claim.sub',duid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',duid,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,features,active,max_staff,developer_workflow_email_enabled,owner_request_email,calendar_features,employee_calendar_features,role_permissions)
 values(orgid,'QW-'||left(orgid::text,8),'Synthetic approval route QA','hospital',array['roster','notifications','approvals'],true,12,false,true,array['roster'],array['roster'],'{"incharge":["approvals","roster"]}');
 insert into public.inlist_v2_branches(id,org_id,code,name) values(bid,orgid,'MAIN','QA Branch');
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,auth_id,branch_id,manager_id,designation) values
 (ownid,orgid,oem,'OWNER','QA Owner','owner',ouid,bid,null,'Owner'),(mgr,orgid,ge,'QAMGR','QA Manager','incharge',gu,bid,ownid,'Supervisor'),
 (m,orgid,dem,'QA001','QA Nurse Morning','employee',duid,bid,mgr,'Staff Nurse'),(p,orgid,pe,'QA002','QA Nurse Evening','employee',pu,bid,mgr,' staff   NURSE '),
 (other,orgid,'other-qa@example.invalid','QA003','QA Technician','employee',null,bid,mgr,'Lab Technician'),(same,orgid,'same-qa@example.invalid','QA004','QA Nurse Same Shift','employee',null,bid,mgr,'STAFF NURSE'),
 (dual,orgid,'dual-qa@example.invalid','QA005','QA Nurse Double Shift','employee',null,bid,mgr,'Staff Nurse');
 insert into public.inlist_v2_rosters(org_id,member_id,work_date,start_at,end_at,shift_name,published,is_weekly_off,shift_blocks)
 select orgid,member_id,x::date,(x::date+st) at time zone 'Asia/Kolkata',(x::date+en) at time zone 'Asia/Kolkata',shift,true,false,
 case when member_id=dual then jsonb_build_array(jsonb_build_object('type','morning','name','Morning','place','QA Dual','start_at',(x::date+time '08:00') at time zone 'Asia/Kolkata','end_at',(x::date+time '14:00') at time zone 'Asia/Kolkata'),jsonb_build_object('type','evening','name','Evening','place','QA Dual','start_at',(x::date+time '14:00') at time zone 'Asia/Kolkata','end_at',(x::date+time '20:00') at time zone 'Asia/Kolkata'))
 else jsonb_build_array(jsonb_build_object('type',typ,'name',shift,'place',place,'start_at',(x::date+st) at time zone 'Asia/Kolkata','end_at',(x::date+en) at time zone 'Asia/Kolkata')) end
 from generate_series((td+1)::timestamp,(td+5)::timestamp,interval '1 day')x cross join (values
 (m,time '08:00',time '14:00','Morning','morning','QA Ward A'),(p,time '14:00',time '20:00','Evening','evening','QA Ward B'),
 (other,time '14:00',time '20:00','Evening','evening','Lab'),(same,time '09:00',time '15:00','Morning','morning','Different place'),
 (dual,time '08:00',time '20:00','Morning + Evening','other','QA Dual')) v(member_id,st,en,shift,typ,place);
 pay=jsonb_build_object('enabled',true,'monthly_limit',5,'advance_days',7,'reason','QA configure');
 perform public.inlist_v2_shift_swap(orgid,'policy_save',pay||jsonb_build_object('developer',true));
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 denied=false;begin perform public.inlist_v2_shift_swap(orgid,'policy_save',pay||jsonb_build_object('approval_mode','peer_only'));exception when others then denied=true;end;if not denied then raise exception 'Owner bypassed Developer peer-only permission';end if;
 perform public.inlist_v2_shift_swap(orgid,'policy_save',pay||jsonb_build_object('approval_mode','manager_owner'));
 perform set_config('request.jwt.claim.sub',duid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',duid,'role','authenticated')::text,true);
 r=public.inlist_v2_shift_swap(orgid,'search',jsonb_build_object('date',d));
 if jsonb_array_length(r->'rows')<>1 or r#>>'{rows,0,id}'<>p::text then raise exception 'Wrong designation/shift candidate list %',r;end if;
 update public.inlist_v2_rosters set shift_blocks=null,shift_name='M' where org_id=orgid and member_id=same and work_date=d;
 foreach rid in array array[other,same,dual] loop
  denied=false;begin perform public.inlist_v2_shift_swap(orgid,'preview',jsonb_build_object('date',d,'partner_id',rid));exception when others then denied=true;end;
  if not denied then raise exception 'Wrong designation or overlapping shift preview allowed';end if;
 end loop;
 pair=public.inlist_v2_shift_swap(orgid,'preview',jsonb_build_object('date',d,'partner_id',p));pay=jsonb_build_object('kind','swap','start_date',d,'end_date',d,'partner_id',p,'reason','QA full chain','own_version',pair#>>'{own,version}','partner_version',pair#>>'{partner,version}');
 r=public.inlist_v2_action('request_create',orgid,pay);rid=(r->>'id')::uuid;
 if not exists(select from public.inlist_v2_requests where id=rid and details->>'approval_mode'='manager_owner' and manager_id=mgr) then raise exception 'Default full chain not recorded';end if;
 if exists(select from public.inlist_v2_notifications where org_id=orgid and member_id in(mgr,ownid)) then raise exception 'Manager/owner notified before colleague acceptance';end if;
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 denied=false;begin perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','approved'));exception when others then denied=true;end;if not denied then raise exception 'Owner skipped colleague acceptance';end if;
 perform set_config('request.jwt.claim.sub',pu::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',pu,'role','authenticated')::text,true);
 perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','partner_accept'));
 if not exists(select from public.inlist_v2_notifications where org_id=orgid and member_id=mgr) then raise exception 'Manager not notified after acceptance';end if;
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 denied=false;begin perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','approved'));exception when others then denied=true;end;if not denied then raise exception 'Owner skipped reporting manager';end if;
 perform set_config('request.jwt.claim.sub',gu::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',gu,'role','authenticated')::text,true);
 perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','approved'));
 if not exists(select from public.inlist_v2_requests where id=rid and status='manager_approved') or not exists(select from public.inlist_v2_rosters where org_id=orgid and member_id=m and work_date=d and shift_name='Morning') then raise exception 'Manager stage swapped before Owner';end if;
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','approved'));
 if not exists(select from public.inlist_v2_rosters where org_id=orgid and member_id=m and work_date=d and shift_name='Evening') then raise exception 'Owner final did not swap';end if;
 -- Permit direct Owner and peer-only modes, with independently explicit owner selection.
 perform set_config('request.jwt.claim.sub',duid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',duid,'role','authenticated')::text,true);
 perform public.inlist_v2_shift_swap(orgid,'policy_save',jsonb_build_object('developer',true,'enabled',true,'monthly_limit',5,'advance_days',7,'allow_skip_manager',true,'allow_peer_final',true,'reason','QA allow shortcuts'));
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 perform public.inlist_v2_shift_swap(orgid,'policy_save',jsonb_build_object('enabled',true,'monthly_limit',5,'advance_days',7,'approval_mode','owner_only','reason','QA direct owner'));
 perform set_config('request.jwt.claim.sub',duid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',duid,'role','authenticated')::text,true);
 pair=public.inlist_v2_shift_swap(orgid,'preview',jsonb_build_object('date',d+1,'partner_id',p));
 r=public.inlist_v2_action('request_create',orgid,pay||jsonb_build_object('start_date',d+1,'end_date',d+1,'own_version',pair#>>'{own,version}','partner_version',pair#>>'{partner,version}'));rid=(r->>'id')::uuid;
 if not exists(select from public.inlist_v2_requests where id=rid and details->>'approval_mode'='owner_only' and manager_id is null) then raise exception 'Skip-manager route not saved';end if;
 perform set_config('request.jwt.claim.sub',pu::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',pu,'role','authenticated')::text,true);
 perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','partner_accept'));
 perform set_config('request.jwt.claim.sub',gu::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',gu,'role','authenticated')::text,true);
 denied=false;begin perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','approved'));exception when others then denied=true;end;if not denied then raise exception 'Manager finalized owner-only swap';end if;
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','approved'));
 perform public.inlist_v2_shift_swap(orgid,'policy_save',jsonb_build_object('enabled',true,'monthly_limit',5,'advance_days',7,'approval_mode','peer_only','reason','QA colleague final'));
 perform set_config('request.jwt.claim.sub',duid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',duid,'role','authenticated')::text,true);
 pair=public.inlist_v2_shift_swap(orgid,'preview',jsonb_build_object('date',d+2,'partner_id',p));
 r=public.inlist_v2_action('request_create',orgid,pay||jsonb_build_object('start_date',d+2,'end_date',d+2,'own_version',pair#>>'{own,version}','partner_version',pair#>>'{partner,version}'));rid=(r->>'id')::uuid;
 perform set_config('request.jwt.claim.sub',pu::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',pu,'role','authenticated')::text,true);
 perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','partner_accept'));
 if not exists(select from public.inlist_v2_requests where id=rid and status='approved' and decision_by=p) or not exists(select from public.inlist_v2_rosters where org_id=orgid and member_id=m and work_date=d+2 and shift_name='Evening') or not exists(select from public.inlist_v2_rosters where org_id=orgid and member_id=p and work_date=d+2 and shift_name='Morning') then raise exception 'Peer-only did not exchange both rosters';end if;
 -- A later designation change and Developer shortcut revocation cannot silently complete a pending swap.
 perform set_config('request.jwt.claim.sub',duid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',duid,'role','authenticated')::text,true);
 pair=public.inlist_v2_shift_swap(orgid,'preview',jsonb_build_object('date',d+3,'partner_id',p));
 r=public.inlist_v2_action('request_create',orgid,pay||jsonb_build_object('start_date',d+3,'end_date',d+3,'own_version',pair#>>'{own,version}','partner_version',pair#>>'{partner,version}'));rid=(r->>'id')::uuid;
 update public.inlist_v2_members set designation='Lab Technician' where id=p;
 perform set_config('request.jwt.claim.sub',pu::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',pu,'role','authenticated')::text,true);
 denied=false;begin perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','partner_accept'));exception when others then denied=true;end;if not denied then raise exception 'Changed designation accepted';end if;
 update public.inlist_v2_members set designation='Staff Nurse' where id=p;
 perform set_config('request.jwt.claim.sub',duid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',duid,'role','authenticated')::text,true);
 perform public.inlist_v2_shift_swap(orgid,'policy_save',jsonb_build_object('developer',true,'enabled',true,'monthly_limit',5,'advance_days',7,'allow_skip_manager',true,'allow_peer_final',false,'reason','QA revoke peer final'));
 perform set_config('request.jwt.claim.sub',pu::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',pu,'role','authenticated')::text,true);
 denied=false;begin perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','partner_accept'));exception when others then denied=true;end;if not denied then raise exception 'Revoked shortcut approved';end if;
 perform set_config('request.jwt.claim.sub',duid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',duid,'role','authenticated')::text,true);
 perform public.inlist_v2_action('request_decide',orgid,jsonb_build_object('id',rid,'decision','cancelled'));
 if has_function_privilege('authenticated','inlist_v2_private.swap_peer_complete(uuid,uuid,uuid)','execute') then raise exception 'Private automatic completion exposed';end if;
end $qa$;
select 'PASS: designation normalization, same-shift/mixed-duty rejection, colleague-first, manager and Owner, Developer-gated direct Owner and peer-only approval' result;
