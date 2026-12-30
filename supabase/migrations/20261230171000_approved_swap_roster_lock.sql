-- V62: a completed shift swap protects both employees' roster on its duty date.
-- Enforce at the table, so single/range/CSV/smart roster edits cannot bypass it.
-- No roster/request data is changed or copied by this migration.
create index if not exists inlist_v2_approved_swap_requester_roster_idx
 on public.inlist_v2_requests(org_id,member_id,start_date)
 where kind='swap' and status='approved';
create index if not exists inlist_v2_approved_swap_partner_roster_idx
 on public.inlist_v2_requests(org_id,(details->>'partner_id'),start_date)
 where kind='swap' and status='approved';

create or replace function inlist_v2_private.approved_swap_roster_locked(p_org uuid,p_member uuid,p_date date)
returns boolean language sql volatile security definer set search_path='' as $$
 select exists(select 1 from public.inlist_v2_requests r
 where r.org_id=p_org and r.member_id=p_member and r.start_date=p_date
 and r.kind='swap' and r.status='approved')
 or exists(select 1 from public.inlist_v2_requests r
 where r.org_id=p_org and r.details->>'partner_id'=p_member::text and r.start_date=p_date
 and r.kind='swap' and r.status='approved')
$$;
revoke all on function inlist_v2_private.approved_swap_roster_locked(uuid,uuid,date) from public,anon,authenticated;

create or replace function inlist_v2_private.can_override_approved_swap_roster(p_org uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid() is not null and (
 coalesce(inlist_v2_private.is_verified_developer(),false)
 or coalesce(inlist_v2_private.regional_can(p_org,'roster'),false)
 or exists(select 1
 from public.inlist_v2_members m join public.inlist_v2_organizations o on o.id=m.org_id
 where m.org_id=p_org and m.auth_id=auth.uid()
 and m.email=inlist_v2_private.verified_email() and m.role='owner'
 and m.enabled and not m.suspended and m.staff_trashed_at is null
 and o.active and o.archived_at is null))
$$;
revoke all on function inlist_v2_private.can_override_approved_swap_roster(uuid) from public,anon,authenticated;

create or replace function inlist_v2_private.guard_approved_swap_roster()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 -- The normal swap flow exchanges both roster rows while the request is pending,
 -- then marks it approved in the same transaction. The trigger locks subsequent edits.
 if tg_op='UPDATE' and new is not distinct from old then return new; end if;
 if tg_op in ('UPDATE','DELETE') then
  if inlist_v2_private.approved_swap_roster_locked(old.org_id,old.member_id,old.work_date)
     and not inlist_v2_private.can_override_approved_swap_roster(old.org_id) then
   raise exception 'Approved Shift Swap roster is locked. Only Owner or authorized Developer can change it (%)',old.work_date using errcode='42501';
  end if;
 end if;
 if tg_op='INSERT' or (tg_op='UPDATE' and
    (new.org_id,new.member_id,new.work_date) is distinct from (old.org_id,old.member_id,old.work_date)) then
  if inlist_v2_private.approved_swap_roster_locked(new.org_id,new.member_id,new.work_date)
     and not inlist_v2_private.can_override_approved_swap_roster(new.org_id) then
   raise exception 'Approved Shift Swap roster is locked. Only Owner or authorized Developer can change it (%)',new.work_date using errcode='42501';
  end if;
 end if;
 if tg_op='DELETE' then return old; end if;
 return new;
end $$;
revoke all on function inlist_v2_private.guard_approved_swap_roster() from public,anon,authenticated;
drop trigger if exists inlist_v2_approved_swap_roster_guard on public.inlist_v2_rosters;
create trigger inlist_v2_approved_swap_roster_guard
 before insert or update or delete on public.inlist_v2_rosters
 for each row execute function inlist_v2_private.guard_approved_swap_roster();
