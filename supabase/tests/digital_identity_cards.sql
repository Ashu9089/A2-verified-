-- Synthetic rollback fixtures: capability-only public view, optional contacts,
-- owner/staff identity cards, Developer editing, revocation and expiry.
do $qa$
declare duid uuid;dem text;ouid uuid;oem text;euid uuid;eem text;orgid uuid:=gen_random_uuid();bid uuid:=gen_random_uuid();
 oid uuid:=gen_random_uuid();mid uuid:=gen_random_uuid();other uuid:=gen_random_uuid();token text;owner_token text;res jsonb;card jsonb;denied boolean;td date:=(now() at time zone 'Asia/Kolkata')::date;
begin
 select u.id,lower(u.email) into duid,dem from auth.users u join public.inlist_v2_developers d on lower(d.email)=lower(u.email) where d.enabled and u.email_confirmed_at is not null limit 1;
 select u.id,lower(u.email) into ouid,oem from auth.users u where u.email_confirmed_at is not null and u.email is not null and not exists(select from public.inlist_v2_developers d where lower(d.email)=lower(u.email)) and not exists(select from inlist_v2_private.regional_developers x where lower(x.email)=lower(u.email)) limit 1;
 select u.id,lower(u.email) into euid,eem from auth.users u where u.email_confirmed_at is not null and u.email is not null and u.id not in(duid,ouid) and not exists(select from public.inlist_v2_developers d where lower(d.email)=lower(u.email)) and not exists(select from inlist_v2_private.regional_developers x where lower(x.email)=lower(u.email)) limit 1;
 if duid is null or ouid is null or euid is null then raise exception 'Three verified test principals required';end if;
 perform set_config('request.jwt.claim.sub',duid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',duid,'role','authenticated')::text,true);
 insert into public.inlist_v2_organizations(id,code,name,org_type,features,active,max_staff,developer_city,developer_state)
 values(orgid,'QI-'||left(orgid::text,8),'Synthetic QA Hospital','hospital',array['profile','employees'],true,10,'QA City','QA State');
 insert into public.inlist_v2_branches(id,org_id,code,name) values(bid,orgid,'MAIN','QA Main');
 insert into public.inlist_v2_members(id,org_id,email,employee_code,name,role,auth_id,branch_id,designation,department,phone)
 values(oid,orgid,oem,'OWNER','QA Owner','owner',ouid,bid,'Owner','Administration','9000000000'),
 (mid,orgid,eem,'QA001','QA Employee','employee',euid,bid,'Staff Nurse','Nursing','9000000001'),
 (other,orgid,'other-card@example.invalid','QA002','QA Other','employee',null,bid,'Technician','Lab','9000000002');
 -- Developer metadata edits do not modify the account email, name or official employee code.
 perform public.inlist_v2_id_card(orgid,'branding_save',jsonb_build_object('subtitle','QA Medical Unit','accent','#8e182b','reason','QA branding'));
 perform public.inlist_v2_id_card(orgid,'save',jsonb_build_object('member_id',mid,'issued_on',td,'valid_until',td+365,'blood_group','O+','contact_email','qa-contact@example.invalid','contact_mobile','9000000099','sharing_allowed',true,'reason','QA card metadata'));
 perform public.inlist_v2_id_card(orgid,'save',jsonb_build_object('member_id',oid,'issued_on',td,'valid_until',td+365,'reason','QA owner card'));
 res=public.inlist_v2_id_card(orgid,'get',jsonb_build_object('member_id',mid));
 if not (res->>'can_edit')::boolean or (res->>'can_share')::boolean or res#>>'{card,email}'<>'qa-contact@example.invalid' or res#>>'{card,subtitle}'<>'QA Medical Unit' then raise exception 'Developer card view failed';end if;
 if (select email from public.inlist_v2_members where id=mid)<>eem then raise exception 'Login identity altered';end if;
 denied=false;begin perform public.inlist_v2_id_card(orgid,'share_enable',jsonb_build_object('member_id',mid,'confirmed',true));exception when others then denied=true;end;if not denied then raise exception 'Developer enabled somebody else public share without consent';end if;
 -- Employee can view their own card, not another employee's details.
 perform set_config('request.jwt.claim.sub',euid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',euid,'role','authenticated')::text,true);
 res=public.inlist_v2_id_card(orgid,'get','{}');
 if res#>>'{card,designation}'<>'Staff Nurse' or res#>>'{card,blood_group}'<>'O+' or res->>'share_token' is not null then raise exception 'Private staff preview failed';end if;
 denied=false;begin perform public.inlist_v2_id_card(orgid,'get',jsonb_build_object('member_id',other));exception when others then denied=true;end;if not denied then raise exception 'Cross member card leak';end if;
 denied=false;begin perform public.inlist_v2_id_card(orgid,'save',jsonb_build_object('member_id',mid,'blood_group','AB+','reason','QA forged'));exception when others then denied=true;end;if not denied then raise exception 'Staff edited audited developer metadata';end if;
 denied=false;begin perform public.inlist_v2_id_card(orgid,'share_enable','{}');exception when others then denied=true;end;if not denied then raise exception 'Share without consent';end if;
 res=public.inlist_v2_id_card(orgid,'share_enable',jsonb_build_object('confirmed',true,'include_contact',false,'include_blood',false));token=res->>'share_token';
 if token!~'^[0-9a-f]{64}$' then raise exception 'Invalid public capability';end if;
 -- Public view has only the card fields, no login, staff IDs or private contacts.
 perform set_config('request.jwt.claim.sub','',true);perform set_config('request.jwt.claims','{}',true);
 card=public.inlist_v2_id_card_public(token);
 if card is null or card->>'name'<>'QA Employee' or card->>'employee_code'<>'QA001' or card->>'email' is not null or card->>'mobile' is not null or card->>'blood_group' is not null or card?'member_id' or card?'org_id' or card?'auth_id' then raise exception 'Public card privacy gate failed %',card;end if;
 if public.inlist_v2_id_card_public('QA001') is not null or public.inlist_v2_id_card_public(repeat('0',64)) is not null then raise exception 'Public token guessing or ID lookup allowed';end if;
 if not has_function_privilege('anon','public.inlist_v2_id_card_public(text)','execute') or has_function_privilege('anon','public.inlist_v2_id_card(uuid,text,jsonb)','execute') or has_function_privilege('authenticated','inlist_v2_private.id_card_payload(uuid,uuid,boolean,boolean)','execute') then raise exception 'Public/Private grants incorrect';end if;
 -- Cardholder explicitly opts into public contacts (and optional blood group).
 perform set_config('request.jwt.claim.sub',euid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',euid,'role','authenticated')::text,true);
 res=public.inlist_v2_id_card(orgid,'share_enable',jsonb_build_object('confirmed',true,'include_contact',true,'include_blood',true));
 if res->>'share_token'<>token then raise exception 'Existing share link needlessly rotated';end if;
 card=public.inlist_v2_id_card_public(token);if card->>'email'<>'qa-contact@example.invalid' or card->>'mobile'<>'9000000099' or card->>'blood_group'<>'O+' then raise exception 'Explicit visibility not respected';end if;
 -- Developer changing contact values resets their public visibility, without changing login.
 perform set_config('request.jwt.claim.sub',duid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',duid,'role','authenticated')::text,true);
 perform public.inlist_v2_id_card(orgid,'save',jsonb_build_object('member_id',mid,'issued_on',td,'valid_until',td+365,'blood_group','A+','contact_email','changed-qa@example.invalid','contact_mobile','9000000098','sharing_allowed',true,'reason','QA change contact and blood'));
 card=public.inlist_v2_id_card_public(token);if card->>'email' is not null or card->>'mobile' is not null or card->>'blood_group' is not null then raise exception 'Changed contact unexpectedly exposed';end if;
 -- Owner can share their own card with independent token.
 perform set_config('request.jwt.claim.sub',ouid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',ouid,'role','authenticated')::text,true);
 res=public.inlist_v2_id_card(orgid,'share_enable',jsonb_build_object('confirmed',true,'include_contact',false));owner_token=res->>'share_token';
 if owner_token=token or public.inlist_v2_id_card_public(owner_token)->>'role'<>'owner' then raise exception 'Owner card isolation failed';end if;
 perform public.inlist_v2_id_card(orgid,'share_revoke','{}');
 if public.inlist_v2_id_card_public(owner_token) is not null then raise exception 'Owner token not revoked';end if;
 -- Developer can revoke (or disable sharing); inactive or expired cards disappear.
 perform set_config('request.jwt.claim.sub',duid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',duid,'role','authenticated')::text,true);
 update public.inlist_v2_members set enabled=false where id=mid;
 if public.inlist_v2_id_card_public(token) is not null then raise exception 'Inactive card visible';end if;
 update public.inlist_v2_members set enabled=true where id=mid;
 if public.inlist_v2_id_card_public(token) is not null then raise exception 'Old token resumed after reactivation';end if;
 perform set_config('request.jwt.claim.sub',euid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',euid,'role','authenticated')::text,true);
 res=public.inlist_v2_id_card(orgid,'share_enable',jsonb_build_object('confirmed',true,'include_contact',true));token=res->>'share_token';
 if public.inlist_v2_id_card_public(token)->>'email' is null then raise exception 'New contact opt-in missing';end if;
 perform set_config('request.jwt.claim.sub',duid::text,true);perform set_config('request.jwt.claims',jsonb_build_object('sub',duid,'role','authenticated')::text,true);
 update public.inlist_v2_members set phone='9000000044' where id=mid;
 if public.inlist_v2_id_card_public(token)->>'email' is not null or public.inlist_v2_id_card_public(token)->>'mobile' is not null then raise exception 'Changed official contact leaked';end if;
 update inlist_v2_private.id_card_metadata set issued_on=td-10,valid_until=td-1 where member_id=mid;
 if public.inlist_v2_id_card_public(token) is not null then raise exception 'Expired card visible';end if;
 update inlist_v2_private.id_card_metadata set valid_until=td+10 where member_id=mid;
 perform public.inlist_v2_id_card(orgid,'share_revoke',jsonb_build_object('member_id',mid));
 if public.inlist_v2_id_card_public(token) is not null then raise exception 'Developer revoke failed';end if;
end $qa$;
select 'PASS: private employee/owner preview, audited Developer edits, unguessable opt-in public cards, optional contacts, cross-account denial, expiry and revocation' result;
