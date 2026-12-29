-- Only an explicitly confirmed Master Developer action can remove an active normalized punch.
-- Full original is retained in the existing private, backed-up correction ledger;
-- the connector inbox and published payroll documents are never modified.
create index if not exists inlist_v2_punch_void_external_idx
 on inlist_v2_private.developer_punch_corrections(org_id,(before_record->>'external_id'))
 where after_record->>'voided'='true';

create or replace function inlist_v2_private.suppress_voided_punch_replay()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.external_id is not null then
  perform pg_advisory_xact_lock(hashtextextended('punch-external:'||new.org_id::text||':'||new.external_id,0));
  if exists(select 1 from inlist_v2_private.developer_punch_corrections v
    where v.org_id=new.org_id and v.before_record->>'external_id'=new.external_id and v.after_record->>'voided'='true'
    and not exists(select 1 from inlist_v2_private.developer_punch_corrections r
       where r.org_id=v.org_id and r.member_id=v.member_id and r.punch_id=v.punch_id
         and r.after_record->>'restored'='true' and (r.created_at,r.id)>(v.created_at,v.id))) then return null;end if;
 end if;
 return new;
end $$;
revoke all on function inlist_v2_private.suppress_voided_punch_replay() from public,anon,authenticated;
create trigger inlist_v2_punch_void_replay before insert on public.inlist_v2_punches
 for each row execute function inlist_v2_private.suppress_voided_punch_replay();

create or replace function inlist_v2_private.voided_punch_list(p_org uuid,p_member uuid,p_from date,p_to date)
returns jsonb language sql stable set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('id',v.punch_id,'punch_at',v.before_record->>'punch_at','direction',v.before_record->>'direction',
 'source',v.before_record->>'source','version',md5(to_jsonb(v)::text),'deleted_at',v.created_at,'reason',v.reason) order by v.created_at desc),'[]')
 from (select c.* from inlist_v2_private.developer_punch_corrections c
 where c.org_id=p_org and c.member_id=p_member and c.after_record->>'voided'='true'
 and (c.before_record->>'punch_at')::timestamptz >= p_from::timestamp at time zone 'Asia/Kolkata'
 and (c.before_record->>'punch_at')::timestamptz < (p_to+2)::timestamp at time zone 'Asia/Kolkata'
 and inlist_v2_private.member_attendance_duty_date(c.org_id,c.member_id,(c.before_record->>'punch_at')::timestamptz,c.before_record->>'direction') between p_from and p_to
 and not exists(select from public.inlist_v2_punches p where p.id=c.punch_id)
 and not exists(select from inlist_v2_private.developer_punch_corrections t where t.org_id=c.org_id and t.member_id=c.member_id and t.punch_id=c.punch_id
     and (t.created_at,t.id)>(c.created_at,c.id) and (t.after_record->>'restored'='true' or t.after_record->>'voided'='true'))
 order by c.created_at desc,c.id limit 1000)v
$$;
revoke all on function inlist_v2_private.voided_punch_list(uuid,uuid,date,date) from public,anon,authenticated;

create or replace function inlist_v2_private.change_punch_trash(p_org uuid,p_member uuid,p_action text,p_data jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare p public.inlist_v2_punches%rowtype; v inlist_v2_private.developer_punch_corrections%rowtype;
 pid uuid; why text; ext text; audit_id uuid; duty date; restored_id uuid;
begin
 if auth.uid() is null or not coalesce(inlist_v2_private.is_verified_developer(),false) then raise exception 'Master Developer required';end if;
 perform inlist_v2_private.assert_workspace_available(p_org);
 if not exists(select from public.inlist_v2_members where org_id=p_org and id=p_member) then raise exception 'Employee not found in this company';end if;
 if p_action not in ('void','restore') or not coalesce((p_data->>'confirmed')::boolean,false) then raise exception 'Confirm the exact punch first';end if;
 why=trim(coalesce(p_data->>'reason',''));if length(why) not between 3 and 1000 then raise exception 'Audit reason required';end if;
 pid=(p_data->>'punch_id')::uuid;
 perform pg_advisory_xact_lock(hashtextextended('developer-punch:'||p_org::text||':'||p_member::text,0));
 if p_action='void' then
  select external_id into ext from public.inlist_v2_punches where id=pid and org_id=p_org and member_id=p_member;
  if not found then raise exception 'Punch not found; reload records';end if;
  if ext is not null then perform pg_advisory_xact_lock(hashtextextended('punch-external:'||p_org::text||':'||ext,0));end if;
  select * into p from public.inlist_v2_punches where id=pid and org_id=p_org and member_id=p_member for update;
  if not found or md5(to_jsonb(p)::text) is distinct from p_data->>'version' then raise exception 'Punch changed; reload records';end if;
  duty=inlist_v2_private.member_attendance_duty_date(p_org,p_member,p.punch_at,p.direction);
  insert into inlist_v2_private.developer_punch_corrections(org_id,member_id,punch_id,actor,before_record,after_record,reason,created_at)
  values(p_org,p_member,pid,auth.uid(),to_jsonb(p),jsonb_build_object('voided',true),why,clock_timestamp()) returning id into audit_id;
  delete from public.inlist_v2_punches where id=pid and org_id=p_org and member_id=p_member;
  -- Do not silently invalidate previously credited CO. A duplicate can still be
  -- removed if the remaining genuine attendance supports the existing credit.
  if exists(select from inlist_v2_private.leave_lots l join inlist_v2_private.leave_policy cfg on cfg.org_id=l.org_id
   where l.org_id=p_org and l.member_id=p_member and l.source='biometric' and l.earned_on between duty-1 and duty+1
   and not exists(select from inlist_v2_private.leave_co_minutes(p_org,p_member,duty-1,duty+1) z where z.work_day=l.earned_on and z.minutes>=cfg.co_min_minutes))
  then raise exception 'This deletion would invalidate an existing CO credit. Review the CO balance before deleting.';end if;
 else
  select * into v from inlist_v2_private.developer_punch_corrections c where c.org_id=p_org and c.member_id=p_member and c.punch_id=pid
    and (c.after_record->>'voided'='true' or c.after_record->>'restored'='true') order by c.created_at desc,c.id desc limit 1 for update;
  if not found or v.after_record->>'voided' is distinct from 'true' or md5(to_jsonb(v)::text) is distinct from p_data->>'version' then raise exception 'Deleted punch changed; reload records';end if;
  p=jsonb_populate_record(null::public.inlist_v2_punches,v.before_record);
  if p.org_id<>p_org or p.member_id<>p_member or p.id<>pid then raise exception 'Invalid archived punch';end if;
  if p.external_id is not null then perform pg_advisory_xact_lock(hashtextextended('punch-external:'||p_org::text||':'||p.external_id,0));end if;
  if exists(select from public.inlist_v2_punches z where z.id=pid or z.org_id=p_org and (z.external_id=p.external_id or z.member_id=p_member and z.punch_at=p.punch_at and z.direction=p.direction)) then raise exception 'A conflicting active punch exists; review records first';end if;
  insert into inlist_v2_private.developer_punch_corrections(org_id,member_id,punch_id,actor,before_record,after_record,reason,created_at)
  values(p_org,p_member,pid,auth.uid(),jsonb_build_object('voided',true),to_jsonb(p)||jsonb_build_object('restored',true),why,clock_timestamp()) returning id into audit_id;
  insert into public.inlist_v2_punches select p.* returning id into restored_id;
  if restored_id is distinct from pid then raise exception 'Restore could not reinsert this punch';end if;
 end if;
 insert into public.inlist_v2_audit(org_id,actor,action,item_id,details)
 values(p_org,auth.uid(),'developer:punch_'||p_action,p_member,jsonb_build_object('reason',why,'correction_id',audit_id,'punch_id',pid));
 return jsonb_build_object('ok',true);
end $$;
revoke all on function inlist_v2_private.change_punch_trash(uuid,uuid,text,jsonb) from public,anon,authenticated;

do $migration$
declare original text;changed text;
begin
 original=pg_get_functiondef('public.inlist_v2_developer_attendance(uuid,text,jsonb)'::regprocedure);
 changed=replace(original,$old$return jsonb_build_object('effective_rows',$old$,$new$return jsonb_build_object('voided_rows',case when inlist_v2_private.is_verified_developer() then inlist_v2_private.voided_punch_list(p_org,m.id,d,d2) else '[]'::jsonb end,'effective_rows',$new$);
 if changed=original then raise exception 'Missing attendance list anchor';end if;original=changed;
 changed=replace(original,$old$ elsif p_action='edit' then$old$,$new$ elsif p_action in ('void','restore') then
  return inlist_v2_private.change_punch_trash(p_org,m.id,p_action,p_data);
 elsif p_action='edit' then$new$);
 if changed=original then raise exception 'Missing attendance action anchor';end if;original=changed;
 -- Void/restore events are not edits of the original direction.
 changed=replace(original,$old$c.punch_id=x.id$old$,$new$c.punch_id=x.id and not (c.after_record?'voided' or c.after_record?'restored')$new$);
 if changed=original then raise exception 'Missing attendance correction metadata anchor';end if;execute changed;
 original=pg_get_functiondef('inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean)'::regprocedure);
 changed=replace(original,$old$c.punch_id=p.id) auto$old$,$new$c.punch_id=p.id and not (c.after_record?'voided' or c.after_record?'restored')) auto$new$);
 if changed=original then raise exception 'Missing effective punch correction anchor';end if;execute changed;
end $migration$;
