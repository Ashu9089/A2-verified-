-- Rollback fixtures: draft -> view grant -> receipt-only signature -> immutable received access.
do $qa$
declare duid uuid;dem text;ouid uuid;oem text;eu uuid;eem text;orgid uuid:=gen_random_uuid();bid uuid:=gen_random_uuid();oid uuid:=gen_random_uuid();mid uuid:=gen_random_uuid();mid2 uuid:=gen_random_uuid();
 lid uuid;other1 uuid;other2 uuid;r jsonb;l jsonb;p jsonb;receipt text;hashval text;denied boolean;sig jsonb:='[[[20,20],[35,40],[65,60],[100,30],[160,45],[200,60]]]'::jsonb;
begin
 select u.id,lower(u.email) into duid,dem from auth.users u join public.inlist_v2_developers d on lower(d.email)=lower(u.email) where d.enabled and u.email_confirmed_at is not null limit 1;
 select u.id,lower(u.email) into ouid,oem from auth.users u where u.email_confirmed_at is not null and u.email is not null and not exists(select from public.inlist_v2_developers d where lower(d.email)=lower(u.email)) and not exists(select from inlist_v2_private.regional_developers x where lower(x.email)=lower(u.email)) limit 1;
 select u.id,lower(u.email) into eu,eem from auth.users u where u.email_confirmed_at is not null and u.email is not null and u.id not in(duid,ouid) and not exists(select from public.inlist_v2_developers d where lower(d.email)=lower(u.email)) and not exists(select from inlist_v2_private.regional_developers x where lower(x.email)=lower(u.email)) limit 1;
 if duid is null or ouid is null or eu is null then raise exception 'Verified test principals unavailable';end if;
 perform set_config('request.jwt.claim.sub',duid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',duid,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,features,active,max_staff,developer_workflow_email_enabled,appointment_center_enabled)
 values(orgid,'QA-'||left(orgid::text,8),'Synthetic appointment receipt QA','hospital',array['appointment','notifications','profile'],true,10,false,false);
 insert into public.inlist_v2_branches(id,org_id,code,name) values(bid,orgid,'MAIN','QA Ward');
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,auth_id,branch_id,designation,department,appointment_access)
 values(oid,orgid,oem,'OWNER','QA Owner','owner',ouid,bid,'Owner','Admin',false),(mid,orgid,eem,'QA001','QA Staff','employee',eu,bid,'Staff Nurse','Nursing',false),
 (mid2,orgid,'qa-appt-second@example.invalid','QA002','QA Second','employee',null,bid,'Technician','Lab',false);
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 perform public.inlist_v2_appointment_center(orgid,'settings',jsonb_build_object('enabled',true));
 p=jsonb_build_object('member_id',mid,'reference','QA/APP/ONE','letter_date','2026-12-28','effective_date','2027-01-01','monthly_gross',20000,'position','Staff Nurse','posting','QA Ward','signatory_name','QA Owner','signatory_role','Owner','terms','Synthetic confidential terms for a test appointment only.');
 r=public.inlist_v2_appointment_center(orgid,'draft_save',p);lid=(r->>'id')::uuid;
 l=public.inlist_v2_appointment_center(orgid,'get',jsonb_build_object('id',lid));
 if l->>'state'<>'draft' or (l->>'view_enabled')::boolean or l#>>'{payload,terms}' is null then raise exception 'Owner draft visibility wrong';end if;
 perform set_config('request.jwt.claim.sub',eu::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',eu,'role','authenticated')::text,true);
 denied=false;begin perform public.inlist_v2_appointment_center(orgid,'get',jsonb_build_object('id',lid));exception when others then denied=true;end;if not denied then raise exception 'Staff leaked draft before permission';end if;
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 perform public.inlist_v2_appointment_center(orgid,'letter_permission',jsonb_build_object('id',lid,'version',1,'enabled',true,'confirmed',true));
 if not exists(select from inlist_v2_private.appointment_letters where id=lid and state='issued' and view_enabled and letter_hash is not null) then raise exception 'Draft grant did not freeze reviewed letter';end if;
 -- Individual unsigned permission can be switched off and then back on.
 perform public.inlist_v2_appointment_center(orgid,'letter_permission',jsonb_build_object('id',lid,'version',1,'enabled',false,'confirmed',true));
 perform public.inlist_v2_appointment_center(orgid,'letter_permission',jsonb_build_object('id',lid,'version',1,'enabled',true,'confirmed',true));
 perform set_config('request.jwt.claim.sub',eu::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',eu,'role','authenticated')::text,true);
 l=public.inlist_v2_appointment_center(orgid,'get',jsonb_build_object('id',lid));hashval=l->>'letter_hash';
 if not (l->>'receipt_required')::boolean or l#>>'{payload,terms}' is not null or l#>>'{payload,monthly_gross}' is not null or l#>>'{payload,employee_name}'<>'QA Staff' then raise exception 'Unsigned letter content leaked %',l;end if;
 denied=false;begin perform public.inlist_v2_appointment_center(orgid,'pdf',jsonb_build_object('id',lid));exception when others then denied=true;end;if not denied then raise exception 'Unsigned PDF allowed';end if;
 denied=false;begin perform public.inlist_v2_appointment_center(orgid,'accept',jsonb_build_object('id',lid,'letter_hash',hashval,'confirmed',true,'signature','[]'::jsonb));exception when others then denied=true;end;if not denied then raise exception 'Blank signature accepted';end if;
 perform public.inlist_v2_appointment_center(orgid,'accept',jsonb_build_object('id',lid,'letter_hash',hashval,'confirmed',true,'signature',sig));
 l=public.inlist_v2_appointment_center(orgid,'get',jsonb_build_object('id',lid));receipt=l->>'receipt_hash';
 if l->>'state'<>'accepted' or l->>'receipt_kind'<>'receipt_only' or l#>>'{payload,terms}' is null or receipt is null or l->>'letter_hash'<>hashval then raise exception 'Signed receipt did not unlock full exact letter';end if;
 r=public.inlist_v2_appointment_center(orgid,'pdf',jsonb_build_object('id',lid));if r->>'receipt_hash'<>receipt then raise exception 'Signed PDF receipt mismatch';end if;
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 denied=false;begin perform public.inlist_v2_appointment_center(orgid,'letter_permission',jsonb_build_object('id',lid,'version',1,'enabled',false,'confirmed',true));exception when others then denied=true;end;if not denied then raise exception 'Owner turned off received letter';end if;
 denied=false;begin perform public.inlist_v2_appointment_center(orgid,'permission',jsonb_build_object('member_id',mid,'enabled',false));exception when others then denied=true;end;if not denied then raise exception 'Owner staff permission bypass';end if;
 denied=false;begin update public.inlist_v2_members set appointment_access=false where id=mid;exception when others then denied=true;end;if not denied then raise exception 'Legacy direct member permission bypassed guard';end if;
 perform public.inlist_v2_appointment_center(orgid,'settings',jsonb_build_object('enabled',false));
 perform set_config('request.jwt.claim.sub',eu::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',eu,'role','authenticated')::text,true);
 r=public.inlist_v2_appointment_center(orgid,'capabilities','{}');if not (r->>'view')::boolean or (r->>'enabled')::boolean then raise exception 'Received permission lost when Owner disabled Center';end if;
 r=public.inlist_v2_appointment_center(orgid,'get',jsonb_build_object('id',lid));if r->>'receipt_hash'<>receipt then raise exception 'Received letter unavailable after center off';end if;
 r=public.inlist_v2_snapshot(orgid);if not (r->>'appointment_received_access')::boolean then raise exception 'Received appointment navigation missing';end if;
 -- Bulk enable/release reviewed drafts, bulk off only unsigned.
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 perform public.inlist_v2_appointment_center(orgid,'settings',jsonb_build_object('enabled',true));
 r=public.inlist_v2_appointment_center(orgid,'draft_save',p||jsonb_build_object('member_id',mid2,'reference','QA/APP/TWO'));other1=(r->>'id')::uuid;
 r=public.inlist_v2_appointment_center(orgid,'draft_save',p||jsonb_build_object('reference','QA/APP/THREE'));other2=(r->>'id')::uuid;
 r=public.inlist_v2_appointment_center(orgid,'bulk_preview','{}');if (r->>'drafts')::int<>2 or (r->>'received_locked')::int<>1 then raise exception 'Bulk preview mismatch %',r;end if;
 r=public.inlist_v2_appointment_center(orgid,'bulk_permission',jsonb_build_object('cutoff',r->>'cutoff','enabled',true,'include_drafts',true,'confirmed',true));
 if (r->>'changed')::int<>2 or (r->>'remaining')::int<>0 or (select count(*) from inlist_v2_private.appointment_letters where id in(other1,other2) and state='issued' and view_enabled)<>2 then raise exception 'Bulk grant failed %',r;end if;
 r=public.inlist_v2_appointment_center(orgid,'bulk_preview','{}');
 r=public.inlist_v2_appointment_center(orgid,'bulk_permission',jsonb_build_object('cutoff',r->>'cutoff','enabled',false,'include_drafts',false,'confirmed',true));
 if (r->>'changed')::int<>2 or (select count(*) from inlist_v2_private.appointment_letters where id in(other1,other2) and not view_enabled)<>2 or not exists(select from inlist_v2_private.appointment_letters where id=lid and state='accepted' and view_enabled) then raise exception 'Bulk off changed received letter or missed unsigned';end if;
 -- Only Developer trash hides received and turns off member gate when no other visible letters remain.
 perform set_config('request.jwt.claim.sub',duid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',duid,'role','authenticated')::text,true);
 select to_jsonb(x) into l from inlist_v2_private.appointment_letters x where id=lid;
 perform public.inlist_v2_developer_appointment(orgid,'trash',jsonb_build_object('id',lid,'row_version',md5(l::text),'reason','QA mistaken letter','confirmed',true));
 if not exists(select from inlist_v2_private.appointment_letters where id=lid and deleted_at is not null and not view_enabled and receipt_hash=receipt) or (select appointment_access from public.inlist_v2_members where id=mid) then raise exception 'Developer trash did not close received access or preserve receipt';end if;
 perform set_config('request.jwt.claim.sub',eu::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',eu,'role','authenticated')::text,true);
 denied=false;begin perform public.inlist_v2_appointment_center(orgid,'get',jsonb_build_object('id',lid));exception when others then denied=true;end;if not denied then raise exception 'Trashed receipt still visible';end if;
 perform set_config('request.jwt.claim.sub',duid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',duid,'role','authenticated')::text,true);
 select to_jsonb(x) into l from inlist_v2_private.appointment_letters x where id=lid;
 perform public.inlist_v2_developer_appointment(orgid,'restore',jsonb_build_object('id',lid,'row_version',md5(l::text),'reason','QA restore','confirmed',true));
 if not exists(select from inlist_v2_private.appointment_letters where id=lid and deleted_at is null and state='accepted' and receipt_hash=receipt) or not (select appointment_access from public.inlist_v2_members where id=mid) then raise exception 'Restore receipt failed';end if;
end $qa$;
select 'PASS: draft per-letter grant, hidden unsigned contents/PDF, receipt-only signature, Owner lock including Center off, all-staff bulk permission, Developer trash/revoke/restore' result;
