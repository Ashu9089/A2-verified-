-- V88: independent company defaults for card access and downloads. NULL in
-- per-card metadata means inherit; existing V87 explicit settings stay intact.
-- Bulk action resets only the selected permission, including future joiners.
alter table public.inlist_v2_organizations
 add column if not exists id_card_all_enabled boolean not null default true,
 add column if not exists id_card_all_download boolean not null default false,
 add column if not exists id_card_access_version bigint not null default 0;
alter table inlist_v2_private.id_card_metadata
 alter column card_enabled drop not null,
 alter column card_enabled drop default,
 alter column download_allowed drop not null,
 alter column download_allowed drop default;
revoke all on inlist_v2_private.id_card_metadata from public,anon,authenticated;
create or replace function inlist_v2_private.current_id_card_permissions(p_org uuid)
returns jsonb language sql stable set search_path='' as $$
 select coalesce((select jsonb_build_object('enabled',coalesce(c.card_enabled,o.id_card_all_enabled),'download',coalesce(c.card_enabled,o.id_card_all_enabled) and coalesce(c.download_allowed,o.id_card_all_download))
 from public.inlist_v2_members m join public.inlist_v2_organizations o on o.id=m.org_id left join inlist_v2_private.id_card_metadata c on c.org_id=m.org_id and c.member_id=m.id
 where m.org_id=p_org and m.auth_id=auth.uid() and m.email=inlist_v2_private.verified_email() and m.enabled and not m.suspended limit 1),
 jsonb_build_object('enabled',false,'download',false))
$$;
revoke all on function inlist_v2_private.current_id_card_permissions(uuid) from public,anon,authenticated;

do $migration$
declare original text; changed text;
begin
 original=pg_get_functiondef('public.inlist_v2_id_card_public(text)'::regprocedure);
 changed=replace(original,$old$where x.share_token=p_token and x.card_enabled and x.sharing_allowed$old$,$new$where x.share_token=p_token and coalesce(x.card_enabled,o.id_card_all_enabled) and x.sharing_allowed$new$);
 if changed=original then raise exception 'Public card permission anchor missing';end if;execute changed;

 original=pg_get_functiondef('public.inlist_v2_id_card(uuid,text,jsonb)'::regprocedure);
 changed=replace(original,$old$master boolean;card_on boolean;dl_on boolean;$old$,$new$master boolean;card_on boolean;dl_on boolean;method text;enabled_all boolean;total_members bigint;card_count bigint;download_count bigint;$new$);
 if changed=original then raise exception 'Card declaration anchor missing';end if;original=changed;
 changed=replace(original,$old$ owner_view=coalesce(a.role='owner',false);
 if p_action in ('branding_get','branding_save') then$old$,$new$ owner_view=coalesce(a.role='owner',false);
 if p_action in ('company_access_get','company_access_set') then
  if not master then raise exception 'Master Developer required';end if;
  if p_action='company_access_set' then
   select * into o from public.inlist_v2_organizations where id=p_org and active and archived_at is null and suspended_at is null for update;
   if not found then raise exception 'Organization access denied';end if;
   method=p_data->>'method';why=trim(coalesce(p_data->>'reason',''));
   if coalesce(method,'') not in ('card','download') or jsonb_typeof(p_data->'enabled') is distinct from 'boolean'
      or p_data->'confirmed' is distinct from 'true'::jsonb or length(why)<3 then raise exception 'Confirm selected bulk permission and audit reason';end if;
   if (p_data->>'expected_version')::bigint is distinct from o.id_card_access_version then raise exception 'Company access changed; reopen and review';end if;
   enabled_all=(p_data->>'enabled')::boolean;
   if method='card' then
    update public.inlist_v2_organizations set id_card_all_enabled=enabled_all,id_card_access_version=id_card_access_version+1 where id=p_org;
    -- Clear overrides only for card access. OFF revokes existing public QR links.
    update inlist_v2_private.id_card_metadata set card_enabled=null,share_token=case when enabled_all then share_token end,
      share_contact=case when enabled_all then share_contact else false end,share_blood=case when enabled_all then share_blood else false end,updated_at=now() where org_id=p_org;
   else
    update public.inlist_v2_organizations set id_card_all_download=enabled_all,id_card_access_version=id_card_access_version+1 where id=p_org;
    update inlist_v2_private.id_card_metadata set download_allowed=null,updated_at=now() where org_id=p_org;
   end if;
   insert into public.inlist_v2_audit(org_id,actor,action,details) values(p_org,auth.uid(),'id_card_company_access_save',
    jsonb_build_object('reason',left(why,1000),'method',method,'enabled',enabled_all));
   select * into o from public.inlist_v2_organizations where id=p_org;
  end if;
  select count(*),count(*) filter(where coalesce(md.card_enabled,o.id_card_all_enabled)),count(*) filter(where coalesce(md.download_allowed,o.id_card_all_download))
   into total_members,card_count,download_count from public.inlist_v2_members z left join inlist_v2_private.id_card_metadata md on md.org_id=z.org_id and md.member_id=z.id where z.org_id=p_org;
  return jsonb_build_object('company',o.name,'card_all',o.id_card_all_enabled,'download_all',o.id_card_all_download,'version',o.id_card_access_version,
    'total_members',total_members,'card_count',card_count,'download_count',download_count);
 end if;
 if p_action in ('branding_get','branding_save') then$new$);
 if changed=original then raise exception 'Company access action anchor missing';end if;original=changed;
 changed=replace(original,$old$coalesce(c.card_enabled,true)$old$,$new$coalesce(c.card_enabled,o.id_card_all_enabled)$new$);
 if changed=original then raise exception 'Card default anchor missing';end if;original=changed;
 changed=replace(original,$old$coalesce(c.download_allowed,false)$old$,$new$coalesce(c.download_allowed,o.id_card_all_download)$new$);
 if changed=original then raise exception 'Download default anchor missing';end if;original=changed;
 changed=replace(original,$old$'can_manage_access',master,'can_download',$old$,$new$'can_manage_access',master,'company_access_version',o.id_card_access_version,'can_download',$new$);
 if changed=original then raise exception 'Individual access version anchor missing';end if;original=changed;
 changed=replace(original,$old$ perform pg_advisory_xact_lock(hashtextextended('id-card:'||mid::text,0));$old$,$new$ -- Coordinate permission-sensitive writes and downloads with the company bulk switch.
 select * into o from public.inlist_v2_organizations where id=p_org and active and archived_at is null and suspended_at is null for share;
 if not found then raise exception 'Organization access denied';end if;
 perform pg_advisory_xact_lock(hashtextextended('id-card:'||mid::text,0));$new$);
 if changed=original then raise exception 'Card serialization anchor missing';end if;original=changed;
 changed=replace(original,$old$  if not master then raise exception 'Master Developer required';end if;
  if jsonb_typeof(p_data->'card_enabled')$old$,$new$  if not master then raise exception 'Master Developer required';end if;
  if (p_data->>'expected_company_version')::bigint is distinct from o.id_card_access_version then raise exception 'Company access changed; reopen and review';end if;
  if jsonb_typeof(p_data->'card_enabled')$new$);
 if changed=original then raise exception 'Individual company version anchor missing';end if;
 execute changed;
end $migration$;
revoke all on function public.inlist_v2_id_card(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_id_card(uuid,text,jsonb) to authenticated;
revoke all on function public.inlist_v2_id_card_public(text) from public,anon,authenticated;
grant execute on function public.inlist_v2_id_card_public(text) to anon,authenticated;
