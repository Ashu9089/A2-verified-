-- Master Developer can allow GPS and QR for all staff or for a selected staff member.
-- Existing GPS company defaults are preserved; new QR redemption defaults OFF.
alter table public.inlist_v2_organizations add column developer_qr_punch_enabled boolean not null default false;
create table inlist_v2_private.punch_method_overrides(
 org_id uuid not null references public.inlist_v2_organizations(id) on delete cascade,
 member_id uuid not null references public.inlist_v2_members(id) on delete cascade,
 geo_enabled boolean,qr_enabled boolean,
 updated_at timestamptz not null default now(),
 primary key(org_id,member_id)
);
alter table inlist_v2_private.punch_method_overrides enable row level security;
revoke all on inlist_v2_private.punch_method_overrides from public,anon,authenticated;

create function inlist_v2_private.staff_punch_method_allowed(a public.inlist_v2_members,p_method text)
returns boolean language sql stable set search_path='' as $$
 select coalesce((select o.active and o.archived_at is null and o.suspended_at is null
   and a.enabled and not a.suspended and a.staff_trashed_at is null and a.role<>'owner'
   and 'attendance'=any(o.features) and inlist_v2_private.member_feature_allowed(a,'attendance')
   and case p_method when 'geo' then coalesce(x.geo_enabled,o.developer_geo_punch_enabled)
     when 'qr' then coalesce(x.qr_enabled,o.developer_qr_punch_enabled) and 'qr'=any(o.features) and inlist_v2_private.member_feature_allowed(a,'qr')
     else false end
 from public.inlist_v2_organizations o left join inlist_v2_private.punch_method_overrides x on x.org_id=o.id and x.member_id=a.id where o.id=a.org_id),false)
$$;
revoke all on function inlist_v2_private.staff_punch_method_allowed(public.inlist_v2_members,text) from public,anon,authenticated;

create function inlist_v2_private.current_punch_permissions(p_org uuid)
returns jsonb language sql stable set search_path='' as $$
 select coalesce((select jsonb_build_object('geo',inlist_v2_private.staff_punch_method_allowed(a,'geo'),'qr',inlist_v2_private.staff_punch_method_allowed(a,'qr'))
 from public.inlist_v2_members a where a.org_id=p_org and a.auth_id=auth.uid() and a.email=inlist_v2_private.verified_email()
 and a.enabled and not a.suspended and a.staff_trashed_at is null limit 1),jsonb_build_object('geo',false,'qr',false))
$$;
revoke all on function inlist_v2_private.current_punch_permissions(uuid) from public,anon,authenticated;

create function inlist_v2_private.assert_staff_punch_permission(a public.inlist_v2_members,p_method text)
returns void language plpgsql set search_path='' as $$
declare current_actor public.inlist_v2_members%rowtype;
begin
 -- Lock same company row as master mutations; read the live member after lock.
 perform 1 from public.inlist_v2_organizations where id=a.org_id for share;
 select * into current_actor from public.inlist_v2_members where org_id=a.org_id and id=a.id and auth_id=auth.uid() for share;
 if not found or not inlist_v2_private.staff_punch_method_allowed(current_actor,p_method) then
  raise exception '% punching is disabled by Developer',case when p_method='geo' then 'Mobile GPS' else 'QR' end;
 end if;
end $$;
revoke all on function inlist_v2_private.assert_staff_punch_permission(public.inlist_v2_members,text) from public,anon,authenticated;

create or replace function public.inlist_v2_geo_punch_policy(p_org uuid,p_action text,p_data jsonb default '{}')
returns jsonb language plpgsql security definer set search_path='' as $$
declare o public.inlist_v2_organizations%rowtype;a public.inlist_v2_members%rowtype;
 e text;master boolean;enabled boolean;reason text;method text;mode text;mid uuid;
 q text;after_code text;prior_geo boolean;prior_qr boolean;prior_override boolean;override_value boolean;
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 e=inlist_v2_private.verified_email();if e is null then raise exception 'Verified email required';end if;
 master=coalesce(inlist_v2_private.is_verified_developer(),false);
 if p_action='status' then
  select * into o from public.inlist_v2_organizations where id=p_org;
  if not found then raise exception 'Company unavailable';end if;
  if not master then
   select * into a from public.inlist_v2_members m where m.org_id=p_org and m.auth_id=auth.uid() and m.email=e and m.enabled and not m.suspended and m.staff_trashed_at is null;
   if not found then raise exception 'Company access denied';end if;
   return jsonb_build_object('enabled',inlist_v2_private.staff_punch_method_allowed(a,'geo'),'geo',inlist_v2_private.staff_punch_method_allowed(a,'geo'),'qr',inlist_v2_private.staff_punch_method_allowed(a,'qr'),'geo_all',o.developer_geo_punch_enabled,'qr_all',o.developer_qr_punch_enabled,'qr_module','qr'=any(o.features));
  end if;
  return jsonb_build_object('enabled',o.developer_geo_punch_enabled,'geo',o.developer_geo_punch_enabled,'qr',o.developer_qr_punch_enabled,'geo_all',o.developer_geo_punch_enabled,'qr_all',o.developer_qr_punch_enabled,'qr_module','qr'=any(o.features));
 end if;
 if not master then raise exception 'Master Developer required';end if;
 if p_action='staff' then
  if not exists(select from public.inlist_v2_organizations where id=p_org and archived_at is null) then raise exception 'Company unavailable';end if;
  q=lower(left(trim(coalesce(p_data->>'q','')),100));after_code=coalesce(p_data->>'after','');
  return (select jsonb_build_object('rows',coalesce(jsonb_agg(to_jsonb(t) order by t.employee_code),'[]'::jsonb),'next',case when count(*)=50 then max(t.employee_code) end)
   from(select m.id,m.name,m.employee_code,m.department,m.enabled,
    x.geo_enabled geo_override,x.qr_enabled qr_override,inlist_v2_private.staff_punch_method_allowed(m,'geo') geo,inlist_v2_private.staff_punch_method_allowed(m,'qr') qr
    from public.inlist_v2_members m left join inlist_v2_private.punch_method_overrides x on x.org_id=m.org_id and x.member_id=m.id
    where m.org_id=p_org and m.role<>'owner' and m.staff_trashed_at is null and m.employee_code>after_code
    and(q='' or strpos(lower(m.employee_code),q)>0 or strpos(lower(m.name),q)>0 or strpos(lower(m.employee_code||' '||m.name),q)>0)
    order by m.employee_code limit 50)t);
 end if;
 if p_action not in ('save','save_all','save_staff') or p_action is null then raise exception 'Unknown punch policy action';end if;
 reason=trim(coalesce(p_data->>'reason',''));if length(reason) not between 3 and 500 then raise exception 'Audit reason required';end if;
 method=case when p_action='save' then 'geo' else p_data->>'method' end;
 if method is null or method not in('geo','qr') then raise exception 'Choose GPS or QR';end if;
 select * into o from public.inlist_v2_organizations where id=p_org and archived_at is null for update;
 if not found then raise exception 'Company unavailable';end if;
 if p_action in ('save','save_all') then
  if jsonb_typeof(p_data->'enabled') is distinct from 'boolean' then raise exception 'Choose ON or OFF';end if;
  enabled=(p_data->>'enabled')::boolean;
  prior_geo=o.developer_geo_punch_enabled;prior_qr=o.developer_qr_punch_enabled;
  if method='geo' then
   update public.inlist_v2_organizations set developer_geo_punch_enabled=enabled where id=p_org;
   update inlist_v2_private.punch_method_overrides set geo_enabled=null,updated_at=now() where org_id=p_org and geo_enabled is not null;
  else
   update public.inlist_v2_organizations set developer_qr_punch_enabled=enabled where id=p_org;
   update inlist_v2_private.punch_method_overrides set qr_enabled=null,updated_at=now() where org_id=p_org and qr_enabled is not null;
  end if;
  delete from inlist_v2_private.punch_method_overrides where org_id=p_org and geo_enabled is null and qr_enabled is null;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'punch_permission_all',p_org,jsonb_build_object('method',method,'before',case when method='geo' then prior_geo else prior_qr end,'after',enabled,'individual_overrides_reset',true,'reason',reason));
  return jsonb_build_object('enabled',enabled,'geo_all',case when method='geo' then enabled else prior_geo end,'qr_all',case when method='qr' then enabled else prior_qr end);
 end if;
 mid=(p_data->>'member_id')::uuid;mode=p_data->>'mode';
 if mode is null or mode not in('allow','deny','inherit') then raise exception 'Choose Allow, Deny or Inherit';end if;
 select * into a from public.inlist_v2_members where id=mid and org_id=p_org and role<>'owner' and staff_trashed_at is null for share;
 if not found then raise exception 'Staff member unavailable';end if;
 select case when method='geo' then x.geo_enabled else x.qr_enabled end into prior_override from inlist_v2_private.punch_method_overrides x where x.org_id=p_org and x.member_id=mid;
 override_value=case mode when 'allow' then true when 'deny' then false else null end;
 insert into inlist_v2_private.punch_method_overrides(org_id,member_id,geo_enabled,qr_enabled) values(p_org,mid,case when method='geo' then override_value end,case when method='qr' then override_value end)
 on conflict(org_id,member_id) do update set geo_enabled=case when method='geo' then excluded.geo_enabled else punch_method_overrides.geo_enabled end,qr_enabled=case when method='qr' then excluded.qr_enabled else punch_method_overrides.qr_enabled end,updated_at=now();
 delete from inlist_v2_private.punch_method_overrides where org_id=p_org and member_id=mid and geo_enabled is null and qr_enabled is null;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'punch_permission_staff',mid,jsonb_build_object('method',method,'before',prior_override,'after',override_value,'mode',mode,'reason',reason));
 return jsonb_build_object('ok',true,'geo',inlist_v2_private.staff_punch_method_allowed(a,'geo'),'qr',inlist_v2_private.staff_punch_method_allowed(a,'qr'));
end $$;
revoke all on function public.inlist_v2_geo_punch_policy(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_geo_punch_policy(uuid,text,jsonb) to authenticated;

do $patch$
declare src text;modified text;
begin
 src=pg_get_functiondef('public.inlist_v2_action(text,uuid,jsonb)'::regprocedure);
 modified=replace(src,$old$if not exists(select from public.inlist_v2_organizations z where z.id=p_org and z.developer_geo_punch_enabled and z.active and z.archived_at is null and z.suspended_at is null for share) then raise exception 'Mobile GPS punching is disabled by Developer';end if;$old$,$new$perform inlist_v2_private.assert_staff_punch_permission(a,'geo');$new$);
 if modified=src then raise exception 'Expected V69 GPS guard not found';end if;src=modified;
 modified=replace(src,$old$if p_data?'token' and nullif(p_data->>'token','') is not null then$old$,$new$if p_data?'token' and nullif(p_data->>'token','') is not null then
 perform inlist_v2_private.assert_staff_punch_permission(a,'qr');$new$);
 if modified=src then raise exception 'Expected QR redemption path not found';end if;execute modified;
 src=pg_get_functiondef('public.inlist_v2_snapshot(uuid)'::regprocedure);
 modified=replace(src,$old$result=jsonb_build_object('me',to_jsonb(a),'org',to_jsonb(o),$old$,$new$result=jsonb_build_object('me',to_jsonb(a),'org',to_jsonb(o),'punch_permissions',inlist_v2_private.current_punch_permissions(p_org),$new$);
 if modified=src then raise exception 'Expected staff snapshot result not found';end if;execute modified;
 src=pg_get_functiondef('public.inlist_v2_service_status(uuid)'::regprocedure);
 modified=replace(src,$old$'geo_punch_enabled',coalesce((select developer_geo_punch_enabled from public.inlist_v2_organizations where id=p_org),false)$old$,$new$'geo_punch_enabled',coalesce((inlist_v2_private.current_punch_permissions(p_org)->>'geo')::boolean,false),'punch_permissions',inlist_v2_private.current_punch_permissions(p_org)$new$);
 if modified=src then raise exception 'Expected V69 service status permission result not found';end if;execute modified;
end $patch$;
