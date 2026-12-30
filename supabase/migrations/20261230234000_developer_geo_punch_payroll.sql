-- Mobile location punches are separate from QR, biometric devices and live location sharing.
-- The new setting is OFF for all organizations, including future registrations.
alter table public.inlist_v2_organizations add column developer_geo_punch_enabled boolean not null default false;

create function public.inlist_v2_geo_punch_policy(p_org uuid,p_action text,p_data jsonb default '{}')
returns jsonb language plpgsql security definer set search_path='' as $$
declare o public.inlist_v2_organizations%rowtype;e text;master boolean;enabled boolean;reason text;
begin
 if auth.uid() is null then raise exception 'Sign in required';end if;
 e=inlist_v2_private.verified_email();if e is null then raise exception 'Verified email required';end if;
 master=coalesce(inlist_v2_private.is_verified_developer(),false);
 if p_action='status' then
  if not master and not exists(select from public.inlist_v2_members m where m.org_id=p_org and m.auth_id=auth.uid() and m.email=e and m.enabled and not m.suspended and m.staff_trashed_at is null) then raise exception 'Company access denied';end if;
  select * into o from public.inlist_v2_organizations where id=p_org;
  if not found then raise exception 'Company unavailable';end if;
  return jsonb_build_object('enabled',o.developer_geo_punch_enabled);
 elsif p_action='save' then
  if not master then raise exception 'Master Developer required';end if;
  if jsonb_typeof(p_data->'enabled') is distinct from 'boolean' then raise exception 'Choose ON or OFF';end if;
  reason=trim(coalesce(p_data->>'reason',''));if length(reason) not between 3 and 500 then raise exception 'Audit reason required';end if;
  enabled=(p_data->>'enabled')::boolean;
  select * into o from public.inlist_v2_organizations where id=p_org and archived_at is null for update;
  if not found then raise exception 'Company unavailable';end if;
  update public.inlist_v2_organizations set developer_geo_punch_enabled=enabled where id=p_org;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,auth.uid(),'geo_punch_policy',p_org,jsonb_build_object('before',o.developer_geo_punch_enabled,'after',enabled,'reason',reason));
  return jsonb_build_object('enabled',enabled);
 end if;
 raise exception 'Unknown GPS punch policy action';
end $$;
revoke all on function public.inlist_v2_geo_punch_policy(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_geo_punch_policy(uuid,text,jsonb) to authenticated;

-- A new accepted GPS event is payroll eligible only with its server-written
-- audit marker. Old GPS records are retained but remain excluded, and switching
-- the permission OFF later never erases previously earned attendance.
create index if not exists inlist_v2_audit_geo_payroll_idx on public.inlist_v2_audit(org_id,item_id)
 where action='punch' and details->>'geo_payroll_eligible'='true';
create function inlist_v2_private.payroll_geo_verified(punch public.inlist_v2_punches)
returns boolean language sql stable set search_path='' as $$
 select coalesce(punch.source='geo' and exists(select 1 from public.inlist_v2_audit a where a.org_id=punch.org_id and a.item_id=punch.id and a.action='punch' and a.details->>'geo_payroll_eligible'='true' and a.details->>'member_id'=punch.member_id::text),false)
$$;
revoke all on function inlist_v2_private.payroll_geo_verified(public.inlist_v2_punches) from public,anon,authenticated;

do $patch$
declare src text;modified text;f regprocedure;
begin
 -- Only the non-QR GPS branch: preserve biometric, manual, QR, geofence and consent checks.
 src=pg_get_functiondef('public.inlist_v2_action(text,uuid,jsonb)'::regprocedure);
 modified=replace(src,$old$if b.lat is null or b.lng is null then raise exception 'Branch location not configured'; end if;$old$,$new$if not exists(select from public.inlist_v2_organizations z where z.id=p_org and z.developer_geo_punch_enabled and z.active and z.archived_at is null and z.suspended_at is null for share) then raise exception 'Mobile GPS punching is disabled by Developer';end if;
 if a.suspended or a.staff_trashed_at is not null then raise exception 'Staff account unavailable';end if;
 if b.lat is null or b.lng is null then raise exception 'Branch location not configured'; end if;$new$);
 if src=modified then raise exception 'Expected GPS guard location not found';end if;src=modified;
 modified=replace(src,$old$when p_action='manual_punch' then jsonb_build_object('reason',left(p_data->>'reason',1500),'member_id',mid) when p_action='request_decide'$old$,$new$when p_action='manual_punch' then jsonb_build_object('reason',left(p_data->>'reason',1500),'member_id',mid) when p_action='punch' and k='geo' then jsonb_build_object('geo_payroll_eligible',true,'member_id',mid) when p_action='request_decide'$new$);
 if src=modified then raise exception 'Expected GPS punch audit location not found';end if;
 -- Reject impossible negative accuracy, without changing valid geofence tolerance.
 modified=replace(modified,$old$(p_data->>'accuracy')::double precision>100$old$,$new$(p_data->>'accuracy')::double precision not between 0 and 100$new$);
 execute modified;

 -- Piggyback on the already-authorized service status, so logged-in screens
 -- hide/show only this GPS button on the next normal poll.
 src=pg_get_functiondef('public.inlist_v2_service_status(uuid)'::regprocedure);
 modified=replace(src,$old$return jsonb_build_object('maintenance',v_maintenance,'announcement',v_notice,'server_time',now());$old$,$new$return jsonb_build_object('maintenance',v_maintenance,'announcement',v_notice,'server_time',now(),'geo_punch_enabled',coalesce((select developer_geo_punch_enabled from public.inlist_v2_organizations where id=p_org),false));$new$);
 if src=modified then raise exception 'Expected service status result not found';end if;execute modified;

 -- Copy current effective-punch function for payroll only. CO earning keeps
 -- its existing biometric/verified-manual calculation. Calendar remains unchanged.
 src=pg_get_functiondef('inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean)'::regprocedure);
 modified=replace(src,'FUNCTION inlist_v2_private.effective_punches(','FUNCTION inlist_v2_private.effective_payroll_punches(');
 if modified=src then raise exception 'Expected effective punch function not found';end if;src=modified;
 modified=replace(src,$old$and (not p_payroll or p.source='biometric' or (p.source='manual' and inlist_v2_private.payroll_manual_verified(p)))$old$,$new$and (not p_payroll or p.source='biometric' or (p.source='manual' and inlist_v2_private.payroll_manual_verified(p)) or inlist_v2_private.payroll_geo_verified(p))$new$);
 if modified=src then raise exception 'Expected payroll source filter not found';end if;src=modified;
 -- A GPS punch is trusted evidence in a pair, but its chosen direction is never rewritten.
 modified=replace(src,$old$bool_and(b.source='biometric' or b.verified_manual) trusted$old$,$new$bool_and(b.source='biometric' or b.verified_manual or b.source='geo') trusted$new$);
 if modified=src then raise exception 'Expected effective punch trust expression not found';end if;src=modified;
 -- Collapse same-direction simultaneous geo/biometric scans into one, retaining
 -- biometric precedence. Conflicting directions remain reviewable, not invented.
 modified=replace(src,$old$(p.source='manual' and p.prior_source='biometric' and (not p.prior_auto or p.verified_manual))$old$,$new$(p.source='manual' and p.prior_source='biometric' and (not p.prior_auto or p.verified_manual))
       or (p.source='geo' and p.prior_source in ('biometric','geo'))
       or (p.prior_source='geo' and p.source='biometric')$new$);
 if modified=src then raise exception 'Expected effective punch grouping expression not found';end if;src=modified;
 execute src;
 revoke all on function inlist_v2_private.effective_payroll_punches(uuid,uuid,date,date,boolean) from public,anon,authenticated;
 src=pg_get_functiondef('inlist_v2_private.payroll_month(uuid,uuid,text)'::regprocedure);
 modified=replace(src,$old$inlist_v2_private.effective_punches(p_org,p_member,d,finish,true)$old$,$new$inlist_v2_private.effective_payroll_punches(p_org,p_member,d,finish,true)$new$);
 if modified=src then raise exception 'Expected payroll month calculation not found';end if;execute modified;
 -- Update source counts, review threshold, and version-bound quote metadata on both signatures.
 foreach f in array array['inlist_v2_private.payroll_quote(uuid,uuid,date,date,numeric,numeric)'::regprocedure,'inlist_v2_private.payroll_quote(uuid,uuid,date,date,numeric,numeric,text)'::regprocedure] loop
  src=pg_get_functiondef(f);
  modified=replace(src,'bio int;corrections int;ignored int;','bio int;corrections int;geo_count int;ignored int;');if modified=src then raise exception 'Expected quote declarations not found';end if;src=modified;
  modified=replace(src,$old$count(*) filter(where p.source<>'biometric' and not (p.source='manual' and inlist_v2_private.payroll_manual_verified(p))) into bio,corrections,ignored$old$,$new$count(*) filter(where inlist_v2_private.payroll_geo_verified(p)),count(*) filter(where p.source<>'biometric' and not (p.source='manual' and inlist_v2_private.payroll_manual_verified(p)) and not inlist_v2_private.payroll_geo_verified(p)) into bio,corrections,geo_count,ignored$new$);
  if modified=src then raise exception 'Expected quote source counters not found';end if;src=modified;
  modified=replace(src,'bio=0 and corrections=0 and','bio=0 and corrections=0 and geo_count=0 and');if modified=src then raise exception 'Expected quote review condition not found';end if;src=modified;
  modified=replace(src,$old$'biometric_punches',bio,'approved_correction_punches',corrections$old$,$new$'biometric_punches',bio,'verified_geo_punches',geo_count,'approved_correction_punches',corrections$new$);
  if modified=src then raise exception 'Expected quote metadata not found';end if;src=modified;
  execute replace(src,'biometric_and_approved_corrections','biometric_geo_and_approved_corrections');
 end loop;
end $patch$;
