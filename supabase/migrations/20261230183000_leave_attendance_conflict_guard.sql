-- V65: ordinary leave cannot cover a duty date with recorded attendance.
-- This is a read-time validation only: preserve all existing records, raw
-- biometric scans, approved leave, balances, and legacy earned-CO requests.
create or replace function inlist_v2_private.leave_attendance_conflict_guard()
returns trigger language plpgsql security definer set search_path='' as $$
declare td date:=(now() at time zone 'Asia/Kolkata')::date; conflict_day date;
begin
 if new.kind<>'leave' or new.status not in ('pending','manager_approved','approved') then return new;end if;
 if tg_op='UPDATE' then
  if new.status is not distinct from old.status
   and new.org_id is not distinct from old.org_id and new.member_id is not distinct from old.member_id
   and new.start_date is not distinct from old.start_date and new.end_date is not distinct from old.end_date
   and new.kind is not distinct from old.kind then return new;end if;
  -- A previously verified old-style earned-CO request documents a worked
  -- holiday/off, not taking leave that day. Existing validation owns this flow.
  if old.kind='leave' and old.details->>'leave_type'='CO'
   and old.details->>'earned_comp_off'='true' and new.details->>'earned_comp_off'='true'
   and new.details->>'leave_type'='CO' and new.org_id=old.org_id and new.member_id=old.member_id
   and new.start_date=old.start_date and new.end_date=old.end_date then return new;end if;
 else
  -- Trigger name sorts AFTER leave_entitlement, which validates the actual
  -- completed biometric shift, 24h window and weekly off/holiday for legacy CO.
  if new.details->>'leave_type'='CO' and new.details->>'earned_comp_off'='true'
   and not exists(select from inlist_v2_private.leave_policy p where p.org_id=new.org_id
     and p.enabled and p.effective_on<=td) then return new;end if;
 end if;
 if new.start_date is null or new.end_date is null or new.end_date<new.start_date
   or new.end_date-new.start_date>366 then raise exception 'Valid leave dates required';end if;
 if new.start_date>td then return new;end if;
 -- Use the SAME roster-based duty-date mapping and effective attendance as
 -- the employee calendar. A next-morning night OUT belongs to the prior duty.
 select min(p.work_date) into conflict_day
 from inlist_v2_private.effective_punches(new.org_id,new.member_id,new.start_date,least(new.end_date,td),false) p
 where p.punch_at<=now() and p.direction in ('in','out');
 if conflict_day is not null then
   raise exception 'Leave not allowed on %: attendance punch already recorded. For a missed punch, correct attendance first; select only dates without attendance.', conflict_day;
 end if;
 return new;
end $$;
revoke all on function inlist_v2_private.leave_attendance_conflict_guard() from public,anon,authenticated;
create trigger inlist_v2_leave_guard_attendance
before insert or update of status,kind,org_id,member_id,start_date,end_date on public.inlist_v2_requests
for each row execute function inlist_v2_private.leave_attendance_conflict_guard();
