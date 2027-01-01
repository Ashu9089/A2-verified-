-- V100: durable per-duty roster edit trail for all actual write paths.
-- The existing company audit is included in encrypted company backup.
-- No existing roster, leave, attendance or approval record is rewritten.
create index if not exists inlist_v2_roster_change_audit_idx
 on public.inlist_v2_audit(org_id,(details->>'member_id'),(details->>'work_date'),created_at desc,id desc)
 where action='roster:change';
create index if not exists inlist_v2_roster_single_legacy_idx
 on public.inlist_v2_audit(org_id,item_id,created_at desc,id desc)
 where action='roster_save';

create function inlist_v2_private.roster_history_shape(j jsonb)
returns jsonb language sql immutable set search_path='' as $$
 select case when j is null or j='null'::jsonb then null else
 jsonb_build_object('shift_name',j->'shift_name','start_at',j->'start_at','end_at',j->'end_at',
 'published',j->'published','is_weekly_off',j->'is_weekly_off',
 'shift_blocks',coalesce((select jsonb_agg(jsonb_build_object('type',b->'type','name',b->'name','place',b->'place','start_at',b->'start_at','end_at',b->'end_at') order by pos)
 from jsonb_array_elements(case when jsonb_typeof(j->'shift_blocks')='array' then j->'shift_blocks' else '[]'::jsonb end) with ordinality x(b,pos)),'[]'::jsonb)) end
$$;
revoke all on function inlist_v2_private.roster_history_shape(jsonb) from public,anon,authenticated;

-- Store only a verified company identity, never login email or credentials.
-- A backend/SQL edit with no verified user is deliberately unattributed.
create function inlist_v2_private.record_roster_change(r public.inlist_v2_rosters,beforej jsonb,afterj jsonb,op text)
returns void language plpgsql security definer set search_path='' as $$
declare m public.inlist_v2_members%rowtype; actorj jsonb; e text; u uuid;
begin
 u=auth.uid();
 if u is not null then
  e=inlist_v2_private.verified_email();
  if e is not null then
   select * into m from public.inlist_v2_members z where z.org_id=r.org_id and z.auth_id=u and z.email=e and z.enabled and not z.suspended and z.staff_trashed_at is null
    and (select count(*) from public.inlist_v2_members zz where zz.org_id=r.org_id and zz.auth_id=u and zz.email=e and zz.enabled and not zz.suspended and zz.staff_trashed_at is null)=1;
   if found then actorj=jsonb_build_object('name',m.name,'role',m.role,'employee_code',m.employee_code);
   elsif inlist_v2_private.is_verified_developer() then actorj=jsonb_build_object('name','Master Developer','role','developer','employee_code',null);
   elsif inlist_v2_private.regional_can(r.org_id,'roster') then actorj=jsonb_build_object('name','Regional Developer','role','developer','employee_code',null);end if;
  end if;
 end if;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details)
 values(r.org_id,u,'roster:change',r.id,jsonb_build_object('member_id',r.member_id,'work_date',r.work_date,'operation',op,'editor',actorj,
 'before',beforej,'after',afterj));
end $$;
revoke all on function inlist_v2_private.record_roster_change(public.inlist_v2_rosters,jsonb,jsonb,text) from public,anon,authenticated;

create function inlist_v2_private.capture_roster_change()
returns trigger language plpgsql security definer set search_path='' as $$
declare b jsonb; a jsonb;
begin
 if tg_op='INSERT' then
  perform inlist_v2_private.record_roster_change(new,null,inlist_v2_private.roster_history_shape(to_jsonb(new)),'created');return new;
 elsif tg_op='DELETE' then
  perform inlist_v2_private.record_roster_change(old,inlist_v2_private.roster_history_shape(to_jsonb(old)),null,'removed');return old;
 end if;
 if old is not distinct from new then return new;end if;
 b=inlist_v2_private.roster_history_shape(to_jsonb(old));a=inlist_v2_private.roster_history_shape(to_jsonb(new));
 if (old.org_id,old.member_id,old.work_date) is distinct from (new.org_id,new.member_id,new.work_date) then
  -- Separate old/new company and duty-date history; no crossed tenant payloads.
  perform inlist_v2_private.record_roster_change(old,b,null,'removed');
  perform inlist_v2_private.record_roster_change(new,null,a,'created');
 elsif b is distinct from a then
  perform inlist_v2_private.record_roster_change(new,b,a,'updated');
 end if;
 return new;
end $$;
revoke all on function inlist_v2_private.capture_roster_change() from public,anon,authenticated;
create trigger inlist_v2_roster_change_audit after insert or update or delete on public.inlist_v2_rosters
 for each row execute function inlist_v2_private.capture_roster_change();

-- Legacy audit rows carry an auth ID but no immutable name. Resolve only a
-- unique same-company member and mark as current profile, not as historical name.
create function inlist_v2_private.roster_legacy_actor(p_org uuid,p_actor uuid)
returns jsonb language sql stable set search_path='' as $$
 select case when count(*)=1 then jsonb_build_object('name',min(m.name),'role',min(m.role),'employee_code',min(m.employee_code),'profile_only',true) else null end
 from public.inlist_v2_members m where m.org_id=p_org and p_actor is not null and m.auth_id=p_actor
$$;
revoke all on function inlist_v2_private.roster_legacy_actor(uuid,uuid) from public,anon,authenticated;

-- Load just one selected employee/day, never an unscoped audit feed.
create function public.inlist_v2_roster_change_history(p_org uuid,p_member uuid,p_date date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare a public.inlist_v2_members%rowtype; o public.inlist_v2_organizations%rowtype; r public.inlist_v2_rosters%rowtype; result jsonb; cutoff timestamptz;
begin
 if auth.uid() is null or inlist_v2_private.verified_email() is null then raise exception 'Verified sign in required';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 select * into a from public.inlist_v2_members m where m.org_id=p_org and m.auth_id=auth.uid() and m.email=inlist_v2_private.verified_email() and m.enabled and not m.suspended and m.staff_trashed_at is null and m.role='owner';
 if not found then raise exception 'Company owner required';end if;
 select * into o from public.inlist_v2_organizations z where z.id=p_org and z.active and z.suspended_at is null and z.archived_at is null;
 if not found or not 'roster'=any(o.features) or not 'roster'=any(o.calendar_features) or not inlist_v2_private.member_feature_allowed(a,'roster') then raise exception 'Roster access denied';end if;
 if p_date is null or p_date not between date '2000-01-01' and date '2100-12-31' or not exists(select 1 from public.inlist_v2_members m where m.org_id=p_org and m.id=p_member and m.staff_trashed_at is null and m.role<>'owner') then raise exception 'Staff or duty date unavailable';end if;
 select * into r from public.inlist_v2_rosters z where z.org_id=p_org and z.member_id=p_member and z.work_date=p_date;
 select min(e.created_at) into cutoff from public.inlist_v2_audit e where e.org_id=p_org and e.action='roster:change' and e.details->>'member_id'=p_member::text and e.details->>'work_date'=p_date::text;
 with recent as (
  select e.created_at as at,e.id,1 as sort_kind,jsonb_build_object('at',e.created_at,'operation',e.details->>'operation','editor',e.details->'editor','before',e.details->'before','after',e.details->'after','legacy',false) entry
  from public.inlist_v2_audit e where e.org_id=p_org and e.action='roster:change' and e.details->>'member_id'=p_member::text and e.details->>'work_date'=p_date::text
  order by e.created_at desc,e.id desc limit 21
 ), imports as (
  select e.created_at as at,e.id,2 as sort_kind,jsonb_build_object('at',e.created_at,'operation',case when e.before_record is null then 'created' else 'updated' end,'editor',inlist_v2_private.roster_legacy_actor(p_org,e.actor),'before',inlist_v2_private.roster_history_shape(e.before_record),'after',inlist_v2_private.roster_history_shape(e.after_record),'legacy',true) entry
  from inlist_v2_private.roster_import_audit e where e.org_id=p_org and e.member_id=p_member and e.duty_date=p_date and (cutoff is null or e.created_at<cutoff)
  order by e.created_at desc,e.id desc limit 21
 ), singles as (
  select e.created_at as at,e.id,3 as sort_kind,jsonb_build_object('at',e.created_at,'operation','recorded edit','editor',inlist_v2_private.roster_legacy_actor(p_org,e.actor),'before',null,'after',null,'legacy',true) entry
  from public.inlist_v2_audit e where e.org_id=p_org and e.action='roster_save' and e.item_id=r.id and (cutoff is null or e.created_at<cutoff)
  order by e.created_at desc,e.id desc limit 21
 ), unioned as (select * from recent union all select * from imports union all select * from singles),
 top_rows as (select * from unioned order by at desc,sort_kind,id desc limit 21),
 shown as (select * from top_rows order by at desc,sort_kind,id desc limit 20)
 select jsonb_build_object('rows',coalesce(jsonb_agg(entry order by at desc,sort_kind,id desc),'[]'::jsonb),'more',(select count(*)>20 from top_rows)) into result from shown;
 return result;
end $$;
revoke all on function public.inlist_v2_roster_change_history(uuid,uuid,date) from public,anon,authenticated;
grant execute on function public.inlist_v2_roster_change_history(uuid,uuid,date) to authenticated;
