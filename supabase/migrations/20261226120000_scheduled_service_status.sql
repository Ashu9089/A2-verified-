-- Master-only scheduled maintenance and company-wide dashboard announcements.
-- Biometric ingestion, sync and internal mail workers deliberately remain untouched.
create table if not exists inlist_v2_private.maintenance_windows (
 id uuid primary key default gen_random_uuid(),
 scope text not null check(scope in ('global','state','city','company')),
 state_name text not null default '', city_name text not null default '',
 org_id uuid references public.inlist_v2_organizations(id),
 message text not null check(length(message) between 1 and 500),
 starts_at timestamptz not null, ends_at timestamptz not null,
 enabled boolean not null default true,
 updated_by uuid not null, updated_at timestamptz not null default now(),
 check(ends_at>starts_at),
 check((scope='global' and org_id is null and state_name='' and city_name='') or
       (scope='state' and org_id is null and state_name<>'' and city_name='') or
       (scope='city' and org_id is null and state_name<>'' and city_name<>'') or
       (scope='company' and org_id is not null and state_name='' and city_name=''))
);
create index if not exists inlist_maintenance_active_idx on inlist_v2_private.maintenance_windows(starts_at,ends_at) where enabled;
create index if not exists inlist_maintenance_org_idx on inlist_v2_private.maintenance_windows(org_id);
create table if not exists inlist_v2_private.company_announcements (
 org_id uuid primary key references public.inlist_v2_organizations(id),
 message text not null check(length(message) between 1 and 500),
 tone text not null default 'info' check(tone in ('info','important')),
 starts_at timestamptz not null, ends_at timestamptz not null,
 enabled boolean not null default true,
 updated_by uuid not null, updated_at timestamptz not null default now(),
 check(ends_at>starts_at)
);
create table if not exists inlist_v2_private.service_status_audit (
 id bigint generated always as identity primary key,
 actor uuid not null, action text not null, target_id uuid,
 details jsonb not null, created_at timestamptz not null default now()
);
alter table inlist_v2_private.maintenance_windows enable row level security;
alter table inlist_v2_private.company_announcements enable row level security;
alter table inlist_v2_private.service_status_audit enable row level security;
revoke all on inlist_v2_private.maintenance_windows,inlist_v2_private.company_announcements,inlist_v2_private.service_status_audit from public,anon,authenticated;

create or replace function inlist_v2_private.current_maintenance(p_org uuid)
returns jsonb language sql stable security definer set search_path='' as $$
 select to_jsonb(w)-'updated_by'-'updated_at'-'org_id'-'enabled' from inlist_v2_private.maintenance_windows w
 join public.inlist_v2_organizations o on o.id=p_org
 where w.enabled and now()>=w.starts_at and now()<w.ends_at and (
   w.scope='global' or w.scope='company' and w.org_id=o.id or
   w.scope='state' and lower(trim(o.developer_state))=w.state_name or
   w.scope='city' and lower(trim(o.developer_state))=w.state_name and lower(trim(o.developer_city))=w.city_name)
 order by case w.scope when 'company' then 4 when 'city' then 3 when 'state' then 2 else 1 end desc,w.starts_at desc,w.id limit 1
$$;
revoke all on function inlist_v2_private.current_maintenance(uuid) from public,anon,authenticated;
create or replace function inlist_v2_private.service_member(p_org uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(select from public.inlist_v2_members m join public.inlist_v2_organizations o on o.id=m.org_id
 where m.org_id=p_org and m.auth_id=auth.uid() and m.email=inlist_v2_private.verified_email() and m.enabled and not m.suspended and o.active and o.archived_at is null)
$$;
revoke all on function inlist_v2_private.service_member(uuid) from public,anon,authenticated;
create or replace function inlist_v2_private.assert_workspace_available(p_org uuid)
returns void language plpgsql stable security definer set search_path='' as $$
begin
 if p_org is null or inlist_v2_private.is_verified_developer() then return; end if;
 -- Preserve the normal access-denied behavior for unrelated company IDs.
 if (inlist_v2_private.service_member(p_org) or inlist_v2_private.regional_can(p_org,'scope')) and inlist_v2_private.current_maintenance(p_org) is not null then
 raise exception 'INLIST_MAINTENANCE';
 end if;
end $$;
revoke all on function inlist_v2_private.assert_workspace_available(uuid) from public,anon,authenticated;

create or replace function public.inlist_v2_service_status(p_org uuid default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare master boolean; v_notice jsonb; v_maintenance jsonb;
begin
 if inlist_v2_private.verified_email() is null then raise exception 'Verified email required'; end if;
 master=inlist_v2_private.is_verified_developer();
 if p_org is null then
  return jsonb_build_object('organizations',case when master then '[]'::jsonb else coalesce((
   select jsonb_agg(jsonb_build_object('org_id',m.org_id,'maintenance',q.status)) from public.inlist_v2_members m
   join public.inlist_v2_organizations o on o.id=m.org_id
   cross join lateral (select inlist_v2_private.current_maintenance(m.org_id) status) q
   where m.auth_id=auth.uid() and m.email=inlist_v2_private.verified_email() and m.enabled and not m.suspended and o.active and o.archived_at is null and q.status is not null),'[]'::jsonb) end,'server_time',now());
 end if;
 if not (master or inlist_v2_private.service_member(p_org) or inlist_v2_private.regional_can(p_org,'scope')) then raise exception 'Organization access denied'; end if;
 if not master then v_maintenance=inlist_v2_private.current_maintenance(p_org); end if;
 select jsonb_build_object('message',a.message,'tone',a.tone,'starts_at',a.starts_at,'ends_at',a.ends_at,'updated_at',a.updated_at) into v_notice
 from inlist_v2_private.company_announcements a where a.org_id=p_org and a.enabled and now()>=a.starts_at and now()<a.ends_at;
 return jsonb_build_object('maintenance',v_maintenance,'announcement',v_notice,'server_time',now());
end $$;
revoke all on function public.inlist_v2_service_status(uuid) from public,anon,authenticated;
grant execute on function public.inlist_v2_service_status(uuid) to authenticated;

create or replace function public.inlist_v2_service_admin(p_action text,p_data jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_id uuid; v_org uuid; v_scope text; v_state text; v_city text; v_message text; v_tone text; v_start timestamptz; v_end timestamptz; previous jsonb; changed jsonb;
begin
 if not inlist_v2_private.is_verified_developer() then raise exception 'Master Developer required'; end if;
 if p_action='list' then
 return jsonb_build_object('maintenance',coalesce((select jsonb_agg(to_jsonb(z)-'updated_by' order by z.enabled desc,z.starts_at desc) from (select * from inlist_v2_private.maintenance_windows order by enabled desc,starts_at desc limit 200) z),'[]'::jsonb),
  'announcements',coalesce((select jsonb_agg(to_jsonb(v)-'updated_by' order by v.updated_at desc) from (select * from inlist_v2_private.company_announcements order by updated_at desc limit 200) v),'[]'::jsonb),'server_time',now());
 end if;
 if p_action='maintenance_stop' then
  v_id=(p_data->>'id')::uuid;
  select to_jsonb(w)-'updated_by' into previous from inlist_v2_private.maintenance_windows w where w.id=v_id for update;
  if not found then raise exception 'Schedule not found';end if;
  update inlist_v2_private.maintenance_windows set enabled=false,updated_at=now(),updated_by=auth.uid() where id=v_id;
  changed=jsonb_build_object('enabled',false);
 elsif p_action='announcement_stop' then
  v_id=(p_data->>'org_id')::uuid;
  select to_jsonb(a)-'updated_by' into previous from inlist_v2_private.company_announcements a where a.org_id=v_id for update;
  if not found then raise exception 'Announcement not found';end if;
  update inlist_v2_private.company_announcements set enabled=false,updated_at=now(),updated_by=auth.uid() where org_id=v_id;
  changed=jsonb_build_object('enabled',false);
 elsif p_action in ('maintenance_save','announcement_save') then
  v_message=trim(coalesce(p_data->>'message',''));
  if length(v_message) not between 1 and 500 then raise exception 'Enter a message of 1 to 500 characters';end if;
  if coalesce(p_data->>'start','') !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$' or coalesce(p_data->>'end','') !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$' then raise exception 'Enter start and end date and time in IST';end if;
  v_start=(p_data->>'start')::timestamp at time zone 'Asia/Kolkata';v_end=(p_data->>'end')::timestamp at time zone 'Asia/Kolkata';
  if v_end<=v_start or v_end<=now() then raise exception 'End must be after start and in the future';end if;
  if p_action='maintenance_save' then
   v_id=nullif(p_data->>'id','')::uuid;v_scope=p_data->>'scope';v_state=lower(trim(coalesce(p_data->>'state','')));v_city=lower(trim(coalesce(p_data->>'city','')));
   if v_scope not in ('global','state','city','company') or v_scope is null then raise exception 'Select maintenance area';end if;
   if v_scope='company' then v_org=nullif(p_data->>'org_id','')::uuid;if v_org is null or not exists(select from public.inlist_v2_organizations o where o.id=v_org and o.archived_at is null) then raise exception 'Select an existing company';end if;v_state='';v_city='';
   elsif v_scope='city' then if v_state='' or v_city='' or length(v_state)>100 or length(v_city)>100 then raise exception 'Enter state and city';end if;
   if not exists(select from public.inlist_v2_organizations o where lower(trim(o.developer_state))=v_state and lower(trim(o.developer_city))=v_city and o.archived_at is null) then raise exception 'No company has this assigned state and city. Set the company city first.';end if;
   elsif v_scope='state' then v_city='';if v_state='' or length(v_state)>100 or not exists(select from public.inlist_v2_organizations o where lower(trim(o.developer_state))=v_state and o.archived_at is null) then raise exception 'No company has this assigned state. Set the company city first.';end if;
   else v_state='';v_city=''; end if;
   if v_id is not null then select to_jsonb(w)-'updated_by' into previous from inlist_v2_private.maintenance_windows w where w.id=v_id for update;if not found then raise exception 'Schedule not found';end if;else v_id=gen_random_uuid();end if;
   insert into inlist_v2_private.maintenance_windows(id,scope,state_name,city_name,org_id,message,starts_at,ends_at,enabled,updated_by)
   values(v_id,v_scope,v_state,v_city,v_org,v_message,v_start,v_end,true,auth.uid())
   on conflict(id) do update set scope=excluded.scope,state_name=excluded.state_name,city_name=excluded.city_name,org_id=excluded.org_id,message=excluded.message,starts_at=excluded.starts_at,ends_at=excluded.ends_at,enabled=true,updated_by=auth.uid(),updated_at=now();
   changed=jsonb_build_object('scope',v_scope,'state',v_state,'city',v_city,'org_id',v_org,'message',v_message,'starts_at',v_start,'ends_at',v_end);
  else
   v_id=nullif(p_data->>'org_id','')::uuid;v_tone=coalesce(p_data->>'tone','info');
   if v_id is null or not exists(select from public.inlist_v2_organizations o where o.id=v_id and o.archived_at is null) then raise exception 'Select an existing company';end if;
   if v_tone not in ('info','important') then raise exception 'Invalid announcement type';end if;
   select to_jsonb(a)-'updated_by' into previous from inlist_v2_private.company_announcements a where a.org_id=v_id for update;
   insert into inlist_v2_private.company_announcements(org_id,message,tone,starts_at,ends_at,enabled,updated_by)
   values(v_id,v_message,v_tone,v_start,v_end,true,auth.uid())
   on conflict(org_id) do update set message=excluded.message,tone=excluded.tone,starts_at=excluded.starts_at,ends_at=excluded.ends_at,enabled=true,updated_by=auth.uid(),updated_at=now();
   changed=jsonb_build_object('message',v_message,'tone',v_tone,'starts_at',v_start,'ends_at',v_end);
  end if;
 else raise exception 'Invalid service action'; end if;
 insert into inlist_v2_private.service_status_audit(actor,action,target_id,details) values(auth.uid(),p_action,v_id,jsonb_build_object('before',previous,'after',changed));
 return jsonb_build_object('ok',true,'id',v_id);
end $$;
revoke all on function public.inlist_v2_service_admin(text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_service_admin(text,jsonb) to authenticated;

-- Preserve the existing RPC signatures and authorization checks.
-- Only organization-scoped interactive endpoints receive the additional guard.
do $migration$
declare f record; def text; patched text; gate text;
begin
 for f in select p.oid,p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where n.nspname='public' and p.proname=any(array['inlist_v2_action','inlist_v2_snapshot','inlist_v2_console','inlist_v2_control','inlist_v2_report','inlist_v2_review','inlist_v2_biometric_lookup','inlist_v2_biometric_status','inlist_v2_developer_manage','inlist_v2_developer_permissions','inlist_v2_developer_attendance','inlist_v2_developer_platform']) loop
  def=pg_get_functiondef(f.oid);
  if position('inlist_v2_private.assert_workspace_available(p_org)' in def)>0 then continue;end if;
  gate=case when f.proname='inlist_v2_action' then ' if p_action<>''location_stop'' then perform inlist_v2_private.assert_workspace_available(p_org);end if;' else ' perform inlist_v2_private.assert_workspace_available(p_org);' end;
  patched=regexp_replace(def,E'\nbegin[[:space:]]*\n',E'\nbegin\n'||gate||E'\n','i');
  if patched=def then raise exception 'Could not install maintenance guard on %',f.proname;end if;
  execute patched;
 end loop;
end $migration$;
