-- Read-only, developer-only device monitoring. No secrets, staff IDs, raw log
-- contents, connector writes, alerts to company users or changes to sync.
create index if not exists inlist_raw_device_received_idx on inlist_connector_private.raw_punches(connector_id,device_id,received_at desc);
create index if not exists inlist_raw_device_punch_idx on inlist_connector_private.raw_punches(connector_id,device_id,punched_at desc);
create index if not exists inlist_inbox_link_received_idx on inlist_v2_private.biometric_inbox(link_id,received_at desc);
create index if not exists inlist_inbox_link_punch_idx on inlist_v2_private.biometric_inbox(link_id,punched_at desc);
create or replace function public.inlist_v2_biometric_health(p_org uuid default null,p_offset int default 0,p_quiet_minutes int default 360)
returns jsonb language plpgsql security definer set search_path='' as $$
declare master boolean; n int; rows jsonb; t timestamptz:=now(); offst int:=coalesce(p_offset,0); quiet int:=coalesce(p_quiet_minutes,360);
begin
 master=coalesce(inlist_v2_private.is_verified_developer(),false);
 if auth.uid() is null or (not master and not inlist_v2_private.is_regional_developer()) then raise exception 'Developer biometric monitoring required';end if;
 if p_org is not null and not (master or inlist_v2_private.regional_can(p_org,'biometric_monitor')) then raise exception 'Company biometric monitoring denied';end if;
 if offst<0 or offst>1000000 or quiet not in (15,30,60,180,360,720,1440) then raise exception 'Invalid health filters';end if;
 -- Only active devices of active and authorized companies appear; deliberately
 -- stopped mappings and archived organizations are not reported as outages.
 select count(*) into n from inlist_v2_private.biometric_links l join public.inlist_v2_organizations o on o.id=l.org_id
 where l.enabled and o.active and o.archived_at is null and o.suspended_at is null and (p_org is null or p_org=l.org_id)
 and (master or inlist_v2_private.regional_can(l.org_id,'biometric_monitor'));
 with devices as materialized (
  select l.id,l.org_id,l.branch_id,l.connector_id,l.device_id,l.last_sync,l.cursor,o.name company,o.code,b.code branch
  from inlist_v2_private.biometric_links l join public.inlist_v2_organizations o on o.id=l.org_id join public.inlist_v2_branches b on b.id=l.branch_id and b.org_id=l.org_id
  where l.enabled and o.active and o.archived_at is null and o.suspended_at is null and (p_org is null or p_org=l.org_id) and (master or inlist_v2_private.regional_can(l.org_id,'biometric_monitor'))
  order by o.code,b.code,l.device_id,l.id offset offst limit 50
 ), metrics as (
  select d.*,exists(select 1 from inlist_v2_private.local_sync_config c where c.link_id=d.id) uses_local_sync,
   (select max(p.received_at) from inlist_connector_private.raw_punches p where p.connector_id=d.connector_id and p.device_id=d.device_id) raw_received,
   (select max(p.punched_at) from inlist_connector_private.raw_punches p where p.connector_id=d.connector_id and p.device_id=d.device_id) raw_punch,
   (select max(i.received_at) from inlist_v2_private.biometric_inbox i where i.link_id=d.id) inbox_received,
   (select max(i.punched_at) from inlist_v2_private.biometric_inbox i where i.link_id=d.id) inbox_punch,
   (select count(*) from (select 1 from inlist_v2_private.biometric_inbox i where i.link_id=d.id and i.mapped_at is null limit 1001) z) unmatched,
   (select count(*) from (select 1 from inlist_connector_private.raw_punches p where p.connector_id=d.connector_id and p.device_id=d.device_id and p.local_row_id>d.cursor limit 1001) z) raw_pending,
   (select min(p.received_at) from inlist_connector_private.raw_punches p where p.connector_id=d.connector_id and p.device_id=d.device_id and p.local_row_id>d.cursor) pending_since,
   (select max(s.last_ack) from inlist_connector_private.inlist_bridge_state s where s.connector_id=d.connector_id and s.device_id=d.device_id and s.enabled) bridge_ack,
   exists(select 1 from inlist_connector_private.inlist_bridge_state s where s.connector_id=d.connector_id and s.device_id=d.device_id and s.enabled and nullif(s.last_error,'') is not null) bridge_error
  from devices d
 ), status as (
  select m.*,coalesce(case when uses_local_sync or raw_received is not null then raw_received else inbox_received end,inbox_received) last_upload,
   greatest(raw_punch,inbox_punch) last_punch,
   case when last_sync is null then 'never_synced' when last_sync<t-interval '5 minutes' then 'sync_delayed' else 'sync_recent' end sync_state
  from metrics m
 )
 select coalesce(jsonb_agg(jsonb_build_object(
 'id',s.id,'org_id',s.org_id,'company',s.company,'code',s.code,'branch',s.branch,'device_id',s.device_id,
 'last_sync',s.last_sync,'last_upload',s.last_upload,'last_punch',s.last_punch,'bridge_ack',s.bridge_ack,'bridge_retry',s.bridge_error,
 'local_source',s.uses_local_sync or s.raw_received is not null,'sync_state',s.sync_state,
 'upload_state',case when s.last_upload is null then 'no_records' when s.last_upload<t-make_interval(mins=>quiet) then 'quiet' else 'recent' end,
 'unmatched',s.unmatched,'raw_pending',s.raw_pending,'pending_since',s.pending_since,
 'queue_delayed',s.raw_pending>0 and coalesce(s.pending_since<t-interval '5 minutes',false)
 ) order by s.code,s.branch,s.device_id,s.id),'[]'::jsonb) into rows from status s;
 return jsonb_build_object('rows',rows,'total',n,'offset',offst,'next_offset',case when offst+50<n then offst+50 end,'checked_at',t,'quiet_minutes',quiet);
end $$;
revoke all on function public.inlist_v2_biometric_health(uuid,int,int) from public,anon,authenticated;
grant execute on function public.inlist_v2_biometric_health(uuid,int,int) to authenticated;
