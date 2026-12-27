-- Zero grace = unused CO lapse at immediate month-end; zero minutes = any
-- complete, chronological, verified biometric duty pair. Previously configured
-- values are preserved, and no company policy is enabled by this migration.
alter table inlist_v2_private.leave_policy
 drop constraint leave_policy_co_grace_months_check,
 add constraint leave_policy_co_grace_months_check check(co_grace_months between 0 and 12),
 alter column co_grace_months set default 0,
 drop constraint leave_policy_co_min_minutes_check,
 add constraint leave_policy_co_min_minutes_check check(co_min_minutes between 0 and 1440),
 alter column co_min_minutes set default 0;
do $patch$
declare src text;modified text;
begin
 src=pg_get_functiondef('public.inlist_v2_leave_center(uuid,text,jsonb)'::regprocedure);
 modified=replace(src,$old$'co_min_minutes',360,'co_lapse_days',0,'co_grace_months',1$old$,$new$'co_min_minutes',0,'co_lapse_days',0,'co_grace_months',0$new$);
 if src=modified then raise exception 'Expected CO policy defaults missing';end if;
 src=modified;
 modified=replace(src,$old$min_mins=coalesce((p_data->>'co_min_minutes')::int,360);lapse=coalesce((p_data->>'co_lapse_days')::int,0);grace=coalesce((p_data->>'co_grace_months')::int,1);$old$,$new$min_mins=coalesce((p_data->>'co_min_minutes')::int,0);lapse=coalesce((p_data->>'co_lapse_days')::int,0);grace=coalesce((p_data->>'co_grace_months')::int,0);$new$);
 if src=modified then raise exception 'Expected CO policy save defaults missing';end if;
 src=modified;
 modified=replace(src,$old$if min_mins not between 1 and 1440 or lapse not between 0 and 31 or grace not between 1 and 12 then raise exception 'Invalid CO rule';end if;$old$,$new$if min_mins not between 0 and 1440 or lapse not between 0 and 31 or grace not between 0 and 12 then raise exception 'Invalid CO rule';end if;$new$);
 if src=modified then raise exception 'Expected CO policy validation missing';end if;
 execute modified;
end $patch$;
-- A small coalescing work queue prioritizes recently synced real punches.
-- No heavy attendance reconstruction or credit is performed inline in biometric sync.
create table if not exists inlist_v2_private.leave_co_dirty(
 member_id uuid primary key references public.inlist_v2_members(id) on delete cascade,
 org_id uuid not null,queued_at timestamptz not null,event_id uuid not null
);
alter table inlist_v2_private.leave_co_dirty enable row level security;
revoke all on inlist_v2_private.leave_co_dirty from public,anon,authenticated;
create index if not exists leave_co_dirty_queued_idx on inlist_v2_private.leave_co_dirty(queued_at);
create or replace function inlist_v2_private.leave_queue_co_punch() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if new.source='biometric' then
  insert into inlist_v2_private.leave_co_dirty(member_id,org_id,queued_at,event_id)
  select new.member_id,new.org_id,clock_timestamp(),gen_random_uuid()
  from inlist_v2_private.leave_policy p
  where p.org_id=new.org_id and p.enabled and p.co_automatic and (new.punch_at at time zone 'Asia/Kolkata')::date>=p.co_on
  on conflict(member_id) do update set queued_at=excluded.queued_at,event_id=excluded.event_id;
 end if;
 return new;
end $$;
revoke all on function inlist_v2_private.leave_queue_co_punch() from public,anon,authenticated;
create trigger inlist_v2_leave_co_punch_dirty after insert or update of punch_at,direction,source on public.inlist_v2_punches
for each row when (new.source='biometric') execute function inlist_v2_private.leave_queue_co_punch();

create or replace function inlist_v2_private.leave_tick() returns int language plpgsql security definer set search_path='' as $$
declare r record;n int:=0;td date:=(now() at time zone 'Asia/Kolkata')::date;
begin
 -- Punch-driven entries first; then periodic fallback (including every new IST date)
 -- to handle accrual, expiry, late uploads and existing records without a punch event.
 for r in select m.org_id,m.id,q.event_id from public.inlist_v2_members m join inlist_v2_private.leave_policy p on p.org_id=m.org_id and p.enabled
 join public.inlist_v2_organizations o on o.id=m.org_id and o.active and o.archived_at is null and o.suspended_at is null and 'leave'=any(o.features)
 left join inlist_v2_private.leave_staff s on s.member_id=m.id
 left join inlist_v2_private.leave_co_dirty q on q.member_id=m.id and q.org_id=m.org_id
 where m.enabled and not m.suspended and m.role<>'owner'
 and (q.event_id is not null or s.checked_at is null or s.checked_at<now()-interval '1 hour' or (s.checked_at at time zone 'Asia/Kolkata')::date<td)
 order by (q.event_id is not null) desc,q.queued_at nulls last,s.checked_at nulls first,m.id limit 30 loop
  begin
   perform inlist_v2_private.leave_reconcile(r.org_id,r.id);
   -- A punch received while processing has a newer event_id and remains queued.
   if r.event_id is not null then delete from inlist_v2_private.leave_co_dirty where member_id=r.id and event_id=r.event_id;end if;
   n=n+1;
  exception when others then raise warning 'Leave reconciliation failed: %',sqlstate;end;
 end loop;return n;
end $$;
revoke all on function inlist_v2_private.leave_tick() from public,anon,authenticated;
-- Existing named cron is updated in place. Bounded at 30 members per minute.
select cron.schedule('inlist-v2-leave-balance','* * * * *','select inlist_v2_private.leave_tick()');
