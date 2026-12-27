-- Private card metadata and opt-in unguessable public capability links.
-- No personal profile, public link, or contact permission is created at rollout.
create table if not exists inlist_v2_private.id_card_metadata(
 org_id uuid not null,member_id uuid primary key,
 issued_on date,valid_until date,blood_group text check(blood_group in ('A+','A-','B+','B-','AB+','AB-','O+','O-')),
 contact_email text,contact_mobile text,sharing_allowed boolean not null default true,
 share_token text unique check(share_token is null or share_token~'^[0-9a-f]{64}$'),
 share_contact boolean not null default false,share_blood boolean not null default false,
 updated_at timestamptz not null default now(),
 foreign key(org_id,member_id) references public.inlist_v2_members(org_id,id) on delete cascade,
 check(issued_on is null or valid_until is null or valid_until>=issued_on)
);
create table if not exists inlist_v2_private.id_card_branding(
 org_id uuid primary key references public.inlist_v2_organizations(id) on delete cascade,
 subtitle text,accent text not null default '#8e182b' check(accent~'^#[0-9a-fA-F]{6}$'),
 updated_at timestamptz not null default now()
);
alter table inlist_v2_private.id_card_metadata enable row level security;
alter table inlist_v2_private.id_card_branding enable row level security;
revoke all on inlist_v2_private.id_card_metadata,inlist_v2_private.id_card_branding from public,anon,authenticated;

-- This helper returns only renderable card fields, not IDs, auth records or workforce data.
create or replace function inlist_v2_private.id_card_payload(p_org uuid,p_member uuid,p_contact boolean,p_blood boolean)
returns jsonb language sql stable set search_path='' as $$
 select jsonb_build_object(
 'company',o.name,'subtitle',b.subtitle,'accent',coalesce(b.accent,'#8e182b'),
 'location',concat_ws(' · ',nullif(br.name,''),nullif(o.developer_city,'')),
 'name',m.name,'employee_code',m.employee_code,'role',m.role,'designation',coalesce(nullif(trim(m.designation),''),case when m.role='owner' then 'Owner' else initcap(m.role) end),
 'department',nullif(m.department,''),'issued_on',c.issued_on,'valid_until',c.valid_until,
 'blood_group',case when p_blood then c.blood_group end,
 'email',case when p_contact then coalesce(nullif(c.contact_email,''),m.email) end,
 'mobile',case when p_contact then coalesce(nullif(c.contact_mobile,''),nullif(m.phone,'')) end,
 'photo',case when ph.image_data is not null then replace(encode(ph.image_data,'base64'),chr(10),'') end,
 'logo',case when lo.image_data is not null then replace(encode(lo.image_data,'base64'),chr(10),'') end,
 'active',m.enabled and not m.suspended and o.active and o.archived_at is null and o.suspended_at is null
 )
 from public.inlist_v2_members m join public.inlist_v2_organizations o on o.id=m.org_id
 left join public.inlist_v2_branches br on br.org_id=m.org_id and br.id=m.branch_id
 left join inlist_v2_private.id_card_metadata c on c.org_id=m.org_id and c.member_id=m.id
 left join inlist_v2_private.id_card_branding b on b.org_id=m.org_id
 left join inlist_v2_private.profile_photos ph on ph.org_id=m.org_id and ph.kind='staff' and ph.subject_id=m.id
 left join inlist_v2_private.profile_photos lo on lo.org_id=m.org_id and lo.kind='company' and lo.subject_id=m.org_id
 where m.org_id=p_org and m.id=p_member
$$;
revoke all on function inlist_v2_private.id_card_payload(uuid,uuid,boolean,boolean) from public,anon,authenticated;

-- The sole public interface: a 64-hex opaque capability, no employee-ID lookup.
-- Revocation, expired validity, suspended staff or company all disappear identically.
create or replace function public.inlist_v2_id_card_public(p_token text) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare c inlist_v2_private.id_card_metadata%rowtype;td date:=(now() at time zone 'Asia/Kolkata')::date;
begin
 if p_token is null or p_token!~'^[0-9a-f]{64}$' then return null;end if;
 select x.* into c from inlist_v2_private.id_card_metadata x join public.inlist_v2_members m on m.org_id=x.org_id and m.id=x.member_id
 join public.inlist_v2_organizations o on o.id=x.org_id
 where x.share_token=p_token and x.sharing_allowed and m.enabled and not m.suspended and o.active and o.archived_at is null and o.suspended_at is null
 and (x.issued_on is null or x.issued_on<=td) and (x.valid_until is null or x.valid_until>=td);
 if not found then return null;end if;
 return inlist_v2_private.id_card_payload(c.org_id,c.member_id,c.share_contact,c.share_blood);
end $$;
-- Intentionally capability-based; no other public data path.
revoke all on function public.inlist_v2_id_card_public(text) from public,anon,authenticated;
grant execute on function public.inlist_v2_id_card_public(text) to anon,authenticated;

create or replace function public.inlist_v2_id_card(p_org uuid,p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype;m public.inlist_v2_members%rowtype;o public.inlist_v2_organizations%rowtype;
 c inlist_v2_private.id_card_metadata%rowtype; b inlist_v2_private.id_card_branding%rowtype;
 e text;mid uuid;own boolean;dev_view boolean;dev_edit boolean;brand_edit boolean;owner_view boolean;why text;
 issue date;expiry date;blood text;mail text;mobile text;sub text;accent text;allowed boolean;token text;td date:=(now() at time zone 'Asia/Kolkata')::date;
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;e=inlist_v2_private.verified_email();if e is null then raise exception 'Verified email required';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 select * into o from public.inlist_v2_organizations where id=p_org and active and archived_at is null and suspended_at is null;
 if not found then raise exception 'Organization access denied';end if;
 select * into a from public.inlist_v2_members where org_id=p_org and auth_id=auth.uid() and email=e and enabled and not suspended;
 dev_view=coalesce(inlist_v2_private.regional_can(p_org,'staff'),false);
 dev_edit=dev_view and coalesce(inlist_v2_private.regional_can(p_org,'staff_access'),false);
 brand_edit=coalesce(inlist_v2_private.regional_can(p_org,'company_profile'),false);
 owner_view=coalesce(a.role='owner',false);
 if p_action in ('branding_get','branding_save') then
  if not brand_edit then raise exception 'Developer company profile permission required';end if;
  select * into b from inlist_v2_private.id_card_branding where org_id=p_org;
  if p_action='branding_get' then return jsonb_build_object('company',o.name,'subtitle',b.subtitle,'accent',coalesce(b.accent,'#8e182b'),'updated_at',b.updated_at);end if;
  why=trim(coalesce(p_data->>'reason',''));sub=nullif(trim(coalesce(p_data->>'subtitle','')),'');accent=coalesce(p_data->>'accent','#8e182b');
  if length(why)<3 or length(coalesce(sub,''))>180 or accent!~'^#[0-9a-fA-F]{6}$' then raise exception 'Valid branding and audit reason required';end if;
  insert into inlist_v2_private.id_card_branding(org_id,subtitle,accent) values(p_org,sub,accent) on conflict(org_id) do update set subtitle=excluded.subtitle,accent=excluded.accent,updated_at=now();
  insert into public.inlist_v2_audit(org_id,actor,action,details) values(p_org,auth.uid(),'id_card_branding',jsonb_build_object('reason',left(why,1000)));
  return jsonb_build_object('ok',true);
 end if;
 mid=coalesce(nullif(p_data->>'member_id','')::uuid,a.id);
 select * into m from public.inlist_v2_members where org_id=p_org and id=mid;
 if not found then raise exception 'ID card unavailable';end if;
 own=coalesce(a.id=m.id,false);
 if not own and not owner_view and not dev_view then raise exception 'ID card access denied';end if;
 if p_action='get' then
  select * into c from inlist_v2_private.id_card_metadata where org_id=p_org and member_id=mid;
  return jsonb_build_object('card',inlist_v2_private.id_card_payload(p_org,mid,true,own or owner_view or dev_edit),
   'can_edit',dev_edit,'can_share',own and coalesce(c.sharing_allowed,true),'can_revoke',own or dev_edit,
   'sharing_allowed',coalesce(c.sharing_allowed,true),'is_shared',c.share_token is not null,
   'share_token',case when own then c.share_token end,'share_contact',case when own then coalesce(c.share_contact,false) else false end,
   'share_blood',case when own then coalesce(c.share_blood,false) else false end,
   'metadata',jsonb_build_object('issued_on',c.issued_on,'valid_until',c.valid_until,'blood_group',case when own or dev_edit then c.blood_group end,'contact_email',c.contact_email,'contact_mobile',c.contact_mobile,'updated_at',c.updated_at));
 end if;
 perform pg_advisory_xact_lock(hashtextextended('id-card:'||mid::text,0));
 select * into c from inlist_v2_private.id_card_metadata where org_id=p_org and member_id=mid for update;
 if p_action='share_enable' then
  if not own or not coalesce(c.sharing_allowed,true) or not coalesce((p_data->>'confirmed')::boolean,false) then raise exception 'Only the employee/owner can explicitly enable their own public card link';end if;
  if (c.issued_on is not null and c.issued_on>td) or (c.valid_until is not null and c.valid_until<td) then raise exception 'ID card is not currently valid';end if;
  token=coalesce(c.share_token,replace(gen_random_uuid()::text,'-','')||replace(gen_random_uuid()::text,'-',''));
  insert into inlist_v2_private.id_card_metadata(org_id,member_id,share_token,share_contact,share_blood)
   values(p_org,mid,token,coalesce((p_data->>'include_contact')::boolean,false),coalesce((p_data->>'include_blood')::boolean,false))
   on conflict(member_id) do update set share_token=excluded.share_token,share_contact=excluded.share_contact,share_blood=excluded.share_blood,updated_at=now();
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'id_card_share_enable',mid,jsonb_build_object('includes_contact',coalesce((p_data->>'include_contact')::boolean,false),'includes_blood_group',coalesce((p_data->>'include_blood')::boolean,false)));
  return jsonb_build_object('ok',true,'share_token',token);
 elsif p_action='share_revoke' then
  if not own and not dev_edit then raise exception 'Revocation access denied';end if;
  update inlist_v2_private.id_card_metadata set share_token=null,share_contact=false,share_blood=false,updated_at=now() where org_id=p_org and member_id=mid;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id) values(p_org,auth.uid(),'id_card_share_revoke',mid);return jsonb_build_object('ok',true);
 elsif p_action='save' then
  if not dev_edit then raise exception 'Developer staff access permission required';end if;
  why=trim(coalesce(p_data->>'reason',''));if length(why)<3 then raise exception 'Audit reason required';end if;
  if p_data?'expected_updated_at' and nullif(p_data->>'expected_updated_at','')::timestamptz is distinct from c.updated_at then raise exception 'Card changed; reopen and review';end if;
  issue=nullif(p_data->>'issued_on','')::date;expiry=nullif(p_data->>'valid_until','')::date;blood=nullif(p_data->>'blood_group','');
  mail=nullif(trim(coalesce(p_data->>'contact_email','')),'');mobile=nullif(trim(coalesce(p_data->>'contact_mobile','')),'');
  allowed=coalesce((p_data->>'sharing_allowed')::boolean,true);
  if issue is not null and expiry is not null and expiry<issue or issue is not null and issue<date '1900-01-01' or expiry is not null and expiry<date '1900-01-01' then raise exception 'Invalid issue/expiry dates';end if;
  if blood is not null and blood not in ('A+','A-','B+','B-','AB+','AB-','O+','O-') then raise exception 'Invalid blood group';end if;
  if mail is not null and (length(mail)>180 or mail!~'^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$') then raise exception 'Invalid card contact email';end if;
  if mobile is not null and (length(mobile)>35 or mobile!~'^[+0-9() -]+$') then raise exception 'Invalid card contact mobile';end if;
  insert into inlist_v2_private.id_card_metadata as x(org_id,member_id,issued_on,valid_until,blood_group,contact_email,contact_mobile,sharing_allowed)
  values(p_org,mid,issue,expiry,blood,mail,mobile,allowed)
  on conflict(member_id) do update set issued_on=excluded.issued_on,valid_until=excluded.valid_until,blood_group=excluded.blood_group,contact_email=excluded.contact_email,
  contact_mobile=excluded.contact_mobile,sharing_allowed=excluded.sharing_allowed,
  share_token=case when allowed then x.share_token end,
  share_contact=case when allowed and x.contact_email is not distinct from mail and x.contact_mobile is not distinct from mobile then x.share_contact else false end,
  share_blood=case when allowed and x.blood_group is not distinct from blood then x.share_blood else false end,updated_at=now();
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'id_card_metadata_save',mid,jsonb_build_object('reason',left(why,1000),'sharing_allowed',allowed));
  return jsonb_build_object('ok',true);
 end if;
 raise exception 'Unknown ID card action';
end $$;
revoke all on function public.inlist_v2_id_card(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_id_card(uuid,text,jsonb) to authenticated;

-- Keep a cardholder's public contact consent current and ensure disabling a
-- staff account cannot leave a reusable public token behind after reactivation.
create or replace function inlist_v2_private.id_card_member_privacy_guard() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if (old.enabled and not new.enabled) or (not old.suspended and new.suspended) then
  update inlist_v2_private.id_card_metadata set share_token=null,share_contact=false,share_blood=false,updated_at=now()
  where org_id=new.org_id and member_id=new.id and share_token is not null;
 elsif new.email is distinct from old.email or new.phone is distinct from old.phone then
  update inlist_v2_private.id_card_metadata set share_contact=false,updated_at=now()
  where org_id=new.org_id and member_id=new.id and share_contact;
 end if;
 return new;
end $$;
revoke all on function inlist_v2_private.id_card_member_privacy_guard() from public,anon,authenticated;
create trigger inlist_v2_id_card_member_privacy after update of email,phone,enabled,suspended on public.inlist_v2_members
for each row execute function inlist_v2_private.id_card_member_privacy_guard();
