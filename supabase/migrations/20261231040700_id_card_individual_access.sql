-- V87: preserve all existing ID cards and public links by default; downloads
-- remain OFF until Master Developer grants access. Disabling a card revokes
-- its public capability and blocks staff/owner/regional viewing server-side.
alter table inlist_v2_private.id_card_metadata
 add column if not exists card_enabled boolean not null default true,
 add column if not exists download_allowed boolean not null default false;
revoke all on inlist_v2_private.id_card_metadata from public,anon,authenticated;

create or replace function inlist_v2_private.current_id_card_permissions(p_org uuid)
returns jsonb language sql stable set search_path='' as $$
 select coalesce((select jsonb_build_object('enabled',coalesce(c.card_enabled,true),'download',coalesce(c.card_enabled,true) and coalesce(c.download_allowed,false))
 from public.inlist_v2_members m left join inlist_v2_private.id_card_metadata c on c.org_id=m.org_id and c.member_id=m.id
 where m.org_id=p_org and m.auth_id=auth.uid() and m.email=inlist_v2_private.verified_email() and m.enabled and not m.suspended limit 1),
 jsonb_build_object('enabled',false,'download',false))
$$;
revoke all on function inlist_v2_private.current_id_card_permissions(uuid) from public,anon,authenticated;

do $migration$
declare original text; changed text;
begin
 original=pg_get_functiondef('public.inlist_v2_id_card_public(text)'::regprocedure);
 changed=replace(original,$old$where x.share_token=p_token and x.sharing_allowed$old$,$new$where x.share_token=p_token and x.card_enabled and x.sharing_allowed$new$);
 if changed=original then raise exception 'Public card guard anchor missing';end if;execute changed;

 original=pg_get_functiondef('public.inlist_v2_id_card(uuid,text,jsonb)'::regprocedure);
 changed=replace(original,$old$owner_view boolean;why text;$old$,$new$owner_view boolean;why text;master boolean;card_on boolean;dl_on boolean;$new$);
 if changed=original then raise exception 'Card declaration anchor missing';end if;original=changed;
 changed=replace(original,$old$dev_view=coalesce(inlist_v2_private.regional_can(p_org,'staff'),false);$old$,$new$master=coalesce(inlist_v2_private.is_verified_developer(),false);
 dev_view=coalesce(inlist_v2_private.regional_can(p_org,'staff'),false);$new$);
 if changed=original then raise exception 'Card identity anchor missing';end if;original=changed;

 changed=replace(original,$old$  return jsonb_build_object('card',inlist_v2_private.id_card_payload(p_org,mid,true,own or owner_view or dev_edit),
   'can_edit',dev_edit,'can_share',own and coalesce(c.sharing_allowed,true),'can_revoke',own or dev_edit,$old$,$new$  if not master and not coalesce(c.card_enabled,true) then raise exception 'ID card disabled by Developer';end if;
  return jsonb_build_object('card',inlist_v2_private.id_card_payload(p_org,mid,true,own or owner_view or dev_edit),
   'card_enabled',coalesce(c.card_enabled,true),'download_allowed',coalesce(c.download_allowed,false),
   'can_manage_access',master,'can_download',master or (own and coalesce(c.card_enabled,true) and coalesce(c.download_allowed,false)),
   'can_edit',dev_edit,'can_share',own and coalesce(c.card_enabled,true) and coalesce(c.sharing_allowed,true),'can_revoke',own or dev_edit,$new$);
 if changed=original then raise exception 'Card get anchor missing';end if;original=changed;

 changed=replace(original,$old$ if p_action='share_enable' then
  if not own or not coalesce(c.sharing_allowed,true)$old$,$new$ if p_action='set_access' then
  if not master then raise exception 'Master Developer required';end if;
  if jsonb_typeof(p_data->'card_enabled') is distinct from 'boolean' or jsonb_typeof(p_data->'download_allowed') is distinct from 'boolean' then raise exception 'Choose both card permissions';end if;
  why=trim(coalesce(p_data->>'reason',''));if length(why)<3 then raise exception 'Audit reason required';end if;
  if not (p_data?'expected_updated_at') or nullif(p_data->>'expected_updated_at','')::timestamptz is distinct from c.updated_at then raise exception 'Card changed; reopen and review';end if;
  card_on=(p_data->>'card_enabled')::boolean;dl_on=(p_data->>'download_allowed')::boolean;
  insert into inlist_v2_private.id_card_metadata as x(org_id,member_id,card_enabled,download_allowed)
  values(p_org,mid,card_on,dl_on)
  on conflict(member_id) do update set card_enabled=excluded.card_enabled,download_allowed=excluded.download_allowed,
   share_token=case when card_on then x.share_token end,share_contact=case when card_on then x.share_contact else false end,
   share_blood=case when card_on then x.share_blood else false end,updated_at=now();
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'id_card_access_save',mid,
  jsonb_build_object('reason',left(why,1000),'card_enabled',card_on,'download_allowed',dl_on));
  return jsonb_build_object('ok',true);
 elsif p_action='download' then
  if not master and not (own and coalesce(c.card_enabled,true) and coalesce(c.download_allowed,false)) then raise exception 'ID card download not permitted';end if;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'id_card_download',mid,jsonb_build_object('master',master));
  return jsonb_build_object('card',inlist_v2_private.id_card_payload(p_org,mid,true,own or master),
   'share_token',case when own and coalesce(c.card_enabled,true) and coalesce(c.sharing_allowed,true) then c.share_token end);
 elsif p_action='share_enable' then
  if not own or not coalesce(c.card_enabled,true) or not coalesce(c.sharing_allowed,true)$new$);
 if changed=original then raise exception 'Card update anchor missing';end if;original=changed;
 changed=replace(original,$old$ elsif p_action='save' then
  if not dev_edit then$old$,$new$ elsif p_action='save' then
  if not master and not coalesce(c.card_enabled,true) then raise exception 'ID card disabled by Developer';end if;
  if not dev_edit then$new$);
 if changed=original then raise exception 'Card save guard anchor missing';end if;execute changed;

 original=pg_get_functiondef('public.inlist_v2_snapshot(uuid)'::regprocedure);
 changed=replace(original,$old$'support_permissions',inlist_v2_private.current_support_access(p_org)$old$,$new$'support_permissions',inlist_v2_private.current_support_access(p_org),'id_card_permissions',inlist_v2_private.current_id_card_permissions(p_org)$new$);
 if changed=original then raise exception 'Snapshot permissions anchor missing';end if;execute changed;
 original=pg_get_functiondef('public.inlist_v2_service_status(uuid)'::regprocedure);
 changed=replace(original,$old$'support_permissions',inlist_v2_private.current_support_access(p_org)$old$,$new$'support_permissions',inlist_v2_private.current_support_access(p_org),'id_card_permissions',inlist_v2_private.current_id_card_permissions(p_org)$new$);
 if changed=original then raise exception 'Heartbeat permissions anchor missing';end if;execute changed;
end $migration$;
-- Maintain existing access restrictions and intentional opaque public lookup.
revoke all on function public.inlist_v2_id_card(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_id_card(uuid,text,jsonb) to authenticated;
revoke all on function public.inlist_v2_id_card_public(text) from public,anon,authenticated;
grant execute on function public.inlist_v2_id_card_public(text) to anon,authenticated;
