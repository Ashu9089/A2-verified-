-- Run only in a disposable fixture database with the V57 migration applied.
do $qa$
declare
  oa uuid:=gen_random_uuid();ob uuid:=gen_random_uuid();ba uuid:=gen_random_uuid();
  ownerid uuid:=gen_random_uuid();empid uuid:=gen_random_uuid();otherid uuid:=gen_random_uuid();
  ownerauth uuid:=gen_random_uuid();empauth uuid:=gen_random_uuid();
  oldid uuid:=gen_random_uuid();lid uuid;r jsonb;p jsonb;legacy jsonb;draft jsonb;issued_hash text;denied boolean;
  sig jsonb:='[[[20,20],[35,40],[65,60],[100,30],[160,45],[200,60]]]'::jsonb;
begin
 insert into auth.users(id,email,email_confirmed_at) values(ownerauth,'owner-v57@example.invalid',now()),(empauth,'staff-v57@example.invalid',now());
 insert into public.inlist_v2_organizations(id,code,name,org_type,features,active,appointment_center_enabled)
 values(oa,'QA-A','Company A','hospital',array['appointment'],true,true),(ob,'QA-B','Company B','hospital',array['appointment'],true,true);
 insert into public.inlist_v2_branches(id,org_id,code,name) values(ba,oa,'MAIN','QA Ward');
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,auth_id,branch_id,designation,department)
 values(ownerid,oa,'owner-v57@example.invalid','OWNER','QA Owner','owner',ownerauth,ba,'Owner','Admin'),
 (empid,oa,'staff-v57@example.invalid','QA001','QA Staff','employee',empauth,ba,'Nurse','Nursing'),
 (otherid,ob,'other-v57@example.invalid','QA002','Other Staff','employee',null,null,'Nurse','Nursing');
 insert into inlist_v2_private.profile_photos(org_id,kind,subject_id,image_data) values
 (oa,'company',oa,decode('001122','hex')),(ob,'company',ob,decode('334455','hex'));
 insert into inlist_v2_private.appointment_letters(id,org_id,member_id,reference,state,payload,created_by,letter_hash,receipt_hash)
 values(oldid,oa,empid,'QA/OLD','accepted','{"company":"Company A","terms":"Legacy immutable terms"}',ownerauth,'legacy-hash','legacy-receipt');
 select to_jsonb(l) into legacy from inlist_v2_private.appointment_letters l where id=oldid;
 perform set_config('request.jwt.claim.sub',ownerauth::text,true);
 p=jsonb_build_object('member_id',empid,'reference','QA/NEW','letter_date','2026-12-29','effective_date','2027-01-01','monthly_gross',20000,'position','Nurse','posting','QA Ward','signatory_name','QA Owner','signatory_role','Owner','terms','Synthetic confidential terms for test only.','company_address',E'Address\nphone\nwebsite','letterhead_subtitle','Legal unit','letterhead_footer','Care and service','letterhead_tagline','Commitment to care','letterhead_logo','MALICIOUS_OR_OTHER_TENANT_VALUE');
 r=public.inlist_v2_appointment_center(oa,'draft_save',p);lid=(r->>'id')::uuid;
 r=public.inlist_v2_appointment_center(oa,'get',jsonb_build_object('id',lid));draft=r->'payload';
 if draft->>'letterhead_version'<>'1' or draft->>'letterhead_logo'<>'ABEi' or draft->>'letterhead_subtitle'<>'Legal unit'
 or draft->>'letterhead_footer'<>'Care and service' or draft->>'letterhead_tagline'<>'Commitment to care' then raise exception 'Wrong authorized letterhead snapshot: %',draft;end if;
 r=public.inlist_v2_appointment_center(oa,'staff_detail',jsonb_build_object('member_id',empid));
 if r#>>'{letterhead_defaults,letterhead_subtitle}'<>'Legal unit' or r#>>'{letterhead_defaults,letterhead_tagline}'<>'Commitment to care' or r#>>'{letterhead_defaults,letterhead_logo}' is not null or r#>>'{letterhead_defaults,employee_name}' is not null then raise exception 'Wrong default branding scope';end if;
 -- A company logo change after review must not change the frozen draft/issued version.
 update inlist_v2_private.profile_photos set image_data=decode('aabbcc','hex') where org_id=oa and subject_id=oa;
 perform public.inlist_v2_appointment_center(oa,'issue',jsonb_build_object('id',lid,'version',1,'confirmed',true,'enable_staff',true));
 perform set_config('request.jwt.claim.sub',empauth::text,true);
 r=public.inlist_v2_appointment_center(oa,'get',jsonb_build_object('id',lid));issued_hash=r->>'letter_hash';
 if r#>>'{payload,letterhead_logo}' is not null or r#>>'{payload,terms}' is not null or not (r->>'receipt_required')::boolean then raise exception 'Unsigned letter exposed';end if;
 denied=false;begin perform public.inlist_v2_appointment_center(oa,'pdf',jsonb_build_object('id',lid));exception when others then denied=true;end;if not denied then raise exception 'Unsigned PDF allowed';end if;
 perform public.inlist_v2_appointment_center(oa,'accept',jsonb_build_object('id',lid,'letter_hash',issued_hash,'confirmed',true,'signature',sig));
 r=public.inlist_v2_appointment_center(oa,'pdf',jsonb_build_object('id',lid));
 if r#>>'{payload,letterhead_logo}'<>'ABEi' or r->>'letter_hash'<>issued_hash or r->>'receipt_hash' is null or r->>'state'<>'accepted' then raise exception 'Frozen letterhead or signed receipt changed';end if;
 if (select to_jsonb(l) from inlist_v2_private.appointment_letters l where id=oldid) is distinct from legacy then raise exception 'Legacy letter changed';end if;
 denied=false;begin perform public.inlist_v2_appointment_center(ob,'get',jsonb_build_object('id',lid));exception when others then denied=true;end;if not denied then raise exception 'Cross-company letter leaked';end if;
end $qa$;
